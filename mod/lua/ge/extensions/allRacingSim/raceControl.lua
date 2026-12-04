local M = {}

local safetyCar = require("/lua/ge/extensions/allRacingSim/safetyCar")
local samplePeriod = 0.2
local stoppedSpeed = 3
local yellowDistance = 130
local labels = {
  green = "Green flag", local_yellow = "Local yellow", double_yellow = "Double yellow",
  fcy = "Full-course yellow", safety_car = "Safety car", red = "Red flag",
  blue = "Blue flag", white = "White flag"
}

local function describe(code, text, limit, remaining, sector)
  return {code = code, label = labels[code], message = text, speedLimitKph = limit,
    remainingSeconds = remaining, sector = sector}
end

local function buildTrack(path)
  local track = {segments = {}, length = 0}
  for index, point in ipairs(path or {}) do
    local nextPoint = path[index % #path + 1]
    local delta = nextPoint.pos - point.pos
    local length = delta:length()
    if length > 0.1 then
      track.segments[#track.segments + 1] = {origin = point.pos, delta = delta, length = length, start = track.length}
      track.length = track.length + length
    end
  end
  return track
end

local function locate(track, position)
  local bestDistance = math.huge
  local distanceOnTrack = 0
  for _, segment in ipairs(track.segments) do
    local offset = position - segment.origin
    local ratio = math.max(0, math.min(1, offset:dot(segment.delta) / (segment.length ^ 2)))
    local distance = (offset - segment.delta * ratio):squaredLength()
    if distance < bestDistance then
      bestDistance = distance
      distanceOnTrack = segment.start + ratio * segment.length
    end
  end
  return distanceOnTrack, math.sqrt(bestDistance)
end

local function gap(track, ahead, behind)
  return (ahead - behind + track.length * 0.5) % track.length - track.length * 0.5
end

local function sampleCar(s, vehicle, id, driver, inPit)
  local distance, offset = locate(s.track, vehicle:getPosition())
  local damage = map.objects[id] and map.objects[id].damage or 0
  local speed = vehicle:getVelocity():length() * 3.6
  local previous = s.samples[id]
  local blockedFor = 0
  if not inPit and offset < 12 and speed < stoppedSpeed then
    blockedFor = (previous and previous.blockedFor or 0) + s.sampleTime
  end
  return {id = id, car = vehicle, driver = driver, distance = distance, offset = offset, speed = speed,
    inPit = inPit, blockedFor = blockedFor, damaged = damage > 8500 or vehicle:getDirectionVectorUp().z < 0.4}
end

local function collect(s, isInPit)
  local previous = s.samples
  local samples, hazards = {}, {}
  local major, centerBlocks = 0, 0
  local leader
  for id, driver in pairs(s.race.states) do
    local vehicle = driver.active and not driver.complete and getObjectByID(id)
    if vehicle then
      local sample = sampleCar(s, vehicle, id, driver, isInPit(id))
      samples[id] = sample
      local newHazard = s.mode == "green" or s.mode == "prepare" or sample.damaged
      if sample.blockedFor >= 3 and (newHazard or previous[id] and previous[id].hazard) then
        sample.hazard = true
        hazards[#hazards + 1] = sample
        if sample.damaged and sample.blockedFor >= 5 or sample.offset < 5 and sample.blockedFor >= 12 then
          major = major + 1
        end
        if sample.offset < 5 and sample.damaged and sample.blockedFor >= 6 then
          centerBlocks = centerBlocks + 1
        end
      end
      if not sample.inPit and not sample.hazard and sample.offset < 13
          and (not leader or (driver.placement or 0) < (leader.driver.placement or 0)) then
        leader = sample
      end
    end
  end
  s.samples = samples
  return hazards, major, centerBlocks, leader
end

local function switchMode(s, mode)
  s.mode = mode
  s.modeTime = 0
  s.previousOrder = {}
  s.speedTime = {}
  s.passCount = {}
  s.safetyOrder = {}
  s.safetyId = nil
  s.nextDeploymentAttempt = s.safetyCarDelay
  s.safetyReturned = false
  if mode == "green" then s.safetyFailed = false end
end

local function getLocalHazard(s, car, hazards)
  if not s.flags.localYellow and not s.flags.doubleYellow then return end
  local closest, bestGap
  for _, hazard in ipairs(hazards) do
    local separation = gap(s.track, hazard.distance, car.distance)
    local show = s.flags.localYellow or s.flags.doubleYellow and (hazard.damaged or hazard.offset < 6)
    if show and hazard.id ~= car.id and separation > -25 and separation < yellowDistance
        and (not bestGap or separation < bestGap) then
      closest, bestGap = hazard, separation
    end
  end
  return closest
end

local function globalFlag(s)
  local limit = s.pace.fcy
  if s.mode == "prepare" then
    return describe("fcy", string.format("Slow to %g km/h before the countdown ends. Hold position.", limit),
      nil, math.max(0, 5 - s.modeTime))
  elseif s.mode == "fcy" then
    local phase = safetyCar.getPhase()
    local hold = string.format("Keep to %g km/h and hold position.", limit)
    if phase == "departing" then
      return describe("fcy", "Safety car leaving the pits. " .. hold, limit)
    elseif phase == "track" then
      return describe("fcy", "Safety car picking up the leader. " .. hold, limit)
    end
    return describe("fcy", hold, limit)
  elseif s.mode == "deploy" then
    return describe("safety_car", "Safety car deployment. Slow down and hold position.", s.pace.safety_car)
  elseif s.mode == "safety_car" then
    return describe("safety_car", "Line up behind the safety car. Hold position.", s.explicitLimits.safety_car)
  elseif s.mode == "restart" then
    return describe("safety_car", "Safety car in this lap. Hold position until green at the line.", s.explicitLimits.safety_car)
  elseif s.mode == "red" then
    local instruction = s.hasPitRoute and "Hold position and return to the pit lane." or "Hold position and prepare to stop."
    return describe("red", string.format("Session suspended. Slow to %g km/h. %s", limit, instruction), limit)
  end
end

local function localFlag(s, car, hazards)
  if car.inPit or car.offset >= 13 then return end
  local nearest = getLocalHazard(s, car, hazards)
  if nearest then
    local strong = s.flags.doubleYellow and (nearest.damaged or nearest.offset < 6)
    local code = strong and "double_yellow" or "local_yellow"
    local sector = math.min(3, math.floor(nearest.distance / s.track.length * 3) + 1)
    return describe(code, strong
      and "Slow down. Be prepared to stop. No overtaking."
      or "Slow down and be ready to change direction. No overtaking.", s.explicitLimits[code], nil, sector)
  end
  for _, other in pairs(s.samples) do
    if other.id ~= car.id and not other.inPit and other.offset < 10 then
      local closingCar = gap(s.track, car.distance, other.distance)
      if s.flags.blue and other.driver.currentLap > car.driver.currentLap and closingCar > 4 and closingCar < 55
          and other.speed > car.speed + 12 then
        return describe("blue", "A faster car is lapping you. Leave room at a safe opportunity.")
      end
      if s.flags.white and other.blockedFor < 3 and other.speed > stoppedSpeed and other.speed < 45
          and closingCar < -8 and closingCar > -85 and car.speed > other.speed + 25 then
        return describe("white", "Slow vehicle ahead. Pass with care.")
      end
    end
  end
end

local function imposeSpeed(s, sample, limit, code)
  local recorded = s.speedTime[sample.id]
  if sample.speed <= limit + 2 then
    if recorded and not recorded.issued then s.speedTime[sample.id] = nil end
    return
  end
  if not recorded or recorded.code ~= code then
    recorded = {seconds = 0, code = code}
    s.speedTime[sample.id] = recorded
  end
  recorded.seconds = recorded.seconds + s.sampleTime
  if not recorded.issued and recorded.seconds >= 0.6 then
    recorded.issued = true
    s.penalize(sample.id, string.upper(code) .. "_SPEED", labels[code] .. " speeding", s.speedPenaltyMs,
      string.format("%.1f km/h recorded in a %g km/h zone.", sample.speed, limit))
  end
end

local function controlOrder(s, car, flag, pace)
  local code = flag and flag.code
  local noPassing = code == "local_yellow" or code == "double_yellow" or code == "fcy"
    or code == "safety_car" or code == "red"
  if not noPassing or car.inPit or car.offset >= 13 then
    s.previousOrder[car.id] = nil
    s.passCount[car.id] = nil
    return pace
  end
  local order = s.previousOrder[car.id] or {}
  s.previousOrder[car.id] = order
  local passes = s.passCount[car.id] or {}
  s.passCount[car.id] = passes
  for id, other in pairs(s.samples) do
    if id ~= car.id then
      local separation = gap(s.track, other.distance, car.distance)
      local sameRoute = not other.inPit and other.offset < 13 and not other.hazard and other.speed > 9
      if not sameRoute or math.abs(separation) > 115 then
        order[id] = nil
      elseif separation > 3 then
        order[id] = true
        if separation < 65 then
          pace = math.min(pace, math.max(0, other.speed + (separation - 13) * 1.25))
        end
      elseif order[id] and separation < -5 and not passes[id] then
        order[id] = nil
        passes[id] = true
        if s.passPenaltyMs > 0 then
          s.penalize(car.id, "FLAG_OVERTAKE", "Overtaking under caution", s.passPenaltyMs, flag.label .. " was displayed.")
        end
      end
    end
  end
  return pace
end

local function announce(s, flag)
  local code = flag and flag.code or "green"
  local key = s.mode .. code .. tostring(flag and flag.sector or "") .. tostring(flag and flag.message or "")
  if key ~= s.lastAnnouncement then
    s.lastAnnouncement = key
    if flag then s.message(flag.label .. " | " .. flag.message)
    else s.message("Green flag | Racing resumes.") end
  end
end

local function releaseGap(s, pit, leader)
  if not pit or not leader then return false end
  local merge = pit.nodes[pit.merge].pos
  local mergeDistance = locate(s.track, merge)
  local travel = safetyCar.releaseTravelSeconds()
  local function brakingDistance(car)
    return math.max(70, car.speed / 3.6 * travel + 30)
  end
  for _, car in pairs(s.samples) do
    if not car.inPit and car.offset < 13 then
      local separation = gap(s.track, mergeDistance, car.distance)
      if separation > -35 and separation < brakingDistance(car) then return false end
    end
  end
  local leaderDistance = gap(s.track, mergeDistance, leader.distance)
  -- Dispatch into the gap in front of the approaching leader when possible.
  return leaderDistance > 0 and leaderDistance < brakingDistance(leader) + 85 or s.modeTime >= 110
end

local function updateDeployment(s, pit, leader, major)
  if not s.flags.safetyCar or not pit then
    if s.mode == "deploy" or major == 0 and s.modeTime >= s.nextDeploymentAttempt then switchMode(s, "green") end
    return
  end
  local phase = safetyCar.getPhase()
  if phase == "standby" and safetyCar.getVehicle() then
    if s.modeTime >= s.nextDeploymentAttempt and releaseGap(s, pit, leader) then safetyCar.deploy() end
  elseif phase then
    local id = safetyCar.update(s.sampleTime)
    if not id then
      s.safetyFailed = true
      s.nextDeploymentAttempt = s.modeTime + 5
      return
    end
    if safetyCar.getPhase() == "track" and leader then
      local paceDistance = locate(s.track, safetyCar.getVehicle():getPosition())
      local leadGap = gap(s.track, paceDistance, leader.distance)
      if leadGap > 5 and leadGap < 190 then
        switchMode(s, "safety_car")
        s.safetyId = id
      end
    end
  elseif s.modeTime >= s.nextDeploymentAttempt then
    if s.safetyFailed and major == 0 then
      switchMode(s, "green")
    elseif not safetyCar.start(s.race, pit, s.safetySettings) then
      s.nextDeploymentAttempt = s.modeTime + 3
      if major == 0 or not s.flags.fullCourseYellow then
        switchMode(s, "green")
        s.safetyFailed = major > 0
      end
    end
  end
end

local function sendSafetyCarBack()
  local phase = safetyCar.getPhase()
  if phase == "track" then safetyCar.callIn() end
end

local function clearWrecks(s, hazards)
  if s.mode == "green" or s.mode == "prepare" then return end
  local player = s.samples[s.playerId]
  if not player then return end
  for _, hazard in ipairs(hazards) do
    if hazard.id ~= s.playerId and hazard.damaged and hazard.blockedFor >= 22
        and (hazard.car:getPosition() - player.car:getPosition()):squaredLength() > 40 ^ 2 then
      s.race:abortRace(hazard.id)
      hazard.car:setActive(0)
      s.samples[hazard.id] = nil
    end
  end
end

local function speedRule(value)
  if type(value) == "number" and value > 0 and value < math.huge then return value end
end

local function penaltyRule(value, enabled)
  if enabled == false then return 0 end
  if type(value) == "number" and value >= 0 and value < math.huge then return math.floor(value * 1000 + 0.5) end
  return 10000
end

function M.new(race, playerId, message, penalize, rules, hasPitRoute, safetySettings)
  rules = rules or {}
  local localLimit, doubleLimit, safetyLimit = speedRule(rules.localYellowKph), speedRule(rules.doubleYellowKph),
    speedRule(rules.safetyCarKph)
  local fullCourseLimit = speedRule(rules.fullCourseYellowKph) or 80
  local passPenalty = penaltyRule(rules.passPenaltySeconds, rules.enforcePass)
  return {race = race, playerId = playerId, message = message, penalize = penalize,
    track = buildTrack(race.aiDetailedPath), mode = "green", modeTime = 0, age = 0,
    accumulator = 0, suspendedSeconds = 0, samples = {}, caps = {}, lastAnnouncement = "green",
    previousOrder = {}, speedTime = {}, passCount = {}, hasPitRoute = hasPitRoute ~= false,
    safetySettings = safetySettings,
    safetyCarDelay = rules.safetyCarDelaySeconds or 10,
    safetyCarMinimum = rules.safetyCarMinimumSeconds or 16,
    redMinimum = rules.redMinimumSeconds or 12,
    flags = {localYellow = rules.localYellow ~= false, doubleYellow = rules.doubleYellow ~= false,
      fullCourseYellow = rules.fullCourseYellow ~= false, safetyCar = rules.safetyCar ~= false and hasPitRoute ~= false,
      red = rules.red ~= false, blue = rules.blue ~= false, white = rules.white ~= false},
    pace = {local_yellow = localLimit or 90, double_yellow = doubleLimit or 65, fcy = fullCourseLimit,
      red = fullCourseLimit, safety_car = safetyLimit or 80},
    explicitLimits = {local_yellow = localLimit, double_yellow = doubleLimit, safety_car = safetyLimit},
    speedPenaltyMs = penaltyRule(rules.speedPenaltySeconds, rules.enforceSpeed),
    passPenaltyMs = passPenalty,
    safetyCarPassPenaltyMs = rules.safetyCarPassPenaltySeconds == nil and passPenalty * 2
      or penaltyRule(rules.safetyCarPassPenaltySeconds, rules.enforcePass)}
end

local function fallbackAfterSafetyCar(s)
  switchMode(s, s.flags.fullCourseYellow and "fcy" or "green")
  s.safetyFailed = true
end

function M.update(s, dt, isInPit, pitRoute, readyToRestart)
  if s.track.length < 100 then return end
  if s.mode == "red" then s.suspendedSeconds = s.suspendedSeconds + dt end
  s.modeTime = s.modeTime + dt
  s.age = s.age + dt
  s.accumulator = s.accumulator + dt
  if s.accumulator < samplePeriod then return end
  s.sampleTime, s.accumulator = s.accumulator, 0

  local hazards, major, blocked, leader = collect(s, isInPit)
  clearWrecks(s, hazards)
  if major == 0 and s.mode == "green" then s.safetyFailed = false end
  if s.mode == "red" then
    if safetyCar.getPhase() ~= "standby" then safetyCar.update(s.sampleTime) end
    sendSafetyCarBack()
    if s.modeTime >= s.redMinimum and blocked < 2 and (not readyToRestart or readyToRestart() or s.modeTime >= 90) then
      if s.flags.fullCourseYellow then
        switchMode(s, "fcy")
      elseif s.flags.safetyCar and pitRoute and major > 0 then
        switchMode(s, "deploy")
      else
        switchMode(s, "green")
      end
    end
  elseif s.flags.red and s.age >= 8 and blocked >= 2 then
    sendSafetyCarBack()
    switchMode(s, "red")
  elseif s.mode == "green" and s.age >= 8 and major > 0 then
    if s.flags.fullCourseYellow then
      switchMode(s, "prepare")
    elseif s.flags.safetyCar and pitRoute and not s.safetyFailed then
      switchMode(s, "deploy")
    end
  elseif s.mode == "prepare" and s.modeTime >= 5 then
    switchMode(s, "fcy")
  elseif s.mode == "fcy" or s.mode == "deploy" then
    updateDeployment(s, pitRoute, leader, major)
  elseif s.mode == "safety_car" then
    s.safetyId = safetyCar.update(s.sampleTime)
    if not s.safetyId then
      fallbackAfterSafetyCar(s)
    elseif s.modeTime >= s.safetyCarMinimum and major == 0 and safetyCar.callIn() then
      local safetyId = s.safetyId
      switchMode(s, "restart")
      s.safetyId = safetyId
    end
  elseif s.mode == "restart" then
    local id, outcome = safetyCar.update(s.sampleTime)
    s.safetyId = id
    s.safetyReturned = s.safetyReturned or safetyCar.hasReturned() or outcome == "returned"
    if not id and not s.safetyReturned then
      fallbackAfterSafetyCar(s)
    end
  elseif safetyCar.getPhase() == "returning" then
    safetyCar.update(s.sampleTime)
  end

  local global = globalFlag(s)
  local paceVehicle = s.mode == "safety_car" and safetyCar.getVehicle()
  local paceDistance = paceVehicle and locate(s.track, paceVehicle:getPosition())
  for id, car in pairs(s.samples) do
    local flag = global or localFlag(s, car, hazards)
    local code = flag and flag.code
    local pace = nil
    if code == "blue" then
      controlOrder(s, car, nil, 0)
      s.speedTime[id] = nil
      if id ~= s.playerId then pace = math.max(50, car.speed - 10) end
    elseif flag and code ~= "white" then
      local limit = flag.speedLimitKph
      pace = limit or s.pace[code]
      if paceDistance and s.mode == "safety_car" and not car.inPit and car.offset < 12 then
        local leadGap = gap(s.track, paceDistance, car.distance)
        if leadGap > 0 and leadGap < 110 then
          pace = math.min(pace, math.max(0, paceVehicle:getVelocity():length() * 3.6 + (leadGap - 20) * 1.5))
        end
        if leadGap > 5 and leadGap < 65 and not s.safetyOrder[id] then
          s.safetyOrder[id] = "following"
        elseif leadGap < -5 and leadGap > -55 and s.safetyOrder[id] == "following" then
          s.safetyOrder[id] = "passed"
          if s.safetyCarPassPenaltyMs > 0 then
            s.penalize(id, "SAFETY_CAR_OVERTAKE", "Passing the safety car", s.safetyCarPassPenaltyMs,
              "The car passed the safety car before the restart.")
          end
        end
      end
      pace = controlOrder(s, car, flag, pace)
      if s.speedPenaltyMs > 0 and limit and not car.inPit and (code ~= "red" or s.modeTime >= 2) then
        imposeSpeed(s, car, limit, code)
      end
    else
      controlOrder(s, car, nil, 0)
      s.speedTime[id] = nil
    end
    s.caps[id] = pace
    if id == s.playerId then s.flag = flag end
  end
  announce(s, s.flag)
end

function M.getAiCourseLimit(s)
  if s.mode == "red" or s.mode == "prepare" or s.mode == "fcy" then
    return s.pace.fcy
  elseif s.mode == "deploy" or s.mode == "safety_car" or s.mode == "restart" then
    return s.pace.safety_car
  end
end

function M.isPitExitOpen(s, exit)
  if safetyCar.getPhase() == "departing" then return false end
  if s.mode ~= "safety_car" and s.mode ~= "restart" then return true end
  local exitDistance = locate(s.track, vec3(exit.x, exit.y, exit.z))
  local pace = safetyCar.getVehicle()
  if pace and not safetyCar.hasReturned() then
    local separation = gap(s.track, exitDistance, locate(s.track, pace:getPosition()))
    if separation > -25 and separation < 65 then return false end
  end
  for _, car in pairs(s.samples) do
    if not car.inPit and car.offset < 10 then
      local separation = gap(s.track, exitDistance, car.distance)
      if separation > -18 and separation < 60 then return false end
    end
  end
  return true
end

function M.onLeaderLine(s)
  if s.mode == "restart" and s.safetyReturned then
    switchMode(s, "green")
  end
end

function M.stop()
  safetyCar.stop()
end

return M
