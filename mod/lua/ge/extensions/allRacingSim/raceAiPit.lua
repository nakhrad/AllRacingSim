local M = {}

local layout = require("/lua/ge/extensions/allRacingSim/pitLayout")
local teamPits = require("/lua/ge/extensions/allRacingSim/teamPits")
local approachSpeed = 95 / 3.6
local returnSpeed = 80 / 3.6
local minimumServiceSeconds = 5
local maxStopSpeed = 0.75
local pitStallSeconds = 15
local tireExtension = "allRacingSimTires"
local nextToken = 1000000

M.getRoute = teamPits.getRoute

local function commandTires(vehicle, car, action)
  vehicle:queueLuaCommand(string.format("if %s then %s.%s(%d) end", tireExtension, tireExtension, action, car.token))
end

local function readyTires(vehicle, car)
  vehicle:queueLuaCommand(string.format("extensions.load('%s')", tireExtension))
  commandTires(vehicle, car, "start")
end

local function setCap(vehicle, car, limit)
  if car.cap == limit then return end
  car.cap = limit
  vehicle:queueLuaCommand(string.format("ai.setSpeed(%.3f); ai.setSpeedMode('limit')", limit))
end

local function atPoint(position, point, meters)
  return position:squaredDistance(point) <= meters ^ 2
end

function M.new(race, playerId, pitOpenSeconds, pitCloseSeconds, teams, mandatoryService, driverChange, pitSpeedKph)
  local route = M.getRoute()
  if not route then return nil end

  local cars = {}
  local stagger = math.min(20, (pitCloseSeconds - pitOpenSeconds) / 8)
  local index = 0
  for _, id in ipairs(race.vehIds) do
    if id ~= playerId then
      local vehicle = getObjectByID(id)
      if vehicle then
        local assigned = M.getRoute(teams and teams[id], index + 1)
        if assigned then
          nextToken = nextToken + 1
          cars[id] = {planned = pitOpenSeconds + index * stagger, token = nextToken, needsService = mandatoryService ~= false,
            route = assigned, repairRequest = 0, laneSpeed = teamPits.laneSpeedForLimit(pitSpeedKph)}
          readyTires(vehicle, cars[id])
          teamPits.startRepairMonitoring(vehicle, nextToken)
        end
        index = index + 1
      end
    end
  end

  return {race = race, route = route, cars = cars, pitOpenSeconds = pitOpenSeconds, pitCloseSeconds = pitCloseSeconds,
    driverChange = driverChange ~= false,
    holdPos = route.nodes[route.hold].pos, finishPos = route.nodes[route.finish].pos}
end

local function startPit(car, vehicle, limit, redFlag, inLap)
  car.active, car.stage, car.peakKph, car.stageTime = true, "inbound", 0, 0
  car.stalledFor = 0
  car.entrySeconds, car.leftPit, car.closedExit = nil, nil, nil
  car.visit = (car.visit or 0) + 1
  car.redFlag = redFlag
  car.cap = math.min(approachSpeed, limit)
  car.previous = vehicle:getPosition()
  local route = car.route
  local stopAt = redFlag and route.hold or route.stop
  local path = inLap or (redFlag and route.returnRoute or route.inbound)
  teamPits.drive(vehicle, path, car.cap, {[route.brake] = car.laneSpeed, [route.entry] = car.laneSpeed, [stopAt] = 0})
end

local function releasePit(car, vehicle)
  car.stage, car.stageTime = "release", 0
  car.cap = car.laneSpeed
  teamPits.drive(vehicle, car.route.releaseRoute, car.laneSpeed)
end

local function resumeTrack(state, car, id)
  car.active, car.stage, car.inPit, car.parked = false, nil, false, false
  local driver = state.race.states[id]
  if driver and driver.active and getObjectByID(id) then state.race:startAiVehicle(id) end
end

