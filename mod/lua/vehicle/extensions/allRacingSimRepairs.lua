local M = {}

local reportPeriod = 0.25
local resetTimeout = 2.5
local sampleTime = 0
local sessionToken
local pendingRepair
local fuelBeforeReset

local function send(callback, data)
  obj:queueGameEngineLua(string.format(
    "if allRacingSim then extensions.allRacingSim.%s(%d, %d, %s) end",
    callback, obj:getId(), sessionToken, data))
end

local function report()
  local damagedWheels, brokenWheels = 0, 0
  for _, wheel in pairs(wheels.wheelRotators) do
    if wheel.isBroken then brokenWheels = brokenWheels + 1 end
    if wheel.isBroken or wheel.isPunctured or wheel.isTireDeflated then damagedWheels = damagedWheels + 1 end
  end
  local critical = brokenWheels >= 2 or damageTracker.getDamage("engine", "engineLockedUp")
    or damageTracker.getDamage("engine", "engineDisabled")
  send("onPitRepairTelemetry", serialize({
    damage = math.floor(beamstate.damage),
    damagedWheels = damagedWheels,
    critical = critical and true or false
  }))
end

local function clearSession()
  sessionToken = nil
  pendingRepair = nil
  fuelBeforeReset = nil
  sampleTime = 0
end

function M.start(token)
  clearSession()
  sessionToken = token
  report()
end

function M.stop(token)
  if token == sessionToken then clearSession() end
end

function M.repair(token, requestId)
  if token ~= sessionToken or pendingRepair then return end
  if obj:getVelocity():length() > 0.75 then
    send("onPitRepairComplete", string.format("%d, false", requestId))
    return
  end

  pendingRepair = {id = requestId, remaining = resetTimeout}
  obj:requestReset(RESET_PHYSICS)
end

function M.onReset()
  if not pendingRepair then return end
  -- BeamNG fires onReset before it resets fuel to the starting level.
  fuelBeforeReset = {}
  for name, storage in pairs(energyStorage.getStorages()) do
    if storage.type == "fuelTank" then fuelBeforeReset[name] = storage.storedEnergy end
  end
end

function M.updateGFX(dt)
  if not sessionToken then return end
  if fuelBeforeReset then
    for name, storedEnergy in pairs(fuelBeforeReset) do
      local storage = energyStorage.getStorage(name)
      if storage then storage.storedEnergy = storedEnergy end
    end
    local requestId = pendingRepair.id
    pendingRepair, fuelBeforeReset = nil, nil
    report()
    send("onPitRepairComplete", string.format("%d, true", requestId))
  elseif pendingRepair then
    pendingRepair.remaining = pendingRepair.remaining - dt
    if pendingRepair.remaining <= 0 then
      local requestId = pendingRepair.id
      pendingRepair = nil
      send("onPitRepairComplete", string.format("%d, false", requestId))
    end
  end

  sampleTime = sampleTime + dt
  if sampleTime >= reportPeriod then
    sampleTime = sampleTime % reportPeriod
    report()
  end
end

M.onExtensionUnloaded = clearSession

return M
