local M = {}
local rules = require("/lua/ge/extensions/allRacingSim/weekendRules")
local career = require("/lua/ge/extensions/allRacingSim/driverCareer")

local function newRow()
  return {points = 0, starts = 0, wins = 0, podiums = 0, poles = 0, laps = 0, dnf = 0, finishes = {}}
end

local function add(row, result, kind, allowPace)
  row.points = row.points + result.points
  if kind == "race" then
    if result.status ~= "DNS" then row.starts = row.starts + 1 end
    if result.status == "DNF" then row.dnf = row.dnf + 1 end
    row.laps = row.laps + (result.completedLaps or 0)
    if result.position then
      row.finishes[result.position] = (row.finishes[result.position] or 0) + 1
      if result.position <= 3 then row.podiums = row.podiums + 1 end
    end
  elseif kind == "qualifying" and result.position == 1 then
    row.poles = row.poles + 1
  end
  if allowPace and result.bestLapMs then
    row.fastestLapMs = math.min(row.fastestLapMs or math.huge, result.bestLapMs)
  end
end

local function eachResult(definition, weekends, visit)
  for _, weekend in ipairs(weekends) do
    for _, session in ipairs(weekend.sessions) do
      if not session.stagePoints then
        for _, result in ipairs(session.classification) do visit(result, session.kind) end
      end
    end
    local stageOverall, complete = rules.getStageOverall(weekend, definition)
    if complete then
      for _, result in ipairs(stageOverall) do visit(result, "race") end
    end
  end
end

local function rank(rows, entries)
  table.sort(rows, function(a, b)
    if a.points ~= b.points then return a.points > b.points end
    for position = 1, entries do
      local aCount, bCount = a.finishes[position] or 0, b.finishes[position] or 0
      if aCount ~= bCount then return aCount > bCount end
    end
    if a.poles ~= b.poles then return a.poles > b.poles end
    return a.id < b.id
  end)
  for index, row in ipairs(rows) do row.position, row.wins, row.finishes = index, row.finishes[1] or 0, nil end
  return rows
end

function M.standings(definition, weekends, playerControlled, baseRoster)
  local rows, byId, entered = {}, {}, {}
  local roster = baseRoster or definition.roster
  for _, entry in ipairs(roster) do entered[entry.id] = entry end

  local function driver(id, name, team, carNumber, isPlayer)
    local row = byId[id]
    if not row then
      row = newRow()
      row.id, row.name, row.team, row.carNumber = id, name, team, carNumber
      rows[#rows + 1], byId[id] = row, row
    elseif row.team ~= team then
      row.team = "Multiple teams"
    end
    row.isPlayer = row.isPlayer or isPlayer or id == career.playerId
    return row
  end

  eachResult(definition, weekends or {}, function(result, kind)
    local id = result.driverId
    if not id then
      local entry = entered[result.id]
      id = entry and result.name == entry.driver2 and entry.driver2Id or entry and entry.driver1Id or result.id
      if result.isPlayer and result.source == "player" then id = career.playerId end
    end
    local row = driver(id, result.name, result.team, result.carNumber)
    add(row, result, kind, result.reliefDriverId == nil)
    if result.reliefDriverId and result.reliefDriverId ~= id then
      row = driver(result.reliefDriverId, result.reliefDriverName, result.team, result.carNumber)
      add(row, result, kind, false)
    end
  end)
  if #rows == 0 then
    for _, entry in ipairs(roster) do
      driver(entry.driver1Id or entry.id, entry.driver1, entry.team, entry.carNumber, playerControlled and entry.id == "player")
    end
  end
  return rank(rows, #definition.roster)
end

function M.teamStandings(definition, weekends)
  local rows, byName = {}, {}
  local function team(name)
    local row = byName[name]
    if not row then
      row = newRow()
      row.id, row.name = name, name
      rows[#rows + 1], byName[name] = row, row
    end
    return row
  end
  for _, entry in ipairs(definition.roster) do team(entry.team) end
  eachResult(definition, weekends or {}, function(result, kind)
    add(team(result.team), result, kind, true)
  end)
  return rank(rows, #definition.roster)
end

return M
