local M = {}

local definitions = require("/lua/ge/extensions/allRacingSim/creatorRules")
local tracks = require("/lua/ge/extensions/allRacingSim/creatorTracks")
local rules = require("/lua/ge/extensions/allRacingSim/weekendRules")
local simulation = require("/lua/ge/extensions/allRacingSim/seriesSimulation")
local results = require("/lua/ge/extensions/allRacingSim/seriesResults")
local dates = require("/lua/ge/extensions/allRacingSim/seriesDates")
local career = require("/lua/ge/extensions/allRacingSim/driverCareer")
local market = require("/lua/ge/extensions/allRacingSim/driverMarket")
local finances = require("/lua/ge/extensions/allRacingSim/driverFinances")

local saveDir = "/settings/allracingsim/"
local savePath = saveDir .. "series.json"
local defaultDate = "2027-01-01"
local defaultInterval = 28
local maxSeries = 20
local save = {version = 1, nextId = 1, series = {}}
local viewedId, viewedSeason, loadError, marketHooks
local message = "Add events from the Creator to the shared calendar."

local function fail(reason)
  message = reason
  return false
end

local function write(nextSave)
  if not FS:directoryExists(saveDir) then FS:directoryCreate(saveDir, true) end
  if not jsonWriteFile(savePath, nextSave, true, nil, true) then return fail("Could not save the shared calendar.") end
  save = nextSave
  return true
end

local function writeWithMarket(nextSave)
  market.update(nextSave, marketHooks)
  return write(nextSave)
end

local function find(state, id)
  if id == nil then return end
  for _, series in ipairs(state.series) do
    if series.id == id then return series end
  end
end

local function validName(value)
  if type(value) ~= "string" then return end
  value = value:match("^%s*(.-)%s*$")
  if value ~= "" and #value <= 100 and not value:find("%c") then return value end
end

local function positiveInteger(value)
  return type(value) == "number" and value >= 1 and value < math.huge and value % 1 == 0
end

local function validList(items, maximum)
  if type(items) ~= "table" or #items > maximum then return false end
  for index in pairs(items) do
    if not positiveInteger(index) or index > #items then return false end
  end
  for index = 1, #items do if items[index] == nil then return false end end
  return true
end

local function validParent(state, id, parentId)
  if parentId ~= nil and type(parentId) ~= "string" then return false end
  local visited = {[id] = true}
  while parentId do
    if visited[parentId] then return false end
    local parent = find(state, parentId)
    if not parent then return false end
    visited[parentId], parentId = true, parent.parentId
  end
  return true
end

local function isComplete(series, index)
  local round = series.rounds[index]
  return round ~= nil and round.sessionIndex > #series.definition.sessions
end

local function nextIndex(series)
  local index = #series.rounds
  if index > 0 and not isComplete(series, index) then return index end
  if index < #series.dates then return index + 1 end
end

local function seasonNumber(series)
  return series.season or 1
end

local function getSeason(series, number)
  if number == seasonNumber(series) then return series end
  return series.history and series.history[number]
end

local function findEntry(series, id)
  for _, entry in ipairs(series.definition.roster) do
    if entry.id == id then return entry end
  end
end

local function covers(contract, series, index)
  return contract.seriesId == series.id and contract.season == seasonNumber(series)
    and career.coversRound(contract, index)
end

local function seatContract(state, series, index, entryId, slot)
  for _, contract in ipairs(state.contracts or {}) do
    if covers(contract, series, index) and contract.entryId == entryId and contract.slot == slot then
      return contract
    end
  end
end

local function playerContract(state, series, index)
  for _, contract in ipairs(state.contracts or {}) do
    if contract.driverId == career.playerId and covers(contract, series, index) then return contract end
  end
end

local function playerEntry(state, series, index)
  local contract = playerContract(state, series, index)
  if contract then return contract.entryId end
  if series.playerReleasedSeason == seasonNumber(series) then
    local stored = series.rounds[index]
    if stored and stored.playerControlled then return stored.roster and stored.roster[1].originalEntryId or "player" end
    return
  end
  if series.id ~= state.playerSeriesId or seatContract(state, series, index, "player", 1) then return end
  for _, previous in ipairs(state.contracts or {}) do
    if previous.driverId == career.playerId and previous.seriesId == series.id and previous.season == seasonNumber(series)
        and previous.releasedFromRound and index >= previous.releasedFromRound and index <= previous.lastRound then
      return
    end
  end
  return "player"
end

local function canDrive(state, series, index)
  return playerEntry(state, series, index) ~= nil
end

local function plannedRoster(state, series, index)
  local roster = career.roster(series, index, state.contracts, state)
  local id = playerEntry(state, series, index)
  if id == "player" and not playerContract(state, series, index) then
    local entry = roster[1]
    if entry.driver1Id == entry.driver2Id then entry.driver2Id = career.playerId end
    entry.driver1Id = career.playerId
  end
  return roster, id
end

local function effectiveRoster(state, series, index)
  local stored = series.rounds[index]
  if stored and stored.roster then return stored.roster, stored.playerControlled end
  local roster, id = plannedRoster(state, series, index)
  return id and career.playerRoster(roster, id) or roster, id ~= nil
end

local function hydrate(state, series, index)
  local stored = series.rounds[index]
  local roster, playerControlled = effectiveRoster(state, series, index)
  local definition = {}
  for key, value in pairs(series.definition) do definition[key] = value end
  definition.roster = roster
  local season = seasonNumber(series)
  return {version = 1, format = "custom", custom = definition, seasonRound = index,
    weatherSeed = season == 1 and series.id or series.id .. ":" .. season,
    careerSeason = season, careerPlayerControlled = playerControlled,
    sessionIndex = stored and stored.sessionIndex or 1, sessions = stored and stored.sessions or {}}
end

local function storeRound(series, index, weekend)
  series.rounds[index] = {sessionIndex = weekend.sessionIndex, sessions = weekend.sessions,
    roster = weekend.custom.roster, playerControlled = weekend.careerPlayerControlled}
end

