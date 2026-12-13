local M = {}
local climate = require("/lua/ge/extensions/allRacingSim/raceClimate")
local tracks = require("/lua/ge/extensions/allRacingSim/creatorTracks")
local distance = require("/lua/ge/extensions/allRacingSim/raceDistance")
local career = require("/lua/ge/extensions/allRacingSim/driverCareer")

-- 2026 GT Sprint, chapter 5. Short format preserves the race's pit-window proportions.
local formats = {
  full = {practice = 3600, qualifying = 600, race = 3600, pitOpen = 1500, pitClose = 2100},
  short = {practice = 480, qualifying = 300, race = 1080, pitOpen = 450, pitClose = 630}
}

local schedule = {
  {id = "practice1", label = "Free Practice 1", kind = "practice", driver = 1},
  {id = "practice2", label = "Free Practice 2", kind = "practice", driver = 2},
  {id = "qualifying1", label = "Qualifying 1", kind = "qualifying", driver = 1},
  {id = "qualifying2", label = "Qualifying 2", kind = "qualifying", driver = 2},
  {id = "race1", label = "Race 1", kind = "race", driver = 1, qualifying = 3, formationSafetyCar = "lead", rollingRelease = "gt"},
  {id = "race2", label = "Race 2", kind = "race", driver = 2, qualifying = 4, formationSafetyCar = "lead", rollingRelease = "gt"}
}

local field = {
  {id = "player", team = "AllRacingSim Racing", driver1 = "You", driver2 = "Alex Moreno", carNumber = 21},
  {id = "kestrel", team = "Kestrel Motorsport", driver1 = "Mira Vale", driver2 = "Nadia Rook", carNumber = 36},
  {id = "alder", team = "Alder Racing", driver1 = "Leon Sato", driver2 = "Amal Reyes", carNumber = 52},
  {id = "mason", team = "Mason Competition", driver1 = "Tomas Ivers", driver2 = "Sasha Ren", carNumber = 74}
}

local racePoints = {16.5, 12, 9.5, 7.5}
local opponentPaces = {
  practice1 = {77000, 83900, 93800},
  practice2 = {75400, 80200, 92800},
  qualifying1 = {73700, 78600, 91300},
  qualifying2 = {77100, 75300, 93800},
  race1 = {78400, 82700, 94300},
  race2 = {80700, 77100, 95500}
}

function M.weatherPaceMultiplier(weather)
  if not weather then return 1 end
  local precipitation = weather.kind == "snow" and 0.30 or weather.kind == "rain" and 0.12 or 0
  return 1 + precipitation + math.max(0, weather.windKph - 20) * 0.0005
end

function M.stageReferenceMs(spec)
  if type(spec.stageDistanceKm) == "number" and spec.stageDistanceKm > 0 then
    return spec.stageDistanceKm * (3600000 / 85)
  end
  local seed = 0
  local route = spec.trackId or "stage"
  for index = 1, #route do seed = (seed * 31 + route:byte(index)) % 28001 end
  return 68000 + seed
end

local function opponentPace(spec, index, entry)
  local driverId = entry and (spec.driver == 2 and entry.driver2Id or entry.driver1Id)
  if driverId and spec.careerFamily then
    local traits = career.traits(driverId, spec.careerFamily)
    local reference = spec.stagePoints and M.stageReferenceMs(spec) or 79000
    local pace = 1 + (60 - traits.pace) * 0.0014
    if spec.weather and (spec.weather.kind == "rain" or spec.weather.kind == "snow") then
      pace = pace + (60 - traits.wet) * 0.001
    end
    return math.floor(reference * pace * M.weatherPaceMultiplier(spec.weather) + 0.5)
  end
  local reference = spec.stagePoints and M.stageReferenceMs(spec) * (1 + (index - 1) * 0.035)
    or (opponentPaces[spec.id] or opponentPaces.race1)[index]
  local base = math.floor(reference * M.weatherPaceMultiplier(spec.weather) + 0.5)
  if not spec.seasonYear or not spec.seasonRound then return base end
  -- Fixed form variation per round keeps the same drivers distinct and makes save retries reproducible.
  local key = spec.seasonYear * 17 + spec.seasonRound * 31 + index * 37 + spec.driver * 11
  local variation = (key * key + key * 19) % 6901 - 3450
  if spec.stagePoints then return math.floor(base * (1 + variation / 90000) + 0.5) end
  return base + variation
