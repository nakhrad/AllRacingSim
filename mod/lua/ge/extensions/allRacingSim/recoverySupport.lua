local M = {}

local pitLayout = require("/lua/ge/extensions/allRacingSim/pitLayout")
local raceAiPit = require("/lua/ge/extensions/allRacingSim/raceAiPit")

local up = vec3(0, 0, 1)
local depot = vec3(-341.7, 282.6, 25.0)
local courseSpeed = 72 / 3.6
local pitSpeed = 43 / 3.6
local sceneSpeed = 20 / 3.6
local stationRadius = 9
local sceneApproachDistance = 30

local function append(route, waypoints, first)
  for i = first or 1, #waypoints do
    if route[#route] ~= waypoints[i] then route[#route + 1] = waypoints[i] end
  end
end

local function roadPath(first, last)
  if first == last then return {first} end
  local path = map.getPath(first, last, 0.1, 200)
  if path and path[1] == first and path[#path] == last then return path end
end

local function circuit(race, nodes)
  local course = {}
  for _, point in ipairs(race.aiDetailedPath or {}) do
    if point.wp and nodes[point.wp] and course[#course] ~= point.wp then course[#course + 1] = point.wp end
  end
  if #course < 4 then return end

  local bridge = roadPath(course[#course], course[1])
  if not bridge then return end
  for i = 2, #bridge - 1 do course[#course + 1] = bridge[i] end
  if course[1] == course[#course] then course[#course] = nil end
  return course
end

local function project(nodes, route, position, heading)
  local best, bestIndex, bestDistance = math.huge
  for i, waypoint in ipairs(route) do
    local a = nodes[waypoint].pos
    local b = nodes[route[i % #route + 1]].pos
    local delta = b - a
    local length = delta:length()
    if length > 0.1 then
      local direction = delta / length
      local offset = math.max(0, math.min(length, (position - a):dot(direction)))
      local distance = position:squaredDistance(a + direction * offset)
      local score = distance + (heading and 25 * (1 - direction:dot(heading)) or 0)
      if heading and offset >= length - 0.1 then score = score + 0.1 end
      if score < best then best, bestIndex, bestDistance = score, i, distance end
    end
  end
  return bestIndex, bestDistance
end

local function appendCourse(route, course, first, last)
  local index = first
  while index ~= last do
    if route[#route] ~= course[index] then route[#route + 1] = course[index] end
    index = index % #course + 1
  end
  if route[#route] ~= course[last] then route[#route + 1] = course[last] end
end

local function ground(position)
  local ray = position + up * 2
  local distance = castRayStatic(ray, -up, 5)
  if distance and distance < 5 then return ray - up * (distance - 0.2) end
end

local function clear(position, clearance)
  for _, vehicle in ipairs(getAllVehicles()) do
    if position:squaredDistance(vehicle:getPosition()) < clearance ^ 2 then return false end
  end
  return true
end

local function selectScene(nodes, course, incident, crash)
  local best, scene, pullAside = math.huge
  local index, travelled = incident, 0
  while travelled < 75 do
    local previous = (index - 2) % #course + 1
    local nextIndex = index % #course + 1
    local node = nodes[course[index]]
    local incoming = node.pos - nodes[course[previous]].pos
    local outgoing = nodes[course[nextIndex]].pos - node.pos
    local segmentLength = incoming:length()
    local distance = node.pos:distance(crash)
    if distance >= 18 and distance < 65 and node.radius and node.radius >= 4 and segmentLength > 1 and outgoing:length() > 1 then
      local forward = incoming / segmentLength
      local straightness = forward:dot(outgoing:normalized())
      local side = up:cross(forward):normalized()
      local displacement = math.min(3, node.radius - 1.7)
      if (crash - node.pos):dot(side) > 0 then displacement = -displacement end
      local shoulder = node.pos + side * displacement
      local score = math.abs(distance - 28) + 35 * (1 - straightness)
      if straightness >= 0.75 and score < best and ground(shoulder) and clear(shoulder, 8) then
        best, scene, pullAside = score, index, displacement
      end
    end
    travelled = travelled + math.max(1, segmentLength)
    index = previous
  end
  return scene, pullAside
end

local function plan(pit, race, crash, bayName)
  local nodes = pit.nodes
  local course = circuit(race, nodes)
  if not course then return end
  local incident, distance = project(nodes, course, crash)
  if not incident or distance > 100 ^ 2 then return end
  local scene, pullAside = selectScene(nodes, course, incident, crash)
  if not scene then return end

  local pitStart = roadPath(bayName, pit.hold)
  local pitEnd = roadPath(pit.hold, bayName)
  if not pitStart or #pitStart < 2 or not pitEnd then return end

  local finish = nodes[pit.finish].pos
  local lastPitNode = nodes[pit.releaseRoute[#pit.releaseRoute - 1]].pos
  local merge, mergeDistance = project(nodes, course, finish, (finish - lastPitNode):normalized())
  if not merge or mergeDistance > 18 ^ 2 then return end

  local courseIndex = {}
  for index, waypoint in ipairs(course) do courseIndex[waypoint] = index end
  local turnIn, inboundIndex
  for index, waypoint in ipairs(pit.inbound) do
    if courseIndex[waypoint] then turnIn, inboundIndex = courseIndex[waypoint], index; break end
  end
  if not turnIn then return end

  local outbound, inbound = {}, {}
  append(outbound, pitStart)
  append(outbound, pit.releaseRoute)
  appendCourse(outbound, course, merge % #course + 1, scene)
  appendCourse(inbound, course, scene % #course + 1, turnIn)
  append(inbound, pit.inbound, inboundIndex)
  append(inbound, pit.holdRoute)
  append(inbound, pitEnd)
  return outbound, inbound, course[scene], pullAside
end

local function commandDrive(vehicle, path, speed)
  vehicle:queueLuaCommand("controller.setFreeze(false); electrics.set_lightbar_signal(1); electrics.set_warn_signal(true); ai.driveUsingPath(" .. serialize({
    wpTargetList = path, routeSpeed = speed, routeSpeedMode = "limit", wpSpeeds = {[path[#path]] = 0},
    avoidCars = "on", aggression = 0.43
  }) .. ")")
end

local function changeSpeed(vehicle, state, speed)
  if state.speed == speed then return end
  state.speed = speed
  vehicle:queueLuaCommand(string.format("ai.setSpeed(%.3f); ai.setSpeedMode('limit')", speed))
end

local function travelProfile(nodes, path, origin, timingGate, beforeSpeed, afterSpeed, approachDistance)
  local segments, position, pace = {}, origin, beforeSpeed
  for _, waypoint in ipairs(path) do
    local destination = nodes[waypoint].pos
    local delta = destination - position
    local length = delta:length()
    if length > 0.1 then
      segments[#segments + 1] = {position = position, direction = delta / length, length = length, pace = pace * 0.85}
    end
    if waypoint == timingGate then pace = afterSpeed end
    position = destination
  end

  local seconds, nearEnd = 0, 0
  for index = #segments, 1, -1 do
    local segment = segments[index]
    local slowMeters = math.max(0, math.min(segment.length, approachDistance - nearEnd))
    segment.secondsAfter = seconds
    segment.slowAt = segment.length - slowMeters
    seconds = seconds + segment.slowAt / segment.pace + slowMeters / sceneSpeed
    nearEnd = nearEnd + segment.length
  end
  return {segments = segments, cursor = 1, offset = 0, remainingSeconds = seconds}
end

local function measureTravel(profile, position)
  local bestDistance, bestIndex, bestOffset = math.huge
  local lookAhead = 65 + profile.offset
  for index = profile.cursor, #profile.segments do
    local segment = profile.segments[index]
    local offset = math.max(0, math.min(segment.length, (position - segment.position):dot(segment.direction)))
    local distance = position:squaredDistance(segment.position + segment.direction * offset)
    if distance < bestDistance then bestDistance, bestIndex, bestOffset = distance, index, offset end
    lookAhead = lookAhead - segment.length
    if lookAhead < 0 then break end
  end
  if not bestIndex or bestDistance > 20 ^ 2 then return end
  if bestIndex == profile.cursor then bestOffset = math.max(bestOffset, profile.offset) end

  local segment = profile.segments[bestIndex]
  local fast = math.max(0, segment.slowAt - bestOffset)
  local slow = segment.length - math.max(segment.slowAt, bestOffset)
  profile.cursor, profile.offset = bestIndex, bestOffset
  profile.remainingSeconds = segment.secondsAfter + fast / segment.pace + slow / sceneSpeed
end

function M.getVehicle(state)
  return state and state.id and getObjectByID(state.id)
end

function M.getRemainingSeconds(state)
  if state and (state.phase == "responding" or state.phase == "returning") then
    return math.max(1, state.travel.remainingSeconds)
  end
end

function M.getReturnSeconds(state)
  if not state or state.phase == "returned" or state.phase == "stalled" or state.phase == "stopped" then return 0 end
  return state.returnTravel.remainingSeconds
end

function M.start(crash, race)
  if not crash or not race or not race.path or not race.path.config or not race.path.config.closed then return end
  local pit = raceAiPit.getRoute()
  if not pit then return end
  local a, b = map.findClosestRoad(depot, 10)
  if not a or not b or not pit.nodes[a] or not pit.nodes[b] then return end
  local bayName = depot:squaredDistance(pit.nodes[a].pos) < depot:squaredDistance(pit.nodes[b].pos) and a or b
  local bay = pit.nodes[bayName].pos
  local position = ground(bay)
  if not position or not clear(position, 12) then return end
  local outbound, inbound, scene, pullAside = plan(pit, race, crash, bayName)
  if not outbound then return end

  local target = pit.nodes[scene].pos
  return {
    pit = pit, bay = bay, outbound = outbound, inbound = inbound, scene = target, pullAside = pullAside,
    phase = "responding", elapsed = 0, speed = pitSpeed, stationary = 0, pendingSpawn = true,
    travel = travelProfile(pit.nodes, outbound, bay, pit.exit, pitSpeed, courseSpeed, sceneApproachDistance),
    returnTravel = travelProfile(pit.nodes, inbound, target, pit.entry, courseSpeed, pitSpeed, 0)
  }
end

local function spawnTruck(state)
  local position = ground(state.bay)
  if not position or not clear(position, 12) then return end
  local heading = (state.pit.nodes[state.outbound[2]].pos - state.bay):normalized()
  local vehicle = core_vehicles.spawnNewVehicle("pickup", {
    config = "vehicles/pickup/d45_diesel_rollback_M.pc", pos = position, rot = quatFromDir(heading, up),
    vehicleName = "AllRacingSimRecoveryTruck", licenseText = "RECOVERY",
    autoEnterVehicle = false, canSpawnAnotherVehicleCheck = false
  })
  if not vehicle then return end
  vehicle.playerUsable = false
  vehicle:queueLuaCommand("ai.setMode('stop'); electrics.set_lightbar_signal(1); electrics.set_warn_signal(true)")
  state.id, state.previous = vehicle:getID(), position
  return vehicle
end

function M.sendBack(state)
  local vehicle = M.getVehicle(state)
  if not vehicle or state.phase ~= "on_scene" then return false end
  state.phase, state.speed, state.elapsed, state.stationary = "returning", courseSpeed, 0, 0
  state.previous = vehicle:getPosition()
  state.travel = state.returnTravel
  commandDrive(vehicle, state.inbound, courseSpeed)
  return true
end

function M.update(state, dt)
  if not state then return end
  if state.phase ~= "responding" and state.phase ~= "returning" then return state.phase end
  if dt <= 0 then return state.phase end
  local vehicle = M.getVehicle(state)
  if state.pendingSpawn then
    state.pendingSpawn = nil
    vehicle = spawnTruck(state)
  end
  if not vehicle then state.phase = "stalled"; return state.phase end

  state.elapsed = state.elapsed + dt
  if not state.launched then
    if vehicle:getWheelCount() > 1 then
      commandDrive(vehicle, state.outbound, pitSpeed)
      state.launched = true
    elseif state.elapsed > 5 then
      state.phase = "stalled"
    end
    return state.phase
  end

  local position, speed = vehicle:getPosition(), vehicle:getVelocity():length()
  measureTravel(state.travel, position)
  if state.phase == "responding" then
    if not state.pitExited and pitLayout.crossing(state.previous, position, pitLayout.exit) then
      state.pitExited = true
      changeSpeed(vehicle, state, courseSpeed)
    end
    local distance = position:squaredDistance(state.scene)
    if state.pitExited and distance <= sceneApproachDistance ^ 2 then
      changeSpeed(vehicle, state, sceneSpeed)
      if not state.shoulderCommand then
        state.shoulderCommand = true
        vehicle:queueLuaCommand(string.format("ai.laneChange(nil, 12, %.2f)", state.pullAside))
      end
      if distance <= stationRadius ^ 2 and speed < 0.75 then
        vehicle:queueLuaCommand("ai.setMode('stop')")
        state.phase = "on_scene"
      end
    end
  else
    if not state.pitEntered and pitLayout.crossing(state.previous, position, pitLayout.entry) then
      state.pitEntered = true
      changeSpeed(vehicle, state, pitSpeed)
    end
    if state.pitEntered and position:squaredDistance(state.bay) <= stationRadius ^ 2 and speed < 0.75 then
      vehicle:queueLuaCommand("ai.setMode('stop'); electrics.set_lightbar_signal(0); electrics.set_warn_signal(false)")
      state.phase = "returned"
    end
  end

  state.previous = position
  state.stationary = speed < 0.75 and state.stationary + dt or 0
  if state.stationary >= 20 and (state.phase == "responding" or state.phase == "returning") then
    vehicle:queueLuaCommand("ai.setMode('stop')")
    state.phase = "stalled"
  end
  return state.phase
end

function M.stop(state)
  local vehicle = M.getVehicle(state)
  if state then state.id, state.pendingSpawn, state.phase = nil, nil, "stopped" end
  if vehicle then vehicle:delete() end
end

return M
