local M = {}

local practice = require("/lua/ge/extensions/allRacingSim/practice")
local pitLayout = require("/lua/ge/extensions/allRacingSim/pitLayout")
local raceDistance = require("/lua/ge/extensions/allRacingSim/raceDistance")
local raceControl = require("/lua/ge/extensions/allRacingSim/raceControl")
local raceAiPit = require("/lua/ge/extensions/allRacingSim/raceAiPit")
local rollingFormation = require("/lua/ge/extensions/allRacingSim/rollingFormation")
local safetyCar = require("/lua/ge/extensions/allRacingSim/safetyCar")
local trackLimits = require("/lua/ge/extensions/allRacingSim/trackLimits")
local teamPits = require("/lua/ge/extensions/allRacingSim/teamPits")
local career = require("/lua/ge/extensions/allRacingSim/driverCareer")

local finishWindowSeconds = 180
local returnWindowSeconds = 180
local cooldownLimitKph = 80
local parkingSpeed = 0.5
local parkingSeconds = 1
local gridWaitSeconds = 45
local startCountdownSeconds = 3
local teamPaints = {kestrel = "Rosso", alder = "Blu Belize", mason = "Giallo Metallizzato"}
local entry, exit = pitLayout.entry, pitLayout.exit
local gateHalfWidth = pitLayout.gateHalfWidth
local session

local function message(text)
  ui_message(text, 5, "allRacingSimWeekend")
end

local function setAiLimit(vehicle, speed)
  if not vehicle then return end
  local command = speed and string.format("ai.setSpeed(%.3f); ai.setSpeedMode('limit')", speed)
    or "ai.setSpeed(nil); ai.setSpeedMode('off')"
  vehicle:queueLuaCommand(command)
end

local function speedingPenalty(s, centiKmh)
  -- Article 28.11 applies these first-offence brackets. The leniency and greater
  -- penalty remain deterministic for subsequent stops in the absence of stewards.
  local excess = centiKmh - s.pitSpeedKph * 100
  if s.pitRules.enforceSpeed == false or excess <= 0 then return 0 end
  if s.pitRules.fixedSpeedPenaltySeconds and s.pitRules.fixedSpeedPenaltySeconds > 0 then
    return s.pitRules.fixedSpeedPenaltySeconds * 1000
  end
  if excess < 200 then return 5000 end
  if excess <= 500 then return 10000 end
  if excess <= 1000 then return 15000 end
  return 20000 -- The event uses a fixed race-time conversion for a drive-through.
end

local function elapsed(s, timestamp)
  return s.startAt and math.max(0,
    (timestamp or s.playerFinishAt or s.playerRetiredAt or s.race.time) - s.startAt - s.control.suspendedSeconds) or 0
end