end

local function copy(value)
  if type(value) ~= "table" then return value end
  local result = {}
  for key, item in pairs(value) do result[key] = copy(item) end
  return result
end

local function nonnegative(value)
  return type(value) == "number" and value >= 0 and value < math.huge
end

local function positive(value)
  return nonnegative(value) and value > 0
end

local function whole(value)
  return nonnegative(value) and value % 1 == 0
end

local function driverFor(entry, number)
  return number == 1 and entry.driver1 or entry.driver2
end

local function makeRow(entry, driver)
  local row = copy(entry)
  row.isPlayer = entry.id == "player"
  row.name = driverFor(entry, driver)
  row.driverId = driver == 2 and entry.driver2Id or entry.driver1Id
  row.points = 0
  return row
end

local function playerRow(rows)
  if not rows then return nil end
  for _, row in ipairs(rows) do
    if row.isPlayer then return row end
  end
end

function M.new(format)
  format = format or "full"
  if not formats[format] then return nil, "Unknown GT Sprint format." end
  return {version = 1, format = format, sessionIndex = 1, sessions = {}}
end

function M.newCustom(definition, roundIndex)
  return {version = 1, format = "custom", custom = copy(definition), seasonRound = roundIndex, sessionIndex = 1, sessions = {}}
end

function M.getRoster(weekend)
  return copy(weekend and weekend.custom and weekend.custom.roster or field)
end

