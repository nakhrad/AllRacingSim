local M = {}

local wheelLabels = {"FL", "FR", "RL", "RR"}
local samplePeriod = 0.2
local gripWriteThreshold = 0.002
local serviceSpeedLimit = 0.75 -- m/s
local warmupPulseSeconds = 0.45
local warmupSlipLimit = 2.0 -- m/s

local sessionToken
local tires
local sampleTime = 0
local formationWarmup

local function bounded(value, minimum, maximum)
  if type(value) ~= "number" or value ~= value then return minimum end
  return math.min(maximum, math.max(minimum, value))
end

local function ambientTemperature()
  return bounded(obj:getEnvTemperature() - 273.15, -20, 60)
end

local function isDamaged(wheel)
  return wheel.isBroken or wheel.isPunctured or wheel.isTireDeflated
end

function M.cancelFormationWarmup()
  local pulse = formationWarmup
  if not pulse then return end
  formationWarmup = nil
  if input.updateGFX == pulse.updateInput then input.updateGFX = pulse.originalUpdateInput end
end

local function hasSlickSetup()
  local parts = v and v.data and v.data.activeParts
  if not parts then return false end
  local axles = {}
  for _, part in pairs(parts) do
    local name = type(part) == "string" and part:lower()
    local axle = name and name:match("^tire_([fr])_")
    if axle then
      if axles[axle] or not (name:match("_race$") or name:match("_slick$"))
        or name:find("rain", 1, true) or name:find("wet", 1, true) or name:find("road", 1, true)
        or name:find("terrain", 1, true) then return false end
      axles[axle] = true
    end
  end
  return axles.f and axles.r
end

local function getWarmupThrottle(pulse)
  if playerInfo.anyPlayerSeated or not ai.isDriving() then return nil end
  local values = electrics.values
  if values.throttleOverride or (values.brakeOverride or 0) > 0.01 then return nil end
  local state = input.state
  local throttle = state.throttle
  if throttle.source ~= "ai" or throttle.filter ~= "FILTER_AI"
    or not (throttle.val >= 0.04 and throttle.val < 0.70 and state.brake.val <= 0.01
      and state.parkingbrake.val <= 0.01 and math.abs(state.steering.val) <= 0.06) then return nil end

  local speed = obj:getVelocity():length()
  if not (speed >= 7 and speed <= pulse.speedLimit - 2 and math.abs(obj:getYawAngularVelocity()) <= 0.12) then return nil end

  local peakSlip = 0
  local healthyWheels = 0
  for _, wheel in pairs(wheels.wheels) do
    local slip = math.abs(wheel.lastSlip or math.huge)
    local lateralSlip = math.abs(wheel.lastSideSlip or math.huge)
    if not wheel.hasTire or isDamaged(wheel) or not ((wheel.downForceRaw or 0) >= 250
      and slip < warmupSlipLimit and lateralSlip <= 1) then return nil end
    peakSlip = math.max(peakSlip, slip)
    healthyWheels = healthyWheels + 1
  end
  if healthyWheels ~= 4 then return nil end

  local boost = 0.24 * (1 - peakSlip / warmupSlipLimit)
  return math.min(0.70, throttle.val + boost)
end

function M.beginFormationWarmup(speedLimitMps)
  if formationWarmup or not tires or bounded(speedLimitMps, 0, 50) ~= speedLimitMps or speedLimitMps < 9
    or not (input and input.updateGFX and input.state and input.state.throttle and input.state.steering
      and input.state.brake and input.state.parkingbrake and ai and ai.isDriving and playerInfo
      and obj.getYawAngularVelocity and wheels and wheels.wheels and electrics and electrics.values)
    or not hasSlickSetup() then return end

  local pulse = {remaining = warmupPulseSeconds, speedLimit = speedLimitMps, originalUpdateInput = input.updateGFX}
  -- AI has submitted this frame's controls. Let the normal input and controller stages apply them.
  pulse.updateInput = function(dt)
    if formationWarmup ~= pulse then return pulse.originalUpdateInput(dt) end
    if dt <= 0 then return pulse.originalUpdateInput(dt) end
    pulse.remaining = pulse.remaining - dt
    local boost = pulse.remaining > 0 and getWarmupThrottle(pulse)
    if not boost then
      M.cancelFormationWarmup()
      return pulse.originalUpdateInput(dt)
    end
    local throttle = input.state.throttle
    local nativeValue = throttle.val
    throttle.val = boost
    pulse.originalUpdateInput(dt)
    if throttle.val == boost then throttle.val = nativeValue end
  end
  formationWarmup = pulse
  input.updateGFX = pulse.updateInput
