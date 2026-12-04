local M = {}
local sporting = require("/lua/ge/extensions/allRacingSim/sportingRules")
local climate = require("/lua/ge/extensions/allRacingSim/raceClimate")

local driverIds = {"player", "kestrel", "alder", "mason"}
local defaultRoster = {
  {team = "AllRacingSim Racing", driver1 = "You", driver2 = "Alex Moreno", carNumber = 21},
  {team = "Kestrel Motorsport", driver1 = "Mira Vale", driver2 = "Nadia Rook", carNumber = 36},
  {team = "Alder Racing", driver1 = "Leon Sato", driver2 = "Amal Reyes", carNumber = 52},
  {team = "Mason Competition", driver1 = "Tomas Ivers", driver2 = "Sasha Ren", carNumber = 74}
}
local circuitPoints = {25, 18, 15, 12, 10, 8, 6, 4, 2, 1}
local stockPoints = {55}
for position = 2, 40 do stockPoints[position] = math.max(1, 37 - position) end

local presets = {
  {
    id = "gt", label = "GT Sprint", name = "GT Sprint Cup",
    summary = "Two short races with separate qualifying sessions, a pit window, and driver changes.",
    source = "https://europeregs.sporting.gt-world-challenge.com/assets/2026GTWCSportingRegulations.pdf#page=108",
    unsupported = {"Driver-rating cups, split pit windows, and tire allocations."},
    points = {16.5, 12, 9.5, 7.5, 6, 4.5, 3, 2, 1, 0.5}, polePoints = 1, minimumFinishPercent = 70,
    sessions = {
      {kind = "practice", label = "Free Practice 1", durationSeconds = 480},
      {kind = "practice", label = "Free Practice 2", durationSeconds = 480, driver = 2},
      {kind = "qualifying", label = "Qualifying 1", durationSeconds = 300},
      {kind = "race", label = "Race 1", durationSeconds = 1080, mandatoryService = true, driverChange = true,
        pitWindowOpenSeconds = 450, pitWindowCloseSeconds = 630},
      {kind = "qualifying", label = "Qualifying 2", durationSeconds = 300, driver = 2},
      {kind = "race", label = "Race 2", durationSeconds = 1080, driver = 2, mandatoryService = true, driverChange = true,
        pitWindowOpenSeconds = 450, pitWindowCloseSeconds = 630}
    }
  },
  {
    id = "formula", label = "Open-Wheel Grand Prix", name = "Open-Wheel Grand Prix",
    summary = "Three practice sessions, timed qualifying, and a standing-start race using Grand Prix finish points.",
    source = "https://api.fia.com/system/files/documents/fia_2026_f1_regulations_-_section_a_general_provisions_-_iss_02_-_2026-02-27.pdf#page=10",
    unsupported = {"Knockout qualifying, tire compounds, and reduced points for shortened races."},
    points = circuitPoints, minimumFinishPercent = 90,
    sessions = {
      {kind = "practice", label = "Free Practice 1", durationSeconds = 600},
      {kind = "practice", label = "Free Practice 2", durationSeconds = 600},
      {kind = "practice", label = "Free Practice 3", durationSeconds = 600},
      {kind = "qualifying", label = "Qualifying", durationSeconds = 600},
      {kind = "race", label = "Grand Prix", durationSeconds = 7200, lapCount = 25, start = "standing"}
    }
  },
  {
    id = "stock", label = "Stock Car Cup", name = "Stock Car Cup",
    summary = "A rolling-start race with 55 points for a win and a 40-position finish points table.",
    source = "https://www.nascar.com/news-media/2026/01/12/nascar-returns-to-chase-championship-format-for-2026/",
    unsupported = {"Stage scoring, overtime restarts, postseason reseeding, and points for retirees."},
    points = stockPoints, minimumFinishPercent = 0,
    sessions = {
      {kind = "practice", label = "Practice", durationSeconds = 600},
      {kind = "qualifying", label = "Qualifying", durationSeconds = 300},
      {kind = "race", label = "Cup Race", durationSeconds = 5400, lapCount = 40}
    }
  },
  {
    id = "endurance", label = "Endurance Cup", name = "Endurance Cup",
    summary = "A one-hour race using the six-hour format's finish points and a pole bonus.",
    source = "https://api.fia.com/system/files/documents/2026_fia_world_endurance_championship_sporting_regulations_mu_v1.2wmsc.pdf#page=58",
    unsupported = {"Multiclass classification, fuel limits, stint limits, and the full qualifying format."},
    points = circuitPoints, polePoints = 1, minimumFinishPercent = 70,
    sessions = {
      {kind = "practice", label = "Free Practice", durationSeconds = 900},
      {kind = "qualifying", label = "Qualifying", durationSeconds = 720},
      {kind = "race", label = "Endurance Race", durationSeconds = 3600}
    }
  },
  {
    id = "rally", label = "Rally Sprint", name = "Rally Sprint Cup",
    summary = "A shakedown and standing-start circuit sprint using the rally overall points table.",
    source = "https://api.fia.com/system/files/documents/wrc_2026_sr_version_13_january_2026.pdf",
    unsupported = {"Staggered special stages, combined stage times, service parks, and stage bonus points."},
    points = {25, 17, 15, 12, 10, 8, 6, 4, 2, 1}, minimumFinishPercent = 0,
    sessions = {
      {kind = "practice", label = "Shakedown", durationSeconds = 480},
      {kind = "race", label = "Circuit Sprint", durationSeconds = 600, lapCount = 1, start = "standing"}
    }
  }
}

