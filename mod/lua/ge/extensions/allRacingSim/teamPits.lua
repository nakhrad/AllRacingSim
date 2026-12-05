local M = {}

local up = vec3(0, 0, 1)
local teamSlots = {kestrel = 3, alder = 2, mason = 1}
local bayDistances = {17, 34, 50}
local apronSide = 5.8
local approachPace = 8 / 3.6
local approach, split, entrance, brake, entry = "DR18_24", "DR18_26", "hr_pit_entry", "DR26_19", "DR26_21"
local hold, exit, merge, finish = "DR26_241", "DR30_161", "DR26_29", "DR31_4"
local laneSpeed = 47 / 3.6
local laneHalfWidth = 2.8
local mergeGap = 11
local queueGap = 18
local repairExtension = "allRacingSimRepairs"
local maneuvers = {}
local gridApproachDistance = 55
local gridApproachPace = 4.4
local gridParkingPace = 1.45

local function joinPath(path, part)
  for _, node in ipairs(part) do
    if path[#path] ~= node then path[#path + 1] = node end
  end
end

local function buildRoute(nodes, anchors)
  if not nodes[anchors[1]] then return nil end
  local route = {anchors[1]}
  for index = 2, #anchors do
    local first, last = anchors[index - 1], anchors[index]
    if not nodes[last] then return nil end
    if first ~= last then
      local path = map.getPath(first, last, 0.1, 200)
      if not path or #path < 2 or path[1] ~= first or path[#path] ~= last then return nil end
      joinPath(route, path)
    end
  end
  return route
end

local function getNodes()
  local data = map.getMap()
  return data and data.nodes
end

local function pavedPosition(point)
  local raised = point + up * 2
  local ground = castRayStatic(raised, -up, 5)
  if ground and ground < 5 and math.abs(ground - 2) <= 0.55 then
    return raised - up * (ground - 0.2)
  end
end

local function makeBay(nodes, stop, path, distance)
  local center = nodes[stop].pos
  local heading = (nodes[path[2]].pos - center):normalized()
  local position = pavedPosition(center) or center + up * 0.2
  local mergePoint
  if distance then
    local laneStart = nodes.hr_pit.pos
    heading = (center - laneStart):normalized()
    center = laneStart + heading * distance
    -- These outdoor stalls sit on the stock apron before the garage fronts and their props.
    local left = up:cross(heading):normalized()
    position = pavedPosition(center + left * apronSide)
    mergePoint = pavedPosition(center + heading * 13)
    if not position or not mergePoint then return nil end
  end
  return {
    center = center,
    position = position,
    rotation = quatFromDir(heading, up),
    heading = heading,
    left = up:cross(heading):normalized(),
    merge = mergePoint,
    offLane = mergePoint ~= nil,
    stop = stop
  }
end

local function buildLane(nodes, path)
  local segments, previous, progress = {}, nil, 0
  for _, waypoint in ipairs(path) do
    local position = nodes[waypoint].pos
    if previous then
      local delta = position - previous
      local length = delta:length()
      if length > 0.01 then
        segments[#segments + 1] = {origin = previous, direction = delta / length, length = length, progress = progress}
        progress = progress + length
      end
    end
    if waypoint == merge then break end
    if previous or waypoint == entrance then previous = position end
  end
  return segments
end

function M.getBay(teamId, index)
  local route = M.getRoute(teamId, index)
  return route and route.bay
end

function M.getRoute(teamId, index)
  local nodes = getNodes()
  if not nodes then return nil end
  local slot = teamId ~= "player" and (teamSlots[teamId] or index)
  local distance = bayDistances[slot]
  local stop = distance and "DR26_23" or "hr_pit"
  local inbound = buildRoute(nodes, {approach, split, entrance, brake, entry, stop})
  local holdRoute = buildRoute(nodes, {stop, hold})
  local releaseRoute = buildRoute(nodes, {hold, exit, "DR26_27", merge, finish})
  if not inbound or not holdRoute or #holdRoute < 2 or not releaseRoute then return nil end
  local bay = makeBay(nodes, stop, holdRoute, distance)
  if not bay then return nil end
  bay.number = distance and slot or nil

  local outbound, full, returnRoute = {}, {}, {}
  joinPath(outbound, holdRoute)
  joinPath(outbound, releaseRoute)
  joinPath(full, inbound)
  joinPath(full, outbound)
  joinPath(returnRoute, inbound)
  joinPath(returnRoute, holdRoute)
  return {
    approach = approach, split = split, entry = entry, brake = brake,
    box = stop, stop = stop, hold = hold, exit = exit, merge = merge, finish = finish,
    inbound = inbound, outbound = outbound, full = full, returnRoute = returnRoute,
    holdRoute = holdRoute, releaseRoute = releaseRoute, nodes = nodes,
    bay = bay, lane = buildLane(nodes, full)
  }
end

function M.drive(vehicle, path, limit, profile)
  vehicle:queueLuaCommand("controller.setFreeze(false); ai.driveUsingPath(" .. serialize({
    wpTargetList = path,
    routeSpeed = limit,
    routeSpeedMode = "limit",
    wpSpeeds = profile,
    aggression = 0.48,
    avoidCars = "on"
  }) .. ")")
end

function M.hold(vehicle)
  vehicle:queueLuaCommand("ai.setMode('stop')")
end

function M.laneSpeedForLimit(limit)
  return limit and math.min(laneSpeed, (limit - 3) / 3.6) or laneSpeed
end

function M.dispatch(vehicle, route, closedExit, speed)
  speed = speed or laneSpeed
  if closedExit then
    M.drive(vehicle, route.holdRoute, speed, {[route.hold] = 0})
    return "approach_hold"
  end
  M.drive(vehicle, route.outbound, speed)
  return "outbound"
end

local function bayOffset(position, bay)
  local delta = position - bay.center
  return delta:dot(bay.heading), delta:dot(bay.left)
end

function M.getBayApproachSpeed(vehicle, bay)
  if not vehicle or not bay or not bay.offLane then return nil end
  local along, side = bayOffset(vehicle:getPosition(), bay)
  if along > -47 and along < 1 and math.abs(side) < 7 then return approachPace end
end

local function occupied(vehicle, point, radius)
  local current = vehicle:getID()
  for _, other in ipairs(getAllVehicles()) do
    if other:getID() ~= current and other:getPosition():squaredDistance(point) < radius ^ 2 then return true end
  end
  return false
end

local function laneProgress(route, position)
  local nearest, progress = laneHalfWidth ^ 2, nil
  for _, segment in ipairs(route.lane) do
    local offset = (position - segment.origin):dot(segment.direction)
    local along = math.max(0, math.min(segment.length, offset))
    local distance = position:squaredDistance(segment.origin + segment.direction * along)
    if distance < nearest then nearest, progress = distance, segment.progress + along end
  end
  return progress
end

local function vehicleLaneProgress(vehicle, route)
  local position = vehicle:getPosition()
  local halfLength = vehicle:getDirectionVector() * 2
  return laneProgress(route, position) or laneProgress(route, position + halfLength) or laneProgress(route, position - halfLength)
end

function M.isInPitLane(vehicle, route)
  return vehicle ~= nil and route ~= nil and vehicleLaneProgress(vehicle, route) ~= nil
end

function M.isQueuedInPit(vehicle, route)
  if not vehicle or not route then return false end
  local progress = vehicleLaneProgress(vehicle, route)
  if not progress then return false end
  local id = vehicle:getID()
  for _, other in ipairs(getAllVehicles()) do
    if other:getID() ~= id and other:getVelocity():squaredLength() < 1.5 ^ 2 then
      local ahead = vehicleLaneProgress(other, route)
      if ahead and ahead > progress and ahead - progress <= queueGap then return true end
    end
  end
  return false
end

function M.canEnterBay(vehicle, bay)
  if not vehicle or not bay or not bay.offLane then return false end
  local along, side = bayOffset(vehicle:getPosition(), bay)
  return along >= -18 and along <= -9 and math.abs(side) < 3.7
    and vehicle:getVelocity():length() <= 3.45
    and vehicle:getDirectionVector():dot(bay.heading) >= 0.7
    and not occupied(vehicle, bay.position, 4)
end

local function stopManeuver(vehicle, brake)
  vehicle:queueLuaCommand(brake and "ai.scriptStop(true, true); ai.setMode('stop')" or "ai.scriptStop(false, true)")
end

function M.cancelBayManeuver(vehicle)
  local id = type(vehicle) == "number" and vehicle or vehicle and vehicle:getID()
  if not id or not maneuvers[id] then return end
  maneuvers[id] = nil
  local object = type(vehicle) == "number" and getObjectByID(id) or vehicle
  if object then stopManeuver(object, true) end
end

function M.getGridApproachSpeed(distance)
  if distance > gridApproachDistance then
    return math.sqrt(gridApproachPace ^ 2 + 2 * 1.6 * (distance - gridApproachDistance))
  end
  return math.min(gridApproachPace, math.max(0.85, distance * 0.35))
end

local function startManeuver(vehicle, bay, target, phase)
  local origin = vehicle:getPosition()
  local advance, shift = (target - origin):dot(bay.heading), (target - origin):dot(bay.left)
  local grid = phase == "grid"
  local alignDistance, slope, initialSpeed = advance, 0, 0
  if grid then
    if advance < 2.5 or advance > gridApproachDistance or math.abs(shift) > math.min(8, advance * 0.28) then return false end
    local direction = vehicle:getDirectionVector()
    local facing = direction:dot(bay.heading)
    initialSpeed = vehicle:getVelocity():length()
    if facing < 0.89 or initialSpeed > gridApproachPace + 1.3 then return false end
    slope = math.max(-0.3, math.min(0.3, direction:dot(bay.left) / facing))
    -- Complete the lane change before the box so the car can brake in a straight line.
    alignDistance = math.min(advance, math.max(advance * 0.7, math.abs(shift) * 3.5))
  elseif advance < 6 or advance > 23 then
    return false
  end
  local steps = math.ceil(advance / 1.35)
  local path, previous, time = {}, origin, 0
  for i = 0, steps + 2 do
    local ratio = i / steps
    local progress = math.min(1, ratio)
    local distance = advance * ratio
    local align = math.min(1, distance / alignDistance)
    local turn = align * align * (3 - 2 * align)
    local side = shift * turn + slope * alignDistance * align * (1 - align) ^ 2
    local point = origin + bay.heading * distance + bay.left * side
    point.z = origin.z + (target.z - origin.z) * progress
    if i > 0 then
      local speed = phase == "entering" and progress >= 0.72 and 1.35 or 2.35
      if grid then
        local midpoint = advance * (i - 0.5) / steps
        local accelerating = math.sqrt(math.max(gridParkingPace, initialSpeed) ^ 2 + 1.5 * midpoint)
        local braking = math.sqrt(gridParkingPace ^ 2 + 1.6 * math.max(0, advance - midpoint - 8))
        speed = math.min(gridApproachPace, accelerating, braking)
      end
      time = time + previous:distance(point) / speed
    end
    path[#path + 1] = {x = point.x, y = point.y, z = point.z, t = time}
    previous = point
  end

  -- ScriptAI follows the wheelbase's front reference point, so translate each sample along its tangent.
  -- Timestamped points and neverReset keep the live vehicle's position and damaged state intact.
  local command = "local path = " .. serialize(path) .. [[;
    local front, origin = obj:getFrontPosition(), obj:getPosition()
    local length = (front - origin):dot(obj:getDirectionVector())
    local height = front.z - origin.z
    for i = 1, #path do
      local a, b = path[math.max(1, i - 1)], path[math.min(#path, i + 1)]
      path[i].tx, path[i].ty = b.x - a.x, b.y - a.y
    end
    for _, point in ipairs(path) do
      local length2 = math.sqrt(point.tx ^ 2 + point.ty ^ 2)
      point.x, point.y = point.x + point.tx / length2 * length, point.y + point.ty / length2 * length
      point.z = point.z + height
      point.tx, point.ty = nil, nil
    end
    path[1].x, path[1].y, path[1].z = front.x, front.y, front.z
    controller.setFreeze(0)
    ai.startFollowing({path = path}, nil, 0, 'neverReset')
  ]]
  maneuvers[vehicle:getID()] = {phase = phase, elapsed = 0, maximum = time + 8}
  vehicle:queueLuaCommand(command)
  return true
end

function M.enterGridSlot(vehicle, slot)
  return startManeuver(vehicle, slot, slot.position, "grid")
end

function M.isParked(vehicle, bay)
  if not vehicle or not bay then return false end
  local position = vehicle:getPosition()
  local delta = position - bay.position
  return math.abs(delta.z) <= 1.5 and math.abs(delta:dot(bay.heading)) <= 2.1
    and math.abs(delta:dot(bay.left)) <= 0.85 and vehicle:getVelocity():length() <= 0.65
    and vehicle:getDirectionVector():dot(bay.heading) >= 0.86
end

function M.enterBay(vehicle, bay)
  return M.canEnterBay(vehicle, bay) and startManeuver(vehicle, bay, bay.position, "entering")
end

function M.leaveBay(vehicle, bay)
  if not bay or not bay.offLane or not M.isParked(vehicle, bay) then return false end
  local id = vehicle:getID()
  for _, other in ipairs(getAllVehicles()) do
    if other:getID() ~= id then
      local offset = other:getPosition() - bay.merge
      if math.abs(offset.z) < 2.5 and math.abs(offset:dot(bay.heading)) < mergeGap
          and math.abs(offset:dot(bay.left)) < laneHalfWidth then return false end
    end
  end
  return startManeuver(vehicle, bay, bay.merge, "leaving")
end

function M.clearPitLane(vehicle, route)
  if not M.isInPitLane(vehicle, route) then return end
  local id, bay = vehicle:getID(), route.bay
  M.cancelBayManeuver(vehicle)
  M.hold(vehicle)
  -- Marshal recovery is a last resort. Keep the measured result and leave the travel lane clear.
  if bay and bay.offLane and not occupied(vehicle, bay.position, 5) then
    spawn.safeTeleport(vehicle, bay.position, bay.rotation, false, nil, false, true, false)
    local pose = spawn.takeLastSafeTeleportPose(id)
    if pose then
      local position = vec3(pose.x, pose.y, pose.z)
      if position:squaredDistance(bay.position) <= 3 ^ 2 and not laneProgress(route, position) then return "cleared" end
    end
  end
  local remaining = getObjectByID(id)
  if remaining then remaining:delete() end
  return "removed"
end

function M.getBayManeuver(vehicle, bay, dt)
  if not vehicle or not bay then return nil end
  local movement = maneuvers[vehicle:getID()]
  if not movement then return nil end
  if movement.phase ~= "entering" and movement.phase ~= "leaving" then return movement.phase end

  local position, heading = vehicle:getPosition(), vehicle:getDirectionVector()
  local along, side = bayOffset(position, bay)
  movement.elapsed = movement.elapsed + math.max(0, dt or 0)
  if movement.phase == "entering" then
    if not movement.braking and along >= -1.4 and math.abs(side - apronSide) <= 0.85
        and heading:dot(bay.heading) >= 0.86 then
      movement.braking = true
      stopManeuver(vehicle, true)
    end
    if movement.braking and M.isParked(vehicle, bay) then
      movement.phase = "parked"
      return movement.phase
    end
  elseif along >= 11.3 and math.abs(side) <= 1.1 and heading:dot(bay.heading) >= 0.9 then
    movement.phase = "rejoined"
    stopManeuver(vehicle, false)
    return movement.phase
  end

  if side > apronSide + 1 or side < -4.3 or movement.elapsed >= movement.maximum
      or not movement.braking and occupied(vehicle, position + heading * 4, 2.7) then
    movement.phase = "failed"
    stopManeuver(vehicle, true)
  end
  return movement.phase
end

function M.approaching(route, vehicle)
  local nodes = route.nodes
  local origin = nodes[route.approach].pos
  local forward = (nodes[route.split].pos - origin):normalized()
  local delta = vehicle:getPosition() - origin
  local along = delta:dot(forward)
  return along >= -76 and along <= -8 and (delta - forward * along):squaredLength() <= 20 ^ 2
    and vehicle:getDirectionVector():dot(forward) > 0.1
end

function M.getReturnPath(race, route, position, heading)
  local nodes, track = route.nodes, {}
  for _, point in ipairs(race.aiDetailedPath or {}) do
    if point.wp and nodes[point.wp] and point.wp ~= track[#track] then track[#track + 1] = point.wp end
  end
  if track[1] == track[#track] then track[#track] = nil end
  if #track < 4 then return nil end

  local best, first = math.huge, nil
  for index = 1, #track do
    local nextIndex = index % #track + 1
    local origin = nodes[track[index]].pos
    local delta = nodes[track[nextIndex]].pos - origin
    local length = delta:length()
    if length > 0.1 then
      local forward = delta / length
      local along = math.max(0, math.min(length, (position - origin):dot(forward)))
      local score = position:squaredDistance(origin + forward * along) + 30 * (1 - heading:dot(forward))
      if along > length - 0.1 then score = score + 0.1 end
      if score < best then best, first = score, nextIndex end
    end
  end
  if not first or best > 24 ^ 2 then return nil end

  local path = {}
  for offset = 0, #track - 1 do
    local id = track[(first + offset - 1) % #track + 1]
    path[#path + 1] = id
    if id == route.approach then
      joinPath(path, route.inbound)
      return path
    end
  end
end

function M.getRepairSeconds(vehicleId, report)
  local object = map.objects and map.objects[vehicleId]
  report = report or {}
  local damage = math.max(report.damage or 0, object and object.damage or 0)
  if report.critical or damage >= 50000 then return nil, "heavy" end
  if (report.damagedWheels or 0) > 0 or damage >= 10000 then return 35, "moderate" end
  if damage >= 750 then return 12, "light" end
  return 0
end

local function repairCommand(vehicle, token, action, request)
  vehicle:queueLuaCommand(string.format("if %s then %s.%s(%d, %d) end",
    repairExtension, repairExtension, action, token, request or 0))
end

function M.startRepairMonitoring(vehicle, token)
  vehicle:queueLuaCommand(string.format("extensions.load('%s')", repairExtension))
  repairCommand(vehicle, token, "start")
end

function M.requestRepair(vehicle, token, request)
  repairCommand(vehicle, token, "repair", request)
end

function M.stopRepairMonitoring(vehicle, token)
  repairCommand(vehicle, token, "stop")
end

M.laneSpeed = laneSpeed

return M
