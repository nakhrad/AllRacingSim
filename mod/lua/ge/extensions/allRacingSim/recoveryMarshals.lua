local M = {}

local crewShape = "/levels/italy/art/shapes/buildings/human_scale_190.dae"
local down = vec3(0, 0, -1)
local searchOffsets = {3.5, 5, 7, 9, 12, 15}

local function levelHeading(direction)
  if direction then
    local flat = vec3(direction.x, direction.y, 0)
    if flat:squaredLength() > 0.01 then return flat:normalized() end
  end
  return vec3(0, 1, 0)
end

local function groundHeight(point)
  local ray = vec3(point.x, point.y, point.z + 1.25)
  local distance = castRayStatic(ray, down, 3.5)
  if distance and distance < 3.5 then return ray.z - distance end
end

local function checkPosition(point, tangent, normal, nodes)
  local height = groundHeight(point)
  if not height then return end
  local position = vec3(point.x, point.y, height + 0.02)
  local a, b, distance = map.findClosestRoad(position, 24)
  -- Leave clearance beyond the wider end of the nearest road segment.
  if a and distance < math.max(nodes[a].radius, nodes[b].radius) + 1.1 then return end

  for _, vehicle in pairs(map.objects) do
    if vehicle.pos and vehicle.pos:squaredDistance(position) < 2.4 ^ 2 then return end
  end

  -- Make sure the figure is supported across both feet. Avoid narrow walls and steep banks.
  for _, offset in ipairs({tangent * 0.45, -tangent * 0.45, normal * 0.45, -normal * 0.45}) do
    local neighbor = groundHeight(point + offset)
    if not neighbor or math.abs(height - neighbor) > 0.25 then return end
  end
  return position
end

local function findPositions(position, direction, nodes)
  local a, b = map.findClosestRoad(position, 24)
  local heading = levelHeading(a and nodes[b].pos - nodes[a].pos or direction)
  local side = vec3(-heading.y, heading.x, 0)
  if a and (position - nodes[a].pos):dot(side) < 0 then side = -side end

  local fallback
  for _, distance in ipairs(searchOffsets) do
    for sign = 1, -1, -2 do
      local center = position + side * (distance * sign)
      local ahead = checkPosition(center + heading * 1.2, heading, side, nodes)
      local behind = checkPosition(center - heading * 1.2, heading, side, nodes)
      if ahead and behind then return {ahead, behind} end
      fallback = fallback or ahead or behind
    end
  end
  return fallback and {fallback} or nil
end

local function placeMarshal(group, position, incident)
  local marshal = createObject("TSStatic")
  marshal.canSave = false
  marshal:setField("shapeName", 0, crewShape)
  marshal:setField("collisionType", 0, "None")
  marshal:setField("decalType", 0, "None")
  -- The mesh faces local -Y.
  local rotation = quatFromDir(levelHeading(position - incident)):toTorqueQuat()
  marshal:setField("rotation", 0, string.format("%g %g %g %g", rotation.x, rotation.y, rotation.z, rotation.w))
  marshal:setPosition(position)
  marshal:registerObject(Sim.getUniqueName("AllRacingSimRecoveryMarshal"))
  group:addObject(marshal)
end

function M.show(position, direction)
  if not position or not scenetree.MissionGroup or not FS:fileExists(crewShape) then return end
  local mapData = map.getMap()
  if not mapData or not mapData.nodes or not next(mapData.nodes) then return end
  local positions = findPositions(position, direction, mapData.nodes)
  if not positions then return end

  local group = createObject("SimGroup")
  group.canSave = false
  group:registerObject(Sim.getUniqueName("AllRacingSimRecoveryMarshals"))
  scenetree.MissionGroup:addObject(group)
  for _, marshalPosition in ipairs(positions) do placeMarshal(group, marshalPosition, position) end
  return {groupId = group:getID()}
end

function M.stop(state)
  if not state or not state.groupId then return end
  local group = scenetree.findObjectById(state.groupId)
  state.groupId = nil
  if group then group:delete() end
end

return M
