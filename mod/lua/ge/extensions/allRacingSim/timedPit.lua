local M = {}

local layout = require("/lua/ge/extensions/allRacingSim/pitLayout")
local pitLaneAccess = require("/lua/ge/extensions/allRacingSim/pitLaneAccess")
local raceAiPit = require("/lua/ge/extensions/allRacingSim/raceAiPit")
local releaseDelay = 12
local pitCorridorRadius = 9
local missedExitDelay = 0.35
local bay = {x = -459.709, y = 383.695, z = 25.2}
local departX, departY = -0.221, -0.975

local function setPitStart(path)
  local rotation = quatFromDir(vec3(departX, departY, 0))
  local ray = vec3(bay.x, bay.y, bay.z + 1)
  local ground = castRayStatic(ray, vec3(0, 0, -1), 3)
  local position = vec3(bay.x, bay.y, ground and ground < 3 and ray.z - ground or bay.z)
  for _, id in ipairs({path.defaultStartPosition, path.rollingStartPosition}) do
    local start = path.startPositions.objects[id]
    if start and not start.missing then start:set(position, rotation) end
  end
  for _, gate in ipairs(path.pathnodes.sorted) do
    local radius = layout.gateRadii[gate.name]
    if radius then gate.radius = math.max(radius, gate.radius) end
  end
end

local function configurePitStart(manager)
  for _, graph in pairs(manager.graphs) do
    for _, node in pairs(graph.nodes) do
      if graph.name == "Setup Vehicle" and node.nodeType == "gameplay/race/filePath" and not node.arsPitStart then
        node.arsPitStart = true
        local originalWork = node.work
        node.work = function(self, ...)
          local previous = self.path
          originalWork(self, ...)
          if self.path and self.path ~= previous then setPitStart(self.path) end
        end
      elseif graph.name == "Race" and node.nodeType == "gameplay/playerMoves" and not node.arsPitStart then
        -- The pit signal must count down while the car is still parked.
        node.arsPitStart = true
        node.work = function(self)
          self.pinOut.success.value = self.pinIn.flow.value == true
        end
      end
    end
  end
end

function M.prepareMission(mission)
  pitLaneAccess.prepareMission(mission, "timed", configurePitStart)
end

local function announce(text)
  ui_message(text, 5, "allRacingSimTimedPit")
end

