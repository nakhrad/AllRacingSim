local M = {}
local weekendRules = require("/lua/ge/extensions/allRacingSim/weekendRules")

local defaultYear = 2027
local rounds = {
  {month = 1, name = "Season Opener"},
  {month = 2, name = "Winter Sprint"},
  {month = 3, name = "Spring Trophy"},
  {month = 4, name = "April Cup"},
  {month = 6, name = "Summer Opener"},
  {month = 7, name = "Midsummer Sprint"},
  {month = 8, name = "Summer Trophy"},
  {month = 10, name = "Autumn Sprint"},
  {month = 11, name = "November Cup"},
  {month = 12, name = "Season Finale"}
}

local weekdayOffsets = {0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4}

local function roundDates(year, month)
  -- Sunday = 0. Compute the third Saturday in the Gregorian calendar in game time.
  local calendarYear = month < 3 and year - 1 or year
  local weekday = (calendarYear + math.floor(calendarYear / 4) - math.floor(calendarYear / 100)
    + math.floor(calendarYear / 400) + weekdayOffsets[month] + 1) % 7
  local day = 15 + (6 - weekday) % 7
  return string.format("%04d-%02d-%02d", year, month, day), string.format("%04d-%02d-%02d", year, month, day + 1)
end

local function copy(value)
  if type(value) ~= "table" then return value end
  local result = {}
  for key, item in pairs(value) do result[key] = copy(item) end
  return result
end

local function whole(value, minimum, maximum)
  return type(value) == "number" and value >= minimum and value <= maximum and value % 1 == 0
end

local function text(value)
  return type(value) == "string" and value ~= "" and value or nil
end

local function nonnegative(value)
  return type(value) == "number" and value >= 0 and value < math.huge and value or nil
end

local function isComplete(weekend)
  return weekendRules.getCurrent(weekend) == nil
end

local function sameValue(first, second)
  if first == second then return true end
  if type(first) ~= "table" or type(second) ~= "table" then return false end
  for key, value in pairs(first) do
    if not sameValue(value, second[key]) then return false end
  end
  for key in pairs(second) do
    if first[key] == nil then return false end
  end
  return true
end

function M.new(format, year)
  year = year or defaultYear
  if not whole(year, 1900, 9999) then return nil, "Choose a calendar year from 1900 to 9999." end
  local weekend, err = weekendRules.new(format)
  if not weekend then return nil, err end
  weekend.seasonYear, weekend.seasonRound = year, 1
  return {version = 1, year = year, format = weekend.format, rounds = {}, weekend = weekend, roster = weekendRules.getRoster()}
end

