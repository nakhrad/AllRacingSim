local M = {}
local rules = require("/lua/ge/extensions/allRacingSim/weekendRules")

local function addRace(row, result)
  if result.status ~= "DNS" then row.starts = row.starts + 1 end
  if result.status == "DNF" then row.dnf = row.dnf + 1 end
  row.laps = row.laps + (result.completedLaps or 0)
  if result.position then
    row.finishes[result.position] = (row.finishes[result.position] or 0) + 1
    if result.position <= 3 then row.podiums = row.podiums + 1 end
  end
end

local function rankedBefore(a, b, entries)
  if a.points ~= b.points then return a.points > b.points end
  for position = 1, entries do
    local aCount, bCount = a.finishes[position] or 0, b.finishes[position] or 0
    if aCount ~= bCount then return aCount > bCount end
  end
  return a.carNumber < b.carNumber
end

function M.standings(definition, weekends, playerControlled)
  local rows, byId = {}, {}
  for index, entry in ipairs(definition.roster) do
    local row = {id = entry.id, name = entry.driver1, team = entry.team, carNumber = entry.carNumber,
      isPlayer = playerControlled ~= false and entry.id == "player", points = 0, starts = 0, wins = 0,
      podiums = 0, poles = 0, laps = 0, dnf = 0, finishes = {}}
    rows[index], byId[entry.id] = row, row
  end
  for _, weekend in ipairs(weekends or {}) do
    for _, session in ipairs(weekend.sessions or {}) do
      for _, result in ipairs(session.classification) do
        local row = byId[result.id]
        if row then
          row.points = row.points + result.points
          if session.kind == "race" then addRace(row, result) end
          if not session.stagePoints then
            if session.kind == "qualifying" and result.position == 1 then row.poles = row.poles + 1 end
            if result.bestLapMs then row.fastestLapMs = math.min(row.fastestLapMs or math.huge, result.bestLapMs) end
          end
        end
      end
    end
    local stageOverall, complete = rules.getStageOverall(weekend, definition)
    if complete then
      for _, result in ipairs(stageOverall) do
        local row = byId[result.id]
        if row then
          row.points = row.points + result.points
          addRace(row, result)
        end
      end
    end
  end
  table.sort(rows, function(a, b) return rankedBefore(a, b, #rows) end)
  for index, row in ipairs(rows) do row.position, row.wins, row.finishes = index, row.finishes[1] or 0, nil end
  return rows
end

function M.teamStandings(standings)
  local teams, byName = {}, {}
  local totals = {"points", "starts", "wins", "podiums", "poles", "laps", "dnf"}
  for _, driver in ipairs(standings) do
    local team = byName[driver.team]
    if not team then
      team = {name = driver.team}
      byName[team.name], teams[#teams + 1] = team, team
    end
    for _, field in ipairs(totals) do team[field] = (team[field] or 0) + driver[field] end
    if driver.fastestLapMs then team.fastestLapMs = math.min(team.fastestLapMs or math.huge, driver.fastestLapMs) end
  end
  table.sort(teams, function(a, b)
    if a.points ~= b.points then return a.points > b.points end
    if a.wins ~= b.wins then return a.wins > b.wins end
    if a.podiums ~= b.podiums then return a.podiums > b.podiums end
    if a.poles ~= b.poles then return a.poles > b.poles end
    return a.name < b.name
  end)
  for index, team in ipairs(teams) do team.position = index end
  return teams
end

return M