end

local function freshCondition(tire, temperatureC)
  tire.temperatureC = temperatureC
  tire.wear = 0
end

local function gripFor(tire)
  local coldLoss = 0.14 * bounded((78 - tire.temperatureC) / 58, 0, 1)
  local hotLoss = 0.19 * bounded((tire.temperatureC - 102) / 43, 0, 1)
  local wearLoss = 0.22 * tire.wear ^ 1.2
  return bounded(1 - coldLoss - hotLoss - wearLoss, 0.65, 1)
end

local function applyGrip(tire, grip, force)
  if isDamaged(tire.wheel) or (not force and math.abs(grip - tire.appliedGrip) < gripWriteThreshold) then return end
  for _, node in ipairs(tire.nodes) do
    obj:setNodeFrictionSlidingCoefs(node.id, node.static * grip, node.sliding * grip)
  end
  tire.appliedGrip = grip
end

local function restoreGrip(tire)
  if isDamaged(tire.wheel) or tire.appliedGrip == 1 then return end
  for _, node in ipairs(tire.nodes) do
    local static = obj:getNodeFrictionCoef(node.id)
    local sliding = obj:getNodeSlidingFrictionCoef(node.id)
    -- Preserve changes made after our last write by the vehicle or another extension.
    if math.abs(static - node.static * tire.appliedGrip) < 0.0001
      and math.abs(sliding - node.sliding * tire.appliedGrip) < 0.0001 then
      obj:setNodeFrictionSlidingCoefs(node.id, node.static, node.sliding)
    end
  end
  tire.appliedGrip = 1
end

local function sendTelemetry(token, rows, reason)
  local payload = {status = rows and "active" or "unavailable", tires = rows or {}, reason = reason}
  obj:queueGameEngineLua(string.format(
    "if allRacingSim then extensions.allRacingSim.onTireTelemetry(%d, %d, %s) end",
    obj:getId(), token, serialize(payload)
  ))
end

local function reportActiveTires()
  local rows = {}
  for index, tire in ipairs(tires) do
    local damaged = isDamaged(tire.wheel)
    rows[index] = {
      label = tire.label,
      temperatureC = tire.temperatureC,
      wear = tire.wear,
      grip = not damaged and tire.appliedGrip or nil,
      damaged = not not damaged
    }
  end
  sendTelemetry(sessionToken, rows)
end

