local M = {}

local layout = require("/lua/ge/extensions/allRacingSim/pitLayout")
local practice = require("/lua/ge/extensions/allRacingSim/practice")
local extension = "allRacingSimRepairs"
local recoveryControls = "allRacingSimRecoveryControls"
local inspectionSeconds = 5
local stationarySpeed = 0.5
local lightDamage = 750
local moderateDamage = 10000
local heavyDamage = 50000
local repairSeconds = {light = 12, moderate = 35}
local sessionCounter = 0
local session

local function sendVehicle(vehicle, command, request)
  vehicle:queueLuaCommand(string.format("if %s then %s.%s(%d, %d) end",
    extension, extension, command, session.token, request or 0))
end

local function matches(vehicleId, token)
  return session and session.vehicleId == vehicleId and session.token == token
end

function M.isInBox(vehicle)
  if not vehicle then return false end
  local position = vehicle:getPosition()
  local dx, dy = position.x - layout.x, position.y - layout.y
  return dx * dx + dy * dy <= layout.radius * layout.radius and math.abs(position.z - layout.z) <= 3
end

function M.stop()
  if not session then return end
  local vehicle = getObjectByID(session.vehicleId)
  if vehicle then
    if session.inspection then core_vehicleBridge.executeAction(vehicle, "setFreeze", false) end
    sendVehicle(vehicle, "stop")
  end
  core_input_actionFilter.addAction(0, recoveryControls, false)
  session = nil
end

function M.start(vehicle)
  if not vehicle then return end
  local vehicleId = vehicle:getID()
  if session and session.vehicleId == vehicleId then return end
  M.stop()
  sessionCounter = sessionCounter + 1
  session = {vehicleId = vehicleId, token = sessionCounter, work = 0, heavyFor = 0, requestId = 0}
  core_input_actionFilter.setGroup(recoveryControls,
    {"reset_physics", "reset_all_physics", "recover_vehicle", "recover_vehicle_alt", "recover_to_last_road"})
  core_input_actionFilter.addAction(0, recoveryControls, true)
  vehicle:queueLuaCommand(string.format("extensions.load('%s'); if %s then %s.start(%d) end",
    extension, extension, extension, session.token))
end

local function getSeverity()
  local report = session.report or {}
  local object = map.objects[session.vehicleId]
  local damage = math.max(report.damage or 0, object and object.damage or 0)
  if report.critical or damage >= heavyDamage then return "heavy" end
  if report.damagedWheels and report.damagedWheels > 0 or damage >= moderateDamage then return "moderate" end
  if damage >= lightDamage then return "light" end
end

function M.hasDamage()
  return session ~= nil and getSeverity() ~= nil
end

function M.getEstimate()
  local severity = session and getSeverity()
  return severity and repairSeconds[severity] or nil
end

function M.canRecover(vehicle)
  return session ~= nil and vehicle ~= nil and vehicle:getID() == session.vehicleId
    and (M.hasDamage() or vehicle:getDirectionVectorUp().z < 0.35)
end

local function setState(status, message, remaining)
  local previous = session.state
  session.state = {status = status, message = message, severity = session.severity, remainingSeconds = remaining}
  if not previous or previous.message ~= message then
    ui_message(message, 4, "allRacingSimRepairs")
  end
end

function M.getState()
  return session and session.state
end

function M.requireInspection(vehicle)
  if not session or not vehicle or vehicle:getID() ~= session.vehicleId then return end
  session.inspection = true
  session.inspectionRemaining = inspectionSeconds
  session.completeFor = nil
  session.work = 0
  session.heavyFor = 0
  session.severity = getSeverity()
  core_vehicleBridge.executeAction(vehicle, "setFreeze", true)
  setState("inspecting", "The crew is inspecting the car. Hold position.", inspectionSeconds)
end

function M.onTelemetry(vehicleId, token, report)
  if matches(vehicleId, token) and type(report) == "table" then session.report = report end
end

function M.onComplete(vehicleId, token, requestId, success)
  if not matches(vehicleId, token) or not session.pending or session.requestId ~= requestId then return end
  session.pending = nil
  session.work = 0
  local vehicle = getObjectByID(vehicleId)
  if success and vehicle then
    vehicle:resetBrokenFlexMesh()
    practice.refreshAfterRepair(vehicle)
    if session.inspection then
      core_vehicleBridge.executeAction(vehicle, "setFreeze", false)
      session.inspection = nil
    end
    session.completeFor = 4
    setState("complete", "Repairs complete. Check for traffic on the pit exit.")
  else
    setState("waiting", "Repairs interrupted. Stop in your marked pit box to try again.")
  end
end

local function inspect(vehicle, dt, inBox, serviceAllowed)
  if not session.inspection or session.inspectionRemaining <= 0 then return false end
  if inBox and serviceAllowed and vehicle:getVelocity():length() <= stationarySpeed then
    session.inspectionRemaining = math.max(0, session.inspectionRemaining - dt)
  end
  setState("inspecting", "The crew is inspecting the car. Hold position.", session.inspectionRemaining)
  return true
end

function M.update(vehicle, dt, serviceAllowed)
  if not session or not vehicle or vehicle:getID() ~= session.vehicleId or dt <= 0 then return end

  if session.pending then
    session.pending = session.pending + dt
    if session.pending > 3 then M.onComplete(session.vehicleId, session.token, session.requestId, false) end
    return
  end

  if session.completeFor then
    session.completeFor = session.completeFor - dt
    if session.completeFor > 0 then return end
    session.completeFor = nil
  end

  local severity = getSeverity()
  if severity ~= session.severity then
    session.severity = severity
    session.work = 0
  end
  local inBox = M.isInBox(vehicle)
  if inspect(vehicle, dt, inBox, serviceAllowed) then return end
  if severity == "heavy" then
    session.heavyFor = session.heavyFor + dt
    if session.heavyFor < 0.5 then return end
    if inBox and serviceAllowed and not session.retired then
      session.retired = true
      local reason = "Heavy damage. The car is unavailable until the next session."
      setState("unavailable", reason)
      return reason
    end
    if not session.retired then setState("waiting", "Heavy damage. Stop safely and request a tow.") end
    return
  end
  session.heavyFor = 0

  if not severity then
    if session.inspection then
      core_vehicleBridge.executeAction(vehicle, "setFreeze", false)
      session.inspection = nil
      session.completeFor = 4
      setState("complete", "Inspection complete. You are cleared to rejoin.")
      return
    end
    session.state = nil
    return
  end
  if not inBox or vehicle:getVelocity():length() > stationarySpeed then
    session.work = 0
    setState("waiting", "Stop in your marked pit box for damage repairs.")
    return
  end
  if serviceAllowed == false then
    setState("hold", "Repairs on hold. Wait for race control clearance.", repairSeconds[severity] - session.work)
    return
  end
  if practice.isChangingTires(vehicle) then
    setState("hold", "Repairs will start after the tire change.", repairSeconds[severity] - session.work)
    return
  end

  local duration = repairSeconds[severity]
  session.work = session.work + dt
  if session.work < duration then
    local message = severity == "light" and "Repairing light damage. Hold position."
      or "Repairing moderate damage. Hold position."
    setState("repairing", message, duration - session.work)
    return
  end

  session.requestId = session.requestId + 1
  session.pending = 0
  sendVehicle(vehicle, "repair", session.requestId)
  setState("resetting", "Checking the car after repairs.")
end

return M