local function failPit(state, car, vehicle, id, reason)
  car.active, car.parked, car.stage = false, false, "retired"
  car.retireReason = reason
  local driver = state.race.states[id]
  if car.returnStatus then
    car.returnStatus = "unavailable"
  elseif driver and driver.active and not driver.complete then
    state.race:abortRace(id)
  end
  local cleared = teamPits.clearPitLane(vehicle, car.route)
  if cleared then
    car.inPit = false
  else
    teamPits.cancelBayManeuver(vehicle)
    teamPits.hold(vehicle)
  end
  if cleared == "removed" and driver then
    driver.active, driver.isAiVeh = false, false
  end
end

function M.stopInPitLane(state, id, vehicle, reason)
  local car = state and state.cars[id]
  if not car or not vehicle or not teamPits.isInPitLane(vehicle, car.route) then return false end
  failPit(state, car, vehicle, id, reason)
  return true
end

local function changeTires(car, vehicle)
  car.stage, car.stageTime = "tire_change", 0
  commandTires(vehicle, car, "service")
end

local function beginService(state, car, vehicle, id)
  teamPits.hold(vehicle)
  if car.returnStatus then
    car.stage, car.returnStatus, car.parked = "parked", "parked", true
    return
  end

  local duration, severity = teamPits.getRepairSeconds(id, car.repairReport)
  if severity == "heavy" then
    failPit(state, car, vehicle, id, "Heavy damage. The car is unavailable until the next session.")
    return
  end
  car.stage, car.stageTime, car.stoppedSeconds = "service", 0, 0
  car.repairSeconds = duration
end

local function updateStall(state, car, vehicle, id, dt, velocity)
  local stage = car.stage
  local travelling = stage == "inbound" or stage == "outbound" or stage == "release" or stage == "approach_hold"
  if not travelling or velocity >= maxStopSpeed or not teamPits.isInPitLane(vehicle, car.route) then
    car.stalledFor = 0
    return
  end
  if teamPits.isQueuedInPit(vehicle, car.route) then
    car.stalledFor = 0
    car.stageTime = math.max(0, car.stageTime - dt)
    return
  end
  car.stalledFor = car.stalledFor + dt
  if car.stalledFor >= pitStallSeconds then
    failPit(state, car, vehicle, id, "The car stalled in the pit lane and was recovered.")
  end
end

