local M = {}

local dates = require("/lua/ge/extensions/allRacingSim/seriesDates")
local seasons = {"winter", "spring", "summer", "autumn"}
local defaultClimate = "temperate_north"
local generatorModulus = 2147483647

-- Each climate uses illustrative seasonal probabilities, not real-world forecasts.
local climates = {
  temperate = {
    {temperatureC = 5, rainChance = 28, snowChance = 14, windyChance = 25},
    {temperatureC = 14, rainChance = 31, snowChance = 2, windyChance = 21},
    {temperatureC = 24, rainChance = 24, snowChance = 0, windyChance = 12},
    {temperatureC = 14, rainChance = 30, snowChance = 1, windyChance = 22}
  },
  continental = {
    {temperatureC = -5, rainChance = 6, snowChance = 35, windyChance = 31},
    {temperatureC = 12, rainChance = 32, snowChance = 5, windyChance = 24},
    {temperatureC = 26, rainChance = 33, snowChance = 0, windyChance = 13},
    {temperatureC = 11, rainChance = 27, snowChance = 5, windyChance = 22}
  },
  mediterranean = {
    {temperatureC = 11, rainChance = 39, snowChance = 1, windyChance = 24},
    {temperatureC = 17, rainChance = 24, snowChance = 0, windyChance = 20},
    {temperatureC = 29, rainChance = 8, snowChance = 0, windyChance = 16},
    {temperatureC = 20, rainChance = 30, snowChance = 0, windyChance = 20}
  },
  desert = {
    {temperatureC = 12, rainChance = 8, snowChance = 1, windyChance = 17},
    {temperatureC = 23, rainChance = 8, snowChance = 0, windyChance = 28},
    {temperatureC = 37, rainChance = 7, snowChance = 0, windyChance = 19},
    {temperatureC = 24, rainChance = 8, snowChance = 0, windyChance = 17}
  },
  tropical = {
    {temperatureC = 25, rainChance = 25, snowChance = 0, windyChance = 22},
    {temperatureC = 29, rainChance = 38, snowChance = 0, windyChance = 18},
    {temperatureC = 30, rainChance = 58, snowChance = 0, windyChance = 29},
    {temperatureC = 28, rainChance = 47, snowChance = 0, windyChance = 24}
  },
  alpine = {
    {temperatureC = -7, rainChance = 4, snowChance = 54, windyChance = 38},
    {temperatureC = 4, rainChance = 26, snowChance = 22, windyChance = 29},
    {temperatureC = 17, rainChance = 29, snowChance = 1, windyChance = 20},
    {temperatureC = 6, rainChance = 24, snowChance = 17, windyChance = 30}
  }
}

local climateChoices = {
  {id = "auto", label = "Automatic by map"},
  {id = "temperate_north", label = "Temperate · Northern Hemisphere", data = climates.temperate},
  {id = "temperate_south", label = "Temperate · Southern Hemisphere", data = climates.temperate, southern = true},
  {id = "continental_north", label = "Continental · Northern Hemisphere", data = climates.continental},
  {id = "continental_south", label = "Continental · Southern Hemisphere", data = climates.continental, southern = true},
  {id = "mediterranean_north", label = "Mediterranean · Northern Hemisphere", data = climates.mediterranean},
  {id = "mediterranean_south", label = "Mediterranean · Southern Hemisphere", data = climates.mediterranean, southern = true},
  {id = "desert_north", label = "Desert · Northern Hemisphere", data = climates.desert},
  {id = "desert_south", label = "Desert · Southern Hemisphere", data = climates.desert, southern = true},
  {id = "tropical_north", label = "Tropical · Northern Hemisphere", data = climates.tropical},
  {id = "tropical_south", label = "Tropical · Southern Hemisphere", data = climates.tropical, southern = true},
  {id = "alpine_north", label = "Alpine · Northern Hemisphere", data = climates.alpine},
  {id = "alpine_south", label = "Alpine · Southern Hemisphere", data = climates.alpine, southern = true}
}
local byId = {}
for _, choice in ipairs(climateChoices) do byId[choice.id] = choice end

local stockClimates = {
  ["hirochi-short"] = "temperate_north",
  hirochi_raceway = "temperate_north",
  east_coast_usa = "continental_north",
  west_coast_usa = "mediterranean_north",
  italy = "mediterranean_north",
  utah = "desert_north",
  johnson_valley = "desert_north",
  jungle_rock_island = "tropical_north",
  automation_test_track = "temperate_south",
  small_island = "temperate_north",
  cliff = "temperate_north",
  industrial = "temperate_north",
  driver_training = "temperate_north"
}

local function round(value)
  return math.floor(value + 0.5)
end

local function stream(key)
  local seed = 1
  for index = 1, #key do seed = (seed * 131 + key:byte(index)) % generatorModulus end
  seed = math.max(1, seed)
  -- Mix the hash before the first draw so nearby session keys do not produce nearby values.
  seed = seed * 48271 % generatorModulus
  return function()
    seed = seed * 16807 % generatorModulus
    return seed / generatorModulus
  end
end

local function seasonIndex(date, southern)
  if not dates.parse(date) then return end
  local month = tonumber(date:sub(6, 7))
  if southern then month = (month + 5) % 12 + 1 end
  return math.floor(month % 12 / 3) + 1
end

local function yearAverage(data)
  local average = {temperatureC = 0, rainChance = 0, snowChance = 0, windyChance = 0}
  for field in pairs(average) do
    for _, season in ipairs(data) do average[field] = average[field] + season[field] end
    average[field] = round(average[field] / #data)
  end
  return average
end

function M.climateOptions()
  local options = {}
  for index, choice in ipairs(climateChoices) do options[index] = {id = choice.id, label = choice.label} end
  return options
end

function M.isClimateId(id)
  return type(id) == "string" and byId[id] ~= nil
end

function M.profile(levelId, climateId)
  local choice = byId[climateId]
  if not choice or not choice.data then
    local level = type(levelId) == "string" and levelId:lower()
    choice = byId[stockClimates[level] or defaultClimate]
  end
  return choice.id, choice.label
end

function M.forecast(date, levelId, climateId, eventSeed, sessionIndex)
  local id, label = M.profile(levelId, climateId)
  local profile = byId[id]
  local season = seasonIndex(date, profile.southern)
  local typical = season and profile.data[season] or yearAverage(profile.data)
  local key = table.concat({tostring(date or ""), tostring(levelId or ""):lower(), id,
    tostring(eventSeed or ""), tostring(sessionIndex or 1)}, "|")
  local roll = stream(key)
  local precipitation = 100 * roll()
  local temperature = round(typical.temperatureC + 12 * (roll() - 0.5))
  local kind = "clear"
  if precipitation < typical.snowChance then
    kind = "snow"
    temperature = math.min(1, temperature)
  elseif precipitation < typical.snowChance + typical.rainChance then
    kind = "rain"
    temperature = math.max(2, temperature)
  elseif 100 * roll() < typical.rainChance + typical.snowChance + 10 then
    kind = "cloudy"
  end
  local windy = 100 * roll() < typical.windyChance
  local wind = windy and (30 + 25 * roll()) or (3 + 24 * roll())
  local direction = math.floor(360 * roll())
  local precipitationIntensity = (kind == "rain" or kind == "snow") and (20 + math.floor(81 * roll())) / 100 or 0
  return {kind = kind, temperatureC = temperature, windKph = round(wind), windDirection = direction,
    intensity = precipitationIntensity,
    climateId = id, climateLabel = label, season = seasons[season], rainChance = typical.rainChance,
    snowChance = typical.snowChance, windyChance = typical.windyChance}
end

return M