local function record(s, driver, code, label, detail)
  if s.visitPenalties[code] then return end
  s.visitPenalties[code] = true
  if not s.visitDeletion then
    s.visitDeletion = {at = s.race.time, penalties = {}}
    s.deletions[#s.deletions + 1] = s.visitDeletion
  end
  local penalty = {
    code = code,
    label = label,
    seconds = 0,
    outcome = "lap_deleted",
    lap = driver.currentLap + 1,
    elapsedSeconds = math.max(0, s.race.time - s.releaseAt),
    phase = s.kind,
    driverName = s.driverName,
    detail = detail,
    source = "measured"
  }
  s.visitDeletion.penalties[#s.visitDeletion.penalties + 1] = penalty
  s.penalties[#s.penalties + 1] = penalty
  announce(label .. " | Your next valid timed lap will be deleted.")
end

local function selectBestLap(s)
  s.bestLapMs, s.bestLapSetMs, s.bestLapIndex = nil, nil, nil
  for index, lap in pairs(s.validLaps) do
    if not s.bestLapMs or lap.ms < s.bestLapMs or lap.ms == s.bestLapMs and index < s.bestLapIndex then
      s.bestLapMs, s.bestLapSetMs, s.bestLapIndex = lap.ms, lap.setMs, index
    end
  end
end

local function lapStart(s, driver, index, lap)
  local restarted = s.restartedLaps[index]
  if lap then return restarted or lap.beginTime end
  local previous = driver.historicTimes[index - 1]
  return restarted or (previous and previous.endTime) or driver.startTime
end

function M.recordTrackLimit(s, driver, event, revision)
  local index = event.nativeLap
  local beginTime = lapStart(s, driver, index, driver.historicTimes[index])
  if not s.firstExitAt or not beginTime or beginTime < s.firstExitAt or beginTime >= s.closeAt
      or driver.waitingForRollingStart then return end
  if revision then
    local penalty = event.penalty
    if penalty then
      penalty.code, penalty.label, penalty.detail = "CORNER_CUT", "Corner cutting", event.detail
    end
    return
  end

  s.trackDeletedLaps[index] = true
  local recorded = s.driverLaps[index]
  if recorded then recorded.invalid = true end
  s.validLaps[index] = nil
  if s.bestLapIndex == index then selectBestLap(s) end
  local cut = event.gain ~= nil
  local penalty = {
    code = cut and "CORNER_CUT" or "TRACK_LIMITS", label = cut and "Corner cutting" or "Track limits",
    seconds = 0, outcome = "lap_deleted", lap = index,
    elapsedSeconds = math.max(0, s.race.time - s.releaseAt), phase = s.kind, driverName = s.driverName,
    detail = event.detail, source = "measured"
  }
  s.penalties[#s.penalties + 1] = penalty
  event.penalty = penalty
  announce(cut and "Corner cutting | Lap deleted." or "Track limits | Lap deleted.")
end

local function gateSide(position, gate)
  return (position.x - gate.x) * gate.nx + (position.y - gate.y) * gate.ny
end

local function pitCorridor()
  local entry, exit = layout.entry, layout.exit
  local points = {vec3(entry.x, entry.y, entry.z)}
  local route = raceAiPit.getRoute()
  if route then
    for _, name in ipairs(route.full) do
      local point = route.nodes[name].pos
      if gateSide(point, entry) > 0 and gateSide(point, exit) < 0 then points[#points + 1] = point end
    end
  end
  if #points == 1 then points[2] = vec3(layout.x, layout.y, layout.z) end
  points[#points + 1] = vec3(exit.x, exit.y, exit.z)
  return points
end

local function isNearPitLane(s, position)
  for i = 2, #s.pitCorridor do
    if position:squaredDistanceToLineSegment(s.pitCorridor[i - 1], s.pitCorridor[i]) <= pitCorridorRadius ^ 2 then
      return true
    end
  end
  return false
end

function M.start(race, vehicle, spec)
  local pitRules = spec.raceRules and spec.raceRules.pit or {}
  local speedLimit = pitRules.speedKph or layout.speedLimitKph
  announce(string.format("Pit exit closed | Stay below %d km/h and wait for green at the exit.", speedLimit))
  local releaseAt = race.time + releaseDelay
  return {
    race = race,
    kind = spec.kind,
    pitRules = pitRules,
    speedLimit = speedLimit,
    driverName = spec.startingDriver,
    playerId = vehicle:getID(),
    releaseAt = releaseAt,
    closeAt = releaseAt + spec.durationSeconds,
    previous = vehicle:getPosition(),
    inPit = true,
    pitCorridor = pitCorridor(),
    restartedLaps = {},
    invalid = {},
    trackDeletedLaps = {},
    driverLaps = {},
    validLaps = {},
    penalties = {},
    visitPenalties = {},
    deletions = {},
    checkedLaps = 0,
    nextDeletion = 1
  }
end

local function drawExitLine(closed)
  local gate = layout.exit
  local x, y = gate.ny * layout.gateHalfWidth, -gate.nx * layout.gateHalfWidth
  local color = closed and ColorF(1, 0.15, 0.12, 0.95) or ColorF(0.16, 1, 0.42, 0.95)
  debugDrawer:drawLine(vec3(gate.x - x, gate.y - y, gate.z + 0.12), vec3(gate.x + x, gate.y + y, gate.z + 0.12), color)
end

local function leavePit(s, driver, crossedAt)
  if crossedAt < s.releaseAt and s.pitRules.enforceClosedExit ~= false then
    record(s, driver, "TIMED_PIT_EXIT_RED", "Pit exit crossed on red", "The car left the pits before the pit exit opened.")
  end
  s.firstExitAt = s.firstExitAt or crossedAt
  s.inPit = false
  s.outsidePitAt = nil
end

function M.update(s, vehicle, driver, dt)
  if dt <= 0 then return end
  local position = vehicle:getPosition()
  local time = s.race.time
  if s.restartLap and not driver.waitingForRollingStart then
    s.restartedLaps[s.restartLap] = driver.startTime
    s.restartLap = nil
  end
  if time >= s.releaseAt and not s.openAnnounced then
    s.openAnnounced = true
    announce("Pit exit green | Merge safely and complete the out-lap.")
  end
  if not s.inPit and layout.crossing(s.previous, position, layout.entry) then
    s.inPit = true
    s.outsidePitAt = nil
    s.visitPenalties = {}
    s.visitDeletion = nil
  end
  if s.inPit then
    local fraction = layout.crossing(s.previous, position, layout.exit)
    local nearPit = isNearPitLane(s, position)
    local speed = vehicle:getVelocity():length() * 3.6
    if s.pitRules.enforceSpeed ~= false and (nearPit or fraction) and speed > s.speedLimit + 0.5 then
      record(s, driver, "TIMED_PIT_SPEED", "Pit-lane speeding",
        string.format("%.1f km/h in the %d km/h pit lane.", speed, s.speedLimit))
    end
    if s.firstExitAt then s.invalid[driver.currentLap + 1] = true end
    if fraction then
      leavePit(s, driver, time - dt * (1 - fraction))
    elseif nearPit then
      s.outsidePitAt = nil
    else
      s.outsidePitAt = s.outsidePitAt or time
      if time - s.outsidePitAt >= missedExitDelay then
        if s.pitRules.enforceClosedExit ~= false then
          record(s, driver, "TIMED_PIT_EXIT_BYPASSED", "Pit exit timing loop bypassed",
            "The car left the pit lane without passing its exit timing loop.")
        end
        leavePit(s, driver, s.outsidePitAt)
      end
    end

    local gate = layout.exit
    if (position.x - gate.x)^2 + (position.y - gate.y)^2 < 160^2 then drawExitLine(time < s.releaseAt) end
  end
  s.previous = position
end

function M.timing(s, driver)
  local elapsed = math.max(0, s.race.time - s.releaseAt)
  for index = s.checkedLaps + 1, #driver.historicTimes do
    local lap = driver.historicTimes[index]
    local beginTime = lapStart(s, driver, index, lap)
    local lapTime = s.restartedLaps[index] and lap.endTime - beginTime or lap.lapTime
    if s.firstExitAt and beginTime and beginTime >= s.firstExitAt and beginTime < s.closeAt
        and not s.invalid[index] and lapTime > 0 then
      local ms = math.floor(lapTime * 1000 + 0.5)
      local recorded = {number = index, timeMs = ms, invalid = s.trackDeletedLaps[index] == true}
      s.driverLaps[index], s.latestDriverLap = recorded, recorded
      local deletion = not recorded.invalid and s.deletions[s.nextDeletion]
      if deletion and lap.endTime >= deletion.at then
        for _, penalty in ipairs(deletion.penalties) do penalty.lap = index end
        s.nextDeletion = s.nextDeletion + 1
        recorded.invalid = true
        announce("Lap deleted | Pit-lane infringement.")
      elseif not recorded.invalid then
        local setMs = math.max(0, math.floor((lap.endTime - s.releaseAt) * 1000 + 0.5))
        s.validLaps[index] = {ms = ms, setMs = setMs}
        if not s.bestLapMs or ms < s.bestLapMs then
          s.bestLapMs, s.bestLapSetMs, s.bestLapIndex = ms, setMs, index
        end
      end
    end
  end
  s.checkedLaps = #driver.historicTimes
  return elapsed, s.bestLapMs, s.bestLapSetMs
end

function M.getDriverLaps(s)
  local laps = {}
  for _, lap in pairs(s.driverLaps) do laps[#laps + 1] = lap end
  table.sort(laps, function(a, b) return a.number < b.number end)
  return laps
end

function M.recoverToPit(s, vehicle, driver)
  -- The interrupted lap is discarded. The next rolling start reuses its slot.
  -- BeamNG's lap duration otherwise carries the time since the previous stint's last lap.
  s.restartLap = #driver.historicTimes + 1
  s.invalid[s.restartLap] = nil
  s.trackDeletedLaps[s.restartLap] = nil
  s.restartedLaps[s.restartLap] = nil
  s.previous = vehicle:getPosition()
  s.inPit = true
  s.firstExitAt = nil
  s.outsidePitAt = nil
  s.visitPenalties = {}
  s.visitDeletion = nil
  driver.waitingForRollingStart = true
  driver.currentSegments = {}
  driver.currentTimes = {}
  driver.currentHistory = {}
  driver.completedPacenotes = {}
  s.race:findNextPathnodes(s.playerId)
end

function M.getFlag(s, phase)
  local remaining = s.releaseAt - s.race.time
  if phase == "chequered" then
    return {code = "chequered", label = "Chequered flag", message = "Finish your current lap and slow down."}
  end
  if remaining > 0 then
    return {code = "pit_closed", label = "Pit exit closed", message = "Wait for green at the pit exit.",
      remainingSeconds = remaining, speedLimitKph = s.speedLimit}
  end
  if s.inPit then
    return {code = "pit_open", label = "Pit exit open", message = "Follow the pit lane and merge safely.",
      speedLimitKph = s.speedLimit}
  end
  local driver = s.race.states[s.playerId]
  if driver then
    local beginTime = lapStart(s, driver, #driver.historicTimes + 1)
    if driver.waitingForRollingStart or not beginTime or not s.firstExitAt or beginTime < s.firstExitAt then
      return {code = "out_lap", label = "Out-lap", message = "Warm the tires and follow the race route."}
    end
  end
  return {code = "green", label = "Green flag", message = "Track clear. Set a valid lap time."}
end

return M