local function updatePit(state, car, vehicle, id, dt, elapsed, exitOpen, cautionSpeed)
  local position, velocity = vehicle:getPosition(), vehicle:getVelocity():length()
  local bay = car.route.bay
  car.stageTime = car.stageTime + dt
  local previous = car.previous
  car.previous = position
  if car.stage == "inbound" and not car.inPit then
    local crossing = layout.crossing(previous, position, layout.entry)
    if crossing then
      car.inPit = true
      car.entrySeconds = math.max(0, elapsed - dt * (1 - crossing))
    end
  end
  if car.inPit then
    car.peakKph = math.max(car.peakKph, velocity * 3.6)
    if layout.crossing(previous, position, layout.exit) then
      car.inPit = false
      car.leftPit = true
      car.closedExit = not exitOpen
    end
  end

  if car.stage == "inbound" then
    local cap = car.inPit and car.laneSpeed or (car.returnStatus and returnSpeed or approachSpeed)
    local bayCap = car.inPit and not car.redFlag and teamPits.getBayApproachSpeed(vehicle, bay)
    setCap(vehicle, car, math.min(cap, cautionSpeed, bayCap or math.huge))
    if car.inPit and car.redFlag then
      car.stage, car.stageTime = "approach_hold", 0
    elseif car.inPit and teamPits.canEnterBay(vehicle, bay) and teamPits.enterBay(vehicle, bay) then
      car.stage, car.stageTime = "entering_box", 0
    end
  elseif car.stage == "entering_box" then
    local maneuver = teamPits.getBayManeuver(vehicle, bay, dt)
    if maneuver == "parked" and teamPits.isParked(vehicle, bay) then
      beginService(state, car, vehicle, id)
    elseif maneuver == "failed" then
      failPit(state, car, vehicle, id, "The car could not enter its service box.")
      return
    end
  elseif car.stage == "leaving_box" then
    local maneuver = teamPits.getBayManeuver(vehicle, bay, dt)
    if maneuver == "rejoined" then
      car.stageTime, car.cap = 0, car.laneSpeed
      car.stage = teamPits.dispatch(vehicle, car.route, not exitOpen, car.laneSpeed)
    elseif maneuver == "failed" then
      failPit(state, car, vehicle, id, "The car could not leave its service box.")
      return
    end
  elseif (car.stage == "service" or car.stage == "repair" or car.stage == "tire_change") and not teamPits.isParked(vehicle, bay) then
    failPit(state, car, vehicle, id, "The car moved out of its service box.")
    return
  elseif car.stage == "service" then
    car.parked = true
    car.stoppedSeconds = car.stoppedSeconds + dt
    if car.stoppedSeconds >= minimumServiceSeconds + car.repairSeconds then
      if car.repairSeconds > 0 then
        car.stage, car.stageTime, car.repairResult = "repair", 0, nil
        car.repairRequest = car.repairRequest + 1
        teamPits.requestRepair(vehicle, car.token, car.repairRequest)
      else
        changeTires(car, vehicle)
      end
    end
  elseif car.stage == "repair" then
    if car.repairResult ~= nil or car.stageTime >= 3 then
      if car.repairResult then
        car.repairCompleted = true
        vehicle:resetBrokenFlexMesh()
        commandTires(vehicle, car, "start")
      end
      changeTires(car, vehicle)
    end
  elseif car.stage == "tire_change" then
    if car.tireService ~= nil or car.stageTime >= 3 then
      local validWindow = car.entrySeconds and car.entrySeconds >= state.pitOpenSeconds and car.entrySeconds < state.pitCloseSeconds
      if car.tireService and validWindow and car.needsService then
        car.service = {entrySeconds = car.entrySeconds, fourTiresChanged = true, driverChanged = state.driverChange}
        car.needsService = false
      end
      car.tireService = nil
      car.stage, car.stageTime = "waiting_to_leave_box", 0
    end
  elseif car.stage == "waiting_to_leave_box" then
    if teamPits.leaveBay(vehicle, bay) then
      car.stage, car.stageTime, car.parked = "leaving_box", 0, false
    elseif car.stageTime >= 60 then
      failPit(state, car, vehicle, id, "The car could not safely leave its service box.")
      return
    end
  elseif (car.stage == "outbound" or car.stage == "release") and not exitOpen and car.inPit then
    -- A closure issued after service is handled before the pit-exit line.
    if atPoint(position, state.holdPos, 18) then
      car.stage, car.stageTime = "hold", 0
      teamPits.hold(vehicle)
    end
  elseif car.stage == "approach_hold" then
    if atPoint(position, state.holdPos, 20) and velocity <= 1 then
      car.stage, car.stageTime, car.parked = "hold", 0, true
      teamPits.hold(vehicle)
    elseif exitOpen then
      releasePit(car, vehicle)
    end
  elseif car.stage == "hold" then
    car.parked = velocity <= maxStopSpeed
    if exitOpen then
      car.parked = false
      releasePit(car, vehicle)
    end
  end

  updateStall(state, car, vehicle, id, dt, velocity)
  if not car.active then return end
  if car.leftPit and atPoint(position, state.finishPos, 15) then
    resumeTrack(state, car, id)
  elseif not car.returnStatus and car.stage ~= "hold" and car.stageTime >= 60 then
    if teamPits.isInPitLane(vehicle, car.route) then
      failPit(state, car, vehicle, id, "The car could not complete its pit-lane route.")
    else
      -- A driver who missed pit entry can retry from the circuit on another lap.
      car.leftPit = nil
      resumeTrack(state, car, id)
    end
  end
