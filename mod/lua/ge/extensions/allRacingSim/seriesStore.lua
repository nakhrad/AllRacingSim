local M = {}

local definitions = require("/lua/ge/extensions/allRacingSim/creatorRules")
local tracks = require("/lua/ge/extensions/allRacingSim/creatorTracks")
local rules = require("/lua/ge/extensions/allRacingSim/weekendRules")
local simulation = require("/lua/ge/extensions/allRacingSim/seriesSimulation")
local results = require("/lua/ge/extensions/allRacingSim/seriesResults")
local dates = require("/lua/ge/extensions/allRacingSim/seriesDates")
local career = require("/lua/ge/extensions/allRacingSim/driverCareer")

local saveDir = "/settings/allracingsim/"
local savePath = saveDir .. "series.json"
local defaultDate = "2027-01-01"
local defaultInterval = 28
local maxSeries = 20
local save = {version = 1, nextId = 1, series = {}}
local viewedId, viewedSeason, loadError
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

local function covers(contract, series, index)
  return contract.seriesId == series.id and contract.season == seasonNumber(series)
    and index >= contract.firstRound and index <= contract.lastRound
end

local function seatContract(state, series, index, entryId, slot)
  for _, contract in ipairs(state.contracts or {}) do
    if covers(contract, series, index) and contract.entryId == entryId and contract.slot == slot then
      return contract
    end
  end
end

local function canDrive(state, series, index)
  local contract = seatContract(state, series, index, "player", 1)
  if contract then return contract.driverId == career.playerId end
  return series.id == state.playerSeriesId
end

local function effectiveRoster(state, series, index)
  local stored = series.rounds[index]
  if stored and stored.roster then return stored.roster, stored.playerControlled end
  local roster = career.roster(series, index, state.contracts, state)
  local playerControlled = canDrive(state, series, index)
  if playerControlled then
    local entry = roster[1]
    if entry.driver1Id == entry.driver2Id then entry.driver2Id = career.playerId end
    entry.driver1Id = career.playerId
  end
  return roster, playerControlled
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
  for index, entry in ipairs(roster) do
    local expected = original[index]
    if type(entry) ~= "table" or entry.id ~= expected.id or entry.carNumber ~= expected.carNumber
        or entry.team ~= expected.team or entry.model ~= expected.model or entry.config ~= expected.config
        or not validName(entry.driver1) or not validName(entry.driver2)
        or not validName(entry.driver1Id) or not validName(entry.driver2Id) then return false end
  end
  return true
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
        or contract.slot ~= 1 and contract.slot ~= 2 then return false end
    local series = find(state, contract.seriesId)
    local calendar = series and getSeason(series, contract.season)
    if not calendar or contract.lastRound > #calendar.dates or not career.findDriver(state, contract.driverId) then return false end
    if contract.driverId == career.playerId and (contract.entryId ~= "player" or contract.slot ~= 1) then return false end
    local knownSeat = false
    for _, entry in ipairs(series.definition.roster) do
      if entry.id == contract.entryId then knownSeat = true; break end
    end
    if not knownSeat then return false end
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
  if candidate.playerSeriesId ~= nil and not ids[candidate.playerSeriesId] or not validContracts(candidate) then return false end
  for _, series in ipairs(candidate.series) do
    if not validParent(candidate, series.id, series.parentId) then return false end
  end
  local open = candidate.open
  if open ~= nil then
    if type(open) ~= "table" or not positiveInteger(open.index) then return false end
    local series = find(candidate, open.id)
    if not series or not series.rounds[open.index] or series.dates[open.index] ~= candidate.date
        or not canDrive(candidate, series, open.index) then return false end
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
  if not write(nextSave) then return false end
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
    if entry.id ~= excludedEntry and (entry.driver1Id == driverId or secondSeat and entry.driver2Id == driverId) then return true end
  end
  return false
end

local function clashOnCalendar(state, driverId, date, exceptSeries, onlySeries)
  for _, series in ipairs(onlySeries and {onlySeries} or state.series) do
    if series.id ~= exceptSeries then
      local secondSeat = hasSecondSeat(series)
      for index, roundDate in ipairs(series.dates) do
        if roundDate > date then break end
        if roundDate == date and driverInRoster(effectiveRoster(state, series, index), driverId, nil, secondSeat) then return series end
      end
    end
  end
end

-- New dates or a new default human seat must respect previously signed guest appearances.
local function existingCommitment(state, series, onlyPlayer)
  for _, contract in ipairs(state.contracts or {}) do
    if contract.seriesId ~= series.id and (not onlyPlayer or contract.driverId == career.playerId) then
      local destination = find(state, contract.seriesId)
      if contract.season == seasonNumber(destination) then
        for index = contract.firstRound, contract.lastRound do
          local date = destination.dates[index]
          if (not state.date or date >= state.date)
              and clashOnCalendar(state, contract.driverId, date, destination.id, series) then
            return career.findDriver(state, contract.driverId), date
          end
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
  if id ~= save.playerSeriesId then
    local nextSave = deepcopy(save)
    nextSave.playerSeriesId = id
    local open = nextSave.open
    if open and not canDrive(nextSave, find(nextSave, open.id), open.index) then nextSave.open = nil end
    if series then
      local driver, date = existingCommitment(nextSave, find(nextSave, id), true)
      if driver then return fail("Your guest contract already has a round on " .. date .. ".") end
    end
    if not write(nextSave) then return false end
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

