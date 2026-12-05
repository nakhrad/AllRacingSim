local M = {}

local laneOffset = 2.4
local laneTolerance = 1.1
local rowGap = 10
local approachDistance = 155

local function clamp(value, minimum, maximum)
  return math.max(minimum, math.min(maximum, value))
end

local function getRoute(race, nodes)
  local names = {}
  for _, point in ipairs(race.aiDetailedPath or {}) do
    if nodes[point.wp] and names[#names] ~= point.wp then names[#names + 1] = point.wp end
  end
  if #names < 2 then return end
  if names[1] ~= names[#names] then
    local bridge = map.getPath(names[#names], names[1])
    if bridge and bridge[1] == names[#names] and bridge[#bridge] == names[1] then
      for index = 2, #bridge do names[#names + 1] = bridge[index] end
    end
  end
  return names
end

local function buildApproach(race, line, heading, left)
  local mapData = map.getMap()
  local nodes = mapData and mapData.nodes
  local names = nodes and getRoute(race, nodes)
  if not names then return end
  local segments, crossing, closest = {}, nil, math.huge
  local function usable(a, b)
    if not a or not b or math.min(a.radius or 0, b.radius or 0) < laneOffset + 1.6 then return end
    local delta = b.pos - a.pos
    local length = delta:length()
    local advance = delta:dot(heading)
    if length < 0.2 or advance < length * 0.93 then return end
    local from, to = a.pos - line.pos, b.pos - line.pos
    local first, last = from:dot(heading), to:dot(heading)
    if last < -approachDistance or first > 18 then return end
    return {first = first, last = last, advance = advance, x1 = from:dot(left), x2 = to:dot(left),
      a = a, b = b, direction = delta / length}
  end
  for index = 1, #names - 1 do
    local segment = usable(nodes[names[index]], nodes[names[index + 1]])
    segments[index] = segment
    if segment and segment.first <= 2 and segment.last >= -2 then
      local fraction = clamp(-segment.first / segment.advance, 0, 1)
      local position = segment.a.pos + (segment.b.pos - segment.a.pos) * fraction
      local distance = position:squaredDistance(line.pos)
      if distance < closest then crossing, closest = index, distance end
    end
  end
  if not crossing or closest > 8 ^ 2 then return end

  local closed = names[1] == names[#names]
  local first, last = crossing, crossing
  for _ = 1, #names - 2 do
    local previous = first - 1
    if previous == 0 and closed then previous = #names - 1 end
    if not segments[previous] or previous == last then break end
    first = previous
  end
  for _ = 1, #names - 2 do
    local nextIndex = last + 1
    if nextIndex == #names and closed then nextIndex = 1 end
    if not segments[nextIndex] or nextIndex == first then break end
    last = nextIndex
  end
  if segments[first].first > -45 then return end

  local approach = {}
  for offset = 0, #names - 2 do
    local index = (first + offset - 1) % (#names - 1) + 1
    approach[#approach + 1] = segments[index]
    if index == last then break end
  end
  return approach
end

local function vehicleOnCourse(state, vehicle)
  local position = vehicle:getPosition()
  local relative = position - state.line.pos
  local progress = relative:dot(state.heading)
  if progress < -approachDistance or progress > 18 then return end
  for _, segment in ipairs(state.approach) do
    if progress >= segment.first - 0.05 and progress <= segment.last + 0.05 then
      local fraction = clamp((progress - segment.first) / segment.advance, 0, 1)
      local offset = relative:dot(state.left) - (segment.x1 + (segment.x2 - segment.x1) * fraction)
      local height = segment.a.pos.z + (segment.b.pos.z - segment.a.pos.z) * fraction
      local width = segment.a.radius + (segment.b.radius - segment.a.radius) * fraction
      if math.abs(offset) <= width - 0.5 and math.abs(position.z - height) <= 2.5
          and vehicle:getDirectionVector():dot(segment.direction) >= 0.89 then
        return {progress = progress, offset = offset, speed = vehicle:getVelocity():length()}
      end
    end
  end
end

function M.new(race, startLine, order, playerId)
  local state = {race = race, line = startLine, order = {}, byId = {}, playerId = playerId,
    status = {available = false, active = false, ready = false}}
  if not startLine or not startLine.normal or #order < 2 then return state end
  local normal = startLine.normal
  local heading = vec3(normal.x, normal.y, 0):normalized()
  local left = vec3(-heading.y, heading.x, 0)
  state.heading, state.left = heading, left
  state.approach = buildApproach(race, startLine, heading, left)
  if not state.approach then return state end

  local pole, outside = getObjectByID(order[1].id), getObjectByID(order[2].id)
  local poleSide = pole and outside and (pole:getPosition() - outside:getPosition()):dot(left) < -0.5 and -1 or 1
  for index, entry in ipairs(order) do
    local side = index % 2 == 1 and poleSide or -poleSide
    local slot = {id = entry.id, index = index, side = side, offset = side * laneOffset,
      row = math.floor((index + 1) / 2)}
    state.order[index], state.byId[slot.id] = slot, slot
    if slot.id == playerId then
      state.status.playerSide = side > 0 and "left" or "right"
      state.status.playerRow = slot.row
    end
  end
  state.status.available = true
  return state
end

local function activeCar(state, slot, retired)
  local driver = slot and state.race.states[slot.id]
  if driver and driver.active and not (retired and retired[slot.id]) then return getObjectByID(slot.id) end
end

function M.getReference(state, id, retired)
  local slot = state and state.byId[id]
  if not slot or not state.status.active then return end
  for index = slot.index - 2, 1, -2 do
    local vehicle = activeCar(state, state.order[index], retired)
    if vehicle then return vehicle, rowGap end
  end
  for index = slot.index - 1, 1, -1 do
    local ahead = state.order[index]
    local vehicle = activeCar(state, ahead, retired)
    if vehicle then return vehicle, ahead.row == slot.row and 0 or rowGap end
  end
end

local function laneClear(slot, current, positions)
  local minimum = math.min(current.offset, slot.offset) - 1.8
  local maximum = math.max(current.offset, slot.offset) + 1.8
  for id, other in pairs(positions) do
    if id ~= slot.id and math.abs(other.progress - current.progress) < 5.5
        and other.offset > minimum and other.offset < maximum then return false end
  end
  return true
end

local function steerToLane(state, slot, vehicle, current, positions, speedKph)
  local now = state.race.time
  if now < (slot.nextCorrectionAt or 0) or current.progress > 6
      or current.speed < 2 or current.speed > (speedKph or 80) / 3.6 + 3 then return end
  local error = current.offset - slot.offset
  if math.abs(error) < 0.45 or not laneClear(slot, current, positions) then return end
  local distance = clamp(current.speed * 1.35, 12, 24)
  -- BeamNG steers its active navgraph plan by a signed offset, positive toward the right.
  vehicle:queueLuaCommand(string.format("if ai.laneChange then ai.laneChange(nil, %.2f, %.2f) end",
    distance, clamp(error * 0.4, -0.8, 0.8)))
  slot.nextCorrectionAt = now + 0.65
end

local function aligned(state, slot, current, positions, retired)
  if not current or math.abs(current.offset - slot.offset) > laneTolerance or current.speed < 2 then return false end
  local reference, gap = M.getReference(state, slot.id, retired)
  if not reference then return true end
  local ahead = positions[reference:getID()]
  if not ahead then return false end
  local separation = ahead.progress - current.progress
  if gap == 0 then return separation >= -3 and separation <= 6 end
  return separation >= 5.5 and separation <= gap + 9
end

function M.update(state, retired, speedKph)
  local status = state.status
  if not status.available then return status end
  local cars, positions = {}, {}
  for _, slot in ipairs(state.order) do
    local vehicle = activeCar(state, slot, retired)
    if vehicle then
      cars[slot.id] = vehicle
      positions[slot.id] = vehicleOnCourse(state, vehicle)
    end
  end
  if not status.active then
    for _, slot in ipairs(state.order) do
      if cars[slot.id] then
        local leader = positions[slot.id]
        status.active = leader ~= nil and leader.progress <= 2
        break
      end
    end
  end
  if not status.active then return status end

  status.ready, status.onGrid = true, false
  for _, slot in ipairs(state.order) do
    local vehicle, current = cars[slot.id], positions[slot.id]
    if vehicle then
      local inPosition = aligned(state, slot, current, positions, retired)
      if not inPosition then status.ready = false end
      if slot.id == state.playerId then
        status.onGrid = inPosition
      elseif current then
        steerToLane(state, slot, vehicle, current, positions, speedKph)
      end
    end
  end
  return status
end

function M.reset(state)
  state.status.active, state.status.ready, state.status.onGrid = false, false, false
  for _, slot in ipairs(state.order) do slot.nextCorrectionAt = nil end
end

return M
