local M = {}

local layout = require("/lua/ge/extensions/allRacingSim/pitLayout")
local pitCrew = require("/lua/ge/extensions/allRacingSim/pitCrew")
local serviceSeconds = 5
local maxStationarySpeed = 0.5
local updatePeriod = 0.2
local vehicleExtension = "allRacingSimTires"
local sessionCounter = 0
local session
local snapshot
local markerPosition

local function setPit(status, message)
  snapshot.pit.status = status
  snapshot.pit.message = message
  snapshot.pit.remainingSeconds = nil
end

local function publish()
  guihooks.trigger("AllRacingSimPracticeState", snapshot)
end

local function sendVehicleCommand(vehicle, command, token)
  vehicle:queueLuaCommand(string.format("if %s then %s.%s(%d) end", vehicleExtension, vehicleExtension, command, token))
end

function M.stop()
  if session then
    pitCrew.stop()
    local vehicle = getObjectByID(session.vehicleId)
    if vehicle then sendVehicleCommand(vehicle, "stop", session.token) end
    for gate, radius in pairs(session.originalGateRadii) do
      gate.radius = radius
    end
    session = nil
    snapshot.active = false
    publish()
  end
end

function M.reset()
  M.stop()
  snapshot = {
    active = false,
    tireStatus = "connecting",
    tires = {},
    pit = {status = "track", stops = 0, message = "Take the left pit entry before the final checkpoint."}
  }
end

function M.getState()
  return snapshot
end

function M.start(race, vehicle)
  if session and session.race == race then return end

  M.reset()
  sessionCounter = sessionCounter + 1
  session = {
    token = sessionCounter,
    vehicleId = vehicle:getID(),
    race = race,
    elapsedSinceReport = 0,
    elapsedSinceBind = 0,
    stationaryTime = 0,
    originalGateRadii = {}
  }
  snapshot.active = true
  pitCrew.start()

  -- Include the parallel pit road in the final checkpoint and start/finish timing gates.
  for _, gate in ipairs(race.path.pathnodes.sorted) do
    local radius = layout.gateRadii[gate.name]
    if radius and gate.radius < radius then
      session.originalGateRadii[gate] = gate.radius
      gate.radius = radius
    end
  end

  vehicle:queueLuaCommand(string.format("extensions.load('%s'); if %s then %s.start(%d) end",
    vehicleExtension, vehicleExtension, vehicleExtension, session.token))
  publish()
end

function M.matches(race)
  return session and session.race == race
end

function M.finish(elapsed, bestLap)
  snapshot.elapsedMs = math.floor(elapsed * 1000 + 0.5)
  snapshot.bestLapMs = math.floor(bestLap * 1000 + 0.5)
  M.stop()
end

function M.onTelemetry(vehicleId, token, payload)
  if not session or vehicleId ~= session.vehicleId or token ~= session.token or type(payload) ~= "table" then return end
  if payload.status ~= "active" and payload.status ~= "unavailable" then return end

  snapshot.tireStatus = payload.status
  snapshot.tires = payload.tires or {}
  if payload.status == "unavailable" then
    setPit("unavailable", payload.reason or "Tire service is unavailable for this vehicle.")
  end
end

function M.onService(vehicleId, token, success)
  if not session or vehicleId ~= session.vehicleId or token ~= session.token or not session.pendingService then return end

  session.pendingService = nil
  if success then
    snapshot.pit.stops = snapshot.pit.stops + 1
    session.successfulServiceThisVisit = true
    setPit("completed", "Four fresh tires fitted. Follow the pit exit.")
  else
    setPit("unavailable", "The tire change could not be completed.")
  end
  ui_message(snapshot.pit.message, 4, "allRacingSimPits")
  publish()
end

function M.refreshAfterRepair(vehicle)
  if not session or vehicle:getID() ~= session.vehicleId then return end
  if not session.successfulServiceThisVisit then session.servicedThisVisit = false end
  sendVehicleCommand(vehicle, "start", session.token)
end

