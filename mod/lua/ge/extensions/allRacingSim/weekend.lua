local M = {}

local rules = require("/lua/ge/extensions/allRacingSim/weekendRules")
local raceAdapter = require("/lua/ge/extensions/allRacingSim/weekendRace")
local pitLaneAccess = require("/lua/ge/extensions/allRacingSim/pitLaneAccess")
local pitLayout = require("/lua/ge/extensions/allRacingSim/pitLayout")
local teamPits = require("/lua/ge/extensions/allRacingSim/teamPits")
local spectator = require("/lua/ge/extensions/allRacingSim/spectator")
local practice = require("/lua/ge/extensions/allRacingSim/practice")
local practiceGrid = require("/lua/ge/extensions/allRacingSim/practiceGrid")
local timedPit = require("/lua/ge/extensions/allRacingSim/timedPit")
local trackLimits = require("/lua/ge/extensions/allRacingSim/trackLimits")
local pitRepair = require("/lua/ge/extensions/allRacingSim/pitRepair")
local recovery = require("/lua/ge/extensions/allRacingSim/weekendRecovery")
local season = require("/lua/ge/extensions/allRacingSim/seasonStore")
local creator = require("/lua/ge/extensions/allRacingSim/creatorStore")
local series = require("/lua/ge/extensions/allRacingSim/seriesStore")
local creatorTracks = require("/lua/ge/extensions/allRacingSim/creatorTracks")
local raceWeather = require("/lua/ge/extensions/allRacingSim/raceWeatherLive")
local raceDistance = require("/lua/ge/extensions/allRacingSim/raceDistance")
local timedMission = "hirochi_raceway/timeTrial/allRacingSim-gtWeekendTimed"
local raceMission = "hirochi_raceway/aiRace/allRacingSim-gtWeekendRace"
local lapLimit = 240
local opponentPitLossMs = 18000
local saveDir = "/settings/allracingsim/"
local savePath = saveDir .. "weekend.json"
local optionsPath = saveDir .. "driverOptions.json"
local autoRecoveryDelay = 10
local timedReturnLimit = 270
local startBriefings = {
  standing = "Start from your marked position when the lights go out.",
  standingFormation = "Complete a formation lap in grid order, then stop at your grid position. Wait for the lights to go out before racing.",
  rollingApproach = "Follow the grid to the start line. Hold position until green.",
  rolling = "Complete a formation lap in grid order. Hold position until green at the line."
}
local standalone, live, stopping, missionPatch
local autoRecovery = false
local returningToPaddock = false
local loadError = false
local message = "Choose a format to start a GT Sprint weekend."
local reportTime = 0

function M.onTireService(vehicleId, token, success)
  raceAdapter.onTireService(vehicleId, token, success)
  if live and live.practiceGrid then practiceGrid.onTireService(live.practiceGrid, vehicleId, token, success) end
end

function M.onTireTelemetry(vehicleId, token, payload)
  if live and live.practiceGrid then practiceGrid.onTireTelemetry(live.practiceGrid, vehicleId, token, payload) end
end

function M.onRepairTelemetry(vehicleId, token, payload)
  raceAdapter.onAiRepairTelemetry(vehicleId, token, payload)
  if live and live.practiceGrid then practiceGrid.onRepairTelemetry(live.practiceGrid, vehicleId, token, payload) end
end

function M.onRepairComplete(vehicleId, token, requestId, success)
  raceAdapter.onAiRepairComplete(vehicleId, token, requestId, success)
  if live and live.practiceGrid then practiceGrid.onRepairComplete(live.practiceGrid, vehicleId, token, requestId, success) end
end

function M.isMission(id)
  return id == timedMission or id == raceMission or id ~= nil and
    (live ~= nil and id == live.missionId or stopping ~= nil and id == stopping.missionId)
end

function M.isActive()
  return live ~= nil or stopping ~= nil or returningToPaddock
end

local function currentSave()
  if series.isSelected() then return series.getWeekend() end
  if creator.isSelected() then return creator.getWeekend() end
  if season.isSelected() then return season.getWeekend() end
  return standalone
end

function M.getSeasonState()
  return season.getState(M.isActive())
end

local function canRecover(vehicle)
  if not live or not live.race or live.pending or live.recovery then return false end
  if live.generic then return false end
  local configured = live.session.raceRules
  if configured and not configured.recovery.allowed then return false, "Recovery is disabled for this session." end
  vehicle = vehicle or getObjectByID(live.playerId)
  if not pitRepair.canRecover(vehicle) then return false, "Recovery is available for a damaged or overturned car." end
  if pitRepair.isInBox(vehicle) then return false, "Your car is already in its pit box." end
  if not recovery.canRequest(live.recovery, vehicle) then return false, "Bring the car to a complete stop to request recovery." end
  return true
end

local function canRejoinPractice()
  local configured = live.session.raceRules
  return live.session.kind == "practice" and live.elapsed < live.session.durationSeconds
    and (not configured or configured.recovery.practiceRejoin)
end

local function spectatorCars()
  if not live or not live.race then return {} end
  if live.session.kind == "race" then return raceAdapter.getSpectators() end
  return live.practiceGrid and practiceGrid.getOrder(live.practiceGrid) or {}
end

local function playerCoolingDown()
  if not live or not live.race or live.generic then return false end
  if live.session.kind == "race" then return raceAdapter.isPlayerCoolingDown() end
  return live.timedPlayerFinished and not live.playerParked
end

local function playerHasFinished()
  return live and live.race and (live.timedPlayerFinished or live.session.kind == "race" and raceAdapter.hasPlayerFinished())
end

