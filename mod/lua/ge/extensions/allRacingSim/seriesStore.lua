local M = {}

local definitions = require("/lua/ge/extensions/allRacingSim/creatorRules")
local tracks = require("/lua/ge/extensions/allRacingSim/creatorTracks")
local rules = require("/lua/ge/extensions/allRacingSim/weekendRules")
local simulation = require("/lua/ge/extensions/allRacingSim/seriesSimulation")
local results = require("/lua/ge/extensions/allRacingSim/seriesResults")
local dates = require("/lua/ge/extensions/allRacingSim/seriesDates")

local saveDir = "/settings/allracingsim/"
local savePath = saveDir .. "series.json"
local defaultDate = "2027-01-01"
local defaultInterval = 28
local maxSeries = 20
local save = {version = 1, nextId = 1, series = {}}
local viewedId, loadError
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

local function hydrate(series, index)
  local stored = series.rounds[index]
  if not stored then
    local weekend = rules.newCustom(series.definition, index)
    weekend.weatherSeed = series.id
    return weekend
  end
  return {version = 1, format = "custom", custom = series.definition, seasonRound = index, weatherSeed = series.id,
    sessionIndex = stored.sessionIndex, sessions = stored.sessions}
end

local function storeRound(series, index, weekend)
  series.rounds[index] = {sessionIndex = weekend.sessionIndex, sessions = weekend.sessions}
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
    if not definition or not validList(series.dates, #definition.rounds) or #series.dates ~= #definition.rounds
        or not validList(series.rounds, #series.dates) then return false end
    series.definition = definition
    for index, date in ipairs(series.dates) do
      if not dates.parse(date) or (index > 1 and series.dates[index - 1] > date) then return false end
      definition.rounds[index].date = date
    end
    for index, round in ipairs(series.rounds) do
      if type(round) ~= "table" or not positiveInteger(round.sessionIndex) or not candidate.date
          or series.dates[index] > candidate.date or not rules.validate(hydrate(series, index))
          or index < #series.rounds and not isComplete(series, index) then return false end
    end
    local upcoming = nextIndex(series)
    if candidate.date and upcoming and series.dates[upcoming] < candidate.date then return false end
  end
  if candidate.playerSeriesId ~= nil and not ids[candidate.playerSeriesId] then return false end
  for _, series in ipairs(candidate.series) do
    if not validParent(candidate, series.id, series.parentId) then return false end
  end
  local open = candidate.open
  if open ~= nil then
    if type(open) ~= "table" or not positiveInteger(open.index) or open.id ~= candidate.playerSeriesId then return false end
    local series = find(candidate, open.id)
    if not series or not series.rounds[open.index] or series.dates[open.index] ~= candidate.date then return false end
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
  viewedId = save.open and save.open.id or save.playerSeriesId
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
  viewedId = id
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
  viewedId = series.id
  message = name .. " saved."
  return true
end

function M.setPlayer(id)
  if loadError then return false end
  if id == "" then id = nil end
  local series = find(save, id)
  if id ~= nil and not series then return fail("Choose a series to drive.") end
  if id ~= save.playerSeriesId then
    local nextSave = deepcopy(save)
    nextSave.playerSeriesId, nextSave.open = id, nil
    if not write(nextSave) then return false end
  end
  if series then viewedId = id end
  message = series and ("You are entered in " .. series.name .. ".") or "All series are now simulated."
  return true
end

function M.view(id)
  if not find(save, id) then return fail("Choose a series to view.") end
  viewedId = id
  return true
end

local function withRound(series, index)
  if not index then return end
  local round = series.definition.rounds[index]
  return {index = index, number = index, name = round.name, date = series.dates[index], trackId = round.trackId,
    eventName = series.name, seriesId = series.id}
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
  if not dueRound(state, find(state, state.playerSeriesId)) then return true end
  for _, series in ipairs(state.series) do
    if series.id ~= state.playerSeriesId and dueRound(state, series) then return true end
  end
  return false
end

local function simulate(series, index)
  local finished, err = simulation.complete(hydrate(series, index), series.id)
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
    if series.id ~= nextSave.playerSeriesId then
      local index = dueRound(nextSave, series)
      while index do
        local ok, err = simulate(series, index)
        if not ok then return fail("Could not simulate " .. series.name .. ". " .. err) end
        completed = completed + 1
        index = dueRound(nextSave, series)
      end
    end
  end
  if not write(nextSave) then return false end
  local player = find(save, save.playerSeriesId)
  local summary = completed == 1 and "1 round simulated." or (completed .. " rounds simulated.")
  message = upcoming .. " · " .. summary .. (dueRound(save, player) and (" Your round in " .. player.name .. " is ready.") or "")
  return true
end

function M.simulateRound(id)
  if loadError then return false end
  local series = find(save, id or viewedId or save.playerSeriesId)
  local index = dueRound(save, series)
  if not index then return fail("Advance the calendar to this series' next round before simulating it.") end
  local nextSave = deepcopy(save)
  local ok, err = simulate(find(nextSave, series.id), index)
  if not ok then return fail("Could not simulate " .. series.name .. ". " .. err) end
  if not write(nextSave) then return false end
  viewedId = series.id
  message = series.name .. " · Round " .. index .. " simulated."
  return true
end

function M.openRound(id)
  if loadError then return false end
  id = id or save.playerSeriesId
  local series = find(save, id)
  if not series or id ~= save.playerSeriesId then return fail("Choose this as your driving series first.") end
  local index = dueRound(save, series)
  if not index then return fail("Advance the calendar to your next round before opening it.") end
  local nextSave = deepcopy(save)
  local updated = find(nextSave, id)
  if not updated.rounds[index] then storeRound(updated, index, hydrate(updated, index)) end
  nextSave.open = {id = id, index = index}
  if not write(nextSave) then return false end
  viewedId = id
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
  return open and hydrate(find(save, open.id), open.index)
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
  if not rules.validate(hydrate(updated, open.index)) then return fail("The session result is invalid for this series round.") end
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
  parent = find(state, series.parentId)
  return {id = series.id, name = series.name, parentId = series.parentId, parentName = parent and parent.name,
    division = division, roundCount = #series.dates, completedRounds = #series.rounds
      - (#series.rounds > 0 and not isComplete(series, #series.rounds) and 1 or 0),
    nextDate = round and round.date, nextRound = round, complete = round == nil,
    canPlayRound = canManage and due and series.id == state.playerSeriesId, canSimulateRound = canManage and due}
end

function M.getState(isBusy)
  local entries, calendar = {}, {}
  local viewed = find(save, viewedId) or find(save, save.playerSeriesId) or save.series[1]
  local canManage = not isBusy and not loadError
  local detail
  for index, series in ipairs(save.series) do
    local summary = summarize(series, save, canManage)
    entries[index] = summary
    if series == viewed then
      detail = deepcopy(summary)
      detail.roster = series.definition.roster
      detail.rounds = {}
      detail.standings = results.standings(series.definition, series.rounds, series.id == save.playerSeriesId)
      detail.teamStandings = results.teamStandings(detail.standings)
    end
    for roundIndex, date in ipairs(series.dates) do
      local round = withRound(series, roundIndex)
      round.seriesName, round.complete = series.name, isComplete(series, roundIndex)
      calendar[#calendar + 1] = round
      if series == viewed then
        local item = deepcopy(round)
        local saved = series.rounds[roundIndex]
        item.sessions = saved and saved.sessions or {}
        if saved then item.stageOverall, item.stageOverallComplete = rules.getStageOverall(saved, series.definition) end
        if roundIndex == nextIndex(series) then
          local session = rules.getCurrent(hydrate(series, roundIndex))
          item.forecast = session and session.weather
        end
        detail.rounds[roundIndex] = item
      end
    end
  end
  table.sort(calendar, function(a, b)
    if a.date ~= b.date then return a.date < b.date end
    if a.seriesId ~= b.seriesId then return a.seriesId < b.seriesId end
    return a.index < b.index
  end)
  return {date = save.date, nextDate = nextDate(save), series = entries, calendar = calendar,
    playerSeriesId = save.playerSeriesId, selectedId = save.open and save.open.id, viewId = viewed and viewed.id,
    detail = detail, canAdvance = canManage and canAdvance(save), canOpen = detail ~= nil and detail.canPlayRound,
    canSimulate = detail ~= nil and detail.canSimulateRound, canManage = canManage, message = message}
end

return M