function M.isChangingTires(vehicle)
  return session and session.vehicleId == vehicle:getID()
    and (session.pendingService ~= nil or snapshot.tireStatus == "active" and session.stationaryTime > 0)
end

local function updatePit(vehicle, dt)
  if snapshot.tireStatus ~= "active" then return end

  local pos = vehicle:getPosition()
  local dx, dy = pos.x - layout.x, pos.y - layout.y
  local distanceSq = dx * dx + dy * dy
  local nearby = distanceSq <= layout.approachRadius * layout.approachRadius and math.abs(pos.z - layout.z) <= 6
  if nearby and not session.nearby then
    ui_message("Keep left for the pit lane and the marked service box.", 5, "allRacingSimPits")
  end
  session.nearby = nearby

  if session.pendingService then
    session.pendingService = session.pendingService + dt
    if session.pendingService >= serviceSeconds then
      M.onService(session.vehicleId, session.token, false)
    end
    return
  end

  local inBox = distanceSq <= layout.radius * layout.radius and math.abs(pos.z - layout.z) <= 3
  if not inBox then
    session.servicedThisVisit = false
    session.successfulServiceThisVisit = false
  end
  if session.servicedThisVisit then return end

  if inBox and vehicle:getVelocity():length() <= maxStationarySpeed then
    session.stationaryTime = session.stationaryTime + dt
    if session.stationaryTime >= serviceSeconds then
      session.stationaryTime = 0
      session.servicedThisVisit = true
      session.pendingService = 0
      setPit("servicing", "Fitting fresh tires.")
      sendVehicleCommand(vehicle, "service", session.token)
    else
      if snapshot.pit.status ~= "servicing" then
        setPit("servicing", "Hold still for the tire change.")
        ui_message(snapshot.pit.message, serviceSeconds, "allRacingSimPits")
      end
      snapshot.pit.remainingSeconds = math.ceil(serviceSeconds - session.stationaryTime)
    end
    return
  end

  if session.stationaryTime > 0 then
    session.stationaryTime = 0
    ui_message("Tire change interrupted. Stop in the box to try again.", 3, "allRacingSimPits")
  end
  if nearby then
    setPit("approach", "Stop in the marked box for five seconds.")
  else
    setPit("track", "Take the left pit entry before the final checkpoint.")
  end
end

function M.update(dt, timedResult)
  if not session or not dt or dt <= 0 then return end

  local vehicle = getObjectByID(session.vehicleId)
  local driver = session.race.states[session.vehicleId]
  if not vehicle or not driver then
    setPit("unavailable", "The practice vehicle is no longer available.")
    M.stop()
    return
  end

  if snapshot.tireStatus == "connecting" then
    session.elapsedSinceBind = session.elapsedSinceBind + dt
    if session.elapsedSinceBind >= 5 then
      snapshot.tireStatus = "unavailable"
      setPit("unavailable", "Tire telemetry did not connect.")
    end
  end

  updatePit(vehicle, dt)
  session.elapsedSinceReport = session.elapsedSinceReport + dt
  if session.elapsedSinceReport >= updatePeriod then
    session.elapsedSinceReport = 0
    local race = session.race
    snapshot.elapsedMs = math.floor((timedResult and timedResult.elapsed or race.time) * 1000 + 0.5)
    snapshot.lap = math.min(driver.currentLap + 1, race.lapCount)
    if timedResult then
      snapshot.bestLapMs = timedResult.bestLapMs
    else
      for _, lap in ipairs(driver.historicTimes) do
        local lapMs = math.floor(lap.lapTime * 1000 + 0.5)
        snapshot.bestLapMs = math.min(snapshot.bestLapMs or lapMs, lapMs)
      end
    end
    publish()
  end

  if session.nearby then
    markerPosition = markerPosition or vec3(layout.x, layout.y, layout.z + 1)
    debugDrawer:drawTextAdvanced(markerPosition, "PIT SERVICE", ColorF(1, 1, 1, 1), true, false, ColorI(12, 50, 48, 225))
  end
end

M.reset()

return M
