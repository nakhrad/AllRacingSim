local M = {}

local cloudCover = {clear = 0.15, cloudy = 1.4, rain = 2.1, snow = 2.3}
local precipitation = {
  rain = {dataBlock = "rain_drop", minSpeed = "0.4", maxSpeed = "0.65", dropSize = "0.17", fog = 0.65},
  snow = {dataBlock = "Snow_menu", minSpeed = "0.12", maxSpeed = "0.24", dropSize = "0.15", fog = 1.25}
}

local function spawnPrecipitation(group, preset, intensity)
  if not scenetree.findObject(preset.dataBlock) then return end
  local emitter = createObject("Precipitation")
  if not emitter then return end
  emitter.canSave = false
  emitter:setField("dataBlock", 0, preset.dataBlock)
  emitter:setField("followCam", 0, "1")
  emitter:setField("rotateWithCamVel", 0, "1")
  emitter:setField("useWind", 0, "1")
  emitter:setField("useTurbulence", 0, "1")
  emitter:setField("doCollision", 0, "1")
  emitter:setField("hitVehicles", 0, "1")
  emitter:setField("boxWidth", 0, "48")
  emitter:setField("boxHeight", 0, "35")
  emitter:setField("dropSize", 0, preset.dropSize)
  emitter:setField("minSpeed", 0, preset.minSpeed)
  emitter:setField("maxSpeed", 0, preset.maxSpeed)
  emitter:setField("numDrops", 0, tostring(math.floor(300 + 1600 * intensity)))

  local name = Sim.getUniqueName("AllRacingSimWeather")
  emitter:registerObject(name)
  if not scenetree.findObject(name) then return end
  group:addObject(emitter)
  return emitter:getID()
end

local function windVector(kph, direction)
  -- Forecast bearings describe where the wind comes from. BeamNG uses a velocity vector.
  local radians = math.rad(direction + 180)
  local speed = kph / 3.6
  return {x = speed * math.sin(radians), y = speed * math.cos(radians), z = 0}
end

function M.apply(forecast)
  local report = {windApplied = false, temperatureApplied = false, cloudApplied = false, precipitationApplied = false}
  if not forecast or not cloudCover[forecast.kind] or not core_environment or not scenetree
      or not scenetree.MissionGroup or not core_environment.canChange() then return nil, report end
  local current = core_environment.getState()
  if not current then return nil, report end

  local group = scenetree.MissionGroup
  local previous = {}
  local snapshot = {groupId = group:getID(), environment = previous, disabledDrops = {}}
  local changes = {}
  if current.groundWind and forecast.windKph and forecast.windDirection then
    local wind = current.groundWind
    previous.groundWind = {x = wind.x, y = wind.y, z = wind.z}
    changes.groundWind = windVector(forecast.windKph, forecast.windDirection)
    report.windApplied = true
  end
  if current.temperatureCurveOverrideC ~= nil and forecast.temperatureC then
    local temperature = forecast.temperatureC
    previous.temperatureCurveOverrideC = current.temperatureCurveOverrideC
    changes.temperatureCurveOverrideC = {{0, temperature}, {1, temperature}}
    report.temperatureApplied = true
  end
  if current.cloudCover then
    previous.cloudCover, changes.cloudCover = current.cloudCover, cloudCover[forecast.kind]
    report.cloudApplied = true
  end

  local wet = precipitation[forecast.kind]
  local intensity = forecast.intensity
  intensity = type(intensity) == "number" and intensity > 0 and math.min(1, intensity) or 0.5
  if wet and current.fogDensity then
    previous.fogDensity = current.fogDensity
    changes.fogDensity = math.max(current.fogDensity, wet.fog * (0.5 + intensity))
  end
  if wet then snapshot.emitterId = spawnPrecipitation(group, wet, intensity) end
  if not wet or snapshot.emitterId then
    for _, emitter in ipairs(getObjectsByClass("Precipitation") or {}) do
      local id, drops = emitter:getID(), tonumber(emitter.numDrops)
      if id ~= snapshot.emitterId and drops and drops > 0 then
        snapshot.disabledDrops[id] = drops
        emitter.numDrops = 0
      end
    end
    report.precipitationApplied = true
  end
  core_environment.setState(changes)
  return snapshot, report
end

function M.restore(snapshot)
  local group = scenetree and scenetree.MissionGroup
  if not snapshot or not group or group:getID() ~= snapshot.groupId then return end
  snapshot.groupId = nil
  local emitter = snapshot.emitterId and scenetree.findObjectById(snapshot.emitterId)
  if emitter then emitter:delete() end
  for id, drops in pairs(snapshot.disabledDrops) do
    local original = scenetree.findObjectById(id)
    if original then original.numDrops = drops end
  end
  if core_environment then core_environment.setState(snapshot.environment) end
end

return M