function M.validate(save)
  if type(save) ~= "table" or save.version ~= 1 or not whole(save.year, 1900, 9999)
      or type(save.rounds) ~= "table" or #save.rounds >= #rounds or type(save.roster) ~= "table"
      or not weekendRules.validate(save.weekend) or save.weekend.format ~= save.format
      or save.weekend.seasonYear ~= save.year or save.weekend.seasonRound ~= #save.rounds + 1 then return false end

  local officialRoster = weekendRules.getRoster()
  if #save.roster ~= #officialRoster then return false end
  local entries, carNumbers = {}, {}
  for key, entry in pairs(save.roster) do
    if not whole(key, 1, #officialRoster) or type(entry) ~= "table" or not text(entry.id)
        or not text(entry.team) or not text(entry.driver1) or not text(entry.driver2)
        or not whole(entry.carNumber, 1, 999) or entries[entry.id] or carNumbers[entry.carNumber] then return false end
    entries[entry.id], carNumbers[entry.carNumber] = true, true
  end
  for _, entry in ipairs(officialRoster) do
    if not entries[entry.id] then return false end
  end
  for index, weekend in pairs(save.rounds) do
    if not whole(index, 1, #save.rounds) or not weekendRules.validate(weekend)
        or weekend.format ~= save.format or weekend.seasonYear ~= save.year or weekend.seasonRound ~= index
        or not isComplete(weekend) then return false end
  end
  for index = 1, #save.rounds do
    if not save.rounds[index] then return false end
  end
  return true
end

function M.getWeekend(save)
  if not M.validate(save) then return end
  local weekend = copy(save.weekend)
  weekend.weatherDate = roundDates(save.year, rounds[weekend.seasonRound].month)
  return weekend
end

function M.updateWeekend(save, nextWeekend)
  if not M.validate(save) or not weekendRules.validate(nextWeekend) or nextWeekend.format ~= save.format
      or nextWeekend.seasonYear ~= save.year or nextWeekend.seasonRound ~= save.weekend.seasonRound then
    return nil, "The weekend result does not match this season."
  end
  if nextWeekend.sessionIndex ~= save.weekend.sessionIndex + 1 or isComplete(save.weekend) then
    return nil, "The session has already been recorded or is out of order."
  end
  for index, savedSession in ipairs(save.weekend.sessions) do
    if not sameValue(savedSession, nextWeekend.sessions[index]) then return nil, "A saved session result cannot be replaced." end
  end
  local updated = copy(save)
  updated.weekend = copy(nextWeekend)
  return updated
end

function M.advanceRound(save)
  if not M.validate(save) or not isComplete(save.weekend) then return nil, "Complete the current weekend before advancing." end
  if #save.rounds + 1 == #rounds then return nil, "The championship is complete." end

  local updated = copy(save)
  updated.rounds[#updated.rounds + 1] = updated.weekend
  updated.weekend = weekendRules.new(updated.format)
  updated.weekend.seasonYear, updated.weekend.seasonRound = updated.year, #updated.rounds + 1
  return updated
end

local function newStats()
  return {
    points = 0, starts = 0, wins = 0, podiums = 0, poles = 0, dnfs = 0, dns = 0, dsqs = 0,
    classifiedFinishes = 0, unclassified = 0, laps = 0, penaltyCount = 0, penaltySeconds = 0,
    byFinish = {}, finishSum = 0, finalRacePosition = math.huge
  }
end

local function setupResults(roster)
  local teams, drivers, teamResults, driverResults = {}, {}, {}, {}
  for _, entry in ipairs(roster) do
    local crew = {}
    for index = 1, 2 do
      local id = entry.id .. ":" .. index
      local driver = newStats()
      driver.id, driver.name, driver.teamId, driver.team = id, entry["driver" .. index], entry.id, entry.team
      driver.isPlayer, driver.carNumber = entry.id == "player" and index == 1, entry.carNumber
      crew[index] = {id = driver.id, name = driver.name, isPlayer = driver.isPlayer}
      drivers[id], driverResults[id] = driver, {}
    end
    local team = newStats()
    team.id, team.name, team.carNumber, team.isPlayer = entry.id, entry.team, entry.carNumber, entry.id == "player"
    team.drivers = crew
    teams[entry.id], teamResults[entry.id] = team, {}
  end
  return teams, drivers, teamResults, driverResults
end

local function rememberLap(stats, row, round, session)
  if row.bestLapMs and row.bestLapMs > 0 and (not stats.bestLapMs or row.bestLapMs < stats.bestLapMs) then
    stats.bestLapMs = row.bestLapMs
    stats.bestLapRound = round.number
    stats.bestLapSession = session.label
    stats.bestLapSource = row.source
  end
end

local function recordRace(stats, row)
  stats.points = stats.points + row.points
  stats.finalRacePosition = row.position or math.huge
  stats.laps = stats.laps + (nonnegative(row.completedLaps) or 0)
  if row.status == "DNS" then
    stats.dns = stats.dns + 1
    return
  end
  stats.starts = stats.starts + 1
  if row.status == "DNF" then stats.dnfs = stats.dnfs + 1 end
  if row.status == "DSQ" then stats.dsqs = stats.dsqs + 1 end
  if row.status == "NC" then stats.unclassified = stats.unclassified + 1 end
  if row.status ~= "CLASSIFIED" or not row.position then return end
  local position = row.position
  stats.classifiedFinishes = stats.classifiedFinishes + 1
  stats.finishSum = stats.finishSum + position
  stats.byFinish[position] = (stats.byFinish[position] or 0) + 1
  if position == 1 then stats.wins = stats.wins + 1 end
  if position <= 3 then stats.podiums = stats.podiums + 1 end
end

local function normalizePenalties(row)
  local penalties = {}
  if type(row.penalties) == "table" then
    for _, entry in ipairs(row.penalties) do
      if type(entry) == "table" and (text(entry.code) or text(entry.label)) then
        penalties[#penalties + 1] = {
          code = text(entry.code) or "race_penalty", label = text(entry.label) or entry.code,
          seconds = nonnegative(entry.seconds) or 0, outcome = text(entry.outcome), lap = nonnegative(entry.lap),
          elapsedSeconds = nonnegative(entry.elapsedSeconds), driverName = text(entry.driverName), detail = text(entry.detail),
          source = text(entry.source)
        }
      end
    end
  end
  if #penalties == 0 and (text(row.penalty) or (nonnegative(row.penaltyMs) or 0) > 0) then
    penalties[1] = {code = "race_penalty", label = text(row.penalty) or "Time penalty",
      seconds = (nonnegative(row.penaltyMs) or 0) / 1000, outcome = row.status == "DSQ" and "DSQ" or nil,
      source = "legacy"}
  end
  return penalties
end

local function addPenalties(stats, penalties)
  stats.penaltyCount = stats.penaltyCount + #penalties
  for _, penalty in ipairs(penalties) do stats.penaltySeconds = stats.penaltySeconds + penalty.seconds end
end

local function resultFor(round, session, row, penalties, shared, mutedLap)
  return {
    roundNumber = round.number, roundName = round.name, date = round.date, sessionId = session.id,
    sessionLabel = session.label, kind = session.kind, status = row.status, position = row.position,
    points = row.points, source = row.source, reason = row.reason, penalties = penalties, shared = shared or nil,
    elapsedMs = not mutedLap and row.elapsedMs or nil, bestLapMs = not mutedLap and row.bestLapMs or nil,
    completedLaps = not mutedLap and row.completedLaps or nil
  }
end

local function recordSession(results, round, session, teams, drivers, histories, driverHistories)
  local race = session.kind == "race"
  local qualifying = session.kind == "qualifying"
  local driverTwo = session.id == "practice2" or session.id == "qualifying2" or session.id == "race2"
  for _, row in ipairs(session.classification) do
    local team = teams[row.id]
    local penalties = normalizePenalties(row)
    local firstDriver, secondDriver = drivers[team.drivers[1].id], drivers[team.drivers[2].id]
    if race then
      recordRace(team, row)
    elseif qualifying then
      team.points = team.points + row.points
      if row.position == 1 then team.poles = team.poles + 1 end
    end
    rememberLap(team, row, round, session)
    addPenalties(team, penalties)
    if race or qualifying then
      local history = histories[team.id]
      history[#history + 1] = resultFor(round, session, row, penalties)
    end

    for _, driver in ipairs({firstDriver, secondDriver}) do
      local active = driver == (driverTwo and secondDriver or firstDriver)
      local driverPenalties = {}
      for _, penalty in ipairs(penalties) do
        if penalty.driverName == driver.name or (not penalty.driverName and (race or active)) then
          driverPenalties[#driverPenalties + 1] = penalty
        end
      end
      if race then
        recordRace(driver, row)
      elseif qualifying then
        -- Sprint Cup awards the car's qualifying pole bonus to both drivers and its team.
        driver.points = driver.points + row.points
        if active and row.position == 1 then driver.poles = driver.poles + 1 end
      end
      if race or active then rememberLap(driver, row, round, session) end
      addPenalties(driver, driverPenalties)
      if race or (qualifying and (active or row.points > 0)) then
        local history = driverHistories[driver.id]
        history[#history + 1] = resultFor(round, session, row, driverPenalties, race or not active, not race and not active)
      end
    end

    for _, penalty in ipairs(penalties) do
      local annotation = copy(penalty)
      annotation.roundNumber, annotation.roundName = round.number, round.name
      annotation.sessionId, annotation.sessionLabel = session.id, session.label
      annotation.entryId, annotation.team = team.id, team.name
      results[#results + 1] = annotation
    end
  end
end

local function standings(entries, rankDrivers, fieldSize)
  local sorted = {}
  for _, row in pairs(entries) do sorted[#sorted + 1] = row end
  table.sort(sorted, function(a, b)
    if a.points ~= b.points then return a.points > b.points end
    for position = 1, fieldSize do
      local first, second = a.byFinish[position] or 0, b.byFinish[position] or 0
      if first ~= second then return first > second end
    end
    if a.finalRacePosition ~= b.finalRacePosition then return a.finalRacePosition < b.finalRacePosition end
    if a.carNumber ~= b.carNumber then return a.carNumber < b.carNumber end
    return a.id < b.id
  end)
  local position = 0
  for index, row in ipairs(sorted) do
    local previous = sorted[index - 1]
    local sharedPlace = rankDrivers and previous and previous.teamId == row.teamId and previous.points == row.points
    if not sharedPlace then position = position + 1 end
    row.position, row.races = position, row.starts
    if row.classifiedFinishes > 0 then row.averageFinish = row.finishSum / row.classifiedFinishes end
    row.byFinish, row.finishSum, row.finalRacePosition = nil, nil, nil
  end
  return sorted
end

function M.getState(save)
  if not M.validate(save) then return nil end
  local roundIndex = #save.rounds + 1
  local calendar, penalties = {}, {}
  local teams, drivers, teamResults, driverResults = setupResults(save.roster)
  local completedRounds = 0

  for index, event in ipairs(rounds) do
    local date, endDate = roundDates(save.year, event.month)
    local round = {number = index, name = event.name, date = date, endDate = endDate,
      track = "Hirochi Raceway", layout = "Short Course", status = "upcoming"}
    local weekend = save.rounds[index] or (index == roundIndex and save.weekend)
    if weekend then
      local state = weekendRules.getState(weekend)
      round.status = state.complete and "complete" or "current"
      if state.complete then completedRounds = completedRounds + 1 end
      round.results = {sessions = state.sessions, standings = state.standings, complete = state.complete}
      for _, session in ipairs(state.sessions) do
        recordSession(penalties, round, session, teams, drivers, teamResults, driverResults)
      end
    end
    calendar[index] = round
  end

  return {
    year = save.year, format = save.format, roundIndex = roundIndex, currentRound = calendar[roundIndex],
    calendar = calendar, complete = completedRounds == #rounds, completedRounds = completedRounds,
    canAdvance = calendar[roundIndex].status == "complete" and roundIndex < #rounds,
    teamStandings = standings(teams, false, #save.roster), driverStandings = standings(drivers, true, #save.roster),
    teamResults = teamResults, driverResults = driverResults, penalties = penalties
  }
end

return M