local function stopPlayerAutoReturn()
  if not live.playerAutoReturn then return end
  live.playerAutoReturn = nil
  local player = getObjectByID(live.playerId)
  if player then player:queueLuaCommand("ai.setMode('disabled')") end
end

local function publishSeason()
  guihooks.trigger("AllRacingSimSeasonState", M.getSeasonState())
end

local function layoutFor(session)
  if not session or not session.trackId then return end
  local layout = creator.getLayout(session.trackId)
  if not layout then return nil, "Install the map and mission used by this round." end
  if session.stagePoints and layout.kind ~= "stage" then
    return layout, "Choose a point-to-point layout for this scored stage."
  end
  if not raceDistance.validTarget(session) or (session.minDistanceKm and layout.kind == "stage") then
    return layout, "Set a valid lap count or choose a circuit with a measured lap length."
  end
  local grid = session.gridLayoutId and creator.getLayout(session.gridLayoutId)
  if session.gridLayoutId and (not grid or grid.level ~= layout.level or #(grid.gridSlots or {}) == 0) then
    return layout, "Choose a saved starting grid on the same map as the race layout."
  end
  if layout.source == "stock" then return layout, nil, grid end
  if session.mandatoryService then return layout, "Mandatory pit stops require the supported Hirochi pit layout." end
  if session.kind == "race" and layout.missionType ~= "aiRace" then
    return layout, "This layout needs an installed AI race mission for this session."
  elseif session.kind ~= "race" and layout.missionType == "aiRace" then
    return layout, "This layout needs a time trial or captured route for this session."
  end
  if (session.start == "standingFormation" or session.start == "rollingApproach") and (not grid or layout.kind ~= "circuit") then
    return layout, "Choose a captured starting grid on this circuit or use Hirochi Short Course."
  end
  return layout, nil, grid
end

function M.getState()
  local saved = currentSave()
  local state = saved and rules.getState(saved) or {schedule = {}, sessions = {}, standings = {}}
  local current = state.current
  state.exists = saved ~= nil
  state.active = M.isActive()
  state.canStart = current ~= nil and not state.active and current.eligible ~= false
  local layout, launchError = layoutFor(current)
  state.startUnavailable = launchError
  state.pitFeatures = layout == nil or layout.source == "stock"
  state.recoveryAllowed = not (current and current.raceRules and current.raceRules.recovery.allowed == false)
  if launchError then state.canStart = false end
  state.canSkip = current ~= nil and not state.active
  local canEnd = live ~= nil and live.phase ~= "loading" and live.pending == nil
  local finished = playerHasFinished()
  state.canRetire = canEnd and not finished
  state.canFinish = canEnd and finished == true
  state.canRecover, state.recoveryReason = canRecover()
  state.autoRecovery = autoRecovery
  state.canCreate = not loadError and not state.active and not season.isSelected() and not creator.isSelected() and not series.isSelected()
  state.seriesRound = series.getRound()
  state.creatorRound = state.seriesRound or creator.getRound()
  state.seasonRound = not state.creatorRound and season.getRound() or nil
  local seriesLayout = not layout and state.seriesRound and creator.getLayout(state.seriesRound.trackId)
  state.track = (layout and layout.name) or (seriesLayout and seriesLayout.name) or (state.creatorRound and state.creatorRound.track)
  state.message = message
  if live then
    if live.race and live.session.kind == "race" then
      local report = raceAdapter.getState() or {}
      report.durationSeconds = live.session.timeLimited ~= false and live.session.durationSeconds or nil
      report.pitWindowOpenSeconds = live.session.mandatoryService ~= false and live.session.pitWindowOpenSeconds or nil
      report.pitWindowCloseSeconds = live.session.mandatoryService ~= false and live.session.pitWindowCloseSeconds or nil
      state.live = report
    else
      local timing = live.timedPit or live.genericTiming
      state.live = {
        phase = live.phase,
        durationSeconds = live.session.durationSeconds,
        elapsedSeconds = live.elapsed,
        remainingSeconds = not live.session.stagePoints and math.max(0, live.session.durationSeconds - live.elapsed) or nil,
        timedStage = live.session.stagePoints,
        bestLapMs = live.bestLapMs,
        completedLaps = live.completedLaps,
        trackLimitsUnavailable = live.race ~= nil and live.trackLimitsEnabled and not live.trackLimits,
        flag = live.timedPit and timedPit.getFlag(live.timedPit, live.phase == "returning" and "chequered" or live.phase),
        penalties = timing and timing.penalties,
        latestDriverLap = timing and timing.latestDriverLap
      }
      if live.phase == "returning" then
        local pitReturn = practiceGrid.getReturnStatus(live.practiceGrid) or {parked = 0, total = 0}
        pitReturn.playerParked = live.playerParked == true
        pitReturn.remainingSeconds = math.max(0, live.session.durationSeconds + timedReturnLimit - live.elapsed)
        state.live.pitReturn = pitReturn
        state.live.flag.message = live.playerParked and "Parked in the pits. Wait for the other cars to return."
          or "Return to your pit box or save from the pause panel."
      end
      if live.generic and live.phase == "chequered" then
        state.live.flag = {code = "chequered", label = "Chequered flag", message = "Finish your current lap."}
      end
      local flag = state.live.flag
      if live.recovery and flag and (flag.code == "green" or flag.code == "out_lap") then
        state.live.flag = {code = "double_yellow", label = "Double yellow",
          message = "Recovery in progress. Slow down and be ready to stop in the incident area."}
      end
    end
    state.live.repair = pitRepair.getState()
    state.live.repairEstimateSeconds = pitRepair.getEstimate()
    state.live.recovery = recovery.getState(live.recovery, canRejoinPractice(), finished)
    state.live.practiceOrder = live.practiceGrid and practiceGrid.getOrder(live.practiceGrid)
    state.live.spectatorId, state.live.watching = spectator.getState()
    state.spectatorCars = spectatorCars()
    state.playerAutoReturn = live.playerAutoReturn ~= nil
    state.canAutoReturn = playerCoolingDown() and not live.recovery and not live.pending or false
  end
  return state
end

local function publish(nextMessage)
  if nextMessage then message = nextMessage end
  guihooks.trigger("AllRacingSimWeekendState", M.getState())
end

local function write(nextSave)
  if series.isSelected() then return series.saveWeekend(nextSave) end
  if creator.isSelected() then return creator.saveWeekend(nextSave) end
  if season.isSelected() then return season.saveWeekend(nextSave) end
  if not FS:directoryExists(saveDir) then FS:directoryCreate(saveDir, true) end
  if not jsonWriteFile(savePath, nextSave, true, nil, true) then return false end
  standalone = nextSave
  return true
end

function M.load()
  creator.load()
  season.load()
  series.load()
  if creator.isSelected() or series.isSelected() then season.closeRound() end
  if FS:fileExists(optionsPath) then
    local options = jsonReadFile(optionsPath)
    autoRecovery = type(options) == "table" and options.autoRecovery == true
  end
  if FS:fileExists(savePath) then
    local existing = jsonReadFile(savePath)
    if not rules.validate(existing) then
      loadError = true
      if not season.isSelected() then publish("The weekend save could not be read. Check settings/allracingsim/weekend.json.") end
    else
      standalone = existing
    end
  end
  if series.isSelected() then
    publish("Saved series round loaded.")
  elseif season.isSelected() then
    publish("Saved championship round loaded.")
  elseif standalone then
    publish("Saved weekend loaded.")
  end
  publishSeason()
end

function M.setAutoRecovery(enabled)
  if type(enabled) ~= "boolean" then return false end
  if autoRecovery == enabled then return true end
  if not FS:directoryExists(saveDir) then FS:directoryCreate(saveDir, true) end
  if not jsonWriteFile(optionsPath, {autoRecovery = enabled}, true, nil, true) then
    publish("Could not save the automatic recovery setting.")
    return false
  end
  autoRecovery = enabled
  if live then
    live.recoverableFor = nil
    live.autoRecoveryFailedAt = nil
  end
  publish()
  return true
end

function M.newWeekend(format)
  if loadError or season.isSelected() or creator.isSelected() or series.isSelected()
      or M.isActive() or (format ~= "full" and format ~= "short") then return false end
  if not write(rules.new(format)) then
    publish("Could not write the weekend save.")
    return false
  end
  publish("Weekend saved. Free Practice 1 is ready.")
  return true
end

local function selectSeason(action, selectedMessage, ...)
  if M.isActive() or not creator.close() or not series.closeRound() then return false end
  local changed = action(...)
  if changed then publish(selectedMessage) end
  publishSeason()
  return changed
end

function M.openCreatorEvent(id)
  if M.isActive() or not series.closeRound() or not creator.open(id) then return false end
  season.closeRound()
  publish("Saved event opened.")
  publishSeason()
  return true
end

function M.advanceCreatorRound()
  if M.isActive() or series.isSelected() or not creator.advance() then return false end
  publish("The next round is ready.")
  return true
end

function M.openSeriesRound(id)
  if M.isActive() or not series.openRound(id) then return false end
  season.closeRound()
  publish("Series round opened.")
  publishSeason()
  return true
end

local function restoreMission()
  creator.restoreMission(missionPatch)
  missionPatch = nil
end

function M.newSeason(format)
  return selectSeason(season.create, "Championship Round 1 is ready.", format)
end

function M.openSeasonRound()
  return selectSeason(season.openRound, "Showing the championship round.")
end

function M.advanceSeasonRound()
  return selectSeason(season.advance, "The next championship round is ready.")
end

function M.openStandaloneWeekend()
  local selectedMessage = "Choose a format to start a GT Sprint weekend."
  if loadError then selectedMessage = "The standalone weekend save could not be read."
  elseif standalone then selectedMessage = "Saved standalone weekend loaded." end
  return selectSeason(season.closeRound, selectedMessage)
end

function M.startSession()
  local saved = currentSave()
  if M.isActive() or not saved then return false end
  local session = rules.getCurrent(saved)
  if not session or session.eligible == false then return false end

  local manager = gameplay_missions_missionManager
  if manager.getForegroundMissionId() or manager.isCurrentlyProcessingStep() or career_career.isActive() then
    publish("Return to the main menu before launching the next session.")
    return false
  end
  local layout, launchError, gridLayout = layoutFor(session)
  if launchError then publish(launchError); return false end
  local generic = layout ~= nil and layout.source ~= "stock"
  local mission, missionError
  if generic then
    mission, missionError = creatorTracks.resolveMission(layout, session.kind)
  else
    mission = gameplay_missions_missions.getMissionById(session.kind == "race" and raceMission or timedMission)
  end
  if not mission then
    publish(missionError or "Could not load the weekend mission. Check the mod installation.")
    return false
  end
  local settings = {setupModuleVehicles = 1}
  local grid, roster = nil, rules.getRoster(saved)
  local nativeLaps = generic and layout.kind == "stage" and session.kind ~= "race" and 1 or lapLimit
  if session.kind == "race" then
    nativeLaps = math.max(lapLimit, (session.lapCount or 0) + 2)
    settings.lapCount = nativeLaps
    settings.racerCount = #roster - 1
    settings.playerStartIndex = session.playerGridPosition or #roster
    if saved.custom then grid = rules.getGrid(saved) end
    if not generic then pitLaneAccess.prepareMission(mission, "race") end
  else
    settings.laps = nativeLaps
    settings.rolling = not generic
    if not generic then timedPit.prepareMission(mission) end
  end
  if saved.custom then
    if session.kind == "race" then
      settings.startText = startBriefings[session.start]
      if session.mandatoryService then
        settings.startText = settings.startText .. (session.driverChange and
          " Change four tires and drivers during the pit window." or " Change four tires during the pit window.")
      end
    elseif not generic then
      settings.startScreenText = string.format("Leave your box at up to %d km/h. Wait for green at pit exit, then complete your out-lap.",
        session.raceRules.pit.speedKph)
    end
    missionPatch, missionError = creator.prepareMission(saved, mission, grid, settings, session, not generic, gridLayout)
    if not missionPatch then publish(missionError); return false end
    session.roster = roster
  end
  live = {missionId = mission.id, session = session, phase = "loading", elapsed = 0, completedLaps = 0, loadingTime = 0,
    generic = generic, nativeLaps = nativeLaps, stage = nativeLaps == 1, gridSlots = gridLayout and gridLayout.gridSlots,
    trackName = layout and layout.name or "Hirochi Raceway · Short Course"}
  publish("Loading " .. session.label .. ".")
  if season.isSelected() then publishSeason() end
  if getCurrentLevelIdentifier() == mission.startTrigger.level then
    manager.startWithFade(mission, settings, {startedFrom = "allRacingSim"})
  else
    manager.startWithLoadingLevel(mission, settings, mission.startTrigger.level, "allRacingSim")
  end
  return true
end

local function commit(outcome)
  if live then outcome.weatherApplication = live.weatherApplication end
  local nextSave, err = rules.resolve(currentSave(), outcome)
  if not nextSave then
    publish(err or "The session result was invalid.")
    return false
  end
  if not write(nextSave) then
    if live then live.pending = outcome end
    publish("Could not save the session result. The result will be retried while the game is open.")
    return false
  end
  if live then
    if live.originalTimedCompleteLap then live.race.completeLap = live.originalTimedCompleteLap end
    stopping = {missionId = live.missionId, returnToPaddock = outcome.returnToPaddock}
    raceWeather.restore(live.weatherSnapshot)
    stopPlayerAutoReturn()
    spectator.stop()
    recovery.stop(live.recovery, live.playerId and getObjectByID(live.playerId))
    if live.practiceGrid then practiceGrid.stop(live.practiceGrid) end
    pitRepair.stop()
    raceAdapter.stop()
    practice.stop()
    live = nil
  end
  local nextSession = rules.getCurrent(nextSave)
  publish(nextSession and ("Result saved. Next session is " .. nextSession.label .. ".")
    or series.isSelected() and "Series round complete. Continue from the Series calendar."
    or "Weekend complete. Final standings saved.")
  if season.isSelected() then publishSeason() end
  return true
end

local function result(status, reason)
  local outcome = {}
  if live.session.kind == "race" and live.race then
    outcome = raceAdapter.result() or {}
    outcome.opponents = {}
    local finishMs = outcome.chequeredMs or rules.estimateRaceFinishMs(live.session)
    for _, driver in ipairs(outcome.order or {}) do
      if driver.driverId and not driver.isPlayer then
        local pitWindowClosed = outcome.elapsedMs and outcome.elapsedMs >= live.session.pitWindowCloseSeconds * 1000
        local mandatory = live.session.mandatoryService ~= false
        local missedObservedService = mandatory and driver.pitTracked and not driver.service and not driver.servicePending and pitWindowClosed
        local row = {
          elapsedMs = driver.elapsedMs,
          bestLapMs = driver.bestLapMs,
          completedLaps = driver.completedLaps,
          service = driver.service,
          penalties = driver.penalties,
          timePenaltySeconds = driver.timePenaltySeconds,
          reason = driver.reason,
          pitTracked = driver.pitTracked
        }
        if driver.finished or not driver.active then
          row.status = driver.finished and "finished" or "retired"
          row.serviceRequired = driver.finished and driver.pitTracked or false
          if mandatory and driver.finished and row.elapsedMs and not driver.pitTracked then
            row.elapsedMs = row.elapsedMs + opponentPitLossMs
            row.reason = "Modeled pit service included."
          end
          outcome.opponents[driver.driverId] = row
        elseif driver.lastLapMs and driver.lastLapMs > 0 and row.elapsedMs then
          -- Keep measured laps and project only the remaining distance from the driver's latest pace.
          local modelService = mandatory and not driver.service and not missedObservedService
          if modelService then row.elapsedMs = row.elapsedMs + opponentPitLossMs end
          local lapsToFlag = math.ceil((finishMs - row.elapsedMs) / driver.lastLapMs)
          local lapsToDistance = live.session.lapCount and (live.session.lapCount - row.completedLaps) or math.huge
          local laps = math.max(1, math.min(lapsToFlag, lapsToDistance))
          row.status = "finished"
          row.simulated = true
          row.serviceRequired = missedObservedService == true
          row.reason = modelService and "Remaining stint and pit service projected." or "Remaining stint projected."
          row.elapsedMs = row.elapsedMs + laps * driver.lastLapMs
          row.completedLaps = row.completedLaps + laps
          outcome.opponents[driver.driverId] = row
        elseif missedObservedService or driver.penalties and #driver.penalties > 0 then
          row.simulateResult = true
          row.serviceRequired = missedObservedService == true
          outcome.opponents[driver.driverId] = row
        end
      end
    end
  elseif live.timedPit then
    outcome.penalties = live.timedPit.penalties
    outcome.driverLaps = timedPit.getDriverLaps(live.timedPit)
    if live.practiceGrid then
      local simulateRemaining = status == "retired" and live.elapsed < live.session.durationSeconds
      outcome.opponents = practiceGrid.getResults(live.practiceGrid, simulateRemaining)
    end
  elseif live.genericTiming then
    outcome.penalties = live.genericTiming.penalties
    outcome.driverLaps = live.fallbackDriverLap and {live.fallbackDriverLap} or timedPit.getDriverLaps(live.genericTiming)
  end
  outcome.status = status
  outcome.reason = outcome.reason or reason
  outcome.sessionId = live.session.id
  outcome.trackName = live.trackName
  outcome.completedLaps = outcome.completedLaps or live.completedLaps
  outcome.bestLapMs = outcome.bestLapMs or live.bestLapMs
  outcome.bestLapSetMs = outcome.bestLapSetMs or live.bestLapSetMs
  outcome.elapsedMs = outcome.elapsedMs or math.floor((live.sportingElapsed or live.elapsed) * 1000 + 0.5)
  return outcome
end

local function finishWeekendSession(status, reason)
  local outcome = result(status, reason)
  outcome.returnToPaddock = true
  return commit(outcome)
end

function M.retire()
  if not live or live.phase == "loading" or live.pending or playerHasFinished() then return false end
  if live.race then return finishWeekendSession("retired", "Player retired. Remaining session simulated.") end
  return finishWeekendSession("skipped", "Player did not start.")
end

function M.finishCooldown()
  if not playerHasFinished() or live.pending then return false end
  return finishWeekendSession("finished")
end

local function playerPitLanePath(route, position)
  local best, first = 12 ^ 2, nil
  for index = 2, #route.inbound do
    local from = route.nodes[route.inbound[index - 1]].pos
    local to = route.nodes[route.inbound[index]].pos
    local dist = position:squaredDistanceToLineSegment(from, to)
    if dist < best then best, first = dist, index end
  end
  if not first then return nil end
  local path = {}
  for index = first, #route.inbound do path[#path + 1] = route.inbound[index] end
  return path
end

function M.toggleAutoReturn()
  if not playerCoolingDown() or live.recovery or live.pending then return false end
  if live.playerAutoReturn then
    stopPlayerAutoReturn()
    spectator.stop()
    publish("You have control. Return to your pit box.")
    return true
  end
  local player = getObjectByID(live.playerId)
  local route = player and teamPits.getRoute("player")
  local inPit = live.timedPit and live.timedPit.inPit or live.session.kind == "race" and raceAdapter.isInPit()
  local path
  if route and inPit then
    path = playerPitLanePath(route, player:getPosition())
  elseif route then
    path = teamPits.getReturnPath(live.race, route, player:getPosition(), player:getDirectionVector())
  end
  if not path or #path == 0 then
    publish("No auto-return route from here. Return to the marked pit box manually.")
    return false
  end
  spectator.releaseHold()
  local configured = live.session.raceRules
  local pitPace = teamPits.laneSpeedForLimit(configured and configured.pit.speedKph)
  teamPits.drive(player, path, inPit and pitPace or 80 / 3.6,
    {[route.brake] = pitPace, [route.entry] = pitPace, [route.stop] = 0})
  live.playerAutoReturn = {previous = player:getPosition(), inPit = inPit, pitPace = pitPace}
  publish("Auto-return engaged. Resume to let your car drive to the pits.")
  return true
end

function M.watchCar(id)
  if not live or not live.race or live.pending or type(id) ~= "number" or id % 1 ~= 0 then return false end
  if id == 0 then
    spectator.stop()
    publish("Viewing your car.")
    return true
  end
  local player = getObjectByID(live.playerId)
  if not player or not live.playerAutoReturn and player:getVelocity():squaredLength() > 0.5 ^ 2 then
    publish("Stop your car safely before watching another driver.")
    return false
  end
  for _, entry in ipairs(spectatorCars()) do
    if entry.vehicleId == id then
      local target = getObjectByID(id)
      local repair = pitRepair.getState()
      local hold = not live.playerAutoReturn and not live.recovery and (not repair or repair.status ~= "inspecting")
      if target and spectator.watch(target, player, hold, entry.name) then
        publish("Watching " .. entry.name .. ".")
        return true
      end
      break
    end
  end
  publish("That car is unavailable to watch.")
  return false
end

local function beginRecovery(vehicle)
  stopPlayerAutoReturn()
  spectator.releaseHold()
  live.recovery = recovery.start(vehicle, live.race)
end

function M.requestRecovery()
  local vehicle = live and live.playerId and getObjectByID(live.playerId)
  local allowed, reason = canRecover(vehicle)
  if not allowed then
    publish(reason or "Recovery is already in progress or the session is unavailable.")
    return false
  end
  beginRecovery(vehicle)
  publish("Recovery requested. Resume the session for the marshals to reach you.")
  return true
end

function M.skip()
  local saved = currentSave()
  if M.isActive() or not saved then return false end
  local current = rules.getCurrent(saved)
  if not current then return false end
  return commit({sessionId = current.id, status = "skipped", reason = "Player skipped the session."})
end

function M.onMissionChanged(change, mission)
  if change == "stopped" and missionPatch and missionPatch.mission == mission then restoreMission() end
  if not live or mission.id ~= live.missionId then return end
  if change == "started" and mission._isOngoing then
    live.phase = "briefing"
    if live.session.weather and not live.weatherApplication then
      live.weatherSnapshot, live.weatherApplication = raceWeather.apply(live.session.weather)
    end
    publish("Read the briefing and start the session.")
  elseif change == "stopped" then
    M.interrupt()
  end
end

function M.onRaceStarted(race, vehicle)
  if not live or live.missionId ~= race.saveFileSuffix or (not live.generic and race.lapCount ~= live.nativeLaps)
      or live.race == race or live.pending then return end
  if live.session.kind ~= "race" then
    -- BeamNG creates a second race object to preview checkpoints in the briefing.
    local mission = gameplay_missions_missions.getMissionById(live.missionId)
    if not mission or not mission.mgr then return end
    local activeTiming
    for _, graph in pairs(mission.mgr.graphs) do
      if graph.name == "Race" then
        for _, node in pairs(graph.nodes) do
          if node.race == race then activeTiming = true end
        end
      end
    end
    if not activeTiming then return end
  end
  if live.originalTimedCompleteLap then live.race.completeLap = live.originalTimedCompleteLap end
  live.race, live.originalTimedCompleteLap = race, nil
  live.startedAt = race.time
  live.playerId = vehicle:getID()
  live.phase = "running"
  live.elapsed = 0
  live.completedLaps = 0
  live.bestLapMs = nil
  live.lapAtExpiry = nil
  if live.session.kind == "race" then
    local session = live.session
    local opponents = {}
    local grid = rules.getGrid(currentSave())
    for _, entry in ipairs(grid) do
      if not entry.isPlayer then opponents[#opponents + 1] = entry.id end
    end
    local attached = raceAdapter.start(race, vehicle, {
      durationSeconds = session.durationSeconds,
      lapCount = session.scheduledLapCount or session.lapCount,
      timeLimited = session.timeLimited,
      lapsAfterTimeLimit = session.lapsAfterTimeLimit,
      gridSlots = live.gridSlots,
      startProcedure = session.start,
      formationSafetyCar = session.formationSafetyCar,
      formationLaps = session.formationLaps,
      rollingRelease = session.rollingRelease,
      formationTireWarmup = session.formationTireWarmup,
      weatherKind = session.weather and session.weather.kind,
      rollingStart = session.rollingStart,
      mandatoryService = session.mandatoryService,
      driverChange = session.driverChange,
      fieldSize = session.roster and #session.roster or 4,
      careerFamily = session.careerFamily,
      generic = live.generic,
      raceRules = session.raceRules,
      safetyCar = session.safetyCar,
      pitOpenSeconds = session.pitWindowOpenSeconds,
      pitCloseSeconds = session.pitWindowCloseSeconds,
      driverName = session.startingDriver,
      reliefDriverName = session.reliefDriver,
      opponents = opponents,
      grid = grid
    })
    if not attached then
      live.race = nil
      live.phase = "briefing"
      publish("The full race grid could not be started. Exit and retry this saved session.")
      return
    end
  elseif not live.generic then
    live.timedPit = timedPit.start(race, vehicle, live.session)
    practice.start(race, vehicle)
  else
    live.genericTiming = {race = race, kind = live.session.kind, driverName = live.session.startingDriver,
      releaseAt = race.time, firstExitAt = race.time, closeAt = race.time + live.session.durationSeconds,
      penalties = {}, restartedLaps = {}, invalid = {}, trackDeletedLaps = {}, driverLaps = {}, validLaps = {},
      deletions = {}, nextDeletion = 1, checkedLaps = 0}
  end
  if live.session.kind ~= "race" then
    live.trackLimitsEnabled = not live.session.raceRules or live.session.raceRules.trackLimits.enabled
    live.trackLimits = live.trackLimitsEnabled and trackLimits.new(race)
    if live.trackLimits then
      local active = live
      local completeLap = race.completeLap
      live.originalTimedCompleteLap = completeLap
      race.completeLap = function(current, id, endTime)
        if live == active and id == active.playerId and not active.recovery and not active.timedPlayerFinished
            and (not active.timedPit or not active.timedPit.inPit) then
          trackLimits.sampleAtLine(active.trackLimits, id, function(_, driver, event, revision)
            timedPit.recordTrackLimit(active.timedPit or active.genericTiming, driver, event, revision)
          end)
        end
        return completeLap(current, id, endTime)
      end
    end
  end
  if not live.generic then pitRepair.start(vehicle) end
  publish(live.timedPit and (live.session.label .. " | Wait for green at pit exit.") or (live.session.label .. " is underway."))
end

function M.onAttempt(attempt, mission)
  if not live or live.pending or live.missionId ~= mission.id then return end
  local data = attempt and attempt.data
  if live.generic and live.session.kind ~= "race" and data and not attempt.dnf
      and type(data.time) == "number" and data.time > 0 then
    local driver = live.race and live.race.states[live.playerId]
    if live.genericTiming and driver and #driver.historicTimes > 0 then
      live.elapsed, live.bestLapMs, live.bestLapSetMs = timedPit.timing(live.genericTiming, driver)
      live.completedLaps = #driver.historicTimes
    else
      local best = type(data.bestLap) == "number" and data.bestLap > 0 and data.bestLap or data.time
      live.bestLapMs, live.bestLapSetMs = math.floor(best * 1000 + 0.5), math.floor(data.time * 1000 + 0.5)
      live.elapsed, live.completedLaps = data.time, 1
      live.fallbackDriverLap = {number = 1, timeMs = live.bestLapMs, invalid = false}
    end
    finishWeekendSession("finished")
  elseif live.race and (not data or attempt.dnf or type(data.time) ~= "number" or data.time <= 0) then
    if not playerHasFinished() then finishWeekendSession("retired", "Car retired. Remaining session simulated.") end
  end
end

function M.interrupt()
  restoreMission()
  raceAdapter.stop()
  stopping = nil
  returningToPaddock = false
  if live then
    if live.originalTimedCompleteLap then live.race.completeLap = live.originalTimedCompleteLap end
    raceWeather.restore(live.weatherSnapshot)
    stopPlayerAutoReturn()
    spectator.stop()
    recovery.stop(live.recovery, live.playerId and getObjectByID(live.playerId))
    if live.practiceGrid then practiceGrid.stop(live.practiceGrid) end
    pitRepair.stop()
    practice.stop()
    live = nil
    publish("Session interrupted. The saved weekend can resume at this session.")
    if season.isSelected() then publishSeason() end
  end
end

local function detectAutoRecovery(vehicle, dt)
  if not autoRecovery or dt <= 0 then return end
  if live.autoRecoveryFailedAt then
    if (vehicle:getPosition() - live.autoRecoveryFailedAt):squaredLength() <= 4 ^ 2 then return end
    live.autoRecoveryFailedAt = nil
  end
  local inPit = live.timedPit and live.timedPit.inPit or live.session.kind == "race" and raceAdapter.isInPit()
  if inPit or not canRecover(vehicle) then
    live.recoverableFor = nil
    return
  end
  live.recoverableFor = (live.recoverableFor or 0) + dt
  if live.recoverableFor >= autoRecoveryDelay then
    live.recoverableFor = nil
    beginRecovery(vehicle)
    publish("Automatic recovery requested. Stay stopped for the marshals.")
  end
end

function M.onClientEndMission()
  if live and live.phase ~= "loading" then M.interrupt() end
end

local function updateGenericTimedSession(dt)
  local driver = live.race.states[live.playerId]
  if not driver then return end
  local timing = live.genericTiming
  trackLimits.update(live.trackLimits, dt, nil, function(_, timedDriver, event, revision)
    timedPit.recordTrackLimit(timing, timedDriver, event, revision)
  end)
  local expiry = timing.closeAt
  live.elapsed, live.bestLapMs, live.bestLapSetMs = timedPit.timing(timing, driver)
  live.completedLaps = #driver.historicTimes
  local lastLap = driver.historicTimes[live.completedLaps]
  if live.session.stagePoints and live.race.time >= expiry and not lastLap then
    finishWeekendSession("retired", "Stage time limit elapsed.")
    return
  end
  if live.race.time >= expiry and not live.stage then
    live.phase = "chequered"
    if lastLap and lastLap.endTime >= expiry or live.race.time >= expiry + timedReturnLimit then finishWeekendSession("finished") end
  end
end

local function updateRecovery(vehicle, dt)
  local request = live.recovery
  if request.positioningFor then
    if pitRepair.isInBox(vehicle) then
      recovery.stop(request, vehicle)
      live.recovery = nil
      live.autoRecoveryFailedAt = nil
      live.recoverableFor = nil
      if playerHasFinished() then
        finishWeekendSession("finished", "Marshals recovered the car after the chequered flag.")
        return true
      end
      timedPit.recoverToPit(live.timedPit, vehicle, live.race.states[live.playerId])
      pitRepair.requireInspection(vehicle)
      publish("Car returned to its pit box.")
      return true
    end
    if recovery.updatePositioning(request, vehicle, dt) == "failed" then
      recovery.stop(request, vehicle)
      live.recovery = nil
      live.autoRecoveryFailedAt = vehicle:getPosition()
      publish("Recovery could not place the car in the pit box. You can request recovery again.")
      return true
    end
    return false
  end

  local stage = recovery.update(request, vehicle, dt)
  if not stage then return false end
  if stage == "cancelled" then
    recovery.stop(request, vehicle)
    live.recovery = nil
    publish("Recovery cancelled because the car moved away.")
  elseif canRejoinPractice() then
    -- The physics thread applies the tow's final placement on a later frame.
    request.positioningFor = 0
    recovery.transferToPit(vehicle)
  else
    recovery.stop(request, vehicle)
    live.recovery = nil
    if playerHasFinished() then
      finishWeekendSession("finished", "Marshals recovered the car after the chequered flag.")
    else
      finishWeekendSession("retired", "Marshals recovered the car to the paddock. No rejoin is permitted in this session.")
    end
  end
  return true
end

local function updateTimedSession(vehicle, dt)
  local driver = live.race.states[live.playerId]
  if not driver then return end
  local pit = live.timedPit
  local previousElapsed = live.elapsed
  live.elapsed = math.max(0, live.race.time - pit.releaseAt)
  if not live.timedPlayerFinished then
    timedPit.update(pit, vehicle, driver, dt)
    trackLimits.update(live.trackLimits, dt, function()
      return live.recovery ~= nil or pit.inPit
    end, function(_, timedDriver, event, revision)
      timedPit.recordTrackLimit(pit, timedDriver, event, revision)
    end)
    live.elapsed, live.bestLapMs, live.bestLapSetMs = timedPit.timing(pit, driver)
    live.completedLaps = #driver.historicTimes
    practice.update(dt, live)
  end
  if not live.gridPrepared then
    live.gridPrepared = true
    live.practiceGrid = practiceGrid.start(live.race, live.session, pit.releaseAt)
  end
  if live.practiceGrid then
    practiceGrid.update(live.practiceGrid, dt, live.race.time >= pit.releaseAt and live.elapsed < live.session.durationSeconds,
      live.recovery and live.recovery.position)
  end
  if live.elapsed > 0 and previousElapsed == 0 then publish(live.session.label .. " is underway.") end
  if live.elapsed < live.session.durationSeconds then return end

  live.phase = live.timedPlayerFinished and "returning" or "chequered"
  local lastLap = driver.historicTimes[#driver.historicTimes]
  if not live.timedPlayerFinished and (pit.inPit or lastLap and lastLap.endTime >= pit.closeAt) then
    live.timedPlayerFinished = true
    live.sportingElapsed = live.elapsed
    live.phase = "returning"
    publish("Finish recorded. Return to your pit box or save from the pause panel.")
  end
  if live.timedPlayerFinished then
    local parked = pitLayout.isInReturnArea(vehicle) and vehicle:getVelocity():squaredLength() <= 0.5 ^ 2
    live.stoppedInBoxFor = parked and (live.stoppedInBoxFor or 0) + dt or 0
    live.playerParked = live.stoppedInBoxFor >= 1
  end
  local timedOut = live.elapsed >= live.session.durationSeconds + timedReturnLimit
  if not live.recovery and (timedOut or live.playerParked and practiceGrid.hasFinished(live.practiceGrid)) then
    finishWeekendSession("finished")
  end
end

local function updatePlayerAutoReturn(vehicle)
  local trip = live.playerAutoReturn
  if not trip then return end
  if not playerCoolingDown() then
    stopPlayerAutoReturn()
    return
  end
  local position = vehicle:getPosition()
  if not trip.inPit and pitLayout.crossing(trip.previous, position, pitLayout.entry) then
    trip.inPit = true
    vehicle:queueLuaCommand(string.format("ai.setSpeed(%.3f); ai.setSpeedMode('limit')", trip.pitPace))
  end
  trip.previous = position
end

local function drawPitBays(position)
  local center = vec3(pitLayout.x, pitLayout.y, pitLayout.z + 1)
  local viewingFrom = select(1, spectator.getState()) and core_camera.getPosition() or position
  if viewingFrom:squaredDistance(center) >= pitLayout.approachRadius ^ 2 then return end
  if playerCoolingDown() then
    debugDrawer:drawTextAdvanced(center, "YOUR PIT BOX", ColorF(1, 1, 1, 1), true, false, ColorI(12, 50, 48, 225))
  end
  if not live.teamBayMarkers then
    live.teamBayMarkers = {}
    for _, entry in ipairs(live.session.roster or rules.getRoster()) do
      if entry.id ~= "player" then
        local bay = teamPits.getBay(entry.id)
        if bay then
          local boxCenter = bay.position - vec3(0, 0, 0.12)
          local length, width = bay.heading * 2.75, bay.left * 1.4
          live.teamBayMarkers[#live.teamBayMarkers + 1] = {
            position = bay.position + vec3(0, 0, 1.2), label = entry.team .. " #" .. entry.carNumber,
            outline = {boxCenter + length + width, boxCenter + length - width,
              boxCenter - length - width, boxCenter - length + width}
          }
        end
      end
    end
  end
  for _, marker in ipairs(live.teamBayMarkers) do
    debugDrawer:drawTextAdvanced(marker.position, marker.label, ColorF(1, 1, 1, 1), true, false, ColorI(12, 50, 48, 225))
    for i, corner in ipairs(marker.outline) do
      debugDrawer:drawLine(corner, marker.outline[i % #marker.outline + 1], ColorF(1, 0.8, 0.28, 0.95))
    end
  end
end

function M.update(dtReal, dtSim)
  if returningToPaddock then
    local router = extensions.ui_router
    local currentRoute = router.getCurrent()
    -- BeamNG opens its main menu after unloading the track. Wait for that route to commit.
    if getMissionFilename() == "" and currentRoute and currentRoute.resolved.name == "menu"
        and not router.isNavigationProtected() then
      returningToPaddock = false
      router.navigate("menu.allRacingSimDebrief")
    end
    return
  end
  if stopping then
    local manager = gameplay_missions_missionManager
    -- The mission's stopped hook fires before BeamNG finishes its cleanup steps.
    if not manager.isCurrentlyProcessingStep() then
      local mission = gameplay_missions_missions.getMissionById(stopping.missionId)
      if mission and mission._isOngoing then
        manager.stop(mission, {ignoreFade = true})
      else
        restoreMission()
        returningToPaddock = stopping.returnToPaddock == true
        stopping = nil
        publish()
        if season.isSelected() then publishSeason() end
        if returningToPaddock then returnToMainMenu() end
      end
    end
  end
  if not live then return end
  if live.phase == "loading" then
    live.loadingTime = live.loadingTime + dtReal
    if live.loadingTime > 120 then
      restoreMission()
      live = nil
      publish("The session did not start. Load the saved weekend to retry.")
      if season.isSelected() then publishSeason() end
    end
    return
  end

  reportTime = reportTime + dtReal
  if live.pending then
    if reportTime >= 5 then
      reportTime = 0
      commit(live.pending)
    end
    return
  end
  if not live.race then return end
  if spectator.update() then publish() end
  local vehicle = getObjectByID(live.playerId)
  if live.session.kind == "race" then
    raceAdapter.update(dtSim, vehicle ~= nil and live.recovery ~= nil)
    local status, reason = raceAdapter.getFinishStatus()
    if status then
      finishWeekendSession(status, reason)
      return
    end
  elseif live.generic then
    updateGenericTimedSession(dtSim)
  elseif vehicle then
    updateTimedSession(vehicle, dtSim)
  end
  if not live or live.pending then return end
  if vehicle and not live.generic then
    updatePlayerAutoReturn(vehicle)
    if dtSim > 0 then drawPitBays(vehicle:getPosition()) end
    detectAutoRecovery(vehicle, dtSim)
    if live.recovery and updateRecovery(vehicle, dtSim) then return end
    local serviceAllowed = not live.recovery and live.phase ~= "chequered" and not playerHasFinished()
      and (live.session.kind ~= "race" or raceAdapter.canRepair())
    local reason = pitRepair.update(vehicle, dtSim, serviceAllowed)
    if reason then
      local outcome = result("retired", reason)
      outcome.returnToPaddock = true
      commit(outcome)
      return
    end
  end
  if reportTime >= 0.5 then
    reportTime = 0
    publish()
  end
end

return M