function M.validate(weekend)
  if type(weekend) ~= "table" or weekend.version ~= 1 then return false end
  local custom = weekend.format == "custom" and weekend.custom
  if not formats[weekend.format] and (type(custom) ~= "table" or type(custom.sessions) ~= "table" or type(custom.roster) ~= "table"
      or type(custom.rounds) ~= "table" or not custom.rounds[weekend.seasonRound]) then return false end
  local sessionsPlan, roster = custom and custom.sessions or schedule, custom and custom.roster or field
  if not whole(weekend.sessionIndex) or weekend.sessionIndex < 1 or weekend.sessionIndex > #sessionsPlan + 1
      or type(weekend.sessions) ~= "table" then return false end

  local sessions = weekend.sessions
  for index = 1, weekend.sessionIndex - 1 do
    local result = sessions[index]
    if type(result) ~= "table" or result.id ~= sessionsPlan[index].id or result.kind ~= sessionsPlan[index].kind
        or type(result.classification) ~= "table"
        or #result.classification ~= #roster then return false end
    local seen = {}
    for _, row in ipairs(result.classification) do
      if type(row) ~= "table" or type(row.id) ~= "string" or seen[row.id]
          or type(row.team) ~= "string" or type(row.name) ~= "string"
          or type(row.status) ~= "string" or not nonnegative(row.points)
          or row.isPlayer ~= (row.id == "player") or not whole(row.carNumber) or row.carNumber < 1
          or (row.position ~= nil and (not whole(row.position) or row.position < 1 or row.position > #roster))
          or (row.bestLapMs ~= nil and not positive(row.bestLapMs)) then return false end
      seen[row.id] = true
    end
    for _, entry in ipairs(roster) do
      if not seen[entry.id] then return false end
    end
  end
  for index in pairs(sessions) do
    if not whole(index) or index < 1 or index >= weekend.sessionIndex then return false end
  end
  return true
end

local function describe(weekend, index)
  local custom = weekend.custom
  local original = (custom and custom.sessions or schedule)[index]
  if not original then return nil end
  local spec = copy(original)
  local format = formats[weekend.format]
  if format then spec.durationSeconds = format[spec.kind] end
  spec.seasonYear = weekend.seasonYear
  spec.seasonRound = weekend.seasonRound
  spec.careerSeason = weekend.careerSeason
  if custom and weekend.careerSeason then spec.careerFamily = career.family(custom) end
  spec.status = index < weekend.sessionIndex and "complete" or (index == weekend.sessionIndex and "current" or "pending")
  local player = custom and custom.roster[1] or field[1]
  spec.startingDriver = driverFor(player, spec.driver)
  if custom then spec.raceRules = copy(original.raceRules or custom.raceRules) end
  if spec.kind == "race" then
    spec.reliefDriver = driverFor(player, 3 - spec.driver)
    spec.start = spec.start or "rolling"
    spec.rollingStart = spec.start == "rolling" or spec.start == "rollingApproach"
    if spec.start == "standingFormation" or spec.start == "rolling" then
      spec.formationSafetyCar = spec.formationSafetyCar or "standby"
      spec.formationLaps = spec.formationLaps or 1
    end
    if spec.start == "rolling" then spec.rollingRelease = spec.rollingRelease or "line" end
    if format then
      spec.pitWindowOpenSeconds = format.pitOpen
      spec.pitWindowCloseSeconds = format.pitClose
      spec.mandatoryService, spec.driverChange = true, true
    end
    spec.pitSpeedKph = spec.raceRules and spec.raceRules.pit.speedKph or 50
    if custom then spec.safetyCar = copy(original.safetyCar or custom.safetyCar) end
  end
  if custom then
    local round = custom.rounds[weekend.seasonRound]
    local override = spec.kind == "race" and round.raceTrackId or (spec.kind ~= "race" and round.timedTrackId)
    spec.trackId = override or round.trackId
    if spec.stagePoints then
      spec.trackId = round.stageTrackIds and round.stageTrackIds[spec.id] or spec.trackId
      spec.stageDistanceKm = round.stageDistancesKm and round.stageDistancesKm[spec.id]
    end
    if spec.kind == "race" then
      spec.gridLayoutId = round.gridLayoutId
      if spec.minDistanceKm then
        spec.lapLengthKm = round.resolvedLapLengthKm or round.lapLengthKm
        spec.lapCount = distance.laps(spec.minDistanceKm, spec.lapLengthKm)
      end
    end
  end
  local result = weekend.sessions[index]
  if spec.formationSafetyCar == "grid" and (not spec.trackId or spec.trackId == "hirochi-short")
      and spec.lapCount and spec.formationLaps > 1 then
    spec.scheduledLapCount = spec.lapCount
    spec.lapCount = result and result.lapCount or distance.afterSafetyCarFormation(spec.lapCount, spec.formationLaps)
  end
  if result then
    spec.weather = copy(result.weather)
  else
    local round = custom and custom.rounds[weekend.seasonRound] or {}
    local date = round.date or weekend.weatherDate
    local manual = round.weatherMode and round.weatherMode ~= "auto" and round.weatherMode ~= ""
    if date or custom then
      local level = spec.trackId and (tracks.getLevel(spec.trackId) or spec.trackId) or "hirochi_raceway"
      local seed = (weekend.weatherSeed or custom and custom.name or "gt-sprint") .. ":" .. tostring(weekend.seasonRound)
      local weather = climate.forecast(date, level, round.climateId, seed, index)
      if manual then
        weather.kind = round.weatherMode
        if weather.kind == "rain" or weather.kind == "snow" then
          if weather.intensity == 0 then weather.intensity = 0.55 end
          weather.temperatureC = weather.kind == "snow" and math.min(1, weather.temperatureC)
            or math.max(2, weather.temperatureC)
        else
          weather.intensity = 0
        end
        weather.manual = true
      end
      weather.temperatureC = round.temperatureC or weather.temperatureC
      weather.windKph = round.windKph or weather.windKph
      spec.weather = weather
    end
  end
  return spec
end

local function customGrid(weekend, race)
  local roster, ranked, byId, byOriginalId, included, rows = weekend.custom.roster, {}, {}, {}, {}, {}
  local mode = race.grid
  if mode and mode ~= "roster" then
    local fromRace = mode == "previous" or mode == "reversePrevious"
    for index = weekend.sessionIndex - 1, 1, -1 do
      local prior = weekend.sessions[index]
      if prior.kind == (fromRace and "race" or "qualifying") and not prior.stagePoints then
        for _, row in ipairs(prior.classification) do
          if row.position then ranked[#ranked + 1] = row end
        end
        break
      end
    end
  end
  for _, entry in ipairs(roster) do
    byId[entry.id] = entry
    byOriginalId[entry.originalEntryId or entry.id] = entry
  end
  local function add(entry, previous)
    rows[#rows + 1] = {id = entry.id, name = driverFor(entry, race.driver), reliefDriverName = driverFor(entry, 3 - race.driver),
      driverId = race.driver == 2 and entry.driver2Id or entry.driver1Id,
      reliefDriverId = race.driver == 2 and entry.driver1Id or entry.driver2Id,
      team = entry.team, carNumber = entry.carNumber, position = #rows + 1, isPlayer = entry.id == "player",
      bestLapMs = previous and previous.bestLapMs, model = entry.model, config = entry.config}
    included[entry.id] = true
  end
  for index = 1, #ranked do
    local row = ranked[(mode == "qualifying" or mode == "previous") and index or #ranked + 1 - index]
    add(byId[row.id], row)
  end
  for _, slot in ipairs(roster) do
    local entry = byOriginalId[slot.id]
    if not included[entry.id] then add(entry) end
  end
  return rows
end

local function getGrid(weekend, race)
  if not race or race.kind ~= "race" then return {} end
  if weekend.custom then return customGrid(weekend, race) end
  local qualifying = weekend.sessions[race.qualifying]
  if not qualifying then return {} end

  local grid = {}
  local playerQualified = false
  for _, row in ipairs(qualifying.classification) do
    if positive(row.bestLapMs) then
      grid[#grid + 1] = {id = row.id, name = row.name, reliefDriverName = driverFor(row, 3 - race.driver),
        team = row.team, carNumber = row.carNumber,
        position = #grid + 1, isPlayer = row.isPlayer, bestLapMs = row.bestLapMs}
      playerQualified = playerQualified or row.isPlayer
    end
  end

  if not playerQualified then
    local practiceResult = weekend.sessions[2]
    local rows = practiceResult and practiceResult.classification
    local player = playerRow(rows)
    local fastest = rows and rows[1]
    -- The prototype stewards can admit a car at the back after a representative practice time.
    if player and positive(player.bestLapMs) and fastest and positive(fastest.bestLapMs)
        and player.bestLapMs <= fastest.bestLapMs * 1.20 then
      grid[#grid + 1] = {id = "player", name = race.startingDriver, team = player.team, carNumber = player.carNumber,
        position = #grid + 1, isPlayer = true, bestLapMs = player.bestLapMs, practicePermission = true}
    end
  end
  return grid
end

function M.getGrid(weekend)
  if not M.validate(weekend) then return {} end
  return getGrid(weekend, describe(weekend, weekend.sessionIndex))
end

function M.getCurrent(weekend)
  if not M.validate(weekend) then return nil end
  local current = describe(weekend, weekend.sessionIndex)
  if current and current.kind == "race" then
    local player = playerRow(getGrid(weekend, current))
    current.eligible = player ~= nil
    current.playerGridPosition = player and player.position
    current.practicePermission = player and player.practicePermission
  end
  return current
end

function M.getStageOverall(weekend, definition)
  if not weekend then return end
  definition = definition or weekend.custom
  if not definition then return end
  local completed, planned, byId, rows = 0, 0, {}, {}
  for index, spec in ipairs(definition.sessions) do
    if spec.stagePoints then
      planned = planned + 1
      local stage = weekend.sessions[index]
      if stage then
        completed = completed + 1
        for _, result in ipairs(stage.classification) do
          local row = byId[result.id]
          if not row then
            row = {id = result.id, driverId = result.driverId, name = result.name, team = result.team, carNumber = result.carNumber,
              isPlayer = result.isPlayer, points = 0, completedStages = 0, elapsedMs = 0, penaltyMs = 0,
              times = {}, source = result.source, started = false}
            byId[row.id], rows[#rows + 1] = row, row
          end
          row.started = row.started or result.status ~= "DNS"
          if result.source ~= row.source then row.source = "mixed" end
          if result.position and positive(result.bestLapMs) then
            local penalty = result.penaltyMs or 0
            local time = result.bestLapMs + penalty
            row.completedStages = row.completedStages + 1
            row.penaltyMs = row.penaltyMs + penalty
            row.elapsedMs = row.elapsedMs + time
            row.times[row.completedStages] = time
          end
        end
      end
    end
  end
  if completed == 0 then return end

  table.sort(rows, function(a, b)
    if a.completedStages ~= b.completedStages then return a.completedStages > b.completedStages end
    if a.elapsedMs ~= b.elapsedMs then return a.elapsedMs < b.elapsedMs end
    for index = 1, a.completedStages do
      if a.times[index] ~= b.times[index] then return a.times[index] < b.times[index] end
    end
    return a.carNumber < b.carNumber
  end)
  for position, row in ipairs(rows) do
    row.totalStages = planned
    if row.completedStages == completed then
      row.position, row.status = position, completed == planned and "CLASSIFIED" or "PROVISIONAL"
      if completed == planned then row.points = definition.points[position] or 0 end
    else
      row.status = row.started and "DNF" or "DNS"
      row.elapsedMs = nil
    end
    row.started, row.times = nil, nil
  end
  return rows, completed == planned
end

local function standings(weekend, stageOverall)
  local totals, roster = {}, weekend.custom and weekend.custom.roster or field
  for _, entry in ipairs(roster) do
    totals[entry.id] = makeRow(entry, 1)
    totals[entry.id].raceFinishes = {}
  end
  for _, session in ipairs(weekend.sessions) do
    for _, row in ipairs(session.classification) do
      local total = totals[row.id]
      total.points = total.points + row.points
      if session.kind == "race" and row.position then
        local key = row.position
        total.raceFinishes[key] = (total.raceFinishes[key] or 0) + 1
      end
      if session.kind == "race" then total.lastRacePosition = row.position or math.huge end
    end
  end
  for _, row in ipairs(stageOverall or {}) do
    if row.status == "CLASSIFIED" then
      local total = totals[row.id]
      total.points = total.points + row.points
      total.raceFinishes[row.position] = (total.raceFinishes[row.position] or 0) + 1
      total.lastRacePosition = row.position
    end
  end

  local sorted = {}
  for _, item in pairs(totals) do sorted[#sorted + 1] = item end
  table.sort(sorted, function(a, b)
    if a.points ~= b.points then return a.points > b.points end
    for index = 1, #roster do
      local aCount, bCount = a.raceFinishes[index] or 0, b.raceFinishes[index] or 0
      if aCount ~= bCount then return aCount > bCount end
    end
    if a.lastRacePosition ~= b.lastRacePosition then return a.lastRacePosition < b.lastRacePosition end
    return a.carNumber < b.carNumber
  end)
  for index, row in ipairs(sorted) do
    row.position = index
    row.raceFinishes = nil
    row.lastRacePosition = nil
  end
  return sorted
end

function M.getState(weekend)
  if not M.validate(weekend) then return nil end
  local sessions = copy(weekend.sessions)
  local current = M.getCurrent(weekend)
  local descriptors = {}
  for index = 1, #(weekend.custom and weekend.custom.sessions or schedule) do descriptors[index] = describe(weekend, index) end
  local stageOverall, stageOverallComplete = M.getStageOverall(weekend)
  local driver = (weekend.custom and weekend.custom.roster or field)[1]
  return {format = weekend.format, sessionIndex = weekend.sessionIndex, current = current, schedule = descriptors,
    sessions = sessions, latest = sessions[#sessions], complete = current == nil, standings = standings(weekend, stageOverall),
    driverEntry = current and {name = current.startingDriver, team = driver.team, carNumber = driver.carNumber},
    stageOverall = stageOverall, stageOverallComplete = stageOverallComplete,
    grid = getGrid(weekend, current)}
end

local function orderTimed(a, b)
  local aTime = (a.bestLapMs or math.huge) + (a.penaltyMs or 0)
  local bTime = (b.bestLapMs or math.huge) + (b.penaltyMs or 0)
  if aTime ~= bTime then
    return aTime < bTime
  end
  if a.bestLapSetMs ~= b.bestLapSetMs then
    return (a.bestLapSetMs or math.huge) < (b.bestLapSetMs or math.huge)
  end
  return a.carNumber < b.carNumber
end

local function timedRows(spec, outcome, custom)
  local rows = {}
  for index, entry in ipairs(custom and custom.roster or field) do
    local row = makeRow(entry, spec.driver)
    local input = row.isPlayer and outcome or (outcome.opponents or {})[entry.id]
    if input then
      row.elapsedMs = positive(input.elapsedMs) and input.elapsedMs or nil
      row.completedLaps = whole(input.completedLaps) and input.completedLaps or nil
      row.garage = whole(input.garage) and input.garage or nil
      row.pitStops = whole(input.pitStops) and input.pitStops or nil
      row.tireChanges = whole(input.tireChanges) and input.tireChanges or nil
      row.repairs = whole(input.repairs) and input.repairs or nil
      row.tireWear = nonnegative(input.tireWear) and input.tireWear or nil
      row.reason = input.reason
      if type(input.penalties) == "table" and #input.penalties > 0 then row.penalties = copy(input.penalties) end
    end
    if input and not input.simulateResult then
      local validFinish = input.status ~= "skipped" and (not spec.stagePoints or input.status == "finished")
      row.bestLapMs = validFinish and positive(input.bestLapMs) and input.bestLapMs or nil
      row.bestLapSetMs = row.bestLapMs and positive(input.bestLapSetMs) and input.bestLapSetMs or nil
      row.status = row.bestLapMs and "CLASSIFIED" or (input.status == "skipped" and "DNS" or "NO TIME")
      if spec.stagePoints and input.status == "retired" then row.status = "DNF" end
      row.source = (outcome.wasSimulated or input.simulated) and "simulated" or row.isPlayer and "player" or "live"
    else
      row.bestLapMs = opponentPace(spec, index - 1, entry)
      row.bestLapSetMs = row.bestLapMs * 2 + 5000
      row.status = "CLASSIFIED"
      row.source = "simulated"
    end
    if spec.stagePoints then
      local timePenalty = 0
      for _, penalty in ipairs(row.penalties or {}) do
        if penalty.outcome == "time_penalty" and positive(penalty.seconds) then timePenalty = timePenalty + penalty.seconds end
      end
      if input and positive(input.timePenaltySeconds) then timePenalty = input.timePenaltySeconds end
      row.penaltyMs = math.floor(timePenalty * 1000 + 0.5)
      if row.bestLapMs and row.bestLapMs > spec.durationSeconds * 1000 then
        row.bestLapMs, row.bestLapSetMs, row.status = nil, nil, "DNF"
        row.reason = "Stage time exceeded the time limit."
      end
      row.elapsedMs = row.bestLapMs
      if row.source == "simulated" and row.bestLapMs then row.completedLaps = 1 end
    end
    rows[#rows + 1] = row
  end
  table.sort(rows, orderTimed)
  for index, row in ipairs(rows) do
    if row.bestLapMs then row.position = index end
  end
  if spec.kind == "qualifying" and not spec.stagePoints and rows[1].position then rows[1].points = custom and custom.polePoints or 1 end
  return rows
end

function M.pitWindowIsOpen(spec, elapsedSeconds)
  return spec and spec.kind == "race" and nonnegative(elapsedSeconds)
    and elapsedSeconds >= spec.pitWindowOpenSeconds and elapsedSeconds < spec.pitWindowCloseSeconds
end

local function mandatoryServicePenalty(spec, service)
  if type(service) ~= "table" or service.fourTiresChanged ~= true then return "Mandatory four-tire change incomplete." end
  if spec.driverChange ~= false and (service.driverChanged ~= true or (service.driverChanges and service.driverChanges ~= 1)) then
    return "Mandatory driver change incomplete."
  end
  if not M.pitWindowIsOpen(spec, service.entrySeconds) then return "Mandatory service entered outside the pit window." end
end

function M.estimateRaceFinishMs(spec, fastest)
  fastest = fastest or math.min(opponentPace(spec, 1), opponentPace(spec, 2), opponentPace(spec, 3))
  local raceTime = math.min(spec.lapCount and spec.lapCount * fastest or math.huge, distance.timeLimitMs(spec))
  return math.ceil(raceTime / fastest) * fastest
end

local function raceRows(spec, outcome, eligible, custom)
  local rows, pointsScale = {}, spec.points or (custom and custom.points or racePoints)
  local finish = positive(outcome.chequeredMs) and outcome.chequeredMs or M.estimateRaceFinishMs(spec)
  for index, entry in ipairs(custom and custom.roster or field) do
    local row = makeRow(entry, spec.driver)
    local input = row.isPlayer and outcome or (outcome.opponents or {})[entry.id]
    if input and not input.simulateResult then
      row.elapsedMs = positive(input.elapsedMs) and input.elapsedMs or nil
      row.bestLapMs = positive(input.bestLapMs) and input.bestLapMs or nil
      row.completedLaps = whole(input.completedLaps) and input.completedLaps or 0
      row.reason = input.reason
      row.source = row.isPlayer and (outcome.wasSimulated and "simulated" or "player") or (input.simulated and "simulated" or "live")
      if input.status == "skipped" or (row.isPlayer and not eligible) then
        row.status = "DNS"
      elseif input.status == "retired" then
        row.status = "DNF"
      else
        row.status = positive(row.elapsedMs) and row.completedLaps > 0 and "CLASSIFIED" or "NC"
      end
    else
      local pace = opponentPace(spec, index - 1, entry)
      row.completedLaps = math.min(spec.lapCount or math.huge, math.ceil(finish / pace))
      row.elapsedMs = row.completedLaps * pace
      row.bestLapMs = pace - 1750
      row.status = "CLASSIFIED"
      row.source = "simulated"
    end
    if input then
      if input.service and input.service.driverChanged == true then
        local reliefId = spec.driver == 2 and entry.driver1Id or entry.driver2Id
        if reliefId and reliefId ~= row.driverId then
          row.reliefDriverId, row.reliefDriverName = reliefId, driverFor(entry, 3 - spec.driver)
        end
      end
      local requireService = spec.mandatoryService ~= false and (row.isPlayer or input.serviceRequired == true)
      local mandatoryPenalty = requireService and row.status == "CLASSIFIED" and mandatoryServicePenalty(spec, input.service) or nil
      row.penalty = mandatoryPenalty or input.penalty
      if type(input.penalties) == "table" and #input.penalties > 0 then
        row.penalties = copy(input.penalties)
      end
      if mandatoryPenalty then
        row.status = "DSQ"
        row.penalties = row.penalties or {}
        row.penalties[#row.penalties + 1] = {
          code = "MANDATORY_PIT_STOP",
          label = "Mandatory pit stop",
          seconds = 0,
          outcome = "disqualification",
          lap = row.completedLaps,
          elapsedSeconds = row.elapsedMs / 1000,
          detail = mandatoryPenalty,
          source = "rule"
        }
      end
      if positive(input.timePenaltySeconds) then
        row.penaltyMs = math.floor(input.timePenaltySeconds * 1000 + 0.5)
      end
    end
    rows[#rows + 1] = row
  end

  local leaderLaps = whole(outcome.leaderLaps) and outcome.leaderLaps or 0
  for _, row in ipairs(rows) do
    if row.status == "CLASSIFIED" then leaderLaps = math.max(row.completedLaps, leaderLaps) end
  end
  local threshold = math.floor(leaderLaps * (custom and custom.minimumFinishPercent or 70) / 100)
  for _, row in ipairs(rows) do
    if row.status == "CLASSIFIED" and row.completedLaps < threshold then row.status = "NC" end
  end

  local priorities = {CLASSIFIED = 1, NC = 2, DNF = 3, DSQ = 4, DNS = 5}
  local function correctedTime(row)
    return (row.elapsedMs or math.huge) + (row.penaltyMs or 0)
  end
  table.sort(rows, function(a, b)
    if a.status ~= b.status then return priorities[a.status] < priorities[b.status] end
    if a.completedLaps ~= b.completedLaps then return a.completedLaps > b.completedLaps end
    local aTime, bTime = correctedTime(a), correctedTime(b)
    if aTime ~= bTime then return aTime < bTime end
    return a.carNumber < b.carNumber
  end)

  local index = 1
  while rows[index] and rows[index].status == "CLASSIFIED" do
    local last = index
    local points = pointsScale[index] or 0
    while rows[last + 1] and rows[last + 1].status == "CLASSIFIED"
        and rows[last + 1].completedLaps == rows[index].completedLaps
        and correctedTime(rows[last + 1]) == correctedTime(rows[index]) do
      last = last + 1
      points = points + (pointsScale[last] or 0)
    end
    for position = index, last do
      rows[position].position = index
      rows[position].points = points / (last - index + 1)
    end
    index = last + 1
  end
  if custom and custom.fastestLapPoints > 0 then
    local fastest
    for _, row in ipairs(rows) do
      if row.status == "CLASSIFIED" and row.bestLapMs and (custom.fastestLapTop == 0 or row.position <= custom.fastestLapTop)
          and (not fastest or row.bestLapMs < fastest.bestLapMs) then fastest = row end
    end
    if fastest then fastest.points, fastest.fastestLap = fastest.points + custom.fastestLapPoints, true end
  end
  return rows, threshold
end

function M.resolve(weekend, outcome)
  local spec = M.getCurrent(weekend)
  if not spec then return nil, "There is no open weekend session." end
  if not distance.validTarget(spec) then
    return nil, "The race distance needs a valid lap count."
  end
  if type(outcome) ~= "table" or (outcome.status ~= "finished" and outcome.status ~= "retired" and outcome.status ~= "skipped")
      or (outcome.sessionId and outcome.sessionId ~= spec.id) then return nil, "The result does not match the current session." end
  if outcome.opponents ~= nil then
    if type(outcome.opponents) ~= "table" then return nil, "Invalid opponent timings." end
    for _, timing in pairs(outcome.opponents) do
      if type(timing) ~= "table" then return nil, "Invalid opponent timings." end
    end
  end
  if spec.kind == "race" and outcome.status == "finished" and (not spec.eligible or not positive(outcome.elapsedMs)
      or not whole(outcome.completedLaps) or outcome.completedLaps <= 0) then
    return nil, "A valid starting position, elapsed time, and lap count are required for a race finish."
  end

  local rows, threshold
  if spec.kind == "race" then
    rows, threshold = raceRows(spec, outcome, spec.eligible, weekend.custom)
  else
    rows = timedRows(spec, outcome, weekend.custom)
  end
  local nextWeekend = copy(weekend)
  local player = playerRow(rows)
  local scoredLapTarget = positive(outcome.lapCount) and whole(outcome.lapCount) and outcome.lapCount or spec.lapCount
  local driven = outcome.status ~= "skipped" and outcome.wasSimulated ~= true
  local startPosition = driven and spec.kind == "race" and outcome.startPosition
  local weather = spec.weather
  if weather then weather.application = copy(outcome.weatherApplication) end
  nextWeekend.sessions[weekend.sessionIndex] = {id = spec.id, label = spec.label, kind = spec.kind,
    status = outcome.status, classification = rows, player = player, reason = outcome.reason,
    driverLaps = driven and type(outcome.driverLaps) == "table" and #outcome.driverLaps > 0 and copy(outcome.driverLaps) or nil,
    startPosition = whole(startPosition) and startPosition >= 1 and startPosition <= #rows and startPosition or nil,
    trackName = driven and outcome.trackName or nil, stagePoints = spec.stagePoints,
    reliefDriverId = player.reliefDriverId,
    simulated = outcome.status ~= "finished" or outcome.wasSimulated == true, minimumLaps = threshold, weather = weather,
    start = spec.start, lapCount = scoredLapTarget, minDistanceKm = spec.minDistanceKm, lapLengthKm = spec.lapLengthKm,
    lapsAfterTimeLimit = spec.lapsAfterTimeLimit,
    formationSafetyCar = spec.formationSafetyCar, formationTireWarmup = spec.formationTireWarmup,
    formationLaps = spec.formationLaps, rollingRelease = spec.rollingRelease, scheduledLapCount = spec.scheduledLapCount,
    timeLimited = spec.timeLimited, durationSeconds = spec.kind == "race" and spec.durationSeconds or nil}
  nextWeekend.sessionIndex = weekend.sessionIndex + 1
  return nextWeekend
end

return M