end

function M.beginReturn(state, id)
  local car = state and state.cars[id]
  local vehicle = car and getObjectByID(id)
  if not vehicle then return false end
  if car.returnStatus then return car.returnStatus ~= "unavailable" end
  car.returnStatus, car.returnTime = "returning", 0
  if car.inPit and teamPits.isParked(vehicle, car.route.bay) then
    car.active = true
    beginService(state, car, vehicle, id)
  elseif not car.active then
    local inLap = teamPits.getReturnPath(state.race, car.route, vehicle:getPosition(), vehicle:getDirectionVector())
    if inLap then startPit(car, vehicle, returnSpeed, false, inLap) end
  end
  return true
end

function M.getReturnStatus(state, id)
  local car = state and state.cars[id]
  if not car or not getObjectByID(id) then return "unavailable" end
  return car.returnStatus
end

local function updateReturning(state, car, vehicle, id, dt, elapsed, exitOpen)
  car.returnTime = car.returnTime + dt
  if not vehicle then
    car.active, car.returnStatus = false, "unavailable"
  elseif car.returnTime >= 180 then
    failPit(state, car, vehicle, id, "The car could not complete its return to the pit box.")
  elseif car.active then
    updatePit(state, car, vehicle, id, dt, elapsed, exitOpen, returnSpeed)
  elseif teamPits.approaching(car.route, vehicle) then
    startPit(car, vehicle, returnSpeed, false)
  end
end

function M.update(state, dt, raceElapsed, permitNewStops, exitOpen, cautionLimitKph, redFlag)
  if not state or dt <= 0 then return end
  local cautionSpeed = cautionLimitKph and cautionLimitKph / 3.6 or math.huge
  for _, id in ipairs(state.race.vehIds) do
    local car, driver = state.cars[id], state.race.states[id]
    local vehicle = car and getObjectByID(id)
    if car and car.returnStatus == "returning" then
      updateReturning(state, car, vehicle, id, dt, raceElapsed, exitOpen)
    elseif vehicle and driver and driver.active and not driver.complete and not car.returnStatus then
      if car.active then
        updatePit(state, car, vehicle, id, dt, raceElapsed, exitOpen, cautionSpeed)
      else
        local scheduled = car.needsService and raceElapsed >= car.planned and raceElapsed <= state.pitCloseSeconds - 9
        local repair = teamPits.getRepairSeconds(id, car.repairReport)
        if (redFlag or permitNewStops and (scheduled or repair and repair > 0))
            and teamPits.approaching(car.route, vehicle) then
          startPit(car, vehicle, cautionSpeed, redFlag)
        end
      end
    elseif car and not car.returnStatus then
      car.active = false
      if car.stage ~= "retired" then
        M.stopInPitLane(state, id, vehicle, "The retired car was cleared from the pit lane.")
      end
    end
  end
end

function M.getCar(state, id)
  return state and state.cars[id]
end

function M.onTireService(state, vehicleId, token, success)
  local car = M.getCar(state, vehicleId)
  if car and car.stage == "tire_change" and car.token == token then car.tireService = success == true end
end

function M.onRepairTelemetry(state, vehicleId, token, report)
  local car = M.getCar(state, vehicleId)
  if car and car.token == token and type(report) == "table" then car.repairReport = report end
end

function M.onRepairComplete(state, vehicleId, token, requestId, success)
  local car = M.getCar(state, vehicleId)
  if car and car.stage == "repair" and car.token == token and car.repairRequest == requestId then
    car.repairResult = success == true
  end
end

function M.stop(state)
  if not state then return end
  for id, car in pairs(state.cars) do
    local vehicle = getObjectByID(id)
    teamPits.cancelBayManeuver(id)
    if vehicle then
      commandTires(vehicle, car, "stop")
      teamPits.stopRepairMonitoring(vehicle, car.token)
    end
  end
end

return M
