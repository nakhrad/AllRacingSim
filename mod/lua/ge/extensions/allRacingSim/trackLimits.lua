local M = {}

local sampleInterval = 0.05
local roadTolerance = 0.25
local minimumExcursionSeconds = 0.15
local minimumExcursionDistance = 2
local minimumShortcutGain = 4

local function buildSegments(points)
  local segments, length = {}, 0
  for index = 2, #points do
    local a, b = points[index - 1], points[index]
    local dx, dy = b.pos.x - a.pos.x, b.pos.y - a.pos.y
    local squared = dx * dx + dy * dy
    if squared > 0.01 then
      local distance = math.sqrt(squared)
      local width = math.max(a.width, b.width)
      segments[#segments + 1] = {
        a = a.pos, dx = dx, dy = dy, dz = b.pos.z - a.pos.z,
        width = a.width, widthChange = b.width - a.width,
        minX = math.min(a.pos.x, b.pos.x) - width, maxX = math.max(a.pos.x, b.pos.x) + width,
        minY = math.min(a.pos.y, b.pos.y) - width, maxY = math.max(a.pos.y, b.pos.y) + width,
        length = distance, squared = squared, offset = length
      }
      length = length + distance
    end
  end
  return segments, length
end

local function closestPoint(segment, position)
  local dx, dy = position.x - segment.a.x, position.y - segment.a.y
  local fraction = math.max(0, math.min(1, (dx * segment.dx + dy * segment.dy) / segment.squared))
  local sideX, sideY = dx - fraction * segment.dx, dy - fraction * segment.dy
  local height = position.z - segment.a.z - fraction * segment.dz
  return fraction, sideX * sideX + sideY * sideY, height
end

local function projectProgress(segments, position, directionX, directionY)
  local best, progress = math.huge, nil
  for _, segment in ipairs(segments) do
    local fraction, squared, height = closestPoint(segment, position)
    local alignment = directionX and (directionX * segment.dx + directionY * segment.dy) / segment.length or 1
    local score = squared + height * height + 9 * (1 - alignment)
    if score < best then
      best = score
      progress = segment.offset + fraction * segment.length
    end
  end
  return progress
end

local function canonicalPoints(race, nodes)
  local points = {}
  for _, item in ipairs(race.aiDetailedPath) do
    local node = nodes[item.wp]
    if node and node.radius and node.radius > 0 then
      if #points == 0 or points[#points].wp ~= item.wp then
        points[#points + 1] = {wp = item.wp, pos = node.pos, width = node.radius + roadTolerance}
      end
    end
  end
  local first, last = points[1], points[#points]
  local closed = race.path.config.closed
  if not first or not closed or first.wp == last.wp then return points, closed end

  -- The native timing path can omit the navgraph links over the start/finish line.
  local bridge = map.getPath(last.wp, first.wp)
  if bridge and bridge[1] == last.wp and bridge[#bridge] == first.wp then
    local extra = {}
    for index = 2, #bridge do
      local node = nodes[bridge[index]]
      if not node or not node.radius or node.radius <= 0 then return points, false end
      extra[#extra + 1] = {pos = node.pos, width = node.radius + roadTolerance}
    end
    for _, point in ipairs(extra) do points[#points + 1] = point end
    return points, true
  end
  if (first.pos.x - last.pos.x)^2 + (first.pos.y - last.pos.y)^2 < 12 ^ 2
      and math.abs(first.pos.z - last.pos.z) < 3 then
    points[#points + 1] = first
    return points, true
  end
  return points, false
end

function M.new(race)
  local mapData = map.getMap()
  if not mapData or not mapData.nodes or not race.aiDetailedPath then return nil end
  local points, closed = canonicalPoints(race, mapData.nodes)
  local segments, length = buildSegments(points)
  if length <= 0 then return nil end
  return {race = race, segments = segments, length = length, closed = closed, history = {}, dt = 0, clock = 0}
end

local function offTrack(state, wheels)
  if not wheels or #wheels < 4 then return false end
  for _, wheel in ipairs(wheels) do
    for _, segment in ipairs(state.segments) do
      if wheel.x >= segment.minX and wheel.x <= segment.maxX and wheel.y >= segment.minY and wheel.y <= segment.maxY then
        local fraction, squared, height = closestPoint(segment, wheel)
        local width = segment.width + fraction * segment.widthChange
        if math.abs(height) < 3 and squared <= width * width then return false end
      end
    end
  end
  return true
end

local function reportShortcut(state, id, driver, history, progress, report)
  if not history.entryProgress or history.distance < minimumExcursionDistance then return end
  local forward = progress - history.entryProgress
  if state.closed then forward = (forward + state.length * 0.5) % state.length - state.length * 0.5 end
  local gain = forward - history.distance
  -- Reject implausible progress jumps onto an adjacent or overlapping part of the layout.
  if forward > history.distance * 3.5 + 8 or gain < minimumShortcutGain then return end
  local event = history.event or {nativeLap = history.nativeLap}
  event.gain = gain
  event.detail = string.format("All four wheels left the circuit and the rejoin saved approximately %.0f m.", gain)
  report(id, driver, event, history.event ~= nil)
end

local function sample(state, id, driver, vehicle, now, report)
  local position = vehicle:getPosition()
  local previous = state.history[id]
  local dt = previous and now - previous.time or 0
  if previous and dt <= 0 then return end
  local history = previous or {}
  local dx, dy = position.x - (history.x or position.x), position.y - (history.y or position.y)
  local distance = math.sqrt(dx * dx + dy * dy)
  -- Discard samples across vehicle resets and game/renderer stalls.
  if dt > 0.4 or distance > dt * 120 then history, distance, dt = {}, 0, 0 end
  local outside = offTrack(state, driver.currentCorners)
  local progress = not outside and projectProgress(state.segments, position,
    distance >= 0.25 and dx / distance or nil, distance >= 0.25 and dy / distance or nil) or nil
  local nativeLap = #driver.historicTimes + 1

  if outside then
    if not history.nativeLap then
      history.entryProgress = history.progress
      history.nativeLap = history.lastLap or nativeLap
      history.duration, history.distance = 0, 0
    end
    history.duration = history.duration + dt
    history.distance = history.distance + distance
    if not history.event and history.duration >= minimumExcursionSeconds
        and history.distance >= minimumExcursionDistance and distance >= 5 * dt then
      history.event = {nativeLap = history.nativeLap,
        detail = "All four wheels left the circuit while the car was moving."}
      report(id, driver, history.event, false)
    end
  elseif history.nativeLap then
    history.distance = history.distance + distance
    reportShortcut(state, id, driver, history, progress, report)
    history = {}
  end

  history.x, history.y, history.progress, history.time, history.lastLap = position.x, position.y, progress, now, nativeLap
  state.history[id] = history
end

function M.sampleAtLine(state, id, report)
  if not state then return end
  local driver = state.race.states[id]
  local vehicle = driver and driver.active and not driver.complete and getObjectByID(id)
  if vehicle then sample(state, id, driver, vehicle, state.race.time or state.clock, report) end
end

function M.update(state, dt, exempt, report)
  if not state or dt <= 0 then return end
  state.clock = state.clock + dt
  state.dt = state.dt + dt
  if state.dt < sampleInterval then return end
  state.dt = 0
  for id, driver in pairs(state.race.states) do
    local vehicle = driver.active and not driver.complete and getObjectByID(id)
    if vehicle and not (exempt and exempt(id, driver, vehicle)) then
      sample(state, id, driver, vehicle, state.race.time or state.clock, report)
    else
      state.history[id] = nil
    end
  end
end

return M
