local M = {}
local pitRepair = require("/lua/ge/extensions/allRacingSim/pitRepair")
local practice = require("/lua/ge/extensions/allRacingSim/practice")
local rivals = require("/lua/ge/extensions/allRacingSim/rivals")
local weekend = require("/lua/ge/extensions/allRacingSim/weekend")
local creator = require("/lua/ge/extensions/allRacingSim/creatorStore")
local series = require("/lua/ge/extensions/allRacingSim/seriesStore")
local rivalCount = #rivals.getEntries()

local events = {
  timeTrial = {
    missionId = "hirochi_raceway/timeTrial/allRacingSim-gtSprintShakedown",
    laps = 1,
    progressKey = "1-false-false",
    resultKey = "results",
    startMessage = "Follow the Time Trial briefing and complete the lap."
  },
  practice = {
    missionId = "hirochi_raceway/timeTrial/allRacingSim-gtSprintPractice",
    laps = 3,
    progressKey = "3-false-false",
    startMessage = "Complete three laps. Look for tire service on the left of the main straight."
  },
  rivals = {
    missionId = "hirochi_raceway/timeTrial/allRacingSim-gtRivals",
    laps = 1,
    opponents = rivalCount,
    progressKey = "1-false-false",
    resultKey = "rivalResults",
    startMessage = "Complete one lap to rank against five simulated rivals."
  },
  clubRace = {
    missionId = "hirochi_raceway/aiRace/allRacingSim-gtClubRace",
    laps = 2,
    opponents = 3,
    progressKey = "default",
    resultKey = "clubResults",
    startMessage = "Take the start from fourth and race three live AI Scintillas."
  }
}

local modeByMission = {}
for mode, event in pairs(events) do modeByMission[event.missionId] = mode end

local profileDir = "/settings/allRacingSim/"
local profilePath = profileDir .. "profile.json"
local versionPath = "/allracingsim/version.json"
local launchTimeoutSeconds = 120

local profile
local profileError
local modVersion
local sessionMode
local activeRace
local clubGridSize
local status = "ready"
local message = "Complete one timed lap to set your first benchmark."
local launchTime = 0

local function isPositiveFinite(value)
  return type(value) == "number" and value > 0 and value < math.huge
end

local function isValidPosition(position, fieldSize)
  return isPositiveFinite(position) and position % 1 == 0 and position <= fieldSize
end

local function validateResults(results, fieldSize)
  if type(results) ~= "table" then return false end
  local resultCount = 0
  for index, result in pairs(results) do
    if not isPositiveFinite(index) or index % 1 ~= 0 or type(result) ~= "table"
        or not isPositiveFinite(result.elapsedMs) or not isPositiveFinite(result.completedAt) then return false end
    if fieldSize and (result.elapsedMs % 1 ~= 0 or result.fieldSize ~= fieldSize
        or not isValidPosition(result.position, fieldSize)) then return false end
    resultCount = resultCount + 1
  end
  return resultCount == #results
end

local function loadProfile()
  local saved = {version = 1, results = {}}
  if FS:fileExists(profilePath) then saved = jsonReadFile(profilePath) end
  if type(saved) ~= "table" or saved.version ~= 1 then return nil end

  for _, event in pairs(events) do
    local key = event.resultKey
    if key then
      if key ~= "results" and saved[key] == nil then saved[key] = {} end
      if not validateResults(saved[key], event.opponents and event.opponents + 1) then return nil end
    end
  end
  return saved
end

local function eventInfo(event)
  return {
    track = "Hirochi Raceway",
    layout = "Short Course",
    car = "Civetta Scintilla Race (Sequential)",
    laps = event.laps,
    opponents = event.opponents
  }
end

