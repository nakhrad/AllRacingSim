local M = {}

local rules = require("/lua/ge/extensions/allRacingSim/weekendRules")
local distance = require("/lua/ge/extensions/allRacingSim/raceDistance")
local career = require("/lua/ge/extensions/allRacingSim/driverCareer")
local generatorModulus = 2147483647
local finishWindowMs = 180000

local function hash(key)
  local value = 1
  for index = 1, #key do value = (value * 131 + key:byte(index)) % generatorModulus end
  return value
end

local function stream(key)
  local value = math.max(1, hash(key))
  return function()
    value = value * 16807 % generatorModulus
    return value / generatorModulus
  end
end

local function unit(key)
  local mixed = hash(key) * 48271 % generatorModulus
  return mixed * 16807 % generatorModulus / generatorModulus
end

local function round(value)
  return math.floor(value + 0.5)
end

local function pace(entry, spec, seriesKey, driverNumber)
  local second = (driverNumber or spec.driver) == 2
  local driver = second and entry.driver2 or entry.driver1
  local driverId = second and entry.driver2Id or entry.driver1Id
  local driverKey = driverId or seriesKey .. "|driver|" .. entry.id .. "|" .. driver
  local carKey = (entry.model or "") .. "|" .. (entry.config or "")
  local venue = spec.trackId or "hirochi-short"
  -- Calibrate the stock circuit separately. Other layouts have a modeled reference pace.
  local reference = venue == "hirochi-short" and 79000 or 68000 + unit(venue) * 28000
  if spec.stagePoints then reference = rules.stageReferenceMs(spec) end
  local traits = driverId and career.traits(driverId, spec.careerFamily)
  local driverPace = traits and (60 - traits.pace) * 0.0014 or (unit(driverKey) - 0.5) * 0.07
  if traits and spec.weather and (spec.weather.kind == "rain" or spec.weather.kind == "snow") then
    driverPace = driverPace + (60 - traits.wet) * 0.001
  end
  local carPace = (unit(carKey) - 0.5) * 0.025
  local formKey = driverKey .. "|" .. seriesKey .. "|" .. (spec.seasonRound or 1)
  local form = (unit(formKey) - 0.5) * (traits and 0.015 or 0.04)
  local variation = traits and (0.01 + (100 - traits.consistency) * 0.00065) or 0.037
  local retirementRisk = traits and (0.005 + (100 - traits.reliability) * 0.00045) or 0.015
  return reference * (1 + driverPace + carPace + form) * rules.weatherPaceMultiplier(spec.weather), variation, retirementRisk
end

local function timedResult(entry, index, spec, seriesKey, sessionKey)
  local random = stream(sessionKey .. "|" .. entry.id)
  local reference, variation = pace(entry, spec, seriesKey)
  local expiry = spec.durationSeconds * 1000
  if spec.stagePoints then
    local time = round(reference * (1 + variation * (random() - 0.4)))
    if time > expiry then
      return {status = "retired", completedLaps = 0, elapsedMs = expiry, simulated = true,
        reason = "Modeled stage time exceeded the time limit."}
    end
    return {status = "finished", completedLaps = 1, bestLapMs = time, bestLapSetMs = time,
      elapsedMs = time, simulated = true}
  end
  local elapsed = round(reference * 0.72 + (index - 1) * 1800)
  local laps, best, bestSet = 0
  while elapsed < expiry do
    local lap = round(reference * (1 + variation * (random() - 0.4)))
    elapsed, laps = elapsed + lap, laps + 1
    if not best or lap < best then best, bestSet = lap, elapsed end
  end
  return {status = "finished", completedLaps = laps, bestLapMs = best, bestLapSetMs = bestSet,
    elapsedMs = laps > 0 and elapsed or expiry, simulated = true}
end

local function raceEntry(entry, position, spec, seriesKey, sessionKey)
  local random = stream(sessionKey .. "|" .. entry.id)
  local reference, variation, retirementRisk = pace(entry, spec, seriesKey)
  local lengthMs = math.min(distance.timeLimitMs(spec), spec.lapCount and spec.lapCount * reference or math.huge)
  local wear = math.min(0.08, lengthMs / 45000000)
  local retirement = random() < retirementRisk + wear and round(lengthMs * (0.18 + 0.7 * random())) or nil
  local serviceAt
  if spec.mandatoryService ~= false then
    local window = spec.pitWindowCloseSeconds - spec.pitWindowOpenSeconds
    serviceAt = round((spec.pitWindowOpenSeconds + window * (0.35 + 0.3 * random())) * 1000)
  end
  local reliefPace, reliefVariation
  if spec.driverChange then reliefPace, reliefVariation = pace(entry, spec, seriesKey, 3 - spec.driver) end
  return {id = entry.id, random = random, reference = reference, variation = variation,
    reliefPace = reliefPace, reliefVariation = reliefVariation,
    elapsedMs = (position - 1) * 420, completedLaps = 0, retirement = retirement, serviceAt = serviceAt,
    simulated = true, status = "finished"}
end