local function validRoster(roster, original)
  if not validList(roster, #original) or #roster ~= #original then return false end
  local byId = {}
  for _, entry in ipairs(original) do byId[entry.id] = entry end
  local newPlayer, oldPlayer
  for index, entry in ipairs(roster) do
    if type(entry) ~= "table" or entry.id ~= original[index].id then return false end
    local originalId = entry.originalEntryId or entry.id
    local expected = byId[originalId]
    if not expected or entry.carNumber ~= expected.carNumber
        or entry.team ~= expected.team or entry.model ~= expected.model or entry.config ~= expected.config
        or not validName(entry.driver1) or not validName(entry.driver2)
        or not validName(entry.driver1Id) or not validName(entry.driver2Id) then return false end
    if originalId ~= entry.id then
      if index == 1 then
        newPlayer = originalId
      elseif originalId == "player" and not oldPlayer then
        oldPlayer = entry.id
      else
        return false
      end
    end
  end
  return newPlayer == oldPlayer
end

local function validRounds(state, calendar, definition, complete)
  if not validList(calendar.dates, #definition.rounds) or #calendar.dates ~= #definition.rounds
      or not validList(calendar.rounds, #calendar.dates) or complete and #calendar.rounds ~= #calendar.dates then return false end
  for index, date in ipairs(calendar.dates) do
    if not dates.parse(date) or index > 1 and calendar.dates[index - 1] > date then return false end
  end
  for index, round in ipairs(calendar.rounds) do
    if type(round) ~= "table" or not positiveInteger(round.sessionIndex) or round.sessionIndex > #definition.sessions + 1
        or not state.date or calendar.dates[index] > state.date
        or not validList(round.sessions, #definition.sessions) or #round.sessions ~= round.sessionIndex - 1
        or round.roster ~= nil and not validRoster(round.roster, definition.roster)
        or round.playerControlled ~= nil and type(round.playerControlled) ~= "boolean"
        or (complete or index < #calendar.rounds) and round.sessionIndex <= #definition.sessions then return false end
    local weekend = {version = 1, format = "custom", custom = definition, seasonRound = index,
      sessionIndex = round.sessionIndex, sessions = round.sessions}
    if not rules.validate(weekend) then return false end
  end
  return true
end

local function validContracts(state)
  if state.contracts == nil then return true end
  if not validList(state.contracts, math.huge) then return false end
  for index, contract in ipairs(state.contracts) do
    if type(contract) ~= "table" or contract.id ~= "contract-" .. index
        or not positiveInteger(contract.season) or not positiveInteger(contract.firstRound)
        or not positiveInteger(contract.lastRound) or contract.lastRound < contract.firstRound
        or contract.term ~= "round" and contract.term ~= "season" or contract.term == "round" and contract.firstRound ~= contract.lastRound
        or contract.slot ~= 1 and contract.slot ~= 2
        or contract.automaticGuest ~= nil and (contract.automaticGuest ~= true or contract.term ~= "round") then return false end
    local series = find(state, contract.seriesId)
    local calendar = series and getSeason(series, contract.season)
    if not calendar or contract.lastRound > #calendar.dates or not career.findDriver(state, contract.driverId) then return false end
    if not findEntry(series, contract.entryId) or contract.driverId == career.playerId and contract.slot ~= 1
        or not finances.validContract(contract) then return false end
    local settlement = contract.settlement
    if settlement and settlement.payer == "hiringTeam" then
      local employer = find(state, settlement.seriesId)
      if not employer or not findEntry(employer, settlement.entryId)
          or not getSeason(employer, settlement.season) then return false end
    end
    local released = contract.releasedFromRound
    if released ~= nil and (not positiveInteger(released) or released < contract.firstRound or released > contract.lastRound) then
      return false
    end
  end
  return true
end

local function validReleases(state)
  if state.releases == nil then return true end
  if not validList(state.releases, math.huge) then return false end
  local seen = {}
  for _, release in ipairs(state.releases) do
    if type(release) ~= "table" or not positiveInteger(release.fromSeason) or not positiveInteger(release.fromRound) then
      return false
    end
    local series = find(state, release.seriesId)
    if not series or release.fromRound > #series.dates or release.fromSeason > seasonNumber(series) + 1
        or release.fromSeason == seasonNumber(series) + 1 and release.fromRound ~= 1 then return false end
    local regularRoster = career.roster(series, 1)
    local regular
    for _, entry in ipairs(regularRoster) do if entry.id == release.entryId then regular = entry; break end end
    local driverId = release.driverId
    if not regular or driverId ~= regular.driver1Id and driverId ~= regular.driver2Id or seen[driverId] then return false end
    seen[driverId] = true
  end
  return true
end

local function validSave(candidate)
  if type(candidate) ~= "table" or candidate.version ~= 1 or not positiveInteger(candidate.nextId)
      or not validList(candidate.series, maxSeries) or candidate.date ~= nil and not dates.parse(candidate.date) then return false end
  local ids = {}
  for _, series in ipairs(candidate.series) do
    local id = type(series) == "table" and type(series.id) == "string" and series.id
    local sequence = id and tonumber(id:match("^series%-(%d+)$"))
    if not sequence or not positiveInteger(sequence) or sequence >= candidate.nextId or ids[id] or not validName(series.name) then return false end
    ids[id] = true
    local definition = definitions.normalize(series.definition)
    if not definition or not validRounds(candidate, series, definition, false) then return false end
    series.definition = definition
    for index, date in ipairs(series.dates) do
      definition.rounds[index].date = date
    end
    if series.season ~= nil and not positiveInteger(series.season) then return false end
    if series.playerReleasedSeason ~= nil and (not positiveInteger(series.playerReleasedSeason)
        or series.playerReleasedSeason > seasonNumber(series)) then return false end
    local history = series.history or {}
    if not validList(history, math.huge) or #history + 1 ~= seasonNumber(series) then return false end
    local first = series.dates[1]
    for index = #history, 1, -1 do
      local archive = history[index]
      if type(archive) ~= "table" or archive.season ~= index or not validRounds(candidate, archive, definition, true)
          or archive.dates[#archive.dates] >= first then return false end
      first = archive.dates[1]
    end
    local upcoming = nextIndex(series)
    if candidate.date and upcoming and series.dates[upcoming] < candidate.date then return false end
  end
  if candidate.playerSeriesId ~= nil and not ids[candidate.playerSeriesId]
      or not validReleases(candidate) or not validContracts(candidate) or not market.validate(candidate) then return false end
  for _, series in ipairs(candidate.series) do
    if not validParent(candidate, series.id, series.parentId) then return false end
  end
  local open = candidate.open
  if open ~= nil then
    if type(open) ~= "table" or not positiveInteger(open.index) then return false end
    local series = find(candidate, open.id)
    if not series or not series.rounds[open.index] or series.dates[open.index] ~= candidate.date
        or not canDrive(candidate, series, open.index) and not isComplete(series, open.index) then return false end
  end
  return true
end

function M.load()
  if not FS:fileExists(savePath) then return end
  local candidate = jsonReadFile(savePath)
  local checked, accepted = pcall(validSave, candidate)
  if not checked or not accepted then
    loadError = true
    fail("The shared calendar save could not be read.")
    return
  end
  save = candidate
  loadError = nil
  viewedId, viewedSeason = save.open and save.open.id or save.playerSeriesId, nil
  message = "Shared calendar loaded."
end

function M.add(definition, options)
  if loadError then return false end
  if #save.series >= maxSeries then return fail("The shared calendar already has " .. maxSeries .. " series.") end
  local config, problem = definitions.normalize(definition)
  if not config then return fail(problem or "Choose a saved Creator event.") end
  local ready, issue = definitions.prepareRounds(config, tracks.get)
  if not ready then return fail(issue) end
  options = type(options) == "table" and options or {}
  local name = validName((options.name == nil or options.name == "") and config.name or options.name)
  if not name then return fail("Enter a name for this series.") end
  local parentId = options.parentId
  if parentId == "" then parentId = nil end
  local id = "series-" .. save.nextId
  if not validParent(save, id, parentId) then return fail("Choose an existing series as the parent division.") end

  local firstDate = options.startDate
  if firstDate == "" then firstDate = nil end
  if firstDate ~= nil and not dates.parse(firstDate) then return fail("Enter the first round date as YYYY-MM-DD.") end
  local interval = options.roundIntervalDays
  interval = (interval == nil or interval == "") and defaultInterval or tonumber(interval)
  if not positiveInteger(interval) or interval > 365 then return fail("Set the round interval between 1 and 365 days.") end
  local calendar, err = dates.schedule(config.rounds, firstDate, interval, save.date or defaultDate)
  if not calendar then return fail(err) end
  if save.date and calendar[1] < save.date then return fail("Choose a first round on or after " .. save.date .. ".") end

  config.name = name
  for index, date in ipairs(calendar) do config.rounds[index].date = date end
  local nextSave = deepcopy(save)
  nextSave.nextId = nextSave.nextId + 1
  nextSave.series[#nextSave.series + 1] = {id = id, name = name, parentId = parentId, definition = config,
    dates = calendar, rounds = {}}
  if not writeWithMarket(nextSave) then return false end
  viewedId, viewedSeason = id, nil
  message = name .. " added to the shared calendar."
  return true
end

function M.edit(options)
  if loadError then return false end
  if type(options) ~= "table" then return fail("Choose a series to edit.") end
  local series = find(save, options.id)
  if not series then return fail("That series is no longer in the calendar.") end
  local name = validName(options.name)
  if not name then return fail("Enter a name for this series.") end
  local parentId = options.parentId
  if parentId == "" then parentId = nil end
  if not validParent(save, series.id, parentId) then return fail("Choose a parent outside this series and its divisions.") end
  local nextSave = deepcopy(save)
  local updated = find(nextSave, series.id)
  updated.name, updated.parentId, updated.definition.name = name, parentId, name
  if not write(nextSave) then return false end
  viewedId, viewedSeason = series.id, viewedId == series.id and viewedSeason or nil
  message = name .. " saved."
  return true
end

local function hasSecondSeat(series)
  for _, session in ipairs(series.definition.sessions) do
    if session.driver == 2 or session.kind == "race" and session.mandatoryService and session.driverChange then return true end
  end
  return false
end

local function driverInRoster(roster, driverId, excludedEntry, secondSeat)
  for _, entry in ipairs(roster) do
    if (entry.originalEntryId or entry.id) ~= excludedEntry
        and (entry.driver1Id == driverId or secondSeat and entry.driver2Id == driverId) then return true end
  end
  return false
end

local function archivedBooking(round, driverId)
  for _, session in ipairs(round.sessions) do
    for _, row in ipairs(session.classification) do
      if row.driverId == driverId or row.reliefDriverId == driverId
          or driverId == career.playerId and row.isPlayer and row.source == "player" then return true end
    end
  end
  return false
end

local function clashOnCalendar(state, driverId, date, exceptSeries)
  local week = dates.weekKey(date)
  for _, series in ipairs(state.series) do
    if series.id ~= exceptSeries then
      local secondSeat = hasSecondSeat(series)
      for index, roundDate in ipairs(series.dates) do
        local roundWeek = dates.weekKey(roundDate)
        if roundWeek > week then break end
        if roundWeek == week and driverInRoster(effectiveRoster(state, series, index), driverId, nil, secondSeat) then
          return series, roundDate
        end
      end
      for _, archive in ipairs(series.history or {}) do
        if dates.weekKey(archive.dates[#archive.dates]) >= week and dates.weekKey(archive.dates[1]) <= week then
          for index, roundDate in ipairs(archive.dates) do
            local round = archive.rounds[index]
            if dates.weekKey(roundDate) == week and (round.roster
                and driverInRoster(round.roster, driverId, nil, secondSeat) or archivedBooking(round, driverId)) then
              return series, roundDate
            end
          end
        end
      end
    end
  end
end

-- Check the new schedule or default seat without revalidating existing bookings.
local function existingCommitment(state, series, onlyPlayer)
  local slots = hasSecondSeat(series) and 2 or 1
  for index = #series.rounds + 1, #series.dates do
    local date = series.dates[index]
    if onlyPlayer then
      if canDrive(state, series, index) then
        local conflict = clashOnCalendar(state, career.playerId, date, series.id)
        if conflict then return career.findDriver(state, career.playerId), conflict, date end
      end
    else
      for _, entry in ipairs(effectiveRoster(state, series, index)) do
        for slot = 1, slots do
          local id = entry["driver" .. slot .. "Id"]
          local conflict = clashOnCalendar(state, id, date, series.id)
          if conflict then return career.findDriver(state, id), conflict, date end
        end
      end
    end
  end
end

function M.setPlayer(id)
  if loadError then return false end
  if id == "" then id = nil end
  local series = find(save, id)
  if id ~= nil and not series then return fail("Choose a series to drive.") end
  if series and series.playerReleasedSeason == seasonNumber(series) then
    return fail("This team ended your default seat for the current season. A signed offer can assign a new seat.")
  end
  if id ~= save.playerSeriesId then
    local nextSave = deepcopy(save)
    nextSave.playerSeriesId = id
    local open = nextSave.open
    if open and not canDrive(nextSave, find(nextSave, open.id), open.index) then nextSave.open = nil end
    if series then
      local driver, conflict, date = existingCommitment(nextSave, find(nextSave, id), true)
      if driver then return fail("You already have a round in " .. conflict.name .. " in the week of " .. dates.weekStart(date) .. ".") end
    end
    if not writeWithMarket(nextSave) then return false end
  end
  if series then viewedId, viewedSeason = id, nil end
  message = series and ("Default driving series set to " .. series.name .. ".") or "Default driving series cleared."
  return true
end

function M.view(id)
  if not find(save, id) then return fail("Choose a series to view.") end
  viewedId, viewedSeason = id, nil
  return true
end

function M.viewSeason(options)
  local series = type(options) == "table" and find(save, options.id)
  local number = series and tonumber(options.season)
  if not positiveInteger(number) or not getSeason(series, number) then return fail("Choose a saved season to view.") end
  viewedId, viewedSeason = series.id, number
  message = series.name .. " · Season " .. number
  return true
end

local function contractTerms(state, options)
  local series = type(options) == "table" and find(state, options.seriesId)
  local driver = series and career.findDriver(state, options.driverId)
  if not driver then return nil, "Choose a series and a career driver." end
  local slot = tonumber(options.slot)
  if slot ~= 1 and slot ~= 2 then return nil, "Choose a driver seat." end
  if slot == 2 and not hasSecondSeat(series) then return nil, "This series only runs the first driver in each car." end
  local entry = findEntry(series, options.entryId)
  if not entry then return nil, "Choose a car in this series." end
  if driver.id == career.playerId and slot ~= 1 then return nil, "Choose the first-driver seat in the car you want to drive." end
  if options.term ~= "season" and options.term ~= "round" then return nil, "Choose a season or one-round contract." end
  local firstUnopened = #series.rounds + 1
  local seasonContract = options.term == "season"
  if options.season ~= nil and options.season ~= seasonNumber(series) then return nil, "That offer's season has ended." end
  if options.marketOfferId and options.round ~= nil and seasonContract and options.round ~= firstUnopened then
    return nil, "The first round covered by this offer is already open."
  end
  local firstRound = seasonContract and firstUnopened or tonumber(options.round)
  local lastRound = seasonContract and #series.dates or firstRound
  if not positiveInteger(firstRound) or firstRound < firstUnopened or lastRound > #series.dates or firstRound > lastRound then
    return nil, "Choose a round that has yet to be opened."
  end
  local contract = {driverId = driver.id, seriesId = series.id, season = seasonNumber(series), firstRound = firstRound,
    lastRound = lastRound, entryId = entry.id, slot = slot, term = options.term,
    salaryPerRound = options.salaryPerRound or finances.quote(series, 50, options.term), marketOfferId = options.marketOfferId,
    automaticGuest = options.automaticGuest == true or nil}
  if not finances.validContract(contract) then return nil, "The salary in this contract is invalid." end
  return contract
end

local function checkBooking(state, contract)
  local series = find(state, contract.seriesId)
  local driver = career.findDriver(state, contract.driverId)
  local human = driver.id == career.playerId
  local secondSeat = hasSecondSeat(series)
  for index = contract.firstRound, contract.lastRound do
    local date = series.dates[index]
    if seatContract(state, series, index, contract.entryId, contract.slot) then
      return nil, "That seat already has a contract for round " .. index .. "."
    end
    if human and playerContract(state, series, index) then
      return nil, "You already have a driving contract for round " .. index .. "."
    end
    if not human and contract.slot == 1 and contract.entryId == playerEntry(state, series, index) then
      return nil, "Choose another seat or clear the default driving series."
    end
    if not human and driverInRoster(effectiveRoster(state, series, index), driver.id, contract.entryId, secondSeat) then
      return nil, driver.name .. " is already entered in another car for round " .. index .. "."
    end
    local conflict = clashOnCalendar(state, driver.id, date, series.id)
    if conflict then return nil, driver.name .. " already has a round in " .. conflict.name .. " in the week of " .. dates.weekStart(date) .. "." end
  end
  local payroll = contract.salaryPerRound * (contract.lastRound - contract.firstRound + 1)
  if payroll > finances.summary(state, series.id, contract.season, contract.entryId).available then
    return nil, "This team cannot fit the salary and buyout into its driver budget."
  end
  return true
end

local function releaseCutoff(series, contract)
  if contract.season ~= seasonNumber(series) or contract.releasedFromRound then return end
  local first = math.max(#series.rounds + 1, contract.firstRound)
  if first <= contract.lastRound then return first end
end

local function nextRegularRelease(series)
  if #series.rounds < #series.dates then return seasonNumber(series), #series.rounds + 1 end
  return seasonNumber(series) + 1, 1
end

local function regularRelease(state, seriesId, entryId, driverId)
  for _, release in ipairs(state.releases or {}) do
    if release.seriesId == seriesId and release.entryId == entryId and release.driverId == driverId then return release end
  end
end

local function addRegularRelease(state, series, entryId, driverId, fromSeason, fromRound)
  state.releases = state.releases or {}
  state.releases[#state.releases + 1] = {seriesId = series.id, entryId = entryId, driverId = driverId,
    fromSeason = fromSeason, fromRound = fromRound}
end

local function restoredSeatConflict(state, series, contract, first)
  local secondSeat = hasSecondSeat(series)
  local driverField = "driver" .. contract.slot
  for index = first, contract.lastRound do
    local roster = plannedRoster(state, series, index)
    for _, entry in ipairs(roster) do
      local driverId = entry[driverField .. "Id"]
      if entry.id == contract.entryId and driverId ~= contract.driverId then
        if driverInRoster(roster, driverId, entry.id, secondSeat) then
          return entry[driverField] .. " already has another seat for round " .. index .. ". Release their regular seat first."
        end
        local date = series.dates[index]
        local conflict = clashOnCalendar(state, driverId, date, series.id)
        if conflict then
          return entry[driverField] .. " already has a round in " .. conflict.name .. " in the week of " .. dates.weekStart(date)
            .. ". Release their regular seat or other booking first."
        end
        break
      end
    end
  end
end

local function findContract(state, id)
  for _, contract in ipairs(state.contracts or {}) do
    if contract.id == id then return contract end
  end
end

local function releaseOnState(state, options)
  if type(options) ~= "table" then return nil, "Choose a driver to release." end
  if options.contractId then
    local contract = findContract(state, options.contractId)
    if not contract then return nil, "Choose a current contract." end
    local series = find(state, contract.seriesId)
    local first = releaseCutoff(series, contract)
    if not first then return nil, "This contract has no unopened rounds left." end
    local amount = finances.buyout(contract, first)
    local payer = options.payer or "team"
    if payer == "driver" and amount > finances.driverSummary(state, contract.driverId).balance then
      return nil, "This driver cannot afford the " .. amount .. " credit buyout."
    end
    local oldReleases = state.releases
    local releasedRegular
    local endRegularSeat = payer == "hiringTeam" or options.alsoReleaseRegular and options.reason == "performance"
    if endRegularSeat
        and not regularRelease(state, series.id, contract.entryId, contract.driverId) then
      for _, entry in ipairs(career.roster(series, 1)) do
        if entry.id == contract.entryId and entry["driver" .. contract.slot .. "Id"] == contract.driverId then
          addRegularRelease(state, series, contract.entryId, contract.driverId, seasonNumber(series), first)
          releasedRegular = true
          break
        end
      end
    end
    contract.releasedFromRound = first
    local conflict = restoredSeatConflict(state, series, contract, first)
    if conflict then
      contract.releasedFromRound = nil
      if releasedRegular then
        state.releases[#state.releases] = nil
        state.releases = oldReleases
      end
      return nil, conflict
    end
    if amount > 0 then
      contract.settlement = {amount = amount, date = state.date, payer = payer, seriesId = options.seriesId,
        entryId = options.entryId, season = options.season}
    end
    local driver = career.findDriver(state, contract.driverId)
    return true, driver.name .. " released from " .. series.name .. " effective round " .. first .. "."
  end

  local series = find(state, options.seriesId)
  local slot = tonumber(options.slot)
  if not series or slot ~= 1 and slot ~= 2 or slot == 2 and not hasSecondSeat(series) then
    return nil, "Choose a regular driver's seat."
  end
  local driverId = options.driverId
  local fromSeason, fromRound = nextRegularRelease(series)
  if driverId == career.playerId and options.reason == "performance" and options.entryId == "player" and slot == 1
      and fromSeason == seasonNumber(series) and playerEntry(state, series, fromRound) == "player"
      and not playerContract(state, series, fromRound) then
    series.playerReleasedSeason = fromSeason
    state.playerSeriesId = nil
    return true, "Default seat released for the remaining rounds of " .. series.name .. "."
  end
  for _, entry in ipairs(career.roster(series, 1)) do
    if entry.id == options.entryId and entry["driver" .. slot .. "Id"] == driverId then
      if regularRelease(state, series.id, entry.id, driverId) then return nil, "This driver has already been released." end
      addRegularRelease(state, series, entry.id, driverId, fromSeason, fromRound)
      return true, entry["driver" .. slot] .. " released by " .. entry.team .. " effective Season " .. fromSeason .. ", Round " .. fromRound .. "."
    end
  end
  return nil, "Choose the regular driver assigned to this seat."
end

local function shallowCopy(state)
  local draft = {}
  for key, value in pairs(state) do draft[key] = value end
  return draft
end

local function prepareSigning(state, options)
  local contract, reason = contractTerms(state, options)
  if not contract then return nil, reason end
  local okay, conflict = checkBooking(state, contract)
  if okay then return contract, state end

  local previousDefault = state.playerSeriesId
  local changesDefault = options.marketOfferId and contract.driverId == career.playerId and contract.term == "season"
    and previousDefault and previousDefault ~= contract.seriesId
  local draft = state
  if changesDefault then
    draft = shallowCopy(state)
    draft.playerSeriesId = nil
    okay, conflict = checkBooking(draft, contract)
    if okay then return contract, draft end
  end

  local outgoing = options.buyOutContractId and findContract(state, options.buyOutContractId)
  if not outgoing or contract.term ~= "season" or outgoing.term ~= "season" or outgoing.driverId ~= contract.driverId
      or outgoing.seriesId == contract.seriesId and outgoing.entryId == contract.entryId then
    return nil, conflict
  end
  local first = releaseCutoff(find(state, outgoing.seriesId), outgoing)
  if not first or finances.buyout(outgoing, first) == 0 then return nil, "The previous team has no paid term left to buy out." end
  if draft == state then draft = shallowCopy(state) end
  draft.contracts = deepcopy(state.contracts)
  draft.releases = state.releases and deepcopy(state.releases)
  local released, issue = releaseOnState(draft, {contractId = outgoing.id, payer = "hiringTeam",
    seriesId = contract.seriesId, entryId = contract.entryId, season = contract.season})
  if not released then return nil, issue end
  okay, conflict = checkBooking(draft, contract)
  if not okay then return nil, conflict end
  return contract, draft
end

local function checkSigning(state, options)
  local contract, detail = prepareSigning(state, options)
  if not contract then return nil, detail end
  return true
end

local function findBuyout(state, options)
  if options.term ~= "season" or checkSigning(state, options) then return end
  local cheapest, cheapestAmount
  local proposal = shallowCopy(options)
  for _, contract in ipairs(state.contracts or {}) do
    if contract.driverId == options.driverId and not contract.releasedFromRound and contract.salaryPerRound and contract.salaryPerRound > 0 then
      proposal.buyOutContractId = contract.id
      local prepared, draft = prepareSigning(state, proposal)
      local outgoing = prepared and findContract(draft, contract.id)
      local amount = outgoing and outgoing.settlement and outgoing.settlement.amount
      if amount and (not cheapestAmount or amount < cheapestAmount) then
        cheapest, cheapestAmount = contract.id, amount
      end
    end
  end
  return cheapest, cheapestAmount
end

local function signOnState(state, options)
  local contract, draft = prepareSigning(state, options)
  if not contract then return nil, draft end
  state.contracts = draft.contracts or {}
  state.releases = draft.releases
  local contracts = state.contracts
  contract.id = "contract-" .. (#contracts + 1)
  contracts[#contracts + 1] = contract
  local clearedDefault = state.playerSeriesId ~= draft.playerSeriesId
  state.playerSeriesId = draft.playerSeriesId
  local open = state.open
  if clearedDefault and open then
    local active = find(state, open.id)
    if not canDrive(state, active, open.index) and not isComplete(active, open.index) then state.open = nil end
  end
  local series = find(state, contract.seriesId)
  local driver = career.findDriver(state, contract.driverId)
  local team = findEntry(series, contract.entryId).team
  local suffix = clearedDefault and " Your previous default driving series has been cleared." or ""
  return true, driver.name .. " signed with " .. team .. " for " .. series.name .. "." .. suffix
end

local function playerGuestConflict(state, series, index)
  if canDrive(state, series, index) then return "You are already entered in this round." end
  local date = series.dates[index]
  local conflict = clashOnCalendar(state, career.playerId, date, series.id)
  if conflict then return "You already have a round in " .. conflict.name .. " in the week of " .. dates.weekStart(date) .. "." end
end

marketHooks = {roster = plannedRoster, check = checkSigning, sign = signOnState, release = releaseOnState,
  findBuyout = findBuyout, playerConflict = playerGuestConflict}

function M.signContract(options)
  if loadError then return false end
  if type(options) ~= "table" then return fail("Choose a series and a career driver.") end
  local nextSave = deepcopy(save)
  local accepted, text = signOnState(nextSave, {seriesId = options.seriesId, driverId = options.driverId,
    entryId = options.entryId, slot = options.slot, term = options.term, round = options.round})
  if not accepted then return fail(text) end
  if not writeWithMarket(nextSave) then return false end
  viewedId, viewedSeason = options.seriesId, nil
  message = text
  return true
end

function M.releaseDriver(options)
  if loadError then return false end
  if type(options) ~= "table" then return fail("Choose a driver to release.") end
  local nextSave = deepcopy(save)
  local contract = options.contractId and findContract(nextSave, options.contractId)
  local payer = contract and contract.driverId == career.playerId and "driver" or "team"
  local released, text = releaseOnState(nextSave, {contractId = options.contractId, seriesId = options.seriesId,
    entryId = options.entryId, slot = options.slot, driverId = options.driverId, payer = payer})
  if not released then return fail(text) end
  if not writeWithMarket(nextSave) then return false end
  message = text
  return true
end

function M.respondMarketOffer(options)
  if loadError then return false end
  local nextSave = deepcopy(save)
  local resolved, text = market.respond(nextSave, options, marketHooks)
  if not resolved then return fail(text or "That offer is no longer available.") end
  if not writeWithMarket(nextSave) then return false end
  message = text or "Market response saved."
  return true
end

function M.approachMarketTeam(options)
  if loadError then return false end
  local nextSave = deepcopy(save)
  local offered, text = market.approach(nextSave, options, marketHooks)
  if not offered then return fail(text) end
  if not writeWithMarket(nextSave) then return false end
  message = text
  return true
end

function M.setMarketGoals(options)
  if loadError then return false end
  local nextSave = deepcopy(save)
  local updated, text = market.setGoals(nextSave, options)
  if not updated then return fail(text or "Choose a team and valid objectives.") end
  if not writeWithMarket(nextSave) then return false end
  message = text or "Team objectives saved."
  return true
end

function M.setMarketEnabled(enabled)
  if loadError then return false end
  if type(enabled) == "table" then enabled = enabled.enabled end
  local nextSave = deepcopy(save)
  local updated, text = market.setEnabled(nextSave, enabled)
  if not updated then return fail(text or "Choose whether to enable the automatic market.") end
  if not writeWithMarket(nextSave) then return false end
  message = enabled and "Automatic driver market enabled." or "Automatic driver market paused."
  return true
end

function M.renewSeason(options)
  if loadError then return false end
  local series = type(options) == "table" and find(save, options.id)
  if not series or not isComplete(series, #series.dates) then return fail("Finish the current season before starting another.") end
  local previousFirst = dates.parse(series.dates[1])
  local afterSeason = dates.parse(series.dates[#series.dates]) + 1
  local earliest = math.max(afterSeason, dates.parse(save.date or defaultDate))
  local startDate = options.startDate
  local start
  if startDate ~= nil and startDate ~= "" then
    start = dates.parse(startDate)
    if not start or start < earliest then return fail("Choose a first round on or after " .. (dates.format(earliest) or "the next available date") .. ".") end
  else
    local year, suffix = series.dates[1]:match("^(%d%d%d%d)(%-%d%d%-%d%d)$")
    local anniversary = dates.parse(string.format("%04d%s", tonumber(year) + 1, suffix))
    if not anniversary and suffix == "-02-29" then anniversary = dates.parse(string.format("%04d-02-28", tonumber(year) + 1)) end
    start = math.max(earliest, anniversary or earliest)
  end
  local newDates = {}
  for index, date in ipairs(series.dates) do
    newDates[index] = dates.format(start + dates.parse(date) - previousFirst)
    if not newDates[index] then return fail("The next season would extend beyond the supported calendar.") end
  end
  local nextSave = deepcopy(save)
  local updated = find(nextSave, series.id)
  local season = seasonNumber(updated)
  updated.history = updated.history or {}
  updated.history[season] = {season = season, dates = updated.dates, rounds = updated.rounds}
  updated.season, updated.dates, updated.rounds = season + 1, newDates, {}
  for index, date in ipairs(newDates) do updated.definition.rounds[index].date = date end
  if nextSave.open and nextSave.open.id == series.id then nextSave.open = nil end
  local driver, conflict, date = existingCommitment(nextSave, updated)
  if driver then return fail(driver.name .. " already has a round in " .. conflict.name .. " in the week of "
    .. dates.weekStart(date) .. ". Choose a different first round date.") end
  if not writeWithMarket(nextSave) then return false end
  viewedId, viewedSeason = series.id, nil
  message = series.name .. " · Season " .. updated.season .. " starts " .. newDates[1] .. "."
  return true
end

local function withRound(series, index, calendar)
  if not index then return end
  calendar = calendar or series
  local round = series.definition.rounds[index]
  return {index = index, number = index, name = round.name, date = calendar.dates[index], trackId = round.trackId,
    eventName = series.name, seriesId = series.id, season = seasonNumber(calendar)}
end

local function dueRound(state, series)
  local index = series and nextIndex(series)
  if index and series.dates[index] == state.date then return index end
end

local function nextDate(state)
  local earliest
  for _, series in ipairs(state.series) do
    local index = nextIndex(series)
    local date = index and series.dates[index]
    if date and (not earliest or date < earliest) then earliest = date end
  end
  return earliest
end

local function canAdvance(state)
  local upcoming = nextDate(state)
  if not upcoming then return false end
  if upcoming ~= state.date then return true end
  for _, series in ipairs(state.series) do
    local index = dueRound(state, series)
    if index and not canDrive(state, series, index) then return true end
  end
  return false
end

local function simulate(state, series, index)
  local finished, err = simulation.complete(hydrate(state, series, index), series.id)
  if not finished or not rules.validate(finished) or finished.sessionIndex <= #series.definition.sessions then
    return nil, err or "The simulation did not return a complete round."
  end
  storeRound(series, index, finished)
  return true
end

function M.advance()
  if loadError then return false end
  local upcoming = nextDate(save)
  if not upcoming then return fail("All scheduled rounds are complete.") end
  if not canAdvance(save) then return fail("Finish or simulate your current round before advancing the calendar.") end

  local nextSave, completed = deepcopy(save), 0
  nextSave.date = upcoming
  if upcoming ~= save.date then nextSave.open = nil end
  for _, series in ipairs(nextSave.series) do
    local index = dueRound(nextSave, series)
    while index and not canDrive(nextSave, series, index) do
      local ok, err = simulate(nextSave, series, index)
      if not ok then return fail("Could not simulate " .. series.name .. ". " .. err) end
      completed = completed + 1
      index = dueRound(nextSave, series)
    end
  end
  if not writeWithMarket(nextSave) then return false end
  local driverRound
  for _, series in ipairs(save.series) do
    local index = dueRound(save, series)
    if index and canDrive(save, series, index) then driverRound = series; break end
  end
  local summary = completed == 1 and "1 round simulated." or (completed .. " rounds simulated.")
  message = upcoming .. " · " .. summary .. (driverRound and (" Your round in " .. driverRound.name .. " is ready.") or "")
  return true
end

function M.simulateRound(id)
  if loadError then return false end
  local series = find(save, id or viewedId or save.playerSeriesId)
  local index = dueRound(save, series)
  if not index then return fail("Advance the calendar to this series' next round before simulating it.") end
  local nextSave = deepcopy(save)
  local ok, err = simulate(nextSave, find(nextSave, series.id), index)
  if not ok then return fail("Could not simulate " .. series.name .. ". " .. err) end
  if not writeWithMarket(nextSave) then return false end
  viewedId, viewedSeason = series.id, nil
  message = series.name .. " · Round " .. index .. " simulated."
  return true
end

function M.openRound(id)
  if loadError then return false end
  id = id or save.playerSeriesId
  local series = find(save, id)
  local index = dueRound(save, series)
  if not index then return fail("Advance the calendar to your next round before opening it.") end
  if not canDrive(save, series, index) then return fail("Choose this as your driving series or sign a contract for this round.") end
  local nextSave = deepcopy(save)
  local updated = find(nextSave, id)
  if not updated.rounds[index] or not updated.rounds[index].roster then
    storeRound(updated, index, hydrate(nextSave, updated, index))
  end
  nextSave.open = {id = id, index = index}
  if not writeWithMarket(nextSave) then return false end
  viewedId, viewedSeason = id, nil
  message = series.name .. " · Round " .. index .. " opened."
  return true
end

function M.closeRound()
  if not save.open then return true end
  local nextSave = deepcopy(save)
  nextSave.open = nil
  return write(nextSave)
end

function M.isSelected() return save.open ~= nil end

function M.getWeekend()
  local open = save.open
  return open and hydrate(save, find(save, open.id), open.index)
end

function M.getRound()
  local open = save.open
  return open and withRound(find(save, open.id), open.index)
end

function M.saveWeekend(weekend)
  if loadError then return false end
  local open = save.open
  local series = open and find(save, open.id)
  if not series or type(weekend) ~= "table" or weekend.format ~= "custom" or weekend.seasonRound ~= open.index
      or weekend.sessionIndex ~= series.rounds[open.index].sessionIndex + 1 then
    return fail("The session does not belong to the open series round.")
  end
  local nextSave = deepcopy(save)
  local updated = find(nextSave, series.id)
  storeRound(updated, open.index, weekend)
  if not rules.validate(hydrate(nextSave, updated, open.index)) then return fail("The session result is invalid for this series round.") end
  local complete = isComplete(updated, open.index)
  if complete then
    if not writeWithMarket(nextSave) then return false end
  elseif not write(nextSave) then
    return false
  end
  message = complete and "Round complete. Check the series standings or advance the calendar."
    or "Session results saved."
  return true
end

local function summarize(series, state, canManage)
  local division, parent = 1, find(state, series.parentId)
  while parent do
    division, parent = division + 1, find(state, parent.parentId)
  end
  local round = withRound(series, nextIndex(series))
  local due = round ~= nil and round.date == state.date
  if round then round.playerReserved = canDrive(state, series, round.index) end
  parent = find(state, series.parentId)
  return {id = series.id, name = series.name, parentId = series.parentId, parentName = parent and parent.name,
    division = division, season = seasonNumber(series), roundCount = #series.dates, completedRounds = #series.rounds
      - (#series.rounds > 0 and not isComplete(series, #series.rounds) and 1 or 0),
    nextDate = round and round.date, nextRound = round, complete = round == nil,
    canPlayRound = canManage and due and round.playerReserved, canSimulateRound = canManage and due}
end

local function contractViews(state, canManage)
  local contracts = {}
  for _, contract in ipairs(state.contracts or {}) do
    local series = find(state, contract.seriesId)
    local calendar = getSeason(series, contract.season)
    local target = findEntry(series, contract.entryId)
    local item = deepcopy(contract)
    local driver = career.findDriver(state, contract.driverId)
    local last = calendar.rounds[contract.lastRound]
    item.driverName, item.seriesName, item.team = driver.name, series.name, target.team
    item.firstDate, item.lastDate = calendar.dates[contract.firstRound], calendar.dates[contract.lastRound]
    item.releaseDate = contract.releasedFromRound and calendar.dates[contract.releasedFromRound]
    local cutoff = releaseCutoff(series, contract)
    item.canRelease = canManage and cutoff ~= nil
    item.salaryPerRound = contract.salaryPerRound or 0
    item.earnedSalary = finances.earnedSalary(state, contract)
    item.buyoutCredits = cutoff and finances.buyout(contract, cutoff) or 0
    item.status = contract.releasedFromRound and "released"
      or last and last.sessionIndex > #series.definition.sessions and "complete"
      or state.date and state.date >= item.firstDate and "active" or "scheduled"
    contracts[#contracts + 1] = item
  end
  return contracts
end

local function regularSeatViews(state)
  local regularSeats, releases = {}, {}
  for _, series in ipairs(state.series) do
    local season, fromRound = nextRegularRelease(series)
    local slots = hasSecondSeat(series) and 2 or 1
    for _, entry in ipairs(career.roster(series, 1)) do
      for slot = 1, slots do
        local id = entry["driver" .. slot .. "Id"]
        if slot == 1 or id ~= entry.driver1Id then
          local release = regularRelease(state, series.id, entry.id, id)
          local seat = {seriesId = series.id, seriesName = series.name, entryId = entry.id, slot = slot, driverId = id,
            driverName = entry["driver" .. slot], team = entry.team, carNumber = entry.carNumber}
          if release then
            seat.fromSeason, seat.fromRound = release.fromSeason, release.fromRound
            releases[#releases + 1] = seat
          else
            seat.season, seat.fromRound = season, fromRound
            regularSeats[#regularSeats + 1] = seat
          end
        end
      end
    end
  end
  return regularSeats, releases
end

function M.getState(isBusy)
  local entries, calendar, pendingPlayerRounds = {}, {}, {}
  local viewed = find(save, viewedId) or find(save, save.playerSeriesId) or save.series[1]
  local canManage = not isBusy and not loadError
  local contracts = contractViews(save, canManage)
  local regularSeats, releases = regularSeatViews(save)
  local detail
  for index, series in ipairs(save.series) do
    local summary = summarize(series, save, canManage)
    entries[index] = summary
    if summary.nextRound and summary.nextRound.date == save.date and summary.nextRound.playerReserved then
      pendingPlayerRounds[#pendingPlayerRounds + 1] = summary.nextRound
    end
    if series == viewed then
      detail = deepcopy(summary)
      detail.roster = series.definition.roster
      detail.hasSecondSeat = hasSecondSeat(series)
      detail.seasons = {}
      for number = summary.season, 1, -1 do detail.seasons[#detail.seasons + 1] = number end
      detail.viewedSeason = viewedSeason or summary.season
      local displayed = getSeason(series, detail.viewedSeason)
      detail.canRenew = canManage and summary.complete
      detail.contractRounds = {}
      for roundIndex = #series.rounds + 1, #series.dates do
        local round = withRound(series, roundIndex)
        local conflict = clashOnCalendar(save, career.playerId, round.date, series.id)
        round.weekStart = dates.weekStart(round.date)
        if playerContract(save, series, roundIndex) then
          round.playerConflict = "You already have a driving contract for this round."
        elseif conflict then
          round.playerConflict = "You already have a round in " .. conflict.name .. " in the week of " .. round.weekStart .. "."
        end
        detail.contractRounds[#detail.contractRounds + 1] = round
      end
      detail.rounds = {}
      detail.standings = results.standings(series.definition, displayed.rounds, series.id == save.playerSeriesId,
        career.roster(series, 1))
      detail.teamStandings = results.teamStandings(series.definition, displayed.rounds)
      if summary.nextRound then
        local stored = series.rounds[summary.nextRound.index]
        detail.nextRoster = stored and stored.roster or plannedRoster(save, series, summary.nextRound.index)
      end
      for roundIndex in ipairs(displayed.dates) do
        local item = withRound(series, roundIndex, displayed)
        local stored = displayed.rounds[roundIndex]
        item.complete = stored ~= nil and stored.sessionIndex > #series.definition.sessions
        if displayed == series and not item.complete then
          item.playerReserved = canDrive(save, series, roundIndex)
        else
          item.playerReserved = stored and stored.playerControlled == true
        end
        item.contracts = {}
        for _, contract in ipairs(contracts) do
          if contract.seriesId == series.id and contract.season == item.season
              and career.coversRound(contract, roundIndex) then
            item.contracts[#item.contracts + 1] = contract
          end
        end
        item.sessions = stored and stored.sessions or {}
        if stored then item.stageOverall, item.stageOverallComplete = rules.getStageOverall(stored, series.definition) end
        if displayed == series and summary.nextRound and roundIndex == summary.nextRound.index then
          local session = rules.getCurrent(hydrate(save, series, roundIndex))
          item.forecast = session and session.weather
        end
        detail.rounds[roundIndex] = item
      end
    end
    for roundIndex in ipairs(series.dates) do
      local round = withRound(series, roundIndex)
      round.seriesName, round.complete = series.name, isComplete(series, roundIndex)
      round.playerReserved = canDrive(save, series, roundIndex)
      calendar[#calendar + 1] = round
    end
  end
  table.sort(calendar, function(a, b)
    if a.date ~= b.date then return a.date < b.date end
    if a.seriesId ~= b.seriesId then return a.seriesId < b.seriesId end
    return a.index < b.index
  end)
  return {date = save.date, nextDate = nextDate(save), series = entries, calendar = calendar,
    playerSeriesId = save.playerSeriesId, selectedId = save.open and save.open.id, viewId = viewed and viewed.id,
    detail = detail, pendingPlayerRounds = pendingPlayerRounds, canAdvance = canManage and canAdvance(save),
    career = {playerId = career.playerId, profiles = career.getProfiles(save), contracts = contracts,
      regularSeats = regularSeats, releases = releases, market = market.getState(save, viewed and viewed.id, marketHooks)},
    canOpen = detail ~= nil and detail.canPlayRound,
    canSimulate = detail ~= nil and detail.canSimulateRound, canManage = canManage, message = message}
end

return M