local function recordPenalty(s, code, label, milliseconds, outcome, detail, id)
  id = id or s.playerId
  local opponentPit = raceAiPit.getCar(s.aiPit, id)
  local driverName = id == s.playerId and s.driverName or s.opponentNames[id]
  if opponentPit and opponentPit.service and opponentPit.service.driverChanged then
    driverName = s.opponentReliefs[id] or driverName
  end
  local incident = {
    code = code,
    label = label,
    seconds = milliseconds / 1000,
    outcome = outcome,
    lap = #s.laps[id] + 1,
    elapsedSeconds = s.startAt and elapsed(s) or math.max(0, s.race.time - s.formationStartedAt),
    phase = s.startAt and "race" or "formation",
    driverName = driverName,
    detail = detail,
    source = "measured"
  }
  local penalties = s.penalties[id]
  penalties[#penalties + 1] = incident
  return incident
end

local function recordFormationPenalty(s, id, code, label, detail)
  if s.formationPenalties[id] or s.formationPenaltySeconds <= 0 then return end
  s.formationPenalties[id] = true
  recordPenalty(s, code, label, s.formationPenaltySeconds * 1000, "time_penalty", detail, id)
  if id == s.playerId then message(string.format("%s | %d-second time penalty.", label, s.formationPenaltySeconds)) end
end

local function recordTrackLimit(s, id, event, revision)
  local cut = event.gain ~= nil
  local cutSeconds = s.trackRules.cornerCutSeconds or 5
  if revision then
    local incident = event.penalty
    if incident then
      incident.code, incident.label, incident.detail = "CORNER_CUT", "Corner cutting", event.detail
      incident.outcome, incident.seconds = cutSeconds > 0 and "time_penalty" or "warning", cutSeconds
      if id == s.playerId then
        message(cutSeconds > 0 and string.format("Corner cutting | %d-second time penalty.", cutSeconds)
          or "Corner cutting | Lap time invalidated.")
      end
    end
    return
  end

  local laps = s.laps[id]
  local lapNumber = #laps + 1
  s.trackInvalid[id][event.nativeLap] = true
  for index, lap in ipairs(laps) do
    if lap.nativeLap == event.nativeLap then
      lap.lapTime = nil
      lapNumber = index
      s.bestLap[id] = nil
      for _, candidate in ipairs(laps) do
        if candidate.lapTime and candidate.lapTime > 0 then
          s.bestLap[id] = math.min(s.bestLap[id] or candidate.lapTime, candidate.lapTime)
        end
      end
      break
    end
  end

  local offences = (s.trackOffences[id] or 0) + 1
  s.trackOffences[id] = offences
  local warningRate = s.trackRules.warningsPerPenalty or 3
  local seconds = cut and cutSeconds
    or (warningRate > 0 and offences % warningRate == 0 and (s.trackRules.timePenaltySeconds or 5) or 0)
  local label = cut and "Corner cutting" or (seconds > 0 and "Repeated track limits" or "Track-limits warning")
  local incident = recordPenalty(s, cut and "CORNER_CUT" or "TRACK_LIMITS", label, seconds * 1000,
    seconds > 0 and "time_penalty" or "warning", event.detail, id)
  incident.lap = lapNumber
  event.penalty = incident
  if id == s.playerId then
    message(label .. (seconds > 0 and string.format(" | %d-second time penalty.", seconds) or " | Lap time invalidated."))
  end
end

local function limitsExempt(s, id)
  if s.control.mode == "red" or s.finishers[id] or s.retired[id] or not s.formationCrossed[id] then return true end
  if id == s.playerId then return s.inPit or s.recoveringPlayer end
  local pit = raceAiPit.getCar(s.aiPit, id)
  return pit and pit.inPit
end

local function drawPitLine(gate)
  local x, y = gate.ny * gateHalfWidth, -gate.nx * gateHalfWidth
  local color = ColorF(0.1, 0.85, 0.95, 0.9)
  debugDrawer:drawLine(vec3(gate.x - x, gate.y - y, gate.z + 0.15), vec3(gate.x + x, gate.y + y, gate.z + 0.15), color)
end

local function releaseAi(s)
  for _, id in ipairs(s.race.vehIds) do
    if id ~= s.playerId then setAiLimit(getObjectByID(id)) end
  end
end

local function leaderLaps(s)
  local laps = 0
  for _, entry in pairs(s.laps) do laps = math.max(laps, #entry) end
  return laps
end

local function isLeader(s, id)
  for otherId, other in pairs(s.race.states) do
    if id ~= otherId and other.active and not s.retired[otherId] and #s.laps[otherId] > #s.laps[id] then return false end
  end
  -- The first car on the leading lap to cross after time expires takes the flag.
  return true
end

local function hasPendingService(s, pit)
  return s.mandatoryService and pit and pit.inPit and pit.entrySeconds and pit.entrySeconds >= s.pitOpenSeconds
    and pit.entrySeconds < s.pitCloseSeconds or false
end

local function cancelFormationWarmup(s)
  local vehicle = s.formationWarmupId and getObjectByID(s.formationWarmupId)
  if vehicle then vehicle:queueLuaCommand("if allRacingSimTires then allRacingSimTires.cancelFormationWarmup() end") end
  s.formationWarmupId = nil
end

local function goGreen(s, timestamp)
  s.startAt = timestamp
  cancelFormationWarmup(s)
  if s.formationSafetyActive then
    safetyCar.endFormation()
    s.formationSafetyActive = false
  end
  releaseAi(s)
  s.aiLimits = {}
  message("Green flag | The race is underway.")
end

local function isPoleAvailable(s)
  local poleId = s.initialOrder[1].id
  return s.race.states[poleId].active and not s.retired[poleId] and getObjectByID(poleId) ~= nil
end

local function finishLap(s, race, id, endTime)
  if s.finishers[id] or s.retired[id] then return end
  local driver = race.states[id]
  local formationLap = not s.formationCrossed[id]
  s.formationCrossed[id] = true
  local raceTime = elapsed(s, endTime)
  local scored = not formationLap and s.startAt and s.control.mode ~= "red"
    and (not s.checkeredAt or endTime <= s.checkeredAt + finishWindowSeconds)
  if scored and s.trackLimits and not limitsExempt(s, id) then
    trackLimits.sampleAtLine(s.trackLimits, id, s.reportTrackLimit)
  end
  local pole = s.initialOrder[1]
  if not s.startAt and not s.formationGridHeld then
    s.formationCompleted[id] = (s.formationCompleted[id] or 0) + 1
    if id == pole.id and s.rollingGrid then rollingFormation.reset(s.rollingGrid) end
  end
  if not s.startAt and s.startProcedure == "rolling" and s.formationGridHeld ~= true
      and (not s.formationSafetyActive or s.formationSafetyClear)
      and (s.formationCompleted[id] or 0) >= s.formationLaps
      and (id == pole.id or not isPoleAvailable(s)) then
    s.formationCrossed = {[id] = true}
    goGreen(s, endTime)
  end
  local leaderCrossing = scored and isLeader(s, id)
  if leaderCrossing then raceControl.onLeaderLine(s.control) end
  local reachedDistance = s.lapCount and #s.laps[id] + 1 >= s.lapCount
  if leaderCrossing and s.timeLimited and raceTime >= s.durationSeconds and not s.timeFlagLap then
    s.timeFlagLap = #s.laps[id] + 1 + s.lapsAfterTimeLimit
  end
  if leaderCrossing and not s.checkeredAt and (reachedDistance or s.timeFlagLap and #s.laps[id] + 1 >= s.timeFlagLap) then
    s.checkeredAt = endTime
    s.checkeredSeconds = raceTime
    for _, otherId in ipairs(race.vehIds) do
      if otherId ~= s.playerId and race.states[otherId].active and not s.retired[otherId] then
        s.returnTeams[otherId] = true
      end
    end
    message("Chequered flag | Complete this lap.")
  end

  local plannedLaps = race.lapCount
  -- A terminal native lap sends the player straight to the stock mission outro.
  -- Keep the race running while the scored entrants drive back to the pits.
  race.lapCount = math.max(plannedLaps, driver.currentLap + 2)
  s.originalCompleteLap(race, id, endTime)
  race.lapCount = plannedLaps
  local lastLap = driver.historicTimes[#driver.historicTimes]
  if scored and lastLap and lastLap.endTime == endTime then
    local priorFinish = s.laps[id][#s.laps[id]]
    local nativeLap = #driver.historicTimes
    local validTime = not s.redCrossed[id] and not s.trackInvalid[id][nativeLap] and lastLap.lapTime or nil
    s.laps[id][#s.laps[id] + 1] = {lapTime = validTime, rawTime = lastLap.lapTime, elapsed = raceTime,
      stintTime = priorFinish and raceTime - priorFinish.elapsed or lastLap.lapTime, nativeLap = nativeLap}
    if validTime and validTime > 0 then
      local best = s.bestLap[id]
      s.bestLap[id] = math.min(best or validTime, validTime)
    end
    s.redCrossed[id] = nil
    if s.checkeredAt and endTime >= s.checkeredAt then
      local pit = raceAiPit.getCar(s.aiPit, id)
      s.finishers[id] = {at = endTime, returnStatus = s.generic and "settled" or "returning", servicePending = hasPendingService(s, pit),
        service = pit and pit.service and deepcopy(pit.service) or nil}
      if id == s.playerId then
        s.playerFinishAt = endTime
        message(s.generic and "Finish recorded | Wait for the remaining cars to take the flag."
          or "Finish recorded | Return to your pit box or save from the pause panel.")
      elseif not s.generic then
        raceAiPit.beginReturn(s.aiPit, id)
      end
    end
  elseif s.startAt and not formationLap and not scored then
    s.redCrossed[id] = true
  end
end

local function holdFormationGrid(s, held)
  if (s.formationGridHeld == true) == held then return end
  s.formationGridHeld = held
  for _, slot in ipairs(s.initialOrder) do
    local vehicle = getObjectByID(slot.id)
    if vehicle then vehicle:queueLuaCommand(held and "controller.setFreeze(1)" or "controller.setFreeze(0)") end
  end
end

local function assignOpponents(s, options)
  local grid = options.grid
  if grid and #grid == #s.initialOrder then
    for index, slot in ipairs(s.initialOrder) do
      if (grid[index].isPlayer == true) ~= (slot.id == s.playerId) then
        grid = nil
        break
      end
    end
  else
    grid = nil
  end

  local vehicleManager = extensions and extensions.core_vehicle_manager
  local opponentIndex = 0
  for index, slot in ipairs(s.initialOrder) do
    local entry = grid and grid[index]
    s.entries[slot.id] = entry
    if slot.id ~= s.playerId then
      opponentIndex = opponentIndex + 1
      local team = entry and entry.id or (options.opponents or {})[opponentIndex]
      s.opponents[slot.id] = team
      s.opponentNames[slot.id] = entry and entry.name or nil
      s.opponentReliefs[slot.id] = entry and entry.reliefDriverName or nil
      local paintName = teamPaints[team]
      if paintName and (not entry or not entry.model) and vehicleManager and vehicleManager.setVehicleColorsNames then
        vehicleManager.setVehicleColorsNames(slot.id, {paintName})
      end
    end
  end
end

local function findGridPoses(path)
  local poses = {}
  for _, pose in ipairs(path.startPositions and path.startPositions.sorted or {}) do
    local name = type(pose.name) == "string" and pose.name:lower()
    local number = name and tonumber(name:match("start%s+(%d+)%s*$"))
    if number then poses[number] = pose end
  end
  return poses
end

local function orderByGridPoses(cars, poses)
  local ordered = {}
  for index = 1, #cars do
    local pose = poses[index]
    local nearest, best = 1, math.huge
    for candidate, slot in ipairs(cars) do
      local expected = pose:calculateVehiclePosRot(slot.id, false)
      local distance = slot.position:squaredDistance(expected or pose.pos)
      if distance < best then nearest, best = candidate, distance end
    end
    ordered[index] = table.remove(cars, nearest)
  end
  return ordered
end

function M.start(race, player, options)
  if session and session.race == race then return true end
  M.stop()
  options = options or {}
  local playerId = player:getID()
  local startLine = race.path.pathnodes.objects[race.path.startNode]
  if not startLine or not race.states[playerId] or #race.vehIds ~= (options.fieldSize or 4) then return false end
  for _, id in ipairs(race.vehIds) do
    if not race.states[id] or not getObjectByID(id) then return false end
  end
  local openRoute = options.generic and race.path.config.closed == false
  local procedure = options.startProcedure or (options.rollingStart ~= false and "rolling" or "standing")
  if openRoute then procedure = "standing" end
  local preStart = procedure ~= "standing"
  local gridPoses
  if procedure == "standingFormation" or options.gridSlots then
    gridPoses = findGridPoses(race.path)
    for index = 1, #race.vehIds do if not gridPoses[index] then return false end end
  end
  local startDirection = startLine.normal or player:getDirectionVector()
  local sports = options.raceRules or {}
  local pitRules = sports.pit or {}
  local flags = sports.flags
  local selectedSafety = options.safetyCar
  local formationMode = options.formationSafetyCar
  local fullFormation = procedure == "standingFormation" or procedure == "rolling"
  local useFormationCar = fullFormation and (formationMode == "lead" or formationMode == "scout" or formationMode == "grid")
  local safetySettings = (flags or selectedSafety) and {model = selectedSafety and selectedSafety.model,
    config = selectedSafety and selectedSafety.config, speedKph = flags and flags.safetyCarKph, pitSpeedKph = pitRules.speedKph}
  local s = {
    race = race,
    playerId = playerId,
    startLine = startLine,
    originalCompleteLap = race.completeLap,
    originalUpdateVehicle = race.updateVehicle,
    wasRolling = race.path.config.rollingStart,
    durationSeconds = options.durationSeconds or 3600,
    timeLimited = options.timeLimited ~= false,
    lapsAfterTimeLimit = options.lapsAfterTimeLimit or 0,
    lapCount = openRoute and 1 or options.lapCount,
    generic = options.generic == true,
    startProcedure = procedure,
    formationLaps = fullFormation and options.formationLaps or 1,
    rollingRelease = procedure == "rolling" and options.rollingRelease or "line",
    mandatoryService = options.generic ~= true and options.mandatoryService ~= false,
    driverChange = options.driverChange ~= false,
    formationSpeedKph = flags and flags.formationSpeedKph or 80,
    formationPenaltySeconds = flags and flags.formationPenaltySeconds or 5,
    formationPassEnforced = not flags or flags.enforcePass ~= false,
    formationSpeedEnforced = not flags or flags.enforceSpeed ~= false,
    pitRules = pitRules,
    pitSpeedKph = pitRules.speedKph or 50,
    trackRules = sports.trackLimits or {},
    careerFamily = options.careerFamily,
    pitOpenSeconds = options.pitOpenSeconds or 1500,
    pitCloseSeconds = options.pitCloseSeconds or 2100,
    driverName = options.driverName or "You",
    reliefDriverName = options.reliefDriverName or "Your teammate",
    formationStartedAt = race.time,
    seenStops = 0,
    initialOrder = {},
    entries = {},
    opponents = {},
    opponentNames = {},
    opponentReliefs = {},
    laps = {},
    bestLap = {},
    formationCrossed = {},
    formationCompleted = {},
    formationPenalties = {},
    gridReturning = {},
    gridParked = {},
    redCrossed = {},
    aiLimits = {},
    activeDriverIds = {},
    aiPitPenalties = {},
    trackInvalid = {},
    trackOffences = {},
    penalties = {},
    finishers = {},
    retired = {},
    returnTeams = {}
  }
  session = s
  s.reportTrackLimit = function(id, _, event, revision) recordTrackLimit(s, id, event, revision) end
  s.control = raceControl.new(race, playerId, message, function(id, code, label, penalty, detail)
    recordPenalty(s, code, label, penalty, "time_penalty", detail, id)
    if id == s.playerId then message(string.format("%s | %d-second time penalty.", label, penalty / 1000)) end
  end, flags, not s.generic, safetySettings)

  race.path.config.rollingStart = preStart
  if not preStart then s.startAt = race.time end
  for _, id in ipairs(race.vehIds) do
    s.laps[id], s.penalties[id] = {}, {}
    s.trackInvalid[id] = {}
    local vehicle = getObjectByID(id)
    if vehicle then
      local position = vehicle:getPosition()
      local forward = vehicle:getDirectionVector()
      local heading = gridPoses and vec3(forward.x, forward.y, 0):normalized() or nil
      table.insert(s.initialOrder, {id = id, distance = (position - startLine.pos):dot(startDirection),
        position = gridPoses and vec3(position) or nil, heading = heading,
        left = heading and vec3(-heading.y, heading.x, 0) or nil})
      if preStart and id ~= playerId then
        setAiLimit(vehicle, s.formationSpeedKph / 3.6)
      end
    end
    local driver = race.states[id]
    if preStart then
      driver.waitingForRollingStart = true
      driver.currentSegments = {}
      race:findNextPathnodes(id)
    else
      s.formationCrossed[id] = true
      if driver.waitingForRollingStart then
        driver.waitingForRollingStart = false
        driver.currentSegments = race.path.config.startSegments
        race:findNextPathnodes(id)
      end
    end
  end

  if options.gridSlots then
    s.initialOrder = orderByGridPoses(s.initialOrder, gridPoses)
  else
    table.sort(s.initialOrder, function(a, b)
      if a.distance == b.distance then return a.id < b.id end
      return a.distance > b.distance
    end)
  end
  for index, slot in ipairs(s.initialOrder) do
    if slot.id == playerId then s.playerGridIndex = index break end
  end
  if procedure == "standingFormation" then
    for index, slot in ipairs(s.initialOrder) do
      slot.number = index
      if slot.id == playerId then s.playerGridSlot = slot end
    end
  end
  assignOpponents(s, options)
  if s.rollingRelease == "gt" then s.rollingGrid = rollingFormation.new(race, startLine, s.initialOrder, playerId) end
  if s.trackRules.enabled ~= false then s.trackLimits = trackLimits.new(race) end
  if not s.generic then
    s.aiPit = raceAiPit.new(race, playerId, s.pitOpenSeconds, s.pitCloseSeconds, s.opponents,
      s.mandatoryService, s.driverChange, s.pitSpeedKph)
    s.formationTireWarmup = s.aiPit ~= nil and fullFormation and options.formationTireWarmup == true
      and options.weatherKind ~= "rain" and options.weatherKind ~= "snow"
    if s.aiPit and (useFormationCar or not flags or flags.safetyCar ~= false) then
      local initialSafetySettings = safetySettings
      if useFormationCar and formationMode == "grid" then
        initialSafetySettings = deepcopy(safetySettings or {})
        initialSafetySettings.formationGridLeader = getObjectByID(s.initialOrder[1].id)
      end
      safetyCar.start(race, s.aiPit.route, initialSafetySettings)
    end
    practice.start(race, player)
  end
  race.completeLap = function(activeRace, id, endTime) finishLap(s, activeRace, id, endTime) end
  race.updateVehicle = function(activeRace, id, dt)
    if s.finishers[id] or s.retired[id] or (not s.startAt and s.gridParked[id]) then return end
    local driver = activeRace.states[id]
    local waiting = driver.waitingForRollingStart
    s.originalUpdateVehicle(activeRace, id, dt)
    if procedure == "rollingApproach" and waiting and not driver.waitingForRollingStart then
      s.formationCrossed[id] = true
      if not s.startAt and (id == s.initialOrder[1].id or not isPoleAvailable(s)) then
        goGreen(s, driver.startTime)
      end
    end
  end

  if useFormationCar and s.aiPit and safetyCar.beginFormation(formationMode, startLine,
      getObjectByID(s.initialOrder[1].id), s.formationSpeedKph,
      {laps = s.formationLaps, callInKph = s.rollingRelease == "gt" and 50 or nil,
        holdUntilPitEntry = s.rollingRelease == "gt" or s.rollingRelease == "endurance"}) then
    s.formationSafetyActive, s.formationSafetyMode = true, formationMode
    s.formationSafetyPhase = formationMode == "grid" and "grid" or "departing"
    if formationMode == "grid" then
      local pole = getObjectByID(s.initialOrder[1].id)
      s.wetLaunch = {line = pole:getPosition(), direction = pole:getDirectionVector(), cleared = {}}
    end
    holdFormationGrid(s, true)
    message(formationMode == "grid" and "Safety car on the grid | Wait for the formation signal."
      or "Formation car leaving the pits | Hold your grid position.")
  elseif useFormationCar then
    s.formationSafetyPhase = "failed"
    message("Safety car route unavailable | Follow the pole sitter on the formation lap.")
  elseif procedure == "standingFormation" then
    message(string.format("Formation lap | Stay below %d km/h. Stop in your grid box at the end of the lap.", s.formationSpeedKph))
  elseif preStart then
    local phase = procedure == "rollingApproach" and "Rolling approach" or "Formation lap"
    message(string.format("%s | Maintain grid order and stay below %d km/h until green at the line.", phase, s.formationSpeedKph))
  else
    message("Green flag | The race is underway.")
  end
  return true
end

local function capAi(s, id, speed)
  local limit = speed and math.floor(speed / 2 + 0.5) * 2 or false
  if s.aiLimits[id] == limit then return end
  s.aiLimits[id] = limit
  local vehicle = getObjectByID(id)
  if vehicle then
    setAiLimit(vehicle, limit and limit / 3.6 or nil)
    vehicle:queueLuaCommand("ai.setAvoidCars('on')")
  end
end

local function updateFormationSafety(s, dt)
  if not s.formationSafetyActive then return end
  local status = safetyCar.updateFormation(dt)
  local previous = s.formationSafetyPhase
  s.formationSafetyPhase, s.formationSafetyClear, s.formationSafetyVehicle = status.phase, status.clear, status.vehicle
  s.formationApproachKph = status.speedLimitKph
  if s.formationGridHeld and (status.ready or status.failed) then
    s.formationStartedAt = s.race.time
    holdFormationGrid(s, false)
  end
  if previous == status.phase then return end
  s.formationPhaseChangedAt = s.race.time
  if status.clear and not status.failed and s.formationSafetyMode == "grid" then
    s.lapCount = raceDistance.afterSafetyCarFormation(s.lapCount, s.formationLaps)
  end
  local waitForPitEntry = s.rollingRelease == "gt" or s.rollingRelease == "endurance"
  if (status.phase == "pitting" and not waitForPitEntry) or (status.phase == "clear" and waitForPitEntry) then
    local pole = getObjectByID(s.initialOrder[1].id)
    s.rollingHandoffAt = s.race.time
    s.rollingHandoffKph = pole and math.max(18, math.min(s.formationSpeedKph, pole:getVelocity():length() * 3.6))
      or s.formationSpeedKph
  end
  if status.failed then
    message("Formation safety car unavailable | Continue in grid order.")
  elseif status.phase == "scouting" then
    message("Safety car reconnaissance lap | Hold your grid position.")
  elseif status.phase == "leading" then
    message("Formation lap | Follow the safety car in grid order.")
  elseif status.phase == "approaching" then
    message("Leading car slowing for pit entry | Form up and slow to 50 km/h.")
  elseif status.phase == "pitting" then
    local nextStep = s.startProcedure == "standingFormation" and "Return to your grid box."
      or waitForPitEntry and "Maintain formation until the leading car leaves the track."
      or "The pole sitter controls the pace until the line."
    message("Formation car in this lap | " .. nextStep)
  elseif status.phase == "clear" and waitForPitEntry then
    message("Leading car has entered the pits | The pole sitter controls the pace until the line.")
  end
end

local function formationSpeedLimit(s, index)
  local launch = s.wetLaunch
  if launch then
    local id = s.initialOrder[index].id
    if not launch.cleared[id] then
      local car = getObjectByID(id)
      launch.cleared[id] = car and (car:getPosition() - launch.line):dot(launch.direction) >= 0.5
      if not launch.cleared[id] then return math.min(s.pitSpeedKph, s.formationSpeedKph) end
    end
  end
  if s.formationApproachKph then return math.min(s.formationApproachKph, s.formationSpeedKph) end
  if s.rollingHandoffAt and s.rollingRelease == "gt" then
    return math.min(110, 50 + 12 * math.max(0, s.race.time - s.rollingHandoffAt))
  elseif s.rollingHandoffAt and s.rollingRelease == "endurance" and index == 1 then
    return s.rollingHandoffKph
  end
  return s.formationSpeedKph
end

local function inFinalFormationSector(s, id)
  if (s.formationCompleted[id] or 0) < s.formationLaps - 1 then return false end
  local driver = s.race.states[id]
  if driver.waitingForRollingStart then return false end
  for _, segment in ipairs(driver.currentSegments) do
    local route = s.race.path.config.graph[segment]
    if route and route.lastInLap then return true end
  end
  return false
end

local function warmupStraight(path, index, position, heading)
  index = index or 1
  local distance = 0
  for i = index, math.min(index + 7, #path - 1) do
    local point, nextPoint = path[i].pos, path[i + 1].pos
    local segment = nextPoint - point
    local length = segment:length()
    if length > 0.1 then
      local direction = segment / length
      if direction:dot(heading) < 0.985 then return false end
      local metresLeft = i == index and math.max(0, length - math.max(0, (position - point):dot(direction))) or length
      distance = distance + metresLeft
      if distance >= 26 then return true end
    end
  end
  return false
end

local function tryFormationWarmup(s, slot, car, speed, limit)
  if not s.formationTireWarmup or not raceAiPit.getCar(s.aiPit, slot.id) or slot.id == s.playerId
      or s.gridReturning[slot.id] or s.rollingHandoffAt or s.formationApproachKph then return end
  local now = s.race.time
  if now < (s.nextFormationWarmupAt or s.formationStartedAt + 3) or now < (slot.nextWarmupAt or 0)
      or speed < 26 or limit - speed < 10 then return end

  local position = car:getPosition()
  if now - s.formationStartedAt > 15 and position:squaredDistance(s.startLine.pos) < 175 ^ 2 then return end
  local heading = car:getDirectionVector()
  if not warmupStraight(s.race.aiDetailedPath or {}, s.race.states[slot.id].aiPathIdx, position, heading) then return end

  local function obstructs(vehicle)
    if not vehicle then return false end
    local offset = vehicle:getPosition() - position
    local along = offset:dot(heading)
    return offset:squaredLength() < 9 ^ 2
      or (along > 0 and along < 13 + speed / 3.6 * 0.4 and (offset - heading * along):squaredLength() < 5 ^ 2)
  end
  if obstructs(s.formationSafetyVehicle) then return end
  for _, other in ipairs(s.initialOrder) do
    if other.id ~= slot.id and obstructs(getObjectByID(other.id)) then return end
  end
  s.formationWarmupId, s.nextFormationWarmupAt, slot.nextWarmupAt = slot.id, now + 2.5, now + 15
  car:queueLuaCommand(string.format("if allRacingSimTires then allRacingSimTires.beginFormationWarmup(%.2f) end", limit / 3.6))
end

local function observeRollingStart(s, orderOnly)
  if not orderOnly and s.rollingGrid and inFinalFormationSector(s, s.initialOrder[1].id) then
    s.rollingRows = rollingFormation.update(s.rollingGrid, s.retired, formationSpeedLimit(s, 1))
  end
  for index, slot in ipairs(s.initialOrder) do
    local car = getObjectByID(slot.id)
    if car and s.race.states[slot.id].active and not s.gridParked[slot.id] and not s.retired[slot.id]
        and (not orderOnly or not s.formationCrossed[slot.id]) then
      local speed = car:getVelocity():length() * 3.6
      local limit = formationSpeedLimit(s, index)
      if not orderOnly and s.formationSpeedEnforced and speed > limit + 6
          and (not s.formationApproachKph or s.race.time - (s.formationPhaseChangedAt or 0) >= 3) then
        recordFormationPenalty(s, slot.id, "FORMATION_SPEED", "Formation speeding",
          string.format("%.1f km/h recorded during the %d km/h formation lap.", speed, limit))
      end
      local previousSlot = s.initialOrder[index - 1]
      local ahead = previousSlot and getObjectByID(previousSlot.id) or s.formationSafetyVehicle
      local rowReference, rowGap = rollingFormation.getReference(s.rollingGrid, slot.id, s.retired)
      ahead = rowReference or ahead
      if ahead then
        local separation = ahead:getPosition() - car:getPosition()
        if separation:squaredLength() < 60 ^ 2 and car:getDirectionVector():dot(ahead:getDirectionVector()) > 0.65 then
          local along = separation:dot(ahead:getDirectionVector())
          local gap = rowGap or (s.formationTireWarmup and not s.rollingHandoffAt and 22 or 8)
          limit = math.min(limit, math.max(0, ahead:getVelocity():length() * 3.6 + (along - gap) * 1.7))
          if along < -5 and ahead:getVelocity():length() > 2 and s.formationPassEnforced then
            local isSafety = ahead == s.formationSafetyVehicle
            recordFormationPenalty(s, slot.id, isSafety and "FORMATION_SAFETY_CAR_PASS" or "FORMATION_ORDER",
              isSafety and "Overtaking the formation safety car" or "Formation order violation",
              string.format("The car passed the %s before green (%.1f m).", isSafety and "safety car" or "car ahead", -along))
          end
        end
      end
      if not orderOnly then
        if index == 1 and s.rollingRows and s.rollingRows.active and not s.rollingRows.ready then
          limit = math.max(0, limit - 4)
        end
        if slot.id ~= s.playerId and not s.gridReturning[slot.id] then capAi(s, slot.id, limit) end
        tryFormationWarmup(s, slot, car, speed, limit)
      end
    end
  end
end

local function updatePit(s, player, dt)
  local position = player:getPosition()
  local raceElapsed = elapsed(s)
  if s.mandatoryService and not s.windowAnnounced and raceElapsed >= s.pitOpenSeconds then
    s.windowAnnounced = true
    message(s.driverChange and "Pit window open | Change all four tires and hand over to your teammate."
      or "Pit window open | Change all four tires.")
  elseif s.mandatoryService and not s.closeAnnounced and raceElapsed >= s.pitCloseSeconds then
    s.closeAnnounced = true
    message("Pit window closed.")
  end

  local entryFraction = pitLayout.crossing(s.previousPosition, position, entry)
  if not s.inPit and entryFraction then
    s.inPit = true
    s.entrySeconds = math.max(0, raceElapsed - dt * (1 - entryFraction))
    s.entryUnderRed = s.control.mode == "red"
    s.pitViolation = 0
    s.pitIncident = nil
    s.pitPeak = 0
    message(string.format("Pit lane | %d km/h speed limit.", s.pitSpeedKph))
  end
  local speed = s.inPit and math.floor(player:getVelocity():length() * 360 + 0.5) or 0
  local penalty = speedingPenalty(s, speed)
  if penalty > 0 and speed > s.pitPeak then
    s.pitPeak = speed
    local outcome = penalty == 20000 and (s.pitRules.fixedSpeedPenaltySeconds or 0) == 0 and "drive_through_converted" or "time_penalty"
    local detail = string.format("Peak %.2f km/h in a %d km/h pit lane.", speed / 100, s.pitSpeedKph)
    if s.pitIncident then
      s.pitIncident.seconds = penalty / 1000
      s.pitIncident.outcome = outcome
      s.pitIncident.detail = detail
    else
      s.pitIncident = recordPenalty(s, "PIT_SPEED", "Pit-lane speeding", penalty, outcome, detail)
    end
  end
  if penalty > (s.pitViolation or 0) then
    s.pitViolation = penalty
    if penalty == 20000 and (s.pitRules.fixedSpeedPenaltySeconds or 0) == 0 then
      message("Pit speeding | Drive-through converted to a 20-second time penalty.")
    else
      message(string.format("Pit speeding | %d-second time penalty.", penalty / 1000))
    end
  end

  local stops = practice.getState().pit.stops
  if s.mandatoryService and stops > s.seenStops then
    s.seenStops = stops
    local entrySeconds = s.entrySeconds
    if s.inPit and entrySeconds and entrySeconds >= s.pitOpenSeconds and entrySeconds < s.pitCloseSeconds
        and not s.entryUnderRed and not s.service then
      s.service = {entrySeconds = entrySeconds, fourTiresChanged = true, driverChanged = s.driverChange}
      if s.driverChange then s.driverName = s.reliefDriverName end
      message(s.driverChange and ("Mandatory service complete | " .. s.driverName .. " begins the second stint.")
        or "Mandatory service complete | Fresh tires fitted.")
    elseif not s.service then
      message("This stop does not count toward the mandatory pit window.")
    end
  end

  if s.inPit and pitLayout.crossing(s.previousPosition, position, exit) then
    local seconds = s.pitRules.closedExitPenaltySeconds or 20
    if not s.pitExitOpen and s.pitRules.enforceClosedExit ~= false and seconds > 0 then
      recordPenalty(s, "PIT_EXIT_CLOSED", "Leaving a closed pit exit", seconds * 1000,
        seconds == 20 and "drive_through_converted" or "time_penalty",
        "The car crossed the pit exit while Race Control closed it.")
      message(string.format("Closed pit exit | %d-second time penalty.", seconds))
    end
    s.inPit = false
    s.entrySeconds = nil
  end
  s.previousPosition = position

  local box = vec3(pitLayout.x, pitLayout.y, pitLayout.z)
  if (position - box):squaredLength() < 220 ^ 2 then
    drawPitLine(entry)
    drawPitLine(exit)
  end
end

local function checkAiPitSpeed(s, id, pit)
  if not pit or not pit.visit or not pit.entrySeconds then return end
  local observed = s.aiPitPenalties[id]
  if not observed or observed.visit ~= pit.visit then
    observed = {visit = pit.visit}
    s.aiPitPenalties[id] = observed
  end
  local seconds = s.pitRules.closedExitPenaltySeconds or 20
  if pit.closedExit and not observed.closedExit and s.pitRules.enforceClosedExit ~= false and seconds > 0 then
    observed.closedExit = true
    recordPenalty(s, "PIT_EXIT_CLOSED", "Leaving a closed pit exit", seconds * 1000,
      seconds == 20 and "drive_through_converted" or "time_penalty",
      "The car crossed the pit exit while Race Control closed it.", id)
  end
  local centiKmh = math.floor((pit.peakKph or 0) * 100 + 0.5)
  local milliseconds = speedingPenalty(s, centiKmh)
  if milliseconds <= 0 then return end
  local outcome = milliseconds == 20000 and (s.pitRules.fixedSpeedPenaltySeconds or 0) == 0 and "drive_through_converted" or "time_penalty"
  local detail = string.format("Peak %.2f km/h in a %d km/h pit lane.", centiKmh / 100, s.pitSpeedKph)
  if observed.speeding then
    observed.speeding.seconds = milliseconds / 1000
    observed.speeding.outcome = outcome
    observed.speeding.detail = detail
  else
    observed.speeding = recordPenalty(s, "PIT_SPEED", "Pit-lane speeding", milliseconds, outcome, detail, id)
  end
end

local function stopRetiredDriver(s, id, vehicle, reason)
  s.retired[id] = reason
  local driver = s.race.states[id]
  if id == s.playerId then
    s.playerRetiredAt = s.race.time
  else
    driver.active = false
    if not s.startAt and s.startProcedure == "standingFormation" then
      teamPits.cancelBayManeuver(id)
      if vehicle then teamPits.hold(vehicle) end
    elseif vehicle and not raceAiPit.stopInPitLane(s.aiPit, id, vehicle, reason) then
      teamPits.hold(vehicle)
    end
  end
  -- The native race cleanup resolves the vehicle without checking for nil.
  if not vehicle then driver.isAiVeh = false end
end

local function enteringGrid(s, id)
  if s.gridReturning[id] then return true end
  if s.formationSafetyActive and not s.formationSafetyClear and s.formationSafetyPhase ~= "pitting" then return false end
  s.gridReturning[id] = inFinalFormationSector(s, id)
  return s.gridReturning[id]
end

local function gridPathBlocked(s, slot, vehiclePosition, heading, speed, distance)
  local laneSide = vec3(-heading.y, heading.x, 0)
  local lookAhead = math.min(8, 4.5 + speed * 0.65, distance + 2.5)
  for _, other in ipairs(s.initialOrder) do
    local car = other.id ~= slot.id and getObjectByID(other.id)
    if car and car:getVelocity():squaredLength() <= math.max(1.5, speed - 0.8) ^ 2 then
      local otherPosition = car:getPosition()
      local nearby = otherPosition - vehiclePosition
      local ahead = nearby:dot(heading)
      if ahead > 0.25 and ahead < lookAhead and math.abs(nearby:dot(laneSide)) < 2 and math.abs(nearby.z) < 1.8 then
        return true
      end
      local box = otherPosition - slot.position
      if distance < 8 and math.abs(box:dot(slot.heading)) < 2.5 and math.abs(box:dot(slot.left)) < 1.8
          and math.abs(box.z) < 1.8 then return true end
    end
  end
  return false
end

local function updateAiGridApproach(s, slot, vehicle, position, heading, speed, distance, inside, dt)
  if inside and distance <= 1.1 and speed <= 2.6 then
    if slot.gridApproach then teamPits.cancelBayManeuver(vehicle) else teamPits.hold(vehicle) end
    slot.gridBraking = true
    return
  end

  local blocked = gridPathBlocked(s, slot, position, heading, speed, distance)
  if slot.gridApproach then
    slot.gridStillFor = speed <= parkingSpeed and slot.gridStillFor + dt or 0
    if not blocked and slot.gridStillFor < 2.5 then return end
    teamPits.cancelBayManeuver(vehicle)
    slot.gridApproach, slot.gridHeld = nil, true
  end
  if blocked then
    capAi(s, slot.id, 0)
    return
  end

  if teamPits.enterGridSlot(vehicle, slot) then
    slot.gridApproach, slot.gridHeld, slot.gridStillFor = true, nil, 0
    return
  end
  if slot.gridHeld and distance > 2.5 then
    s.race:startAiVehicle(slot.id)
    s.aiLimits[slot.id], slot.gridHeld = nil, nil
  end
  local approachSpeed = distance > 0 and teamPits.getGridApproachSpeed(distance) * 3.6 or 0
  capAi(s, slot.id, math.min(s.formationSpeedKph, approachSpeed))
end

local function parkOnGrid(s, slot, vehicle, dt)
  if not enteringGrid(s, slot.id) then return false end
  local position, heading = vehicle:getPosition(), vehicle:getDirectionVector()
  local offset = position - slot.position
  local along, side = offset:dot(slot.heading), offset:dot(slot.left)
  local speed = vehicle:getVelocity():length()
  local facing = heading:dot(slot.heading)
  local inside = math.abs(along) <= 2.4 and math.abs(side) <= 1.25 and math.abs(offset.z) <= 1.5 and facing >= 0.86
  if slot.id ~= s.playerId and not slot.gridBraking then
    updateAiGridApproach(s, slot, vehicle, position, heading, speed, -along, inside, dt)
  end
  slot.stationaryFor = inside and speed <= parkingSpeed and (slot.stationaryFor or 0) + dt or 0
  if slot.stationaryFor < parkingSeconds then return false end
  if slot.gridApproach then teamPits.cancelBayManeuver(vehicle) end
  vehicle:queueLuaCommand("controller.setFreeze(1)")
  s.gridParked[slot.id] = true
  if not s.regroupStarted then
    s.regroupStarted = true
    message("Form the grid | Stop in your assigned box for the standing start.")
  end
  if slot.id == s.playerId then s.playerGridAt = s.race.time end
  return true
end

local function standingGreen(s)
  local race = s.race
  race.path.config.rollingStart = false
  race.checkpointTimes = {}
  for _, slot in ipairs(s.initialOrder) do
    local id = slot.id
    if s.gridParked[id] then
      local driver = race.states[id]
      driver.currentLap, driver.startTime, driver.aiPathIdx = 0, race.time, 1
      driver.waitingForRollingStart, driver.timeDifferenceToFirst = false, 0
      driver.historicTimes, driver.historicSegments = {}, {}
      driver.currentTimes, driver.currentHistory, driver.completedPacenotes = {}, {}, {}
      driver.bestLapTime, driver.events, driver.eventLog = {}, {}, {}
      driver.currentSegments = race.path.config.startSegments
      if race.recoveryStates then race.recoveryStates[id] = {} end
      race:findNextPathnodes(id)
      s.formationCrossed[id], s.aiLimits[id] = true, nil
      local vehicle = getObjectByID(id)
      if vehicle then
        local position = vehicle:getPosition()
        local rotation = quatFromDir(vehicle:getDirectionVector(), vehicle:getDirectionVectorUp())
        for index, offset in ipairs(driver.wheelOffsets) do
          local corner = rotation * offset + position
          driver.currentCorners[index]:set(corner)
          driver.previousCorners[index]:set(corner)
        end
        vehicle:queueLuaCommand("controller.setFreeze(0)")
        if id ~= s.playerId then
          vehicle:queueLuaCommand("input.event('parkingbrake', 0, 2)")
          race:startAiVehicle(id)
          setAiLimit(vehicle)
        end
      end
    end
  end
  if s.trackLimits then s.trackLimits = trackLimits.new(race) end
  goGreen(s, race.time)
  guihooks.trigger("ScenarioFlashMessage", {{"GO", 1, "", true}})
end

local function drawGridSlot(slot)
  local center = slot.position + vec3(0, 0, 0.15)
  local longitudinal, crosswise = slot.heading * 2.4, slot.left * 1.25
  local corners = {center + longitudinal + crosswise, center + longitudinal - crosswise,
    center - longitudinal - crosswise, center - longitudinal + crosswise}
  local color = ColorF(1, 0.8, 0.28, 0.95)
  for index, point in ipairs(corners) do debugDrawer:drawLine(point, corners[index % #corners + 1], color) end
  debugDrawer:drawTextAdvanced(center + vec3(0, 0, 0.45), "YOUR GRID BOX " .. slot.number, ColorF(1, 1, 1, 1),
    true, false, ColorI(12, 50, 48, 225))
end

local function regroupGrid(s, player, dt)
  if enteringGrid(s, s.playerId) and not s.gridParked[s.playerId]
      and (player:getPosition() - s.playerGridSlot.position):squaredLength() <= 90 ^ 2 then
    drawGridSlot(s.playerGridSlot)
  end
  local allParked = true
  for _, slot in ipairs(s.initialOrder) do
    local id = slot.id
    if not s.gridParked[id] and not s.retired[id] then
      local vehicle = id == s.playerId and player or getObjectByID(id)
      if not vehicle or not s.race.states[id].active then
        stopRetiredDriver(s, id, vehicle, "Car retired during the formation lap.")
      elseif not parkOnGrid(s, slot, vehicle, dt) then
        if id ~= s.playerId and s.playerGridAt and s.race.time - s.playerGridAt >= gridWaitSeconds then
          stopRetiredDriver(s, id, vehicle, "Car did not reach its grid box after the formation lap.")
        else
          allParked = false
        end
      end
    end
  end
  if not allParked or s.formationSafetyActive and not s.formationSafetyClear then return end
  s.startCountdownAt = s.startCountdownAt or s.race.time
  local remaining = math.ceil(startCountdownSeconds - (s.race.time - s.startCountdownAt))
  if remaining <= 0 then
    standingGreen(s)
  elseif remaining ~= s.countdownRemaining then
    s.countdownRemaining = remaining
    guihooks.trigger("ScenarioFlashMessage", {{tostring(remaining), 1, "", true}})
  end
end

local function playerParking(s, player, dt)
  local finish = s.finishers[s.playerId]
  if not player then return "unavailable" end
  local position = player:getPosition()
  if pitLayout.crossing(s.previousPosition, position, entry) then s.inPit = true end
  if pitLayout.crossing(s.previousPosition, position, exit) then s.inPit = false end
  s.previousPosition = position

  local dx, dy = position.x - pitLayout.x, position.y - pitLayout.y
  local distanceSq = dx * dx + dy * dy
  if distanceSq <= pitLayout.approachRadius ^ 2 then
    drawPitLine(entry)
    drawPitLine(exit)
  end
  local inBox = pitLayout.isInReturnArea(player)
  if inBox then s.inPit = true end
  local stationary = inBox and player:getVelocity():length() <= parkingSpeed
  s.playerStationaryFor = stationary and (s.playerStationaryFor or 0) + dt or 0
  if s.playerStationaryFor >= parkingSeconds then
    if finish.returnStatus ~= "parked" then message("Parked | Wait for the remaining cars to return.") end
    return "parked"
  end
  return "returning"
end

local function updateReturn(s, player, dt, recoveringPlayer)
  local now = s.race.time
  local unfinishedAt = s.checkeredAt + finishWindowSeconds
  local deadline = now
  local settled = true
  for _, id in ipairs(s.race.vehIds) do
    local driver = s.race.states[id]
    local vehicle = id == s.playerId and player or getObjectByID(id)
    local finish = s.finishers[id]
    if id == s.playerId and player and recoveringPlayer then
      -- Let the tow finish before closing the session, even past the in-lap deadline.
      settled = false
    elseif finish then
      local status = finish.returnStatus
      if status == "returning" or (id == s.playerId and status == "parked") then
        if id == s.playerId then
          status = playerParking(s, vehicle, dt)
        elseif vehicle then
          status = raceAiPit.getReturnStatus(s.aiPit, id) or "unavailable"
        else
          driver.isAiVeh = false
          status = "unavailable"
        end
        local parkBy = finish.at + returnWindowSeconds
        if status == "returning" then
          if now >= parkBy then
            status = "timed_out"
            if id ~= s.playerId and vehicle then
              local reason = "The car could not complete its return to the pit box."
              if not raceAiPit.stopInPitLane(s.aiPit, id, vehicle, reason) then vehicle:queueLuaCommand("ai.setMode('stop')") end
            end
          else
            settled = false
            deadline = math.max(deadline, parkBy)
          end
        end
        finish.returnStatus = status
      end
    elseif not s.retired[id] then
      if not vehicle or not driver.active then
        local pit = raceAiPit.getCar(s.aiPit, id)
        stopRetiredDriver(s, id, vehicle, pit and pit.retireReason or "Car retired before taking the chequered flag.")
      elseif now >= unfinishedAt then
        stopRetiredDriver(s, id, vehicle, "Car did not reach the line before the chequered-flag deadline.")
      else
        settled = false
        deadline = math.max(deadline, unfinishedAt + (s.generic and 0 or returnWindowSeconds))
      end
    end
  end
  s.returnRemaining = math.max(0, deadline - now)

  if settled then
    local finish = s.finishers[s.playerId]
    s.finishStatus = finish and "finished" or "retired"
    s.finishReason = s.retired[s.playerId]
    if finish and not s.generic and finish.returnStatus ~= "parked" then
      s.finishReason = "Pit return incomplete. The measured race finish stands."
    end
    s.finalResult = M.result()
  end
end

function M.update(dt, recoveringPlayer)
  local s = session
  if not s or s.finishStatus or not dt or dt <= 0 then return end
  s.recoveringPlayer = recoveringPlayer
  local player = getObjectByID(s.playerId)
  if not s.checkeredAt and (not player or not s.race.states[s.playerId].active) then
    local reason = player and "The race vehicle retired." or "The race vehicle is unavailable."
    stopRetiredDriver(s, s.playerId, player, reason)
    s.finishStatus, s.finishReason = "retired", s.retired[s.playerId]
    s.finalResult = M.result()
    return
  end
  if player and not s.generic and not s.checkeredAt then safetyCar.drawBay(player:getPosition()) end

  if not s.startAt then
    updateFormationSafety(s, dt)
    if s.formationGridHeld then return end
    observeRollingStart(s)
    if s.startProcedure == "standingFormation" then
      regroupGrid(s, player, dt)
    elseif s.startProcedure == "rollingApproach" and not isPoleAvailable(s) then
      for id in pairs(s.formationCrossed) do
        if s.race.states[id].active and getObjectByID(id) then
          goGreen(s, s.race.time)
          break
        end
      end
    end
    return
  end
  local wasRed = s.control.mode == "red"
  if not s.checkeredAt then
    if not s.crossedStartField and (s.rollingRelease == "wet" or s.rollingRelease == "endurance") then
      observeRollingStart(s, true)
      s.crossedStartField = true
      for _, slot in ipairs(s.initialOrder) do
        if s.race.states[slot.id].active and not s.retired[slot.id] and not s.formationCrossed[slot.id] then
          s.crossedStartField = false
          break
        end
      end
    end
    local function readyToRestart()
      if not s.inPit or player:getVelocity():length() > 1 then return false end
      for id, driver in pairs(s.race.states) do
        if id ~= s.playerId and driver.active and not driver.complete then
          local pit = raceAiPit.getCar(s.aiPit, id)
          if pit and not pit.parked then return false end
        end
      end
      return true
    end
    raceControl.update(s.control, dt, function(id)
      if id == s.playerId then return s.inPit end
      local pit = raceAiPit.getCar(s.aiPit, id)
      return pit and pit.inPit
    end, s.aiPit and s.aiPit.route, not s.generic and readyToRestart or nil)
  elseif safetyCar.getPhase() and safetyCar.getPhase() ~= "standby" then
    safetyCar.update(dt)
    if safetyCar.getPhase() == "track" then safetyCar.callIn() end
  end
  local red = s.control.mode == "red"
  if red and not wasRed then
    for _, id in ipairs(s.race.vehIds) do s.redCrossed[id] = true end
  end
  s.pitExitOpen = s.generic or s.checkeredAt ~= nil or not red and raceControl.isPitExitOpen(s.control, exit)
  local courseLimit = not s.checkeredAt and raceControl.getAiCourseLimit(s.control) or nil
  raceAiPit.update(s.aiPit, dt, elapsed(s, s.race.time), not red and not s.checkeredAt, s.pitExitOpen, courseLimit, red)
  for _, id in ipairs(s.race.vehIds) do
    if id ~= s.playerId then
      local pit = raceAiPit.getCar(s.aiPit, id)
      local finish = s.finishers[id]
      if not finish and not s.retired[id] then checkAiPitSpeed(s, id, pit) end
      if pit and pit.retireReason and not finish then s.retired[id] = pit.retireReason end
      if pit and pit.active then
        s.aiLimits[id] = nil -- Pit routing owns the car until it rejoins.
        s.activeDriverIds[id] = nil
      elseif not s.retired[id] then
        if finish and (s.generic or finish.returnStatus == "returning") then
          capAi(s, id, cooldownLimitKph)
        elseif not finish then
          capAi(s, id, not s.checkeredAt and s.control.caps[id] or nil)
          local entry = s.entries[id]
          local relief = pit and pit.service and pit.service.driverChanged
          local driverId = entry and (relief and entry.reliefDriverId or entry.driverId)
          if s.careerFamily and driverId and driverId ~= s.activeDriverIds[id] then
            local vehicle = getObjectByID(id)
            if vehicle then
              local aggression = 0.66 + career.traits(driverId, s.careerFamily).pace * 0.002
              vehicle:queueLuaCommand(string.format("ai.setAggression(%.3f)", aggression))
              s.activeDriverIds[id] = driverId
            end
          end
        end
      end
    end
  end
  if player and not s.generic and not s.playerFinishAt and not s.retired[s.playerId] then
    if not red or s.inPit and not s.entryUnderRed then practice.update(dt) end
    updatePit(s, player, dt)
  end
  trackLimits.update(s.trackLimits, dt, function(id) return limitsExempt(s, id) end, s.reportTrackLimit)
  if s.checkeredAt then updateReturn(s, player, dt, recoveringPlayer) end
end

function M.onTireService(vehicleId, token, success)
  if session then raceAiPit.onTireService(session.aiPit, vehicleId, token, success) end
end

function M.onAiRepairTelemetry(vehicleId, token, report)
  if session then raceAiPit.onRepairTelemetry(session.aiPit, vehicleId, token, report) end
end

function M.onAiRepairComplete(vehicleId, token, request, success)
  if session then raceAiPit.onRepairComplete(session.aiPit, vehicleId, token, request, success) end
end

local function penaltySeconds(penalties)
  local total = 0
  for _, item in ipairs(penalties) do total = total + item.seconds end
  return total
end

function M.canRepair()
  return session ~= nil and not session.generic and session.control.mode ~= "red" and not session.playerFinishAt and not session.finishStatus
end

function M.isInPit()
  return session ~= nil and session.inPit
end

function M.hasPlayerFinished()
  return session ~= nil and session.playerFinishAt ~= nil
end

function M.isPlayerCoolingDown()
  local s = session
  local finish = s and s.finishers[s.playerId]
  return finish ~= nil and finish.returnStatus == "returning" and not s.finishStatus
end

function M.getFinishStatus()
  if session then return session.finishStatus, session.finishReason end
end

function M.getSpectators()
  local s = session
  local rows = {}
  if not s then return rows end
  for index, slot in ipairs(s.initialOrder) do
    local id = slot.id
    if id ~= s.playerId and getObjectByID(id) then
      local entryInfo = s.entries[id]
      local pit = raceAiPit.getCar(s.aiPit, id)
      local finish = s.finishers[id]
      local service = finish and finish.service or not finish and pit and pit.service
      local name = s.opponentNames[id]
      if service and service.driverChanged then name = s.opponentReliefs[id] or name end
      local status = finish and finish.returnStatus or s.checkeredAt and "finishing" or "racing"
      if s.retired[id] or not finish and not s.race.states[id].active then status = "retired" end
      rows[#rows + 1] = {vehicleId = id, name = name or "Opponent " .. index,
        team = entryInfo and entryInfo.team or s.opponents[id], carNumber = entryInfo and entryInfo.carNumber,
        status = status}
    end
  end
  return rows
end

local function getPitReturn(s)
  if s.generic or not s.checkeredAt then return end
  local parked, total = 0, 0
  for id in pairs(s.returnTeams) do
    total = total + 1
    local finish = s.finishers[id]
    if finish and finish.returnStatus == "parked" then parked = parked + 1 end
  end
  local finish = s.finishers[s.playerId]
  return {parked = parked, total = total, playerParked = finish ~= nil and finish.returnStatus == "parked",
    remainingSeconds = s.returnRemaining or finishWindowSeconds + returnWindowSeconds}
end

local function finishedPosition(s, id)
  local position, completedLaps, finish = 1, #s.laps[id], s.finishers[id]
  for otherId, laps in pairs(s.laps) do
    local other = s.finishers[otherId]
    if #laps > completedLaps or #laps == completedLaps and other and
        (other.at < finish.at or other.at == finish.at and otherId < id) then
      position = position + 1
    end
  end
  return position
end

local function driverLap(lap, number)
  if not lap or not lap.rawTime or lap.rawTime <= 0 then return nil end
  return {number = number, timeMs = math.floor(lap.rawTime * 1000 + 0.5), invalid = lap.lapTime == nil}
end

function M.getState()
  local s = session
  if not s then return nil end
  local snapshot = not s.generic and practice.getState() or {pit = {}}
  local driver = s.race.states[s.playerId]
  local raceElapsed = elapsed(s)
  local phase = s.startCountdownAt and "startCountdown" or s.regroupStarted and "regroup"
    or s.startProcedure == "rollingApproach" and "rollingApproach" or "formation"
  if s.finishStatus then phase = "complete"
  elseif s.playerFinishAt then phase = "returning"
  elseif s.checkeredAt then phase = "checkered"
  elseif s.startAt then phase = "green" end

  local pitStatus = snapshot.pit.status
  local pitMessage = snapshot.pit.message
  if s.mandatoryService and not s.startAt then
    pitStatus, pitMessage = "closed", "The mandatory pit window starts when the race goes green."
  elseif s.mandatoryService and snapshot.pit.status == "track" then
    if s.service then
      pitStatus, pitMessage = "completed", "Mandatory pit stop complete."
    elseif raceElapsed < s.pitOpenSeconds then
      pitStatus, pitMessage = "closed", "Mandatory pit window has not opened."
    elseif raceElapsed >= s.pitCloseSeconds then
      pitStatus, pitMessage = "closed", "Mandatory pit window has closed."
    else
      pitStatus, pitMessage = "open", string.format("Pit window open. Enter the marked pit road at %d km/h.", s.pitSpeedKph)
    end
  end
  local pitReturn = getPitReturn(s)
  if s.playerFinishAt and pitReturn then
    if pitReturn.playerParked then
      pitStatus, pitMessage = "parked", "Wait in your pit box while the other cars return."
    else
      pitStatus, pitMessage = "returning", "Return to your pit box or save from the pause panel."
    end
  elseif s.pitExitOpen == false then
    pitMessage = "Pit exit closed. Wait for Race Control to reopen it."
  end

  local flag = s.control.flag or {code = "green", message = "Track clear."}
  if not s.startAt then
    local label, instruction = "Formation lap", "Maintain grid order until green at the line."
    if s.formationGridHeld then
      label = s.formationSafetyPhase == "scouting" and "Safety car reconnaissance lap"
        or s.formationSafetyPhase == "grid" and "Safety car on the grid" or "Safety car leaving pits"
      instruction = "Hold your grid position until Race Control releases the field."
    elseif phase == "startCountdown" then
      label, instruction = "Start in " .. s.countdownRemaining, "Hold position until green."
    elseif phase == "regroup" then
      label, instruction = "Form the grid", "Stop in your assigned box at grid position " .. s.playerGridSlot.number .. "."
    elseif s.formationSafetyPhase == "leading" then
      if s.rollingRelease == "gt" or s.rollingRelease == "endurance" then
        label, instruction = "Leading car on track", "Follow the leading car in grid order."
      else
        label, instruction = "Safety car leading formation", "Follow the safety car in grid order."
      end
    elseif s.formationSafetyPhase == "approaching" then
      label, instruction = "Leading car slowing for the pits", "Close up at 50 km/h and hold your position."
    elseif s.formationSafetyPhase == "pitting" then
      label, instruction = "Formation car entering pits", "Maintain grid order until the start."
    elseif phase == "rollingApproach" then
      label = "Rolling approach"
    elseif s.startProcedure == "standingFormation" then
      instruction = "Maintain grid order and return to your assigned grid box."
    end
    if s.rollingHandoffAt and s.startProcedure == "rolling" then
      label = s.formationSafetyClear and "Pole sitter sets the pace" or label
      if s.rollingRelease == "gt" then
        instruction = "Build speed gradually behind the pole sitter. Wait for green."
      elseif s.rollingRelease == "endurance" then
        instruction = "Hold the pace and keep your position until you cross the line."
      elseif s.rollingRelease == "wet" then
        instruction = "Stay in single file. Overtaking opens at the line."
      end
    end
    if s.rollingRows and s.rollingRows.active then
      instruction = string.format("Form two columns. Take row %d on the %s and hold until green.",
        s.rollingRows.playerRow, s.rollingRows.playerSide)
    end
    flag = {code = "formation", label = label, message = instruction,
      speedLimitKph = phase ~= "startCountdown" and math.floor(formationSpeedLimit(s, s.playerGridIndex) + 0.5) or nil}
  elseif s.checkeredAt then
    local text = "Finish this lap."
    if s.finishStatus then text = "Session complete."
    elseif s.playerFinishAt then
      text = s.generic and "Wait for the remaining cars to take the flag."
        or pitReturn.playerParked and "Stay parked." or "Complete your in-lap."
    end
    flag = {code = "chequered", label = "Chequered flag", message = text}
  end
  local best = s.bestLap[s.playerId]
  local laps = s.laps[s.playerId]
  local position = driver.placement and driver.placement > 0 and driver.placement or nil
  if s.playerFinishAt then position = finishedPosition(s, s.playerId) end

  return {
    phase = phase,
    elapsedSeconds = raceElapsed,
    durationSeconds = s.timeLimited and s.durationSeconds or nil,
    lapCount = s.lapCount,
    remainingSeconds = s.timeLimited and math.max(0, s.durationSeconds - raceElapsed) or nil,
    bestLapMs = best and math.floor(best * 1000 + 0.5) or nil,
    completedLaps = #laps,
    latestDriverLap = driverLap(laps[#laps], #laps),
    trackLimitsUnavailable = s.trackRules.enabled ~= false and not s.trackLimits,
    formationLap = not s.startAt and s.formationLaps > 1
      and math.min(s.formationLaps, (s.formationCompleted[s.playerId] or 0) + 1) or nil,
    formationLaps = not s.startAt and s.formationLaps > 1 and s.formationLaps or nil,
    position = position,
    pitStatus = pitStatus,
    pitMessage = pitMessage,
    pitRemainingSeconds = snapshot.pit.remainingSeconds,
    driverChanged = s.service and s.service.driverChanged or false,
    serviceCompleted = s.service ~= nil,
    mandatoryService = s.mandatoryService,
    driverChange = s.driverChange,
    pitWindowOpenSeconds = s.mandatoryService and s.pitOpenSeconds or nil,
    pitWindowCloseSeconds = s.mandatoryService and s.pitCloseSeconds or nil,
    driverName = s.driverName,
    flag = flag,
    pitReturn = pitReturn,
    speedLimitKph = s.inPit and s.pitSpeedKph or flag.speedLimitKph,
    penalties = s.penalties[s.playerId],
    penaltySeconds = penaltySeconds(s.penalties[s.playerId]),
    tireStatus = snapshot.tireStatus,
    tires = snapshot.tires
  }
end

function M.result()
  local s = session
  if not s then return nil end
  if s.finalResult then return deepcopy(s.finalResult) end
  local driver = s.race.states[s.playerId]
  local order = {}
  for id, state in pairs(s.race.states) do
    local laps = s.laps[id]
    local lastLap = laps[#laps]
    local paceLap = lastLap
    for index = #laps - 1, 0, -1 do
      if not paceLap or not s.trackInvalid[id][paceLap.nativeLap] then break end
      paceLap = laps[index]
    end
    local best = s.bestLap[id]
    local pit = raceAiPit.getCar(s.aiPit, id)
    local finish = s.finishers[id]
    local row = {
      driverId = s.opponents[id],
      isPlayer = id == s.playerId,
      completedLaps = #laps,
      elapsedMs = lastLap and math.floor(lastLap.elapsed * 1000 + 0.5) or nil,
      position = state.placement or 0,
      finished = finish ~= nil,
      active = not finish and not s.retired[id] and state.active == true,
      reason = s.retired[id] or pit and pit.retireReason,
      bestLapMs = best and math.floor(best * 1000 + 0.5) or nil,
      lastLapMs = paceLap and math.floor(paceLap.stintTime * 1000 + 0.5) or nil,
      penalties = s.penalties[id],
      timePenaltySeconds = penaltySeconds(s.penalties[id]),
      pitTracked = pit ~= nil,
      service = finish and finish.service or not finish and pit and pit.service or nil,
      servicePending = finish and finish.servicePending or not finish and hasPendingService(s, pit) or false,
      vehicleId = id,
      finishAt = finish and finish.at
    }
    order[#order + 1] = row
  end
  table.sort(order, function(a, b)
    if a.completedLaps ~= b.completedLaps then return a.completedLaps > b.completedLaps end
    if a.finished ~= b.finished then return a.finished end
    if a.finished then
      if a.finishAt ~= b.finishAt then return a.finishAt < b.finishAt end
      return a.vehicleId < b.vehicleId
    end
    if a.position ~= b.position then return a.position < b.position end
    return a.vehicleId < b.vehicleId
  end)
  for index, row in ipairs(order) do
    if row.finished then row.position = index end
    row.vehicleId, row.finishAt = nil, nil
  end

  local driverLaps = {}
  for number, lap in ipairs(s.laps[s.playerId]) do
    driverLaps[#driverLaps + 1] = driverLap(lap, number)
  end

  return deepcopy({
    service = s.service,
    lapCount = s.lapCount,
    completedLaps = #s.laps[s.playerId],
    driverLaps = driverLaps,
    startPosition = s.startAt and s.playerGridIndex or nil,
    bestLapMs = s.bestLap[s.playerId] and math.floor(s.bestLap[s.playerId] * 1000 + 0.5) or nil,
    leaderLaps = leaderLaps(s),
    elapsedMs = math.floor(elapsed(s) * 1000 + 0.5),
    chequeredMs = s.checkeredSeconds and math.floor(s.checkeredSeconds * 1000 + 0.5) or nil,
    nativePlace = s.playerFinishAt and finishedPosition(s, s.playerId) or driver.placement,
    order = order,
    penalties = s.penalties[s.playerId],
    timePenaltySeconds = penaltySeconds(s.penalties[s.playerId])
  })
end

function M.stop()
  if not session then return end
  local s = session
  session = nil
  cancelFormationWarmup(s)
  holdFormationGrid(s, false)
  raceControl.stop()
  raceAiPit.stop(s.aiPit)
  practice.stop()
  s.race.completeLap = s.originalCompleteLap
  s.race.updateVehicle = s.originalUpdateVehicle
  s.race.path.config.rollingStart = s.wasRolling
  for _, id in ipairs(s.race.vehIds) do
    local vehicle = getObjectByID(id)
    if not s.startAt and s.startProcedure == "standingFormation" then teamPits.cancelBayManeuver(id) end
    if not vehicle then s.race.states[id].isAiVeh = false
    elseif not s.startAt and s.gridParked[id] then vehicle:queueLuaCommand("controller.setFreeze(0)") end
  end
  releaseAi(s)
end

return M