local function nextCrossing(car)
  car.lapMs = round(car.reference * (1 + car.random() * car.variation))
  car.crossingAt = car.elapsedMs + car.lapMs
  car.pitting = car.serviceAt ~= nil and not car.service and car.serviceAt < car.crossingAt
  if car.pitting then car.crossingAt = car.crossingAt + 18000 end
end

local function leaderOnLap(cars, crossing)
  for _, car in ipairs(cars) do
    if car.status ~= "retired" and car.completedLaps > crossing.completedLaps then return false end
  end
  return true
end

local function simulateRace(weekend, spec, seriesKey, sessionKey)
  local cars, order = {}, {}
  for _, entry in ipairs(rules.getGrid(weekend)) do order[entry.id] = entry.position end
  local allRetiring = true
  for index, entry in ipairs(rules.getRoster(weekend)) do
    local car = raceEntry(entry, order[entry.id] or index, spec, seriesKey, sessionKey)
    cars[index] = car
    allRetiring = allRetiring and car.retirement ~= nil
    nextCrossing(car)
  end
  if allRetiring then cars[1].retirement = nil end

  local expiresAt = distance.timeLimitMs(spec)
  local flagAt, leaderLaps, timeFlagLap
  while true do
    local first, nextAt
    for _, car in ipairs(cars) do
      if car.crossingAt then
        local at = math.min(car.retirement or math.huge, car.crossingAt)
        if not first or at < nextAt then first, nextAt = car, at end
      end
    end
    if not first then break end
    if (first.retirement and first.retirement <= nextAt) or (flagAt and nextAt > flagAt + finishWindowMs) then
      first.status, first.crossingAt = "retired", nil
      first.elapsedMs = flagAt and math.min(nextAt, flagAt + finishWindowMs) or nextAt
      first.reason = first.retirement and first.retirement <= nextAt and "Modeled mechanical retirement."
        or "Finishing deadline elapsed."
    else
      first.elapsedMs, first.completedLaps = nextAt, first.completedLaps + 1
      if first.pitting then
        first.service = {entrySeconds = first.serviceAt / 1000, fourTiresChanged = true,
          driverChanged = spec.driverChange ~= false}
        first.reference = first.reliefPace or first.reference
        first.variation = first.reliefVariation or first.variation
      elseif not first.bestLapMs or first.lapMs < first.bestLapMs then
        first.bestLapMs = first.lapMs
      end
      local distanceReached = spec.lapCount and first.completedLaps >= spec.lapCount
      if not flagAt and leaderOnLap(cars, first) then
        if not timeFlagLap and nextAt >= expiresAt then
          timeFlagLap = first.completedLaps + (spec.lapsAfterTimeLimit or 0)
        end
        if distanceReached or timeFlagLap and first.completedLaps >= timeFlagLap then
          flagAt, leaderLaps = nextAt, first.completedLaps
        end
      end
      if flagAt then first.crossingAt = nil else nextCrossing(first) end
    end
  end
  return cars, flagAt, leaderLaps
end

function M.advanceSession(weekend, seriesId)
  if not rules.validate(weekend) or weekend.format ~= "custom" then
    return nil, "The series round could not be simulated."
  end
  local spec = rules.getCurrent(weekend)
  if not spec then return weekend end
  if not distance.validTarget(spec) then
    return nil, "The race distance needs a valid lap count."
  end
  local seriesKey = tostring(seriesId or weekend.custom.name) .. "|" .. (weekend.careerSeason or 1)
  local sessionKey = seriesKey .. "|" .. tostring(spec.seasonRound or 1) .. "|" .. spec.id
  local results, flagAt, leaderLaps
  if spec.kind == "race" then
    results, flagAt, leaderLaps = simulateRace(weekend, spec, seriesKey, sessionKey)
  else
    results = {}
    for index, entry in ipairs(rules.getRoster(weekend)) do
      local result = timedResult(entry, index, spec, seriesKey, sessionKey)
      result.id = entry.id
      results[index] = result
    end
  end

  local outcome, opponents = nil, {}
  for _, result in ipairs(results) do
    local timing = {status = result.status, elapsedMs = result.elapsedMs, bestLapMs = result.bestLapMs,
      bestLapSetMs = result.bestLapSetMs, completedLaps = result.completedLaps, service = result.service,
      serviceRequired = spec.kind == "race" and spec.mandatoryService == true,
      simulated = result.simulated, reason = result.reason}
    if result.id == "player" then outcome = timing else opponents[result.id] = timing end
  end
  if not outcome then return nil, "The series grid has no player slot." end
  outcome.sessionId, outcome.opponents, outcome.wasSimulated = spec.id, opponents, true
  outcome.chequeredMs, outcome.leaderLaps = flagAt, leaderLaps
  return rules.resolve(weekend, outcome)
end

function M.complete(weekend, seriesId)
  if not rules.validate(weekend) or weekend.format ~= "custom" then return nil, "The series round could not be simulated." end
  while rules.getCurrent(weekend) do
    local nextWeekend, err = M.advanceSession(weekend, seriesId)
    if not nextWeekend then return nil, err end
    weekend = nextWeekend
  end
  return weekend
end

return M
