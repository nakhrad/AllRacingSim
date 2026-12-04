local M = {}

local pitLayout = require("/lua/ge/extensions/allRacingSim/pitLayout")
local stockModel = "etkc"
local stockConfig = "vehicles/etkc/kc6x_360_A.pc"
local bayNode = "DR30_15"
local loopNode = "DR25_1"
local up = vec3(0, 0, 1)
local active

local function circuit(race)
  local nodes = {}
  for _, point in ipairs(race.aiDetailedPath or {}) do
    local previous = nodes[#nodes]
    if point.wp and point.pos and (not previous or (previous.wp ~= point.wp and previous.pos:squaredDistance(point.pos) > 0.01)) then
      nodes[#nodes + 1] = point
    end
  end
  if #nodes > 1 and nodes[1].wp == nodes[#nodes].wp then nodes[#nodes] = nil end
  return nodes
end

local function project(nodes, vehicle)
  local position, direction = vehicle:getPosition(), vehicle:getDirectionVector()
  local bestScore, bestIndex, bestDistance = math.huge
  for i, node in ipairs(nodes) do
    local delta = nodes[i % #nodes + 1].pos - node.pos
    local length = delta:length()
    if length > 0.1 then
      local heading = delta / length
      local offset = math.max(0, math.min(length, (position - node.pos):dot(heading)))
      local distance = (node.pos + heading * offset):squaredDistance(position)
      local score = distance + 4 * (1 - direction:dot(heading))
      if score < bestScore then
        bestScore, bestIndex, bestDistance = score, i, distance
      end
    end
  end
  return bestIndex, bestDistance
end

local function join(path, part)
  for _, node in ipairs(part) do
    if path[#path] ~= node then path[#path + 1] = node end
  end
end

local function bayRoutes(pit)
  local nodes = pit.nodes
  if not nodes[bayNode] or not nodes[loopNode] then return end
  local approach = map.getPath(pit.hold, bayNode, 0.1, 200)
  local loop = map.getPath(bayNode, loopNode, 0.1, 200)
  local exit = map.getPath(loopNode, pit.exit, 0.1, 200)
  if not approach or not loop or not exit or approach[#approach] ~= bayNode
      or loop[#loop] ~= loopNode or exit[#exit] ~= pit.exit then return end

  local outbound, inbound = {}, {}
  join(outbound, loop)
  join(outbound, exit)
  local pastExit = false
  for _, waypoint in ipairs(pit.releaseRoute) do
    if pastExit then outbound[#outbound + 1] = waypoint end
    if waypoint == pit.exit then pastExit = true end
  end
  if outbound[#outbound] ~= pit.finish then return end

  join(inbound, pit.inbound)
  join(inbound, pit.holdRoute)
  join(inbound, approach)
  return inbound, outbound
end

local function clearOfField(race, position)
  for _, id in ipairs(race.vehIds) do
    local vehicle = getObjectByID(id)
    if vehicle and position:squaredDistance(vehicle:getPosition()) < 10 ^ 2 then return false end
  end
  return true
end

local function makeRoute(nodes, startIndex)
  local route = {}
  for offset = 0, #nodes - 1 do
    route[#route + 1] = nodes[(startIndex + offset - 1) % #nodes + 1].wp
  end
  route[#route + 1] = route[1]
  return route
end

function M.getVehicle()
  if active then return getObjectByID(active.id) end
end

function M.getPhase()
  return active and active.phase
end

function M.hasReturned()
  return active and active.returned == true
end

function M.stop()
  local vehicle = M.getVehicle()
  active = nil
  if vehicle then vehicle:delete() end
end

local function drive(vehicle, route, limit, waypointSpeeds, laps, lights)
  local options = {wpTargetList = route, wpSpeeds = waypointSpeeds, noOfLaps = laps,
    routeSpeed = limit, routeSpeedMode = "limit", avoidCars = "on", aggression = 0.5}
  vehicle:queueLuaCommand("controller.setFreeze(false); electrics.set_warn_signal(" .. tostring(lights)
    .. "); ai.driveUsingPath(" .. serialize(options) .. ")")
end

local function configuredVehicle(settings)
  local model, config = settings.model, settings.config
  if not model and not config then return stockModel, stockConfig end
  if type(model) ~= "string" or not model:match("^[%w_.%-]+$") or type(config) ~= "string" then return end
  local prefix = "vehicles/" .. model .. "/"
  if config:sub(1, #prefix) ~= prefix or config:find("//", 1, true) or config:find("\\", 1, true)
      or not config:match("%.[pP][cC]$") then return end
  for part in config:gmatch("[^/]+") do if part == "." or part == ".." then return end end
  if FS:fileExists(config) then return model, config end
end

local function speedOrDefault(speed, default)
  return type(speed) == "number" and speed > 0 and speed < math.huge and speed or default
end

function M.start(race, pit, settings)
  local current = M.getVehicle()
  if current then return current:getID() end
  M.stop()
  if not pit or not race.path or not race.path.config.closed then return end
  settings = settings or {}
  local model, config = configuredVehicle(settings)
  if not model then return end

  local nodes = circuit(race)
  local inbound, outbound = bayRoutes(pit)
  if #nodes < 4 or not inbound then return end
  local bay = pit.nodes[bayNode].pos
  if not clearOfField(race, bay) then return end

  local heading = (pit.nodes[outbound[2]].pos - bay):normalized()
  local rayStart = bay + up * 2
  local ground = castRayStatic(rayStart, -up, 5)
  if not ground or ground >= 5 then return end

  local vehicle = core_vehicles.spawnNewVehicle(model, {
    config = config,
    pos = rayStart - up * (ground - 0.2),
    rot = quatFromDir(heading, up),
    paint = model == stockModel and config == stockConfig
      and createVehiclePaint({x = 1, y = 0.42, z = 0.03, w = 1}, {0.1, 0.6, 0.4, 0.2}) or nil,
    vehicleName = "AllRacingSimSafetyCar",
    licenseText = "SAFETY",
    autoEnterVehicle = false,
    canSpawnAnotherVehicleCheck = false,
  })
  if not vehicle then return end
  vehicle.playerUsable = false
  vehicle:queueLuaCommand("ai.setMode('stop'); electrics.set_warn_signal(false)")
  local pitKph = math.min(47, math.max(1, speedOrDefault(settings.pitSpeedKph, 50) - 3))
  active = {id = vehicle:getID(), nodes = nodes, pit = pit, bay = bay, heading = heading,
    inbound = inbound, outbound = outbound, phase = "standby", stationary = 0,
    pace = speedOrDefault(settings.speedKph, 70) / 3.6, pitPace = pitKph / 3.6, bayPace = math.min(12, pitKph) / 3.6}
  return active.id
end

function M.drawBay(playerPosition)
  if not active or playerPosition:squaredDistance(active.bay) > 125 ^ 2 then return end
  local center = active.bay + up * 0.1
  local halfLength = active.heading * 3
  local halfWidth = up:cross(active.heading):normalized() * 1.4
  local a, b = center + halfLength + halfWidth, center + halfLength - halfWidth
  local c, d = center - halfLength - halfWidth, center - halfLength + halfWidth
  local color = ColorF(1, 0.64, 0.12, 0.9)
  debugDrawer:drawLine(a, b, color)
  debugDrawer:drawLine(b, c, color)
  debugDrawer:drawLine(c, d, color)
  debugDrawer:drawLine(d, a, color)
  debugDrawer:drawTextAdvanced(center + up * 1.2, "SAFETY CAR", ColorF(1, 1, 1, 1), true, false, ColorI(58, 34, 12, 230))
end

function M.releaseTravelSeconds()
  if not active then return 0 end
  local distance, sharpTurn = 0, true
  local nodes = active.pit.nodes
  for i = 2, #active.outbound do
    local waypoint = active.outbound[i]
    distance = distance + nodes[waypoint].pos:distance(nodes[active.outbound[i - 1]].pos)
      / (sharpTurn and active.bayPace or active.pitPace)
    if waypoint == active.pit.exit then sharpTurn = false end
    if waypoint == active.pit.merge then break end
  end
  return distance + 2
end

function M.deploy()
  local vehicle = M.getVehicle()
  if not vehicle or active.phase ~= "standby" then return false end
  local speeds = {[bayNode] = active.bayPace, [loopNode] = active.bayPace, [active.pit.exit] = active.bayPace}
  drive(vehicle, active.outbound, active.pitPace, speeds, nil, true)
  active.phase = "departing"
  active.previous = vehicle:getPosition()
  active.stationary, active.returned, active.crossedExit = 0, false, false
  return true
end

function M.callIn()
  local vehicle = M.getVehicle()
  if not vehicle then return false end
  if active.phase == "returning" then return true end
  if active.phase ~= "track" then return false end

  local nodes, pit = active.nodes, active.pit
  local current = project(nodes, vehicle)
  local courseIndex = {}
  for i, node in ipairs(nodes) do courseIndex[node.wp] = i end
  local departure, firstInbound
  for i, waypoint in ipairs(active.inbound) do
    if courseIndex[waypoint] then
      departure, firstInbound = courseIndex[waypoint], i
      break
    end
  end
  if not current or not departure then return false end

  local path = {}
  local index = current % #nodes + 1
  while index ~= departure do
    path[#path + 1] = nodes[index].wp
    index = index % #nodes + 1
  end
  local speeds, slowing = {}, false
  for i = firstInbound, #active.inbound do
    local waypoint = active.inbound[i]
    path[#path + 1] = waypoint
    if waypoint == pit.brake then slowing = true end
    if slowing then speeds[waypoint] = active.pitPace end
  end
  if not slowing then return false end
  speeds[pit.hold] = active.bayPace
  speeds[bayNode] = 0

  drive(vehicle, path, active.pace, speeds, nil, false)
  active.phase = "returning"
  active.previous = vehicle:getPosition()
  active.stationary = 0
  return true
end

function M.update(dt)
  local vehicle = M.getVehicle()
  if not vehicle then
    active = nil
    return nil
  end
  if not dt or dt <= 0 or active.phase == "standby" then return active.id end
  local pit = active.pit
  local position, speed = vehicle:getPosition(), vehicle:getVelocity():length()
  local previous = active.previous
  active.previous = position

  if active.phase == "departing" then
    active.crossedExit = active.crossedExit or pitLayout.crossing(previous, position, pitLayout.exit) ~= nil
    if active.crossedExit and position:squaredDistance(pit.nodes[pit.finish].pos) < 18 ^ 2 then
      local index, distance = project(active.nodes, vehicle)
      if index and distance < 7 ^ 2 then
        drive(vehicle, makeRoute(active.nodes, index % #active.nodes + 1), active.pace, nil, 32, true)
        active.phase = "track"
      end
    end
  elseif active.phase == "returning" then
    if not active.returned and pitLayout.crossing(previous, position, pitLayout.entry) then
      vehicle:queueLuaCommand(string.format("ai.setSpeed(%.3f); ai.setSpeedMode('limit')", active.pitPace))
      active.returned = true
    end
    if active.returned and position:squaredDistance(active.bay) < 4 ^ 2 and speed < 0.7 then
      vehicle:queueLuaCommand("ai.setMode('stop')")
      active.phase = "standby"
      return active.id, "returned"
    end
  end

  active.stationary = speed < 1 and active.stationary + dt or 0
  if active.stationary >= 15 then
    local result = active.returned and "returned" or "stalled"
    M.stop()
    return nil, result
  end
  return active.id
end

return M