local presetIds = {custom = true}
for _, preset in ipairs(presets) do presetIds[preset.id] = true end
local weatherModes = {auto = true, clear = true, cloudy = true, rain = true, snow = true}

local function asText(value, maximum)
  if type(value) ~= "string" then return end
  local trimmed = value:match("^%s*(.-)%s*$")
  if #trimmed > 0 and #trimmed <= maximum and not trimmed:find("%c") then return trimmed end
end

local function identifier(value)
  local text = asText(value, 120)
  return text and text:match("^[%w_%.%-]+$")
end

local function number(value, minimum, maximum, integer)
  if type(value) ~= "number" and type(value) ~= "string" then return end
  value = tonumber(value)
  if value and value >= minimum and value <= maximum and (not integer or value % 1 == 0) then return value end
end

local function isArray(list, minimum, maximum)
  if type(list) ~= "table" or #list < minimum or #list > maximum then return false end
  for key in pairs(list) do
    if type(key) ~= "number" or key < 1 or key > #list or key % 1 ~= 0 then return false end
  end
  for index = 1, #list do
    if list[index] == nil then return false end
  end
  return true
end

local function date(value)
  if type(value) ~= "string" then return end
  local year, month, day = value:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
  year, month, day = tonumber(year), tonumber(month), tonumber(day)
  if not year or year < 1 or month < 1 or month > 12 or day < 1 then return end
  local leap = year % 4 == 0 and (year % 100 ~= 0 or year % 400 == 0)
  local days = {31, leap and 29 or 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31}
  if day <= days[month] then return value end
end