local function summarizeResults(resultKey)
  local results = profile and profile[resultKey] or {}
  local recent = {}
  local bestMs, bestPosition
  for index, result in ipairs(results) do
    bestMs = math.min(bestMs or result.elapsedMs, result.elapsedMs)
    if resultKey ~= "results" then bestPosition = math.min(bestPosition or result.position, result.position) end
    if index > #results - 8 then
      recent[#results - index + 1] = {
        elapsedMs = result.elapsedMs,
        completedAt = result.completedAt,
        position = result.position,
        fieldSize = result.fieldSize
      }
    end
  end
  return {bestMs = bestMs, bestPosition = bestPosition, resultCount = #results, recent = recent, latest = recent[1]}
end

function M.getState()
  local timeTrial = summarizeResults("results")
  local rivalResults = summarizeResults("rivalResults")
  rivalResults.targets = rivals.getEntries()
  if rivalResults.latest then
    rivalResults.latest.entries = rivals.classify(rivalResults.latest.elapsedMs).entries
  end
  local busy = weekend.isActive() or status == "launching" or status == "running"
  return {
    status = sessionMode == "weekend" and (weekend.isActive() and "running" or "ready") or status,
    modVersion = modVersion,
    message = message,
    bestMs = timeTrial.bestMs,
    resultCount = timeTrial.resultCount,
    recent = timeTrial.recent,
    session = sessionMode,
    event = eventInfo(events.timeTrial),
    practiceEvent = eventInfo(events.practice),
    rivalsEvent = eventInfo(events.rivals),
    clubRaceEvent = eventInfo(events.clubRace),
    practice = practice.getState(),
    rivals = rivalResults,
    clubRace = summarizeResults("clubResults"),
    weekend = weekend.getState(),
    season = weekend.getSeasonState(),
    creator = creator.getState(busy),
    series = series.getState(busy)
  }
end

local function setStatus(nextStatus, nextMessage)
  status = nextStatus
  message = nextMessage
  local state = M.getState()
  guihooks.trigger("AllRacingSimState", state)
  return state
end

local function startSession(mode)
  if weekend.isActive() then return M.getState() end
  if status == "launching" or status == "running" then return M.getState() end
  local event = events[mode]
  if event.resultKey and profileError then return setStatus("error", profileError) end

  local manager = gameplay_missions_missionManager
  if manager.getForegroundMissionId() or manager.isCurrentlyProcessingStep() or career_career.isActive() then
    return setStatus("error", "Return to the main menu before starting a new AllRacingSim session.")
  end

  local mission = gameplay_missions_missions.getMissionById(event.missionId)
  if not mission then
    return setStatus("error", "The AllRacingSim mission could not be loaded. Check the mod installation.")
  end

  sessionMode = mode
  activeRace = nil
  clubGridSize = nil
  launchTime = 0
  if mode == "practice" then practice.reset() end
  setStatus("launching", "Loading Hirochi Raceway.")
  local settings = {setupModuleVehicles = 1}
  if mode == "clubRace" then
    settings.lapCount = event.laps
    settings.racerCount = event.opponents
  else
    settings.laps = event.laps
  end
  if getCurrentLevelIdentifier() == mission.startTrigger.level then
    manager.startWithFade(mission, settings, {startedFrom = "allRacingSim"})
  else
    manager.startWithLoadingLevel(mission, settings, mission.startTrigger.level, "allRacingSim")
  end
  return M.getState()
end

function M.startSession()
  return startSession("timeTrial")
end

function M.startPractice()
  return startSession("practice")
end

function M.startRivals()
  return startSession("rivals")
end

function M.startClubRace()
  return startSession("clubRace")
end

local function weekendAction(action, ...)
  if sessionMode ~= "weekend" and (status == "launching" or status == "running") then return M.getState() end
  sessionMode = "weekend"
  local succeeded = action(...)
  local state = M.getState()
  state.actionSucceeded = succeeded == true
  guihooks.trigger("AllRacingSimState", state)
  return state
end

function M.newWeekend(format) return weekendAction(weekend.newWeekend, format) end
function M.startWeekendSession() return weekendAction(weekend.startSession) end
function M.retireWeekendSession() return weekendAction(weekend.retire) end
function M.finishWeekendCooldown() return weekendAction(weekend.finishCooldown) end
function M.requestWeekendRecovery() return weekendAction(weekend.requestRecovery) end
function M.watchWeekendCar(id) return weekendAction(weekend.watchCar, id) end
function M.toggleWeekendAutoReturn() return weekendAction(weekend.toggleAutoReturn) end
function M.setAutoRecovery(enabled) return weekendAction(weekend.setAutoRecovery, enabled) end
function M.skipWeekendSession() return weekendAction(weekend.skip) end
function M.newSeason(format) return weekendAction(weekend.newSeason, format) end
function M.openSeasonRound() return weekendAction(weekend.openSeasonRound) end
function M.advanceSeasonRound() return weekendAction(weekend.advanceSeasonRound) end
function M.openStandaloneWeekend() return weekendAction(weekend.openStandaloneWeekend) end

local function libraryAction(section, action, value)
  local allowed = not weekend.isActive() and status ~= "launching" and status ~= "running"
  local succeeded = allowed and action(value) == true
  local state = M.getState()
  state.actionSucceeded = succeeded
  if not allowed then state[section].message = "Finish the current session before making changes." end
  guihooks.trigger("AllRacingSimState", state)
  return state
end

local function creatorAction(action, value)
  return libraryAction("creator", action, value)
end

local function decodePayload(payload)
  local decoded
  if type(payload) == "string" and #payload <= 262144 then
    local parsed, value = pcall(jsonDecode, payload)
    if parsed and type(value) == "table" then decoded = value end
  end
  return decoded
end

local function fromJson(action, payload)
  return creatorAction(action, decodePayload(payload))
end

function M.getCreatorContent(model) return creator.getContent(model) end
function M.openCreatorVehiclePicker(target) return creatorAction(creator.openVehiclePicker, target) end
function M.consumeCreatorVehiclePick() return creator.consumeVehiclePick() end
function M.saveCreatorEvent(payload) return fromJson(creator.create, payload) end
function M.openCreatorEvent(id) return creatorAction(weekend.openCreatorEvent, id) end
function M.advanceCreatorRound() return creatorAction(weekend.advanceCreatorRound) end
function M.refreshCreatorTracks() return creatorAction(creator.refreshTracks) end
function M.openCreatorMap(payload) return fromJson(creator.openMap, payload) end
function M.previewCreatorLayout(payload) return fromJson(creator.previewLayout, payload) end
function M.endCreatorAuthoring() return creatorAction(creator.endAuthoring) end
function M.captureCreatorPose(target) return creatorAction(creator.capturePose, target) end
function M.saveCreatorTrack(payload) return fromJson(creator.saveTrack, payload) end
function M.exportCreatorTrack(id) return creatorAction(creator.exportTrack, id) end

function M.addSeries(payload)
  local options = decodePayload(payload)
  return libraryAction("series", function()
    local definition = options and (options.templateId and creator.getDefinition(options.templateId) or options.definition)
    return series.add(definition, options)
  end)
end

function M.editSeries(payload) return libraryAction("series", series.edit, decodePayload(payload)) end
function M.signSeriesContract(payload) return libraryAction("series", series.signContract, decodePayload(payload)) end
function M.releaseSeriesDriver(payload) return libraryAction("series", series.releaseDriver, decodePayload(payload)) end
function M.respondSeriesMarketOffer(payload) return libraryAction("series", series.respondMarketOffer, decodePayload(payload)) end
function M.approachSeriesMarketTeam(payload) return libraryAction("series", series.approachMarketTeam, decodePayload(payload)) end
function M.setSeriesMarketGoals(payload) return libraryAction("series", series.setMarketGoals, decodePayload(payload)) end
function M.setSeriesMarketEnabled(payload) return libraryAction("series", series.setMarketEnabled, decodePayload(payload)) end
function M.renewSeriesSeason(payload) return libraryAction("series", series.renewSeason, decodePayload(payload)) end
function M.viewSeriesSeason(payload) return libraryAction("series", series.viewSeason, decodePayload(payload)) end
function M.setPlayerSeries(id) return libraryAction("series", series.setPlayer, id) end
function M.viewSeries(id) return libraryAction("series", series.view, id) end
function M.advanceSeriesCalendar() return libraryAction("series", series.advance) end
function M.simulateSeriesRound(id) return libraryAction("series", series.simulateRound, id) end
function M.openSeriesRound(id) return libraryAction("series", weekend.openSeriesRound, id) end

function M.onAnyMissionChanged(change, mission)
  if not mission then return end
  if weekend.isMission(mission.id) then
    weekend.onMissionChanged(change, mission)
    return
  end
  local mode = modeByMission[mission.id]
  if not mode then return end

  if change == "started" then
    sessionMode = mode
    activeRace = nil
    clubGridSize = nil
    if mode == "practice" then practice.reset() end
    if mission._isOngoing then
      setStatus("running", events[mode].startMessage)
    else
      setStatus("error", "BeamNG could not start the session. Check beamng.log for details.")
    end
  elseif change == "stopped" and sessionMode == mode then
    activeRace = nil
    clubGridSize = nil
    if mode == "practice" then practice.stop() end
    if status == "running" or status == "launching" then
      setStatus("abandoned", "Session ended before the finish.")
    end
  end
end

function M.onRaceStarted(details)
  if not sessionMode or not details or not details.race then return end
  local race = details.race
  if weekend.isMission(race.saveFileSuffix) then
    local vehicle = be:getPlayerVehicle(0)
    if vehicle and race.states[vehicle:getID()] then weekend.onRaceStarted(race, vehicle) end
    return
  end
  local event = events[sessionMode]
  if not event then return end
  if race == activeRace or race.saveFileSuffix ~= event.missionId or race.lapCount ~= event.laps then return end
  local vehicle = be:getPlayerVehicle(0)
  if not vehicle or not race.states[vehicle:getID()] then return end
  activeRace = race
  if status == "finished" or status == "abandoned" or (status == "error" and not profileError) then
    setStatus("running", event.startMessage)
  end
  if status ~= "running" then return end
  if sessionMode == "practice" then
    practice.start(race, vehicle)
  elseif sessionMode == "clubRace" then
    clubGridSize = #race.vehIds
    if clubGridSize ~= event.opponents + 1 then
      setStatus("error", "The full four-car grid did not spawn. Restart the race to record a result.")
    end
  end
end

function M.onRaceAborted(details)
  if details and details.race and weekend.isMission(details.race.saveFileSuffix) then return end
  if details and practice.matches(details.race) then
    practice.stop()
    setStatus("abandoned", "Practice ended before the finish.")
  end
end

function M.onClientEndMission()
  weekend.onClientEndMission()
  practice.stop()
  activeRace = nil
  clubGridSize = nil
end

function M.onTireTelemetry(vehicleId, token, payload)
  practice.onTelemetry(vehicleId, token, payload)
  weekend.onTireTelemetry(vehicleId, token, payload)
end

function M.onPitRepairTelemetry(vehicleId, token, payload)
  pitRepair.onTelemetry(vehicleId, token, payload)
  weekend.onRepairTelemetry(vehicleId, token, payload)
end

function M.onPitRepairComplete(vehicleId, token, requestId, success)
  pitRepair.onComplete(vehicleId, token, requestId, success)
  weekend.onRepairComplete(vehicleId, token, requestId, success)
end

function M.onTireService(vehicleId, token, success)
  practice.onService(vehicleId, token, success)
  weekend.onTireService(vehicleId, token, success)
end

function M.onMissionAttemptAggregated(attempt, mission, key)
  if mission and weekend.isMission(mission.id) then
    weekend.onAttempt(attempt, mission)
    return
  end
  if status ~= "running" or not sessionMode or not mission then return end
  local event = events[sessionMode]
  if not event or mission.id ~= event.missionId or key ~= event.progressKey then return end
  local data = attempt and attempt.data
  if not data or attempt.dnf or not isPositiveFinite(data.time)
      or (sessionMode ~= "clubRace" and not isPositiveFinite(data.bestLap)) then
    if sessionMode == "practice" then practice.stop() end
    setStatus("abandoned", "Session ended without a classified finish.")
    return
  end

  if sessionMode == "practice" then
    practice.finish(data.time, data.bestLap)
    setStatus("finished", "GT practice complete. Best lap and tire stops are in the practice panel.")
    return
  end

  if profileError then
    setStatus("error", profileError)
    return
  end

  local elapsedMs = math.floor(data.time * 1000 + 0.5)
  if not isPositiveFinite(elapsedMs) then
    setStatus("error", "BeamNG did not report a valid session time.")
    return
  end
  local bestMs = summarizeResults(event.resultKey).bestMs
  local result = {elapsedMs = elapsedMs, completedAt = os.time()}
  local finishedMessage = (not bestMs or elapsedMs < bestMs) and "New personal best saved." or "Lap time saved."
  if sessionMode == "rivals" then
    local classification = rivals.classify(elapsedMs)
    if not classification then return end
    result.position = classification.position
    result.fieldSize = classification.fieldSize
    finishedMessage = string.format("Timed Rivals result saved. P%d of %d.", result.position, result.fieldSize)
  elseif sessionMode == "clubRace" then
    if not clubGridSize or not isValidPosition(data.place, clubGridSize) then
      setStatus("error", "BeamNG did not report a valid club race classification.")
      return
    end
    result.position = data.place
    result.fieldSize = clubGridSize
    finishedMessage = string.format("GT Club Race result saved. P%d of %d.", result.position, result.fieldSize)
  end
  local results = profile[event.resultKey]
  results[#results + 1] = result
  if not FS:directoryExists(profileDir) then FS:directoryCreate(profileDir, true) end
  if not jsonWriteFile(profilePath, profile, true, nil, true) then
    results[#results] = nil
    setStatus("error", "The lap finished, but AllRacingSim could not write its profile. Check the user folder.")
    return
  end

  setStatus("finished", finishedMessage)
end

function M.onUpdate(dtReal, dtSim)
  weekend.update(dtReal, dtSim)
  if creator.update(dtReal) then guihooks.trigger("AllRacingSimState", M.getState()) end
  if sessionMode == "practice" and status == "running" then practice.update(dtSim) end
  if status ~= "launching" then return end
  launchTime = launchTime + dtReal
  if launchTime >= launchTimeoutSeconds then
    setStatus("error", "The session did not start. Retry from the main menu or check beamng.log.")
  end
end

function M.onExtensionLoaded()
  setExtensionUnloadMode(M, "manual")
  local metadata = FS:fileExists(versionPath) and jsonReadFile(versionPath)
  modVersion = type(metadata) == "table" and type(metadata.version) == "string" and metadata.version or nil
  weekend.load()
  profile = loadProfile()
  if not profile then
    profileError = "The AllRacingSim profile could not be read. Check settings/allracingsim/profile.json in the BeamNG user folder."
    status = "error"
    message = profileError
  end
end

function M.onExtensionUnloaded()
  weekend.interrupt()
  practice.stop()
  setExtensionUnloadMode(M, "auto")
end

return M
