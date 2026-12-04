local M = {}

local layout = require("/lua/ge/extensions/allRacingSim/pitLayout")
local support = require("/lua/ge/extensions/allRacingSim/recoverySupport")
local marshals = require("/lua/ge/extensions/allRacingSim/recoveryMarshals")
local recoverySeconds = 45
local fallbackResponseSeconds = 15
local loadingSeconds = 8
local responseTimeout = 110
local returnTimeout = 140
local maximumRouteTime = 180
local maxSpeed = 0.5
local maxDrift = 4
local retryPositioningAt = 0.75
local positioningTimeout = 3

function M.canRequest(state, vehicle)
  return not state and vehicle and vehicle:getVelocity():squaredLength() <= maxSpeed ^ 2
end

local function setPhase(state, phase)
  state.phase = phase
  state.seconds = 0
end

local function releaseTruck(state)
  support.stop(state.truck)
  state.truck = nil
end

local function routeTimeout(truck, default)
  local estimate = truck and support.getRemainingSeconds(truck) or 0
  return math.min(maximumRouteTime, math.max(default, estimate + 30))
end

function M.start(vehicle, race)
  local position = vehicle:getPosition()
  local truck = support.start(position, race)
  return {position = position, direction = vehicle:getDirectionVector(), truck = truck,
    routeTimeout = routeTimeout(truck, responseTimeout), phase = "dispatch", seconds = 0, totalSeconds = 0}
end

function M.update(state, vehicle, dt)
  if dt <= 0 then return end
  if state.phase == "dispatch" then
    if (vehicle:getPosition() - state.position):squaredLength() > maxDrift ^ 2 then return "cancelled" end
    if vehicle:getVelocity():squaredLength() > maxSpeed ^ 2 then return end
  end

  state.seconds = state.seconds + dt
  state.totalSeconds = state.totalSeconds + dt
  local truckPhase = state.truck and support.update(state.truck, dt)
  if truckPhase == "stalled" then releaseTruck(state) end
  if state.phase == "dispatch" then
    if state.seconds >= (state.routeTimeout or responseTimeout) then releaseTruck(state) end
    if truckPhase == "on_scene" or not state.truck and state.seconds >= fallbackResponseSeconds then
      setPhase(state, "loading")
      state.crew = marshals.show(state.position, state.direction)
      core_vehicleBridge.executeAction(vehicle, "setFreeze", true)
      state.controlsHeld = true
    end
  elseif state.phase == "loading" then
    if state.seconds >= loadingSeconds then
      setPhase(state, "returning")
      if state.truck and not support.sendBack(state.truck) then releaseTruck(state) end
      state.routeTimeout = routeTimeout(state.truck, returnTimeout)
    end
  elseif state.phase == "returning" then
    if state.seconds >= state.routeTimeout then releaseTruck(state) end
    if state.totalSeconds >= recoverySeconds and (not state.truck or truckPhase == "returned") then
      return "arrived"
    end
  end
end

function M.stop(state, vehicle)
  if not state then return end
  releaseTruck(state)
  marshals.stop(state.crew)
  state.crew = nil
  if state.controlsHeld and vehicle then core_vehicleBridge.executeAction(vehicle, "setFreeze", false) end
  state.controlsHeld = false
end

function M.transferToPit(vehicle, alternate)
  local direction = vec3(-0.221, -0.975, 0)
  local position = vec3(layout.x, layout.y, layout.z)
  if alternate then position = position + direction * 2 end
  -- Relocate the existing clusters, preserving deformation and component damage for the crew assessment.
  spawn.safeTeleport(vehicle, position, quatFromDir(direction), true, nil, false, true, false)
end

function M.updatePositioning(state, vehicle, dt)
  if dt <= 0 then return end
  state.positioningFor = state.positioningFor + dt
  if state.positioningFor >= positioningTimeout then return "failed" end
  if not state.alternatePlacement and state.positioningFor >= retryPositioningAt then
    state.alternatePlacement = true
    M.transferToPit(vehicle, true)
  end
end

function M.getState(state, canRejoinPractice, finished)
  if not state then return nil end
  if state.positioningFor then
    return {phase = "positioning", message = "Marshals are positioning your car in its pit box."}
  end

  local remainingMinimum = math.max(0, recoverySeconds - state.totalSeconds)
  if state.phase == "dispatch" then
    local estimate = state.truck and support.getRemainingSeconds(state.truck)
    local arrival = estimate or math.max(0, fallbackResponseSeconds - state.seconds)
    local returnSeconds = support.getReturnSeconds(state.truck)
    return {phase = state.phase, label = estimate and "Estimated truck arrival" or "Marshal response",
      arrivalLabel = estimate and "Truck arrival" or "Marshal response", arrivalSeconds = arrival,
      remainingSeconds = arrival, completionSeconds = math.max(remainingMinimum, arrival + loadingSeconds + returnSeconds),
      message = "Recovery is on its way. Keep the car stopped."}
  end
  if state.phase == "loading" then
    local remaining = math.max(0, loadingSeconds - state.seconds)
    return {phase = state.phase, label = "Loading car", remainingSeconds = remaining,
      completionSeconds = math.max(remainingMinimum, remaining + support.getReturnSeconds(state.truck)),
      message = "Marshals are securing the car for transport."}
  end
  local estimate = state.truck and support.getRemainingSeconds(state.truck)
  local remaining = math.max(remainingMinimum, estimate or 0)
  return {phase = state.phase, label = estimate and "Estimated return" or "Recovery return",
    remainingSeconds = remaining, completionSeconds = remaining,
    message = finished and "The car is being recovered. Your recorded result will be saved on arrival."
      or canRejoinPractice and "The car is being returned to the pits for inspection."
      or "The car is being recovered to the paddock. Your session ends on arrival."}
end

return M
