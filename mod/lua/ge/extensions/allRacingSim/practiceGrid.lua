local M = {}
local career = require("/lua/ge/extensions/allRacingSim/driverCareer")

local pitLayout = require("/lua/ge/extensions/allRacingSim/pitLayout")
local teamPits = require("/lua/ge/extensions/allRacingSim/teamPits")
local trackLimits = require("/lua/ge/extensions/allRacingSim/trackLimits")
local rules = require("/lua/ge/extensions/allRacingSim/weekendRules")
local newRace = require("/lua/ge/extensions/gameplay/race/race")

local approachPace = 90 / 3.6
local returnPace = 80 / 3.6
local stationarySpeed = 0.75
local pitStallSeconds = 18
local latestDepartureSeconds = 35
local settledSeconds = 0.5
local tireExtension = "allRacingSimTires"
local nextToken = 2000000
local teamPaints = {
  kestrel = {x = 0.65, y = 0.04, z = 0.08, w = 1},
  alder = {x = 0.06, y = 0.24, z = 0.63, w = 1},
  mason = {x = 0.95, y = 0.58, z = 0.04, w = 1}
}

local function trackRoute(pit, detailedPath)
  local nodes = {}
  for _, point in ipairs(detailedPath) do
    if point.wp and pit.nodes[point.wp] and point.wp ~= nodes[#nodes] then
      nodes[#nodes + 1] = point.wp
    end
  end
  if nodes[1] == nodes[#nodes] then nodes[#nodes] = nil end
  if #nodes < 4 then return end

  local finish = pit.nodes[pit.finish].pos
  local approach = pit.nodes[pit.releaseRoute[#pit.releaseRoute - 1]].pos
  local heading = (finish - approach):normalized()
  local best, first = math.huge, 1
  for index, waypoint in ipairs(nodes) do
    local nextIndex = index % #nodes + 1
    local a, b = pit.nodes[waypoint].pos, pit.nodes[nodes[nextIndex]].pos
    local delta = b - a
    local length = delta:length()
    if length > 0.1 then
      local direction = delta / length
      local offset = math.max(0, math.min(length, (finish - a):dot(direction)))
      local score = finish:squaredDistance(a + direction * offset) + 25 * (1 - direction:dot(heading))
      -- At a node, favor the outgoing segment so that the first target is ahead of the merge.
      if offset > length - 0.1 then score = score + 0.1 end
      if score < best then best, first = score, nextIndex end
    end
  end
  if best > 20 ^ 2 then return end

  local route = {}
  for offset = 0, #nodes - 1 do route[#route + 1] = nodes[(first + offset - 1) % #nodes + 1] end
  route[#route + 1] = route[1]
  return route
end

local function drive(vehicle, route, speed, laps, aggression)
  local options = {wpTargetList = route, routeSpeed = speed, routeSpeedMode = speed and "limit" or nil,
    noOfLaps = laps, aggression = aggression, avoidCars = "on"}
  vehicle:queueLuaCommand("controller.setFreeze(false); ai.driveUsingPath(" .. serialize(options) .. ")")
end

local function hold(vehicle)
  vehicle:queueLuaCommand("ai.setMode('stop')")
end

local function setLimit(vehicle, car, limit)
  if car.limit == limit then return end
  car.limit = limit
  vehicle:queueLuaCommand(limit and string.format("ai.setSpeed(%.3f); ai.setSpeedMode('limit')", limit)
    or "ai.setSpeed(nil); ai.setSpeedMode('off')")
end

local function commandTires(vehicle, car, action)
  vehicle:queueLuaCommand(string.format("if %s then %s.%s(%d) end", tireExtension, tireExtension, action, car.token))
end

local function spawnGrid(state)
  for _, car in ipairs(state.cars) do
    if car.bay and car.pit then
      local vehicle = core_vehicles.spawnNewVehicle(car.model or "scintilla", {
        config = car.config or "vehicles/scintilla/race.pc",
        pos = car.bay.position,
        rot = car.bay.rotation,
        paint = not car.model and createVehiclePaint(teamPaints[car.id], {0.1, 0.6, 0.4, 0.2}) or nil,
        vehicleName = "AllRacingSimPractice" .. car.carNumber,
        licenseText = tostring(car.carNumber),
        autoEnterVehicle = false,
        canSpawnAnotherVehicleCheck = false
      })
      if vehicle then
        car.vehicleId = vehicle:getID()
        vehicle.playerUsable = false
        hold(vehicle)
      end
    end
    if not car.vehicleId then
      car.phase, car.reason = "DNS", "The car could not be spawned."
    end
  end
end

local function startTiming(state)
  local ids = {}
  for _, car in ipairs(state.cars) do
    local vehicle = car.vehicleId and getObjectByID(car.vehicleId)
    if vehicle and vehicle:getWheelCount() > 1 then
      ids[#ids + 1] = car.vehicleId
      state.byVehicle[car.vehicleId] = car
      vehicle:queueLuaCommand(string.format("extensions.load('%s')", tireExtension))
      commandTires(vehicle, car, "start")
      teamPits.startRepairMonitoring(vehicle, car.token)
    elseif car.vehicleId then
      if vehicle then vehicle:delete() end
      car.vehicleId = nil
      car.phase, car.reason = "DNS", "The car could not be initialized."
    end
  end

  local timing = newRace()
  -- The native timed mission already configured checkpoint geometry and its rolling start.
  timing.path, timing.aiPath, timing.aiDetailedPath = state.playerRace.path, state.playerRace.aiPath, state.detailedPath
  timing.useLapTimesApp, timing.useWaypointAudio = false, false
  timing.alwaysAdvanceTime = true
  timing.lapCount = state.playerRace.lapCount
  timing:setVehicleIds(ids)
  timing:startRace()
  timing.time = state.playerRace.time
  state.timing = timing
  if state.trackLimitsEnabled then state.limits = trackLimits.new(timing) end
end

local function elapsedMs(state, time)
  return math.max(0, math.floor((time - state.releaseAt) * 1000 + 0.5))
end

local function penalty(state, car, code, label, lap, detail)
  local incident = {code = code, label = label, seconds = 0, outcome = "lap_deleted", lap = lap,
    elapsedSeconds = elapsedMs(state, state.timing.time) / 1000, phase = state.kind, driverName = car.name,
    detail = detail, source = "measured"}
  car.penalties[#car.penalties + 1] = incident
  return incident
end

local function reportLimits(state, id, driver, event, revision)
  local car = state.byVehicle[id]
  local index = event.nativeLap
  local lap, previous = driver.historicTimes[index], driver.historicTimes[index - 1]
  local started = lap and lap.beginTime or (previous and previous.endTime or driver.startTime)
  if not car.firstExitAt or started < car.firstExitAt or started >= state.expiresAt then return end

  if revision then
    local incident = event.penalty
    if incident then
      incident.code, incident.label, incident.detail = "CORNER_CUT", "Corner cutting", event.detail
    end
  else
    local cut = event.gain ~= nil
    event.penalty = penalty(state, car, cut and "CORNER_CUT" or "TRACK_LIMITS",
      cut and "Corner cutting" or "Track limits", index, event.detail)
    car.invalid[index] = true
    car.timingDirty = true
  end
end

local function collectTiming(state, car, driver)
  local times = driver.historicTimes
  if #times == car.completedLaps and not car.timingDirty then return end

  car.completedLaps, car.timingDirty = #times, false
  car.bestLapMs, car.bestLapSetMs = nil, nil
  for index, lap in ipairs(times) do
    if car.firstExitAt and lap.beginTime >= car.firstExitAt and lap.beginTime < state.expiresAt
        and lap.lapTime > 0 and not car.invalid[index] and not car.deleted[index] then
      local deletion = car.pitDeletions[car.nextDeletion]
      if deletion and lap.endTime >= deletion.at then
        for _, item in ipairs(deletion.penalties) do item.lap = index end
        car.nextDeletion = car.nextDeletion + 1
        car.deleted[index] = true
      else
        local ms = math.floor(lap.lapTime * 1000 + 0.5)
        if not car.bestLapMs or ms < car.bestLapMs then
          car.bestLapMs, car.bestLapSetMs = ms, elapsedMs(state, lap.endTime)
        end
      end
    end
  end
  local last = times[#times]
  if last then car.elapsedMs = elapsedMs(state, last.endTime) end
end

local function pitOffence(state, car, code, label, detail)
  if car.pitOffences[code] then return end
  car.pitOffences[code] = true
  if not car.visitDeletion then
    car.visitDeletion = {at = state.timing.time, penalties = {}}
    car.pitDeletions[#car.pitDeletions + 1] = car.visitDeletion
  end
  local deletion = car.visitDeletion
  deletion.penalties[#deletion.penalties + 1] = penalty(state, car, code, label, nil, detail)
end

local function invalidateCurrent(car, driver)
  local lap = #driver.historicTimes + 1
  if not car.invalid[lap] then
    car.invalid[lap], car.timingDirty = true, true
  end
end

local function park(car, driver, vehicle, phase, reason)
  teamPits.cancelBayManeuver(vehicle)
  hold(vehicle)
  car.parked = teamPits.isParked(vehicle, car.bay)
  car.phase, car.reason, driver.active = phase, reason, false
  if car.parked then return end

  local clearance = teamPits.clearPitLane(vehicle, car.pit)
  if clearance == "removed" then
    car.vehicleId, driver.isAiVeh = nil, false
  end
  if clearance then
    local detail = "Marshals cleared the car from the pit lane."
    car.reason = reason and (reason .. " " .. detail) or detail
  end
end

local function depart(car, vehicle)
  if not teamPits.leaveBay(vehicle, car.bay) then return end
  car.phase, car.previous, car.stationary = "PIT BOX EXIT", vehicle:getPosition(), 0
  car.inPit, car.crossedExit, car.parked = true, false, false
  car.boxExitElapsed = 0
  car.visit = nil
end

local function watchPit(state, car, driver, position, speed, dt, pitOpen)
  local time = state.timing.time
  if not car.inPit and car.phase == "PIT ENTRY" and pitLayout.crossing(car.previous, position, pitLayout.entry) then
    car.inPit = true
    invalidateCurrent(car, driver)
  end
  if not car.inPit then return end

  if car.firstExitAt and not driver.waitingForRollingStart then invalidateCurrent(car, driver) end
  if state.pitRules.enforceSpeed ~= false and speed * 3.6 > state.pitSpeedKph + 0.5 then
    pitOffence(state, car, "TIMED_PIT_SPEED", "Pit-lane speeding",
      string.format("%.1f km/h in the %d km/h pit lane.", speed * 3.6, state.pitSpeedKph))
  end
  local crossing = pitLayout.crossing(car.previous, position, pitLayout.exit)
  if not crossing then return end

  local exitedAt = time - dt * (1 - crossing)
  if state.pitRules.enforceClosedExit ~= false and not pitOpen and (exitedAt < state.releaseAt or exitedAt >= state.expiresAt) then
    pitOffence(state, car, "TIMED_PIT_EXIT_RED", "Pit exit crossed on red", "The car crossed the timed pit exit while it was closed.")
  end
  car.firstExitAt = car.firstExitAt or exitedAt
  car.lastExitAt, car.inPit, car.crossedExit = exitedAt, false, true
end

local function enter(car, vehicle, path, limit, work, finishing, retiring)
  car.phase, car.previous, car.stationary = "PIT ENTRY", vehicle:getPosition(), 0
  car.limit = limit
  car.visit = {repairSeconds = work or 0, finishing = finishing, retiring = retiring, elapsed = 0, approachLimit = limit}
  car.visitDeletion, car.pitOffences = nil, {}
  local route = car.pit
  teamPits.drive(vehicle, path, limit, {[route.brake] = car.pitPace, [route.entry] = car.pitPace, [route.stop] = 0})
end

local function updateEntry(car, driver, vehicle, position, dt, recoveryPosition, queued)
  local visit = car.visit
  if not queued then visit.elapsed = visit.elapsed + dt end
  if car.inPit then
    setLimit(vehicle, car, teamPits.getBayApproachSpeed(vehicle, car.bay) or car.pitPace)
    if teamPits.canEnterBay(vehicle, car.bay) and teamPits.enterBay(vehicle, car.bay) then
      car.phase = "PIT BOX ENTRY"
      visit.elapsed, visit.settled = 0, 0
      return
    end
  else
    local caution = recoveryPosition and position:squaredDistance(recoveryPosition) < 110 ^ 2
    setLimit(vehicle, car, caution and 60 / 3.6 or visit.approachLimit)
  end
  if visit.elapsed >= (visit.finishing and 155 or 60) then
    park(car, driver, vehicle, "RETIRED", "The car could not reach its pit bay.")
  end
end

local function updateBoxEntry(state, car, driver, vehicle, dt)
  local visit = car.visit
  local maneuver = teamPits.getBayManeuver(vehicle, car.bay, dt)
  visit.elapsed = visit.elapsed + dt
  visit.arrived = visit.arrived or maneuver == "parked"
  local parked = visit.arrived and teamPits.isParked(vehicle, car.bay)
  visit.settled = parked and visit.settled + dt or 0
  if visit.settled >= settledSeconds then
    if visit.retiring then
      park(car, driver, vehicle, "RETIRED", "Heavy damage. The car is unavailable until the next session.")
    elseif visit.finishing or state.timing.time >= state.expiresAt then
      park(car, driver, vehicle, "FINISHED")
    else
      hold(vehicle)
      car.pitStops = car.pitStops + 1
      car.phase = visit.repairSeconds > 0 and "REPAIR" or "TIRE CHANGE"
      visit.work, visit.elapsed = 0, 0
    end
  elseif maneuver == "failed" or visit.elapsed >= 35 then
    park(car, driver, vehicle, "RETIRED", "The car could not make the turn into its pit box.")
  end
end

local function updateBoxExit(car, driver, vehicle, dt, pitOpen)
  car.boxExitElapsed = car.boxExitElapsed + dt
  local maneuver = teamPits.getBayManeuver(vehicle, car.bay, dt)
  if maneuver == "rejoined" then
    teamPits.dispatch(vehicle, car.pit, not pitOpen, car.pitPace)
    car.phase, car.limit = "PIT EXIT", car.pitPace
    car.approachHold, car.stoppingAtHold = not pitOpen, nil
  elseif maneuver == "failed" or car.boxExitElapsed >= 35 then
    park(car, driver, vehicle, "RETIRED", "The car could not pull clear of its pit box.")
  end
end

local function updateService(state, car, driver, vehicle, dt, pitOpen)
  local visit = car.visit
  visit.elapsed = visit.elapsed + dt
  if not teamPits.isParked(vehicle, car.bay) then
    if visit.elapsed >= 55 then park(car, driver, vehicle, "RETIRED", "The pit crew could not secure the car.") end
    return
  end

  if visit.repairPending then
    if visit.repaired == nil and visit.elapsed - visit.repairPending < 3.5 then return end
    if not visit.repaired then park(car, driver, vehicle, "RETIRED", "The pit crew could not complete repairs."); return end
    visit.repairPending, visit.repairSeconds = nil, 0
    car.repairs = car.repairs + 1
    vehicle:resetBrokenFlexMesh()
  end

  if visit.repairSeconds > 0 then
    visit.work = visit.work + dt
    if visit.work >= visit.repairSeconds then
      car.repairRequest = car.repairRequest + 1
      visit.repairPending = visit.elapsed
      teamPits.requestRepair(vehicle, car.token, car.repairRequest)
    end
    return
  end

  car.phase = "TIRE CHANGE"
  visit.tireWork = (visit.tireWork or 0) + dt
  if not visit.tirePending then
    if visit.tireWork < 5 then return end
    visit.tirePending = visit.elapsed
    commandTires(vehicle, car, "service")
    return
  end
  if visit.tiresChanged == nil and visit.elapsed - visit.tirePending < 3 then return end
  if visit.tiresChanged then
    car.tireChanges = car.tireChanges + 1
    car.tireWear, car.tireDamage = 0, false
  end

  car.plannedService, car.nextServiceAt = nil, state.timing.time + 70
  if state.timing.time >= state.expiresAt then
    park(car, driver, vehicle, "FINISHED")
  else
    car.phase, car.releaseAt, car.visit = "IN PITS", state.timing.time, nil
    if pitOpen and state.expiresAt - state.timing.time > latestDepartureSeconds then depart(car, vehicle) end
  end
end

local function beginInLap(state, car, driver, vehicle, retiring)
  car.phase, car.retiring, driver.active = "IN LAP", retiring, false
  car.returnStarted = state.timing.time
  local path = teamPits.getReturnPath(state.timing, car.pit, vehicle:getPosition(), vehicle:getDirectionVector())
  if path then enter(car, vehicle, path, returnPace, 0, true, retiring) end
end

local function updateTrack(state, car, driver, vehicle, pitOpen)
  local time = state.timing.time
  if car.phase == "IN LAP" then
    if teamPits.approaching(car.pit, vehicle) then
      enter(car, vehicle, car.pit.inbound, returnPace, 0, true, car.retiring)
    elseif time - car.returnStarted >= 155 then
      park(car, driver, vehicle, "RETIRED", "The car could not complete its return to the pits.")
    end
    return
  end

  local lastLap = driver.historicTimes[#driver.historicTimes]
  if lastLap and lastLap.endTime >= state.expiresAt then
    beginInLap(state, car, driver, vehicle, false)
    return
  end
  if not driver.waitingForRollingStart then
    local lapStarted = lastLap and lastLap.endTime or driver.startTime
    if car.lastExitAt and lapStarted >= car.lastExitAt then car.phase = "ON TRACK" end
  end

  if not pitOpen or time < car.nextServiceAt or not teamPits.approaching(car.pit, vehicle) then return end
  local work, severity = teamPits.getRepairSeconds(car.vehicleId, car.damage)
  if severity == "heavy" then
    beginInLap(state, car, driver, vehicle, true)
    return
  end

  local remaining = state.expiresAt - time
  local strategyStop = state.kind == "practice" and car.bestLapMs and car.plannedService
    and time >= car.plannedService and remaining >= 110
  local tireLimit = state.kind == "practice" and 0.33 or (car.bestLapMs and 0.60 or 0.80)
  local tireStop = car.tireWear >= tireLimit
  if car.tireDamage and (not work or work == 0) then work = 35 end
  if work and work > 0 or strategyStop or tireStop then
    enter(car, vehicle, car.pit.inbound, approachPace, work, false, false)
  end
end

local function updateCar(state, car, dt, pitOpen, recoveryPosition)
  if car.phase == "FINISHED" or car.phase == "DNS" or car.phase == "RETIRED" then return end
  local vehicle = car.vehicleId and getObjectByID(car.vehicleId)
  local driver = car.vehicleId and state.timing.states[car.vehicleId]
  if not driver then return end
  if not vehicle then
    driver.active = false
    car.phase, car.reason = "RETIRED", "The car is no longer on track."
    return
  end

  local time = state.timing.time
  local position, speed = vehicle:getPosition(), vehicle:getVelocity():length()
  if car.phase == "IN PITS" then
    if pitOpen and time >= car.releaseAt and state.expiresAt - time > latestDepartureSeconds then
      depart(car, vehicle)
    elseif time >= state.expiresAt then
      local parked = teamPits.isParked(vehicle, car.bay)
      local phase = car.firstExitAt and (parked and "FINISHED" or "RETIRED") or "DNS"
      park(car, driver, vehicle, phase, not parked and "The car was outside its pit box at the flag." or nil)
    end
    return
  end

  watchPit(state, car, driver, position, speed, dt, pitOpen)
  local travellingInPits = car.phase == "PIT ENTRY" or car.phase == "PIT EXIT"
  local stoppedInLane = travellingInPits and speed < stationarySpeed and teamPits.isInPitLane(vehicle, car.pit)
  local queued = stoppedInLane and teamPits.isQueuedInPit(vehicle, car.pit)
  local heldAtExit = false
  if car.phase == "PIT EXIT" then
    if not pitOpen and not car.crossedExit then
      heldAtExit = position:squaredDistance(car.pit.nodes[car.pit.hold].pos) <= 16 ^ 2
      if time >= state.expiresAt and heldAtExit then
        if speed <= stationarySpeed then
          park(car, driver, vehicle, car.firstExitAt and "RETIRED" or "DNS", "Held at the pit exit when time expired.")
        elseif not car.stoppingAtHold then
          car.stoppingAtHold = true
          hold(vehicle)
        end
      elseif not car.approachHold then
        teamPits.drive(vehicle, {car.pit.hold}, car.pitPace, {[car.pit.hold] = 0})
        car.approachHold = true
      end
    elseif car.approachHold and pitOpen then
      teamPits.drive(vehicle, car.pit.releaseRoute, car.pitPace)
      car.approachHold = nil
    end
    if car.crossedExit and position:squaredDistance(car.pit.nodes[car.pit.finish].pos) < 14 ^ 2 then
      drive(vehicle, state.track, nil, state.timing.lapCount, car.aggression)
      car.phase, car.limit, car.approachHold = "OUT LAP", nil, nil
    end
  elseif car.phase == "PIT ENTRY" then
    updateEntry(car, driver, vehicle, position, dt, recoveryPosition, queued)
  elseif car.phase == "PIT BOX ENTRY" then
    updateBoxEntry(state, car, driver, vehicle, dt)
  elseif car.phase == "PIT BOX EXIT" then
    updateBoxExit(car, driver, vehicle, dt, pitOpen)
  elseif car.phase == "REPAIR" or car.phase == "TIRE CHANGE" then
    updateService(state, car, driver, vehicle, dt, pitOpen)
  else
    updateTrack(state, car, driver, vehicle, pitOpen)
    if car.phase == "OUT LAP" or car.phase == "ON TRACK" or car.phase == "IN LAP" then
      local limit = car.phase == "IN LAP" and returnPace or nil
      if recoveryPosition and position:squaredDistance(recoveryPosition) < 110 ^ 2 then limit = 60 / 3.6 end
      setLimit(vehicle, car, limit)
    end
  end

  car.previous = position
  if (car.phase == "PIT ENTRY" or car.phase == "PIT EXIT") and stoppedInLane then
    if queued or heldAtExit then
      car.pitStall = nil
      return
    end
    car.pitStall = (car.pitStall or 0) + dt
    if car.pitStall >= pitStallSeconds then
      local phase = car.firstExitAt and "RETIRED" or "DNS"
      park(car, driver, vehicle, phase, "The car stalled on the pit road.")
    end
    return
  end

  car.pitStall = nil
  if car.phase == "OUT LAP" or car.phase == "ON TRACK" or car.phase == "IN LAP" or car.phase == "PIT EXIT" then
    if heldAtExit then return end
    car.stationary = speed < stationarySpeed and car.stationary + dt or 0
    if car.stationary >= 30 then park(car, driver, vehicle, "RETIRED", "The car could not continue.") end
  end
end

function M.start(playerRace, session, releaseAt)
  local pit = teamPits.getRoute()
  if not pit or not playerRace.path.config.closed then return nil end

  local detailedPath = {}
  for index, point in ipairs(playerRace.aiDetailedPath or {}) do detailedPath[index] = point end
  local route = trackRoute(pit, detailedPath)
  if not route then return nil end

  local sports = session.raceRules
  local pitRules = sports and sports.pit or {}
  local pitSpeedKph = pitRules.speedKph or pitLayout.speedLimitKph
  local state = {playerRace = playerRace, detailedPath = detailedPath, releaseAt = releaseAt,
    expiresAt = releaseAt + session.durationSeconds, kind = session.kind or "practice", track = route,
    pitRules = pitRules, pitSpeedKph = pitSpeedKph, trackLimitsEnabled = not sports or sports.trackLimits.enabled,
    cars = {}, byVehicle = {}, initSeconds = 0}
  for _, entry in ipairs(session.roster or rules.getRoster()) do
    if entry.id ~= "player" then
      local index = #state.cars
      local driverId = session.driver == 2 and entry.driver2Id or entry.driver1Id
      local aggression = driverId and (0.66 + career.traits(driverId, session.careerFamily).pace * 0.002)
        or (0.72 + index * 0.04)
      local teamPit = teamPits.getRoute(entry.id, index + 1)
      local bay = teamPit and teamPit.bay
      nextToken = nextToken + 1
      state.cars[index + 1] = {id = entry.id, name = session.driver == 2 and entry.driver2 or entry.driver1,
        carNumber = entry.carNumber, team = entry.team, model = entry.model, config = entry.config,
        phase = "IN PITS", releaseAt = releaseAt + index * 2,
        aggression = aggression, stationary = 0, completedLaps = 0, penalties = {}, invalid = {},
        garage = bay and bay.number or index + 1, bay = bay, pit = teamPit, token = nextToken,
        pitPace = teamPits.laneSpeedForLimit(pitSpeedKph),
        plannedService = releaseAt + math.min(120 + index * 20, session.durationSeconds * 0.45), nextServiceAt = 0,
        repairRequest = 0, tireWear = 0, pitStops = 0, tireChanges = 0, repairs = 0,
        pitOffences = {}, pitDeletions = {}, deleted = {}, nextDeletion = 1}
    end
  end
  spawnGrid(state)
  return state
end

function M.update(state, dt, pitOpen, recoveryPosition)
  if not state or dt <= 0 then return end
  if not state.timing then
    state.initSeconds = state.initSeconds + dt
    if state.initSeconds < 1 then return end
    startTiming(state)
    return
  end

  local nativeTime = state.playerRace.time
  local step = nativeTime - state.timing.time
  if step <= 0 then return end
  state.timing:onUpdate(step)
  trackLimits.update(state.limits, step, function(id, driver)
    local car = state.byVehicle[id]
    return driver.waitingForRollingStart or car.phase ~= "ON TRACK"
  end, function(id, driver, event, revision)
    reportLimits(state, id, driver, event, revision)
  end)
  for _, car in ipairs(state.cars) do
    updateCar(state, car, step, pitOpen, recoveryPosition)
  end
  for id, car in pairs(state.byVehicle) do collectTiming(state, car, state.timing.states[id]) end
end

local function monitoredCar(state, id, token)
  local car = state and state.byVehicle[id]
  if car and car.token == token then return car end
end

function M.onTireTelemetry(state, id, token, payload)
  local car = monitoredCar(state, id, token)
  if not car or type(payload) ~= "table" or payload.status ~= "active" or type(payload.tires) ~= "table" then return end
  local wear, damage = 0, false
  for _, tire in ipairs(payload.tires) do
    if type(tire.wear) == "number" then wear = math.max(wear, tire.wear) end
    damage = damage or tire.damaged == true
  end
  car.tireWear, car.tireDamage = wear, damage
end

function M.onTireService(state, id, token, success)
  local car = monitoredCar(state, id, token)
  if car and car.phase == "TIRE CHANGE" and car.visit.tirePending then car.visit.tiresChanged = success == true end
end

function M.onRepairTelemetry(state, id, token, payload)
  local car = monitoredCar(state, id, token)
  if car and type(payload) == "table" then car.damage = payload end
end

function M.onRepairComplete(state, id, token, request, success)
  local car = monitoredCar(state, id, token)
  if car and car.phase == "REPAIR" and car.repairRequest == request and car.visit.repairPending then
    car.visit.repaired = success == true
  end
end

local function isComplete(car)
  return car.phase == "FINISHED" or car.phase == "RETIRED" or car.phase == "DNS"
end

function M.hasFinished(state)
  if not state then return true end
  for _, car in ipairs(state.cars) do
    if not isComplete(car) then return false end
  end
  return true
end

function M.getReturnStatus(state)
  if not state then return nil end
  local parked, unavailable = 0, 0
  for _, car in ipairs(state.cars) do
    local vehicle = car.parked and car.vehicleId and getObjectByID(car.vehicleId)
    if vehicle and teamPits.isParked(vehicle, car.bay) then
      parked = parked + 1
    elseif isComplete(car) then
      unavailable = unavailable + 1
    end
  end
  return {parked = parked, unavailable = unavailable, total = #state.cars, remaining = #state.cars - parked - unavailable}
end

local function serviceStats(row, car)
  row.garage, row.pitStops, row.tireChanges, row.repairs, row.tireWear = car.garage, car.pitStops, car.tireChanges, car.repairs, car.tireWear
  if car.visit then
    row.pitStatus = car.phase
    if car.phase == "REPAIR" then row.pitRemainingSeconds = math.max(0, car.visit.repairSeconds - car.visit.work) end
    if car.phase == "TIRE CHANGE" then row.pitRemainingSeconds = math.max(0, 5 - (car.visit.tireWork or 0)) end
  end
  return row
end

function M.getResults(state, simulateRemaining)
  if not state then return nil end
  local results = {}
  for _, car in ipairs(state.cars) do
    local status = car.phase == "DNS" and "skipped" or (car.phase == "RETIRED" and "retired" or "finished")
    results[car.id] = serviceStats({status = status, reason = car.reason,
      bestLapMs = car.bestLapMs, bestLapSetMs = car.bestLapSetMs, elapsedMs = car.elapsedMs,
      completedLaps = car.completedLaps, penalties = car.penalties,
      simulateResult = simulateRemaining and not car.bestLapMs and not isComplete(car) or nil}, car)
  end
  return results
end

function M.getOrder(state)
  if not state then return nil end
  local order = {}
  for _, car in ipairs(state.cars) do
    order[#order + 1] = serviceStats({id = car.id, name = car.name, team = car.team, carNumber = car.carNumber,
      status = car.phase, vehicleId = car.vehicleId,
      bestLapMs = car.bestLapMs, bestLapSetMs = car.bestLapSetMs, completedLaps = car.completedLaps, penalties = car.penalties}, car)
  end
  table.sort(order, function(a, b)
    if a.bestLapMs ~= b.bestLapMs then return (a.bestLapMs or math.huge) < (b.bestLapMs or math.huge) end
    if a.bestLapSetMs ~= b.bestLapSetMs then return (a.bestLapSetMs or math.huge) < (b.bestLapSetMs or math.huge) end
    return a.carNumber < b.carNumber
  end)
  for index, car in ipairs(order) do
    if car.bestLapMs then car.position = index end
  end
  return order
end

function M.stop(state)
  if not state then return end
  if state.timing then state.timing:stopRace() end
  for _, car in ipairs(state.cars) do
    local vehicle = car.vehicleId and getObjectByID(car.vehicleId)
    if vehicle then
      teamPits.cancelBayManeuver(vehicle)
      commandTires(vehicle, car, "stop")
      teamPits.stopRepairMonitoring(vehicle, car.token)
      vehicle:delete()
    end
    car.vehicleId = nil
  end
end

return M