function M.signContract(options)
  if loadError then return false end
  local series = type(options) == "table" and find(save, options.seriesId)
  local driver = series and career.findDriver(save, options.driverId)
  if not driver then return fail("Choose a series and a career driver.") end
  local slot = tonumber(options.slot)
  if slot ~= 1 and slot ~= 2 then return fail("Choose a driver seat.") end
  local secondSeat = hasSecondSeat(series)
  if slot == 2 and not secondSeat then return fail("This series only runs the first driver in each car.") end
  local entry
  for _, candidate in ipairs(series.definition.roster) do
    if candidate.id == options.entryId then entry = candidate; break end
  end
  if not entry then return fail("Choose a car in this series.") end
  if driver.id == career.playerId and (entry.id ~= "player" or slot ~= 1) then
    return fail("Your career contract must use the first driver's seat in the player car.")
  end
  if options.term ~= "season" and options.term ~= "round" then return fail("Choose a season or one-round contract.") end
  local firstUnopened = #series.rounds + 1
  local seasonContract = options.term == "season"
  local firstRound = seasonContract and firstUnopened or tonumber(options.round)
  local lastRound = seasonContract and #series.dates or firstRound
  if not positiveInteger(firstRound) or firstRound < firstUnopened or lastRound > #series.dates or firstRound > lastRound then
    return fail("Choose a round that has yet to be opened.")
  end
  for index = firstRound, lastRound do
    local date = series.dates[index]
    if seatContract(save, series, index, entry.id, slot) then
      return fail("That seat already has a contract for round " .. index .. ".")
    end
    if driver.id ~= career.playerId and entry.id == "player" and slot == 1 and canDrive(save, series, index) then
      return fail("Choose another seat or clear the default driving series.")
    end
    if driverInRoster(effectiveRoster(save, series, index), driver.id, entry.id, secondSeat) then
      return fail(driver.name .. " is already entered in another car for round " .. index .. ".")
    end
    local conflict = clashOnCalendar(save, driver.id, date, series.id)
    if conflict then return fail(driver.name .. " already has a round in " .. conflict.name .. " on " .. date .. ".") end
  end

  local nextSave = deepcopy(save)
  local contracts = nextSave.contracts or {}
  nextSave.contracts = contracts
  contracts[#contracts + 1] = {id = "contract-" .. (#contracts + 1), driverId = driver.id, seriesId = series.id,
    season = seasonNumber(series), firstRound = firstRound, lastRound = lastRound, entryId = entry.id,
    slot = slot, term = options.term}
  if not write(nextSave) then return false end
  viewedId, viewedSeason = series.id, nil
  message = driver.name .. " signed with " .. entry.team .. " for " .. series.name .. "."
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
  local driver, date = existingCommitment(nextSave, updated)
  if driver then return fail(driver.name .. " already has a guest contract on " .. date .. ". Choose a different first round date.") end
  if not write(nextSave) then return false end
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
  if not write(nextSave) then return false end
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
  if not write(nextSave) then return false end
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
  if not write(nextSave) then return false end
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
  if not write(nextSave) then return false end
  message = isComplete(updated, open.index) and "Round complete. Check the series standings or advance the calendar."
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

local function contractViews(state)
  local contracts = {}
  for _, contract in ipairs(state.contracts or {}) do
    local series = find(state, contract.seriesId)
    local calendar = getSeason(series, contract.season)
    local target
    for _, entry in ipairs(series.definition.roster) do
      if entry.id == contract.entryId then target = entry; break end
    end
    local item = deepcopy(contract)
    local driver = career.findDriver(state, contract.driverId)
    local last = calendar.rounds[contract.lastRound]
    item.driverName, item.seriesName, item.team = driver.name, series.name, target.team
    item.firstDate, item.lastDate = calendar.dates[contract.firstRound], calendar.dates[contract.lastRound]
    item.status = last and last.sessionIndex > #series.definition.sessions and "complete"
      or state.date and state.date >= item.firstDate and "active" or "scheduled"
    contracts[#contracts + 1] = item
  end
  return contracts
end

function M.getState(isBusy)
  local entries, calendar, pendingPlayerRounds = {}, {}, {}
  local viewed = find(save, viewedId) or find(save, save.playerSeriesId) or save.series[1]
  local canManage = not isBusy and not loadError
  local contracts = contractViews(save)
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
        detail.contractRounds[#detail.contractRounds + 1] = withRound(series, roundIndex)
      end
      detail.rounds = {}
      detail.standings = results.standings(series.definition, displayed.rounds, series.id == save.playerSeriesId,
        career.roster(series, 1, {}, save))
      detail.teamStandings = results.teamStandings(series.definition, displayed.rounds)
      if summary.nextRound then detail.nextRoster = effectiveRoster(save, series, summary.nextRound.index) end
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
              and roundIndex >= contract.firstRound and roundIndex <= contract.lastRound then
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
    career = {playerId = career.playerId, profiles = career.getProfiles(save), contracts = contracts},
    canOpen = detail ~= nil and detail.canPlayRound,
    canSimulate = detail ~= nil and detail.canSimulateRound, canManage = canManage, message = message}
end

return M
