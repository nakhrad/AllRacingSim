local M = {}

local cameraName = "scriptedFree"
local inputGroup = "allRacingSimSpectatorControls"
local drivingActions = {"accelerate", "accelerate_half", "brake", "brake_half", "steering", "steer_left", "steer_right",
  "clutch", "parkingbrake", "parkingbrake_toggle", "shiftup", "shiftdown", "shiftUp", "shiftDown"}
local view

local function aim(camera, vehicle)
  local aimPoint = vehicle:getPosition() + vec3(0, 0, 0.8)
  local forward = vehicle:getDirectionVector()
  local flat = vec3(forward.x, forward.y, 0)
  if flat:squaredLength() < 0.01 then flat = vec3(0, 1, 0) end
  local boom = vec3(0, 0, 3) - flat:normalized() * 7.5
  local length = boom:length()
  local direction = boom / length
  local distance = castRayStatic(aimPoint, direction, length)
  if distance and distance < length then length = math.max(0.8, distance - 0.25) end
  camera:setTarget({pos = aimPoint + direction * length, lookAt = aimPoint})
end

function M.releaseHold()
  if not view or not view.heldVehicleId then return end
  local vehicle = getObjectByID(view.heldVehicleId)
  if vehicle then core_vehicleBridge.executeAction(vehicle, "setFreeze", false) end
  view.heldVehicleId = nil
end

function M.stop()
  if not view then return end
  M.releaseHold()
  view = nil
  core_input_actionFilter.addAction(0, inputGroup, false)
  if core_camera.getActiveGlobalCameraName(0) == cameraName then core_camera.setGlobalCameraByName(nil) end
end

function M.watch(target, player, holdPlayer, label)
  local camera = core_camera.getGlobalCameras()[cameraName]
  if not camera then return false end
  if not view then
    view = {}
    core_input_actionFilter.setGroup(inputGroup, drivingActions)
    core_input_actionFilter.addAction(0, inputGroup, true)
  end
  if holdPlayer and not view.heldVehicleId then
    core_vehicleBridge.executeAction(player, "setFreeze", true)
    view.heldVehicleId = player:getID()
  end
  view.targetId, view.label = target:getID(), label
  core_camera.setByName(cameraName, false, {locked = true, driveRot = true, allowLookWhenLocked = false,
    smoothPos = 0, smoothRot = 0, fov = 67})
  aim(camera, target)
  camera:setSmooth(0.08, 0.1)
  return true
end

function M.update()
  if not view then return end
  local target = getObjectByID(view.targetId)
  if not target or core_camera.getActiveGlobalCameraName(0) ~= cameraName then
    M.stop()
    return true
  end
  aim(core_camera.getGlobalCameras()[cameraName], target)
end

function M.getState()
  return view and view.targetId, view and view.label
end

return M