local function vehiclePath(model, value)
  local path = asText(value, 300)
  if not path or path:find("\\", 1, true) then return end
  path = path:gsub("^/", "")
  local prefix = "vehicles/" .. model .. "/"
  if path:sub(1, #prefix) ~= prefix or not path:match("%.[pP][cC]$") or path:find("//", 1, true) then return end
  for part in path:gmatch("[^/]+") do
    if part == "." or part == ".." then return end
  end
  return path
end

local function normalizePoints(values)
  if not isArray(values, 1, 64) then return end
  local points = {}
  for index, value in ipairs(values) do
    local amount = number(value, 0, 10000)
    if not amount then return end
    points[index] = amount
  end
  return points
end

local function normalizeSafetyCar(raw)
  if raw == nil then return sporting.defaultSafetyCar() end
  local model = type(raw) == "table" and identifier(raw.model)
  local config = model and vehiclePath(model, raw.config)
  if not config then return nil, "Choose a valid safety-car configuration." end
  return {model = model, config = config}
end

local gridOrders = {qualifying = true, reverseQualifying = true, roster = true, reversePrevious = true}
local function normalizeSession(session, index, raceRules)
  if type(session) ~= "table" then return nil, "Choose a kind for session " .. index .. "." end
  local label = asText(session.label, 80)
  local duration = number(session.durationSeconds, 1, 86400, true)
  local driver = number(session.driver == nil and 1 or session.driver, 1, 2, true)
  local kind = session.kind
  if not label then return nil, "Enter a name for session " .. index .. "." end
  if kind ~= "practice" and kind ~= "qualifying" and kind ~= "race" then
    return nil, "Choose practice, qualifying, or race for " .. label .. "."
  end
  if not duration then return nil, "Set the duration for " .. label .. " from 1 to 86,400 seconds." end
  if not driver then return nil, "Choose Driver 1 or Driver 2 for " .. label .. "." end

  local result = {id = "session" .. index, label = label, kind = kind, durationSeconds = duration, driver = driver}
  if session.raceRules ~= nil then
    local rules, err = sporting.normalize(session.raceRules, raceRules)
    if not rules then return nil, label .. " · " .. err end
    result.raceRules = rules
  end
  if kind ~= "race" then return result end

  if session.safetyCar ~= nil then
    local vehicle, err = normalizeSafetyCar(session.safetyCar)
    if not vehicle then return nil, label .. " · " .. err end
    result.safetyCar = vehicle
  end

  result.start = session.start or "rolling"
  result.grid = session.grid or "qualifying"
  if result.start ~= "rolling" and result.start ~= "standing" then
    return nil, "Choose a rolling or standing start for " .. label .. "."
  end
  if not gridOrders[result.grid] then return nil, "Choose a grid order for " .. label .. "." end
  if session.lapCount ~= nil and session.lapCount ~= "" and session.lapCount ~= 0 then
    result.lapCount = number(session.lapCount, 1, 200, true)
    if not result.lapCount then return nil, "Set the lap limit for " .. label .. " from 1 to 200, or leave it blank." end
  end
  if session.points ~= nil then
    result.points = normalizePoints(session.points)
    if not result.points then return nil, "Enter valid finish points for " .. label .. "." end
  end

  result.mandatoryService = session.mandatoryService == true
  result.driverChange = result.mandatoryService and session.driverChange == true
  result.pitWindowOpenSeconds, result.pitWindowCloseSeconds = 0, duration
  if result.mandatoryService then
    local pitOpen = number(session.pitWindowOpenSeconds == nil and 0 or session.pitWindowOpenSeconds, 0, duration, true)
    local pitClose = number(session.pitWindowCloseSeconds == nil and duration or session.pitWindowCloseSeconds, 1, duration, true)
    if not pitOpen or not pitClose or pitClose <= pitOpen then
      return nil, "Set a pit window within the duration of " .. label .. ". The closing time must be after opening."
    end
    result.pitWindowOpenSeconds, result.pitWindowCloseSeconds = pitOpen, pitClose
  end
  return result
end

function M.normalize(input)
  if type(input) ~= "table" then return nil, "Choose an event or tournament to configure." end
  local name = asText(input.name, 100)
  local kind, preset = input.kind, input.preset or "custom"
  if not name then return nil, "Enter an event or tournament name." end
  if kind ~= "event" and kind ~= "tournament" then return nil, "Choose a single event or a tournament." end
  if not presetIds[preset] then return nil, "Choose an available rule preset." end
  if not isArray(input.rounds, 1, kind == "event" and 1 or 20) then
    return nil, "A single event needs one round. A tournament supports up to 20 rounds."
  end
  if not isArray(input.roster, 2, #driverIds) then return nil, "Choose between two and four cars." end
  if not isArray(input.sessions, 1, 12) then return nil, "Add between one and 12 sessions." end

  local points = normalizePoints(input.points)
  local polePoints = number(input.polePoints == nil and 0 or input.polePoints, 0, 10000)
  local fastestLapPoints = number(input.fastestLapPoints == nil and 0 or input.fastestLapPoints, 0, 10000)
  local fastestLapTop = number(input.fastestLapTop == nil and 0 or input.fastestLapTop, 0, #driverIds, true)
  local minimumFinishPercent = number(input.minimumFinishPercent == nil and 0 or input.minimumFinishPercent, 0, 100)
  if not points then return nil, "Enter between one and 64 finish-point values from 0 to 10,000." end
  if not polePoints or not fastestLapPoints or not fastestLapTop then
    return nil, "Set pole and fastest-lap bonus points from 0 to 10,000 and a fastest-lap position limit from 0 to 4."
  end
  if not minimumFinishPercent then return nil, "Set the classification threshold from 0% to 100%." end

  local raceRules, rulesError = sporting.normalize(input.raceRules)
  if not raceRules then return nil, rulesError end
  local safetyCar, carError = normalizeSafetyCar(input.safetyCar)
  if not safetyCar then return nil, carError end

  local rounds, roster, sessions = {}, {}, {}
  for index, round in ipairs(input.rounds) do
    if type(round) ~= "table" then return nil, "Choose a name and track for round " .. index .. "." end
    local roundName, trackId = asText(round.name, 100), identifier(round.trackId)
    if not roundName or not trackId then return nil, "Choose a name and track for round " .. index .. "." end
    local roundDate
    if round.date ~= nil and round.date ~= "" then
      roundDate = date(round.date)
      if not roundDate then return nil, "Enter a valid date for " .. roundName .. " using YYYY-MM-DD." end
    end
    local timedTrackId = identifier(round.timedTrackId)
    local raceTrackId = identifier(round.raceTrackId)
    if round.timedTrackId and round.timedTrackId ~= "" and not timedTrackId
        or round.raceTrackId and round.raceTrackId ~= "" and not raceTrackId then
      return nil, "Choose valid session layouts for " .. roundName .. "."
    end
    local weatherMode = round.weatherMode
    local climateId = round.climateId
    if weatherMode ~= nil and weatherMode ~= "" and not weatherModes[weatherMode] then
      return nil, "Choose a weather setting for " .. roundName .. "."
    end
    if climateId ~= nil and climateId ~= "" and not climate.isClimateId(climateId) then
      return nil, "Choose a climate for " .. roundName .. "."
    end
    local temperatureC = number(round.temperatureC, -50, 60)
    local windKph = number(round.windKph, 0, 120)
    if round.temperatureC ~= nil and round.temperatureC ~= "" and temperatureC == nil then
      return nil, "Set the air temperature between -50 and 60 °C for " .. roundName .. "."
    end
    if round.windKph ~= nil and round.windKph ~= "" and windKph == nil then
      return nil, "Set the wind speed between 0 and 120 km/h for " .. roundName .. "."
    end
    rounds[index] = {name = roundName, trackId = trackId, date = roundDate, timedTrackId = timedTrackId, raceTrackId = raceTrackId,
      weatherMode = weatherMode ~= "" and weatherMode or nil, climateId = climateId ~= "" and climateId or nil,
      temperatureC = temperatureC, windKph = windKph}
  end

  local seenNumbers = {}
  for index, entry in ipairs(input.roster) do
    if type(entry) ~= "table" then return nil, "Configure car " .. index .. "." end
    local team, driver1, driver2 = asText(entry.team, 80), asText(entry.driver1, 80), asText(entry.driver2, 80)
    local carNumber, model = number(entry.carNumber, 1, 999, true), identifier(entry.model)
    if not team or not driver1 then return nil, "Enter a team and driver name for car " .. index .. "." end
    if not carNumber or seenNumbers[carNumber] then return nil, "Enter a unique car number from 1 to 999 for each car." end
    local config = model and vehiclePath(model, entry.config)
    if not config then return nil, "Choose an installed vehicle configuration for car " .. index .. "." end
    seenNumbers[carNumber] = true
    roster[index] = {id = driverIds[index], team = team, driver1 = driver1, driver2 = driver2 or driver1,
      carNumber = carNumber, model = model, config = config}
  end

  for index, session in ipairs(input.sessions) do
    local result, reason = normalizeSession(session, index, raceRules)
    if not result then return nil, reason end
    sessions[index] = result
  end

  return {name = name, kind = kind, preset = preset, rounds = rounds, roster = roster, sessions = sessions,
    points = points, polePoints = polePoints, fastestLapPoints = fastestLapPoints,
    fastestLapTop = fastestLapTop, minimumFinishPercent = minimumFinishPercent, raceRules = raceRules,
    safetyCar = safetyCar}
end

function M.getPresets()
  local roster = {}
  for index, entry in ipairs(defaultRoster) do
    roster[index] = {team = entry.team, driver1 = entry.driver1, driver2 = entry.driver2, carNumber = entry.carNumber,
      model = "scintilla", config = "vehicles/scintilla/race.pc"}
  end
  local catalog = {}
  for index, preset in ipairs(presets) do
    catalog[index] = {id = preset.id, label = preset.label, summary = preset.summary,
      source = preset.source, unsupported = {unpack(preset.unsupported)},
      defaults = M.normalize({name = preset.name, kind = "event", preset = preset.id,
        rounds = {{name = preset.name, trackId = "hirochi-short"}}, roster = roster,
        sessions = preset.sessions, points = preset.points, polePoints = preset.polePoints,
        minimumFinishPercent = preset.minimumFinishPercent})}
  end
  return catalog
end

return M
