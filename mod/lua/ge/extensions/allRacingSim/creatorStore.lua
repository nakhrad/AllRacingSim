local M = {}

local definitions = require("/lua/ge/extensions/allRacingSim/creatorRules")
local rules = require("/lua/ge/extensions/allRacingSim/weekendRules")
local tracks = require("/lua/ge/extensions/allRacingSim/creatorTracks")
local sporting = require("/lua/ge/extensions/allRacingSim/sportingRules")
local climate = require("/lua/ge/extensions/allRacingSim/raceClimate")
local saveDir = "/settings/allracingsim/"
local savePath = saveDir .. "creator.json"
local gridPath = saveDir .. "creatorGrid.vehGroup.json"
local save = {version = 1, nextId = 1, events = {}}
local loadError, capturedPose, savedLayoutId
local captureSequence, savedLayoutSequence = 0, 0
local message = "Create a single event or a multi-round tournament."

local function fail(reason)
  message = reason
  return false
end

local function write(nextSave)
  if not FS:directoryExists(saveDir) then FS:directoryCreate(saveDir, true) end
  if not jsonWriteFile(savePath, nextSave, true, nil, true) then return fail("Could not save the event library.") end
  save = nextSave
  return true
end

function M.load()
  tracks.load()
  if not FS:fileExists(savePath) then return end
  local loaded = jsonReadFile(savePath)
  local function valid()
    if type(loaded) ~= "table" or loaded.version ~= 1 or type(loaded.nextId) ~= "number" or loaded.nextId % 1 ~= 0
        or loaded.nextId < 1 or type(loaded.events) ~= "table" or #loaded.events > 40 then return false end
    local ids = {}
    for _, event in ipairs(loaded.events) do
      local id = type(event) == "table" and event.id
      local sequence = type(id) == "string" and tonumber(id:match("^event%-(%d+)$"))
      local definition = sequence and not ids[id] and definitions.normalize(event.definition)
      if not definition or sequence >= loaded.nextId or type(event.rounds) ~= "table" or #event.rounds < 1
          or #event.rounds > #definition.rounds then return false end
      for index, round in ipairs(event.rounds) do
        if type(round) ~= "table" or round.format ~= "custom" or round.seasonRound ~= index then return false end
        round.custom, round.weatherSeed = definition, id
        if not rules.validate(round) or (index < #event.rounds and rules.getCurrent(round)) then return false end
      end
      event.definition, ids[id] = definition, true
    end
    return not loaded.selectedId or ids[loaded.selectedId] == true
  end
  if valid() then save = loaded else
    loadError = true
    fail("The saved event library could not be read.")
  end
end

local function selected()
  for index, event in ipairs(save.events) do
    if event.id == save.selectedId then return event, index end
  end
end

function M.isSelected() return save.selectedId ~= nil end

function M.getDefinition(id)
  for _, event in ipairs(save.events) do
    if event.id == id then return deepcopy(event.definition) end
  end
end

function M.getWeekend()
  local event = selected()
  return event and event.rounds[#event.rounds]
end

function M.getRound()
  local event = selected()
  if not event then return end
  local index = #event.rounds
  local round = event.definition.rounds[index]
  local layout = tracks.get(round.trackId)
  return {number = index, name = round.name, date = round.date, track = layout and layout.name, eventName = event.definition.name}
end

function M.close()
  if not M.isSelected() then return true end
  return write({version = 1, events = save.events, nextId = save.nextId})
end

function M.create(definition)
  if loadError then return false end
  local config, err = definitions.normalize(definition)
  if not config then return fail(err) end
  for _, round in ipairs(config.rounds) do
    if not tracks.get(round.trackId) or (round.timedTrackId and not tracks.get(round.timedTrackId))
        or (round.raceTrackId and not tracks.get(round.raceTrackId)) then
      return fail("Choose installed or saved layouts for " .. round.name .. ".")
    end
  end
  local ready, issue = definitions.prepareRounds(config, tracks.get)
  if not ready then return fail(issue) end
  local nextSave = deepcopy(save)
  local id, index = definition.id, nil
  if id then
    for key, event in ipairs(nextSave.events) do if event.id == id then index = key; break end end
    local original = index and nextSave.events[index]
    if not original then return fail("That event is no longer in the library.") end
    if #original.rounds > 1 or original.rounds[1].sessionIndex > 1 then
      return fail("This event has results. Save an edited copy to keep the original standings.")
    end
  else
    if #save.events >= 40 then return fail("The event library already has 40 entries.") end
    id, index = "event-" .. nextSave.nextId, #nextSave.events + 1
    nextSave.nextId = nextSave.nextId + 1
  end
  local weekend = rules.newCustom(config, 1)
  weekend.weatherSeed = id
  nextSave.events[index] = {id = id, definition = config, rounds = {weekend}}
  if not write(nextSave) then return false end
  message = config.name .. " saved."
  return true
end

function M.open(id)
  for _, event in ipairs(save.events) do
    if event.id == id then
      if not write({version = 1, events = save.events, nextId = save.nextId, selectedId = id}) then return false end
      message = event.definition.name .. " opened."
      return true
    end
  end
  return fail("That event is no longer in the library.")
end

function M.saveWeekend(weekend)
  local event, index = selected()
  if not event or not rules.validate(weekend) or weekend.seasonRound ~= #event.rounds then return false end
  local nextSave = deepcopy(save)
  nextSave.events[index].rounds[#event.rounds] = weekend
  return write(nextSave)
end

function M.advance()
  local event, index = selected()
  if not event or rules.getCurrent(M.getWeekend()) or #event.rounds >= #event.definition.rounds then
    return fail("Complete this round before advancing the calendar.")
  end
  local nextSave, roundIndex = deepcopy(save), #event.rounds + 1
  local weekend = rules.newCustom(event.definition, roundIndex)
  weekend.weatherSeed = event.id
  nextSave.events[index].rounds[roundIndex] = weekend
  if not write(nextSave) then return false end
  message = "Round " .. roundIndex .. " is ready."
  return true
end

local function countback(a, b, size)
  if a.points ~= b.points then return a.points > b.points end
  for position = 1, size do
    local countA, countB = a.finishes[position] or 0, b.finishes[position] or 0
    if countA ~= countB then return countA > countB end
  end
  return a.carNumber < b.carNumber
end

local function standings(event)
  local rows, byId = {}, {}
  for index, entry in ipairs(event.definition.roster) do
    local row = {id = entry.id, name = entry.driver1, team = entry.team, carNumber = entry.carNumber,
      isPlayer = entry.id == "player", points = 0, finishes = {}, laps = 0}
    rows[index], byId[row.id] = row, row
  end
  for _, round in ipairs(event.rounds) do
    for _, session in ipairs(round.sessions) do
      for _, result in ipairs(session.classification) do
        local row = byId[result.id]
        row.points = row.points + result.points
        if session.kind == "race" then
          row.laps = row.laps + (result.completedLaps or 0)
          if result.position then row.finishes[result.position] = (row.finishes[result.position] or 0) + 1 end
        end
      end
    end
    local stageOverall, complete = rules.getStageOverall(round)
    if stageOverall and complete then
      for _, result in ipairs(stageOverall) do
        local row = byId[result.id]
        row.points = row.points + result.points
        if result.position then row.finishes[result.position] = (row.finishes[result.position] or 0) + 1 end
      end
    end
  end
  table.sort(rows, function(a, b) return countback(a, b, #rows) end)
  for index, row in ipairs(rows) do row.position, row.wins, row.finishes = index, row.finishes[1] or 0, nil end
  return rows
end

local function summary(event)
  local config, index = event.definition, #event.rounds
  local complete = not rules.getCurrent(event.rounds[index])
  return {id = event.id, name = config.name, kind = config.kind, preset = config.preset,
    roundIndex = index, roundCount = #config.rounds, complete = complete and index == #config.rounds,
    canAdvance = complete and index < #config.rounds, canEdit = index == 1 and event.rounds[1].sessionIndex == 1}
end

function M.getState(isBusy)
  local event = selected()
  local items, calendar = {}, {}
  for index, item in ipairs(save.events) do items[index] = summary(item) end
  if event then
    for index, round in ipairs(event.definition.rounds) do
      local saved = event.rounds[index]
      calendar[index] = {index = index, name = round.name, trackId = round.trackId, date = round.date,
        timedTrackId = round.timedTrackId, raceTrackId = round.raceTrackId,
        complete = saved ~= nil and not rules.getCurrent(saved), sessions = saved and saved.sessions}
    end
  end
  local trackState = tracks.getState()
  trackState.capturedPose = capturedPose
  trackState.savedLayoutId = savedLayoutId
  trackState.captureSequence = captureSequence
  trackState.savedLayoutSequence = savedLayoutSequence
  return {presets = definitions.getPresets(), ruleDefaults = sporting.normalize(), defaultSafetyCar = sporting.defaultSafetyCar(),
    events = items, selectedId = save.selectedId, climateOptions = climate.climateOptions(),
    selected = event and event.definition, progress = event and summary(event), rounds = calendar,
    standings = event and standings(event) or {}, tracks = trackState, message = message, canManage = not isBusy and not loadError}
end

function M.getContent(model)
  local result = {models = {}, configs = {}}
  if type(model) == "string" then
    if not model:match("^[%w_.-]+$") then return result end
    local found = core_vehicles.getModel(model)
    for _, config in pairs(found and found.configs or {}) do
      local filename = "vehicles/" .. model .. "/" .. config.key .. ".pc"
      if FS:fileExists(filename) then
        result.configs[#result.configs + 1] = {model = model, id = filename, label = config.Configuration or config.key,
          preview = config.preview or (found.model and found.model.preview)}
      end
    end
    table.sort(result.configs, function(a, b) return a.label < b.label end)
  else
    for _, entry in ipairs(core_vehicles.getModelList(true).models) do
      if entry.Type == "Car" or entry.Type == "Truck" or entry.Type == "Automation" then
        result.models[#result.models + 1] = {id = entry.key, label = entry.Name or entry.key, preview = entry.preview}
      end
    end
    table.sort(result.models, function(a, b) return a.label < b.label end)
  end
  return result
end

local selectionRoute = "menu.allRacingSimVehiclePicker"
local creatorRoute = "menu.allRacingSim"
local pendingVehiclePick, pickedVehicle

local function toInstalledConfig(model, config)
  if type(model) ~= "string" or not model:match("^[%w_.-]+$") then return nil end
  if type(config) ~= "string" or config == "" then
    local found = core_vehicles.getModel(model)
    config = found and found.model and found.model.default_pc
  end
  if type(config) ~= "string" or config == "" then return nil end
  local prefix = "vehicles/" .. model .. "/"
  local path = config:gsub("^/", "")
  if not path:find("/", 1, true) then path = prefix .. path end
  if path:sub(1, #prefix) ~= prefix or path:find("\\", 1, true) or path:find("//", 1, true) then return nil end
  for part in path:gmatch("[^/]+") do
    if part == "." or part == ".." then return nil end
  end
  if not path:match("%.[pP][cC]$") then path = path .. ".pc" end
  if FS:fileExists(path) then return path end
end

function M.openVehiclePicker(target)
  if type(target) ~= "string" or not (target:match("^entry%-[1-4]$") or target == "safety-car"
      or target:match("^safety%-car%-%d%d?$")) then return fail("Choose a vehicle slot in the Creator.") end
  local router = extensions and extensions.ui_router
  local selector = ui_vehicleSelector_general
  local current = router and router.getCurrent()
  if not current or not current.resolved or current.resolved.name ~= creatorRoute
      or router.isNavigationProtected() then return fail("Open the Creator from the main menu to choose a vehicle.") end
  if not selector or not selector.openVehicleSelectorForChallenge then
    return fail("BeamNG's vehicle selector is unavailable.")
  end

  local request = {target = target}
  pendingVehiclePick, pickedVehicle = request, nil
  message = "Choose a vehicle and select its configuration."
  local function finish(model, config)
    if pendingVehiclePick ~= request then return end
    local path = model and toInstalledConfig(model, config)
    if path then
      pickedVehicle = {target = request.target, model = model, config = path}
      message = "Vehicle selected."
    elseif model then
      message = "Choose an installed vehicle configuration from the vehicle selector."
    else
      message = "Vehicle selection cancelled."
    end
    pendingVehiclePick = nil
    router.navigate(creatorRoute)
  end
  local ok, err = pcall(selector.openVehicleSelectorForChallenge, finish, selectionRoute)
  if not ok then
    pendingVehiclePick = nil
    selector.closedFromUI()
    log("E", "allRacingSim", "Could not open the native vehicle selector: " .. tostring(err))
    return fail("Could not open BeamNG's vehicle selector.")
  end
  return true
end

function M.consumeVehiclePick()
  local result = pickedVehicle
  if pendingVehiclePick then message = "Vehicle selection cancelled." end
  pendingVehiclePick, pickedVehicle = nil, nil
  return result
end

function M.refreshTracks()
  tracks.refresh()
  return true
end

function M.openMap(draft)
  local opened, err = tracks.openMap(draft)
  if not opened then return fail(err) end
  message = "Open Pause → Mods → AllRacingSim to capture your layout."
  return true
end

function M.previewLayout(draft)
  local shown, err = tracks.setPreview(draft)
  if not shown then return fail(err) end
  message = draft and "Layout markers shown on the map." or "Layout markers hidden."
  return true
end

function M.endAuthoring()
  tracks.endAuthoring()
  message = "Track layout capture closed."
  return true
end

function M.update(dtReal)
  local changed, err = tracks.update(dtReal)
  if err then message = err end
  return changed
end

function M.capturePose(target)
  local pose, err = tracks.capture(target)
  if not pose then return fail(err) end
  capturedPose = pose
  captureSequence = captureSequence + 1
  message = "Position captured."
  return true
end

function M.saveTrack(raw)
  local layout, err = tracks.save(raw)
  if not layout then return fail(err) end
  savedLayoutId = layout.id
  savedLayoutSequence = savedLayoutSequence + 1
  message = layout.name .. " saved."
  return true
end

function M.exportTrack(id)
  local path, err = tracks.exportRoute(id)
  if not path then return fail(err) end
  message = "Route saved to " .. path
  return true
end

function M.getLayout(id) return tracks.get(id) end

local function hasGridSlots(mission, count)
  local file = (mission.fgVariables or {}).raceFile or (mission.missionTypeData or {}).raceFile
  if type(file) ~= "string" or file == "" then return false end
  local relative = mission.missionFolder and (mission.missionFolder .. "/" .. file)
  local path = FS:fileExists(file) and file or (relative and FS:fileExists(relative) and relative)
  local route = path and jsonReadFile(path)
  local slots = {}
  for _, position in ipairs(type(route) == "table" and route.startPositions or {}) do
    local name = type(position.name) == "string" and position.name:lower()
    local slot = name and name:find("start", 1, true) and tonumber(name:match("(%d+)%s*$"))
    if slot then slots[slot] = true end
  end
  for index = 1, count do if not slots[index] then return false end end
  return true
end

function M.prepareMission(weekend, mission, grid, settings, session, hasPitRoute, gridLayout)
  local roster = weekend.custom.roster
  for _, car in ipairs(roster) do
    local model = core_vehicles and core_vehicles.getModel(car.model)
    if not FS:fileExists(car.config) or (core_vehicles and (not model or not model.model)) then
      return nil, "Install or activate the vehicle configuration for #" .. car.carNumber .. "."
    end
  end
  local formationCarRequired = session and session.formationSafetyCar and session.formationSafetyCar ~= "standby"
  if grid and hasPitRoute and session and session.safetyCar and (session.raceRules.flags.safetyCar or formationCarRequired) then
    local car = session.safetyCar
    local model = core_vehicles and core_vehicles.getModel(car.model)
    if not FS:fileExists(car.config) or (core_vehicles and (not model or not model.model)) then
      return nil, "Install or select a safety-car configuration used for this race."
    end
  end
  local gridRoute
  if grid and gridLayout then
    local problem
    gridRoute, problem = tracks.prepareGridRoute(mission, gridLayout, #grid)
    if not gridRoute then return nil, problem end
  elseif grid and mission.missionType == "aiRace" and not hasGridSlots(mission, #grid) then
    return nil, "This race layout needs numbered starting slots 1 through " .. #grid .. ". Choose another AI race route."
  end
  local vehicles = mission.setupModules and mission.setupModules.vehicles
  if not vehicles then return nil, "This mission does not support a supplied vehicle." end
  local backup = {mission = mission, vehicles = deepcopy(vehicles), oneOff = mission.oneOffVariables, variables = {}}
  local player = roster[1]
  local configKey = player.config:match("([^/]+)%.[pP][cC]$")
  vehicles.enabled, vehicles.includePlayerVehicle = true, false
  vehicles.vehicles = {{model = player.model, config = configKey, configPath = player.config}}
  vehicles._selectionIdx, vehicles.usePlayerVehicle, vehicles.useCustomConfig = 1, false, false
  if grid then
    local entries = {}
    for _, car in ipairs(grid) do
      if not car.isPlayer then entries[#entries + 1] = {model = car.model, config = car.config} end
    end
    if not jsonWriteFile(gridPath, {name = "AllRacingSim creator grid", type = "custom", data = entries}, true, nil, true) then
      mission.setupModules.vehicles = backup.vehicles
      return nil, "Could not prepare the custom starting grid."
    end
    local variables = {
      vehicleGroupActive = true, vehicleGroupFile = gridPath, vehicleGroupByClassActive = false,
      shuffleGroup = false, smartStartPlace = true, raceFile = gridRoute}
    local missionTypeData = mission.missionTypeData
    if missionTypeData then
      backup.missionTypeData, backup.groupByClass = missionTypeData, missionTypeData.vehicleGroupByClassActive
      missionTypeData.vehicleGroupByClassActive = false
    end
    mission.oneOffVariables = deepcopy(mission.oneOffVariables or {})
    for key, value in pairs(variables) do
      mission.oneOffVariables[key] = value
      settings[key] = value
    end
  end
  local existing = mission.mgr and mission.mgr.variables
  for key in pairs(settings) do
    local variable = existing and existing:variableExists(key) and existing:getFull(key)
    if variable then
      backup.variables[key] = deepcopy(variable.baseValue)
    elseif mission.fgVariables and mission.fgVariables[key] ~= nil then
      backup.variables[key] = deepcopy(mission.fgVariables[key])
    end
  end
  return backup
end

function M.restoreMission(backup)
  if not backup then return end
  backup.mission.setupModules.vehicles = backup.vehicles
  backup.mission.oneOffVariables = backup.oneOff
  if backup.missionTypeData then backup.missionTypeData.vehicleGroupByClassActive = backup.groupByClass end
  local stored = backup.mission.mgr and backup.mission.mgr.variables
  if stored then
    for key, original in pairs(backup.variables) do
      if stored:variableExists(key) then stored:changeBase(key, original) end
    end
  end
end

return M
