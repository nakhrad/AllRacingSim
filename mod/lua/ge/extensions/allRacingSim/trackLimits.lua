local M = {}

local raceAiPit = require("/lua/ge/extensions/allRacingSim/raceAiPit")
local sampleInterval = 0.1
local roadTolerance = 0.65
local minimumExcursionSeconds = 0.24
local minimumExcursionDistance = 4
local minimumShortcutGain = 7

local function buildSegments(points)
  local segments, length = {}, 0
  for index = 2, #points do
    local a, b = points[index - 1], points[index]
    local dx, dy = b.pos.x - a.pos.x, b.pos.y - a.pos.y
    local squared = dx * dx + dy * dy
    if squared > 0.01 then
      local distance = math.sqrt(squared)
      segments[#segments + 1] = {
        a = a.pos, dx = dx, dy = dy, dz = b.pos.z - a.pos.z,
        width = a.width, widthChange = b.width - a.width,
        length = distance, squared = squared, offset = length
      }
      length = length + distance
    end
  end
  return segments, length
end

local function project(segments, position, checkBoundary)
  local best, bestProgress = math.huge, nil
  for _, segment in ipairs(segments) do
    local dx, dy = position.x - segment.a.x, position.y - segment.a.y
    local fraction = math.max(0, math.min(1, (dx * segment.dx + dy * segment.dy) / segment.squared))
    local sideX, sideY = dx - fraction * segment.dx, dy - fraction * segment.dy
    local dz = position.z - segment.a.z - fraction * segment.dz
    local squared = sideX * sideX + sideY * sideY
    if checkBoundary then
      local width = segment.width + fraction * segment.widthChange
      if math.abs(dz) < 3 and squared <= width * width then return true end
    else
      squared = squared + dz * dz
      if squared < best then
        best = squared
        bestProgress = segment.offset + fraction * segment.length
      end
    end
  end
  return bestProgress
end

local function canonicalPoints(race, nodes)
  local points = {}
  for _, item in ipairs(race.aiDetailedPath) do
    local node = nodes[item.wp]
    if node and node.radius and node.radius > 0 then
      points[#points + 1] = {wp = item.wp, pos = node.pos, width = node.radius + roadTolerance}
    end
  end
  local first, last = points[1], points[#points]
  if not first or not race.path.config.closed or first.wp == last.wp then return points end

  -- The native timing path can omit the navgraph links over the start/finish line.
  local bridge = map.getPath(last.wp, first.wp)
  if not bridge or bridge[1] ~= last.wp or bridge[#bridge] ~= first.wp then return end
  for index = 2, #bridge do
    local node = nodes[bridge[index]]
    if not node or not node.radius or node.radius <= 0 then return end
    points[#points + 1] = {pos = node.pos, width = node.radius + roadTolerance}
  end
  return points
end

function M.new(race)
  local mapData = map.getMap()
  if not mapData or not mapData.nodes or not race.aiDetailedPath then return nil end
  local points = canonicalPoints(race, mapData.nodes)
  if not points then return nil end
  local segments, length = buildSegments(points)
  if length <= 0 then return nil end

  local pitPoints = {}
  local pit = raceAiPit.getRoute()
  if pit then
    for _, name in ipairs(pit.full) do
      pitPoints[#pitPoints + 1] = {pos = pit.nodes[name].pos, width = 5.5}
    end
  end
  return {race = race, segments = segments, length = length, pit = buildSegments(pitPoints), history = {}, dt = 0}
end

local function offTrack(state, wheels)
  if not wheels or #wheels < 4 then return false end
  for _, wheel in ipairs(wheels) do
    if project(state.segments, wheel, true) then return false end
  end
  return true
end

local function reviseShortcut(state, id, driver, history, progress, report)
  if not history.event then return end
  local forward = (progress - history.entryProgress + state.length) % state.length
  local gain = forward - history.distance
  -- A spin or travel in the opposite direction wraps to nearly a full lap.
  if forward >= state.length * 0.3 or gain < minimumShortcutGain then return end
  local event = history.event
  event.gain = gain
  event.detail = string.format("All four wheels left the circuit and the rejoin saved approximately %.0f m.", gain)
  report(id, driver, event, true)
end

local function sample(state, id, driver, vehicle, dt, report)
  local position = vehicle:getPosition()
  if project(state.pit, position, true) then
    state.history[id] = nil
    return
  end
  local progress = project(state.segments, position, false)
  local previous = state.history[id]
  local history = previous or {}
  local distance = previous and math.sqrt((position.x - history.x)^2 + (position.y - history.y)^2) or 0
  -- Discard samples across vehicle resets and game/renderer stalls.
  if dt > 0.4 or distance > dt * 120 then history, distance = {}, 0 end

  if offTrack(state, driver.currentCorners) then
    if not history.entryProgress then
      history.entryProgress = history.progress or progress
      history.nativeLap = #driver.historicTimes + 1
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
  elseif history.entryProgress then
    history.distance = history.distance + distance
    reviseShortcut(state, id, driver, history, progress, report)
    history = {}
  end

  history.x, history.y, history.progress = position.x, position.y, progress
  state.history[id] = history
end

function M.update(state, dt, exempt, report)
  if not state or dt <= 0 then return end
  state.dt = state.dt + dt
  if state.dt < sampleInterval then return end
  local sampleDt = state.dt
  state.dt = 0
  for id, driver in pairs(state.race.states) do
    local vehicle = driver.active and not driver.complete and getObjectByID(id)
    if vehicle and not (exempt and exempt(id, driver, vehicle)) then
      sample(state, id, driver, vehicle, sampleDt, report)
    else
      state.history[id] = nil
    end
  end
end

return M