local function collectTires()
  local wheelsByName = {}
  local collected = {}
  local seenNodes = {}
  for _, wheel in pairs(wheels.wheels or {}) do
    wheelsByName[wheel.name] = wheel
  end

  local temperatureC = ambientTemperature()
  for index, label in ipairs(wheelLabels) do
    local wheel = wheelsByName[label]
    if not wheel or not wheel.hasTire or isDamaged(wheel) or not wheel.treadNodes then return nil end
    local nodes = {}
    for _, nodeId in pairs(wheel.treadNodes) do
      if type(nodeId) ~= "number" or seenNodes[nodeId] then return nil end
      seenNodes[nodeId] = true
      local static = obj:getNodeFrictionCoef(nodeId)
      local sliding = obj:getNodeSlidingFrictionCoef(nodeId)
      if not (type(static) == "number" and static >= 0 and static < math.huge
        and type(sliding) == "number" and sliding >= 0 and sliding < math.huge) then return nil end
      nodes[#nodes + 1] = {id = nodeId, static = static, sliding = sliding}
    end
    if #nodes == 0 then return nil end
    local tire = {label = label, wheel = wheel, nodes = nodes, appliedGrip = 1}
    freshCondition(tire, temperatureC)
    collected[index] = tire
  end
  return collected
end

local function stopSession()
  M.cancelFormationWarmup()
  if tires then
    for _, tire in ipairs(tires) do restoreGrip(tire) end
  end
  tires = nil
  sessionToken = nil
  sampleTime = 0
end

function M.start(token)
  if type(token) ~= "number" or token <= 0 or token % 1 ~= 0 then return end
  if sessionToken == token then
    reportActiveTires()
    return
  end
  stopSession()

  if not obj.setNodeFrictionSlidingCoefs or not obj.getNodeFrictionCoef or not obj.getNodeSlidingFrictionCoef then
    sendTelemetry(token, nil, "The installed game does not expose live tire friction controls.")
    return
  end

  local ok, available = pcall(collectTires)
  if not ok or not available then
    sendTelemetry(token, nil, "Four healthy tires with supported tread nodes are required.")
    return
  end

  sessionToken = token
  tires = available
  for _, tire in ipairs(tires) do applyGrip(tire, gripFor(tire), true) end
  reportActiveTires()
end

function M.service(token)
  if not sessionToken or token ~= sessionToken then return end
  local success = obj:getVelocity():length() <= serviceSpeedLimit
  for _, tire in ipairs(tires) do
    if isDamaged(tire.wheel) then success = false end
  end
  if success then
    local temperatureC = ambientTemperature()
    for _, tire in ipairs(tires) do
      freshCondition(tire, temperatureC)
      applyGrip(tire, gripFor(tire), true)
    end
    reportActiveTires()
  end
  obj:queueGameEngineLua(string.format(
    "if allRacingSim then extensions.allRacingSim.onTireService(%d, %d, %s) end",
    obj:getId(), sessionToken, tostring(success)
  ))
end

function M.stop(token)
  if sessionToken and token == sessionToken then stopSession() end
end

function M.updateGFX(dt)
  if not tires or dt <= 0 then return end
  sampleTime = sampleTime + dt
  if sampleTime < samplePeriod then return end
  local elapsed = math.min(sampleTime, 0.5)
  sampleTime = 0

  local ambient = ambientTemperature()
  local speed = bounded(obj:getVelocity():length(), 0, 100)
  for _, tire in ipairs(tires) do
    local wheel = tire.wheel
    if not isDamaged(wheel) then
      local load = bounded((wheel.downForceRaw or 0) / 3300, 0, 2.3)
      local longitudinalSlip = bounded(math.abs(wheel.lastSlip or 0), 0, 26)
      local lateralSlip = bounded(math.abs(wheel.lastSideSlip or 0), 0, 22)
      local slip = math.sqrt(longitudinalSlip ^ 2 + lateralSlip ^ 2)
      local brakeHeat = bounded((wheel.brakeCoreTemperature or ambient) - tire.temperatureC, 0, 450) * 0.0005
      local treadHeat = load * (speed * 0.032 + slip * 0.95)
      local cooling = (tire.temperatureC - ambient) * (0.0045 + speed * 0.00031)
      tire.temperatureC = bounded(tire.temperatureC + (treadHeat + brakeHeat - cooling) * elapsed, ambient, 170)

      local hotWear = 1 + bounded((tire.temperatureC - 102) / 50, 0, 1)
      local wearPerSecond = load * (speed * 0.000014 + slip * 0.00012) * hotWear
      tire.wear = bounded(tire.wear + wearPerSecond * elapsed, 0, 1)
      applyGrip(tire, gripFor(tire), tire.needsGripRefresh)
      tire.needsGripRefresh = nil
    end
  end
  reportActiveTires()
end

function M.onReset()
  M.cancelFormationWarmup()
  if not tires then return end
  -- The physics reset can replace friction values. Keep tire age during practice.
  for _, tire in ipairs(tires) do tire.needsGripRefresh = true end
end

M.onExtensionUnloaded = stopSession

return M
