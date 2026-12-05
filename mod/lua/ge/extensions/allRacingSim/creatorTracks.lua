local M = {}

local saveDir = "/settings/allracingsim/"
local savePath = saveDir .. "tracks.json"
local exportDir = saveDir .. "routes/"
local stockRaceFile = "/gameplay/missions/hirochi_raceway/aiRace/001-Short/race.race.json"
local stockLayout = {
  id = "hirochi-short", name = "Hirochi Raceway · Short Course", level = "hirochi_raceway",
  kind = "circuit", source = "stock", playable = true, raceFile = stockRaceFile,
  lapLengthKm = 2.196 -- BeamNG's Hirochi Short AI route length, rounded to the nearest metre.
}
local saved, loadError, levels, nativeLayouts, nativeById
local authoring, preview
local measuredLaps = {}
local loadTimeout = 180
local previewRange = 250

local function goodNumber(value, minimum, maximum)
  return type(value) == "number" and value >= minimum and value <= maximum
end

local function distanceSquared(a, b)
  return (a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2
end

local function validLapLength(value)
  if goodNumber(value, 0.05, 200) then return math.floor(value * 1000 + 0.5) / 1000 end
end

local function normalizePose(raw, level)
  if type(raw) ~= "table" or raw.level ~= nil and raw.level ~= level then return nil end
  if not goodNumber(raw.x, -1000000, 1000000) or not goodNumber(raw.y, -1000000, 1000000)
      or not goodNumber(raw.z, -1000000, 1000000) or not goodNumber(raw.nx, -1, 1)
      or not goodNumber(raw.ny, -1, 1) then return nil end
  local length = math.sqrt(raw.nx ^ 2 + raw.ny ^ 2)
  if length < 0.5 then return nil end
  local pose = {x = raw.x, y = raw.y, z = raw.z, nx = raw.nx / length, ny = raw.ny / length, level = level}
  if type(raw.waypoint) == "string" and #raw.waypoint > 0 and #raw.waypoint <= 128 then
    pose.waypoint = raw.waypoint
  end
  return pose
end

local function normalizePoses(poses, level, minimum, maximum, spacing, checkAll)
  if type(poses) ~= "table" or #poses < minimum or #poses > maximum then return nil end
  local result = {}
  for index = 1, #poses do
    local pose = normalizePose(poses[index], level)
    if not pose then return nil end
    for previous = checkAll and 1 or math.max(1, index - 1), index - 1 do
      if distanceSquared(pose, result[previous]) < spacing ^ 2 then return nil end
    end
    result[index] = pose
  end
  return result
end

local function normalizeLayout(raw, id)
  if type(raw) ~= "table" or type(raw.name) ~= "string" then return nil, "Enter a layout name." end
  local name = raw.name:match("^%s*(.-)%s*$")
  if #name == 0 or #name > 100 or name:find("%c") then return nil, "Enter a layout name of up to 100 bytes." end
  if type(raw.level) ~= "string" or #raw.level > 100 or not raw.level:match("^[%w_.-]+$") then
    return nil, "Choose an installed BeamNG level."
  end
  local level, kind = raw.level, raw.kind
  if kind ~= "circuit" and kind ~= "stage" and kind ~= "grid" then
    return nil, "Choose circuit, point-to-point, or starting grid."
  end

  local gridOnly = kind == "grid"
  local gridSlots = normalizePoses(raw.gridSlots or {}, level, gridOnly and 1 or 0, 32, 3, true)
  if not gridSlots then return nil, "Capture separate grid slots on the same level, with pole position first." end
  local revision = goodNumber(raw.revision, 1, 1000000000) and raw.revision % 1 == 0 and raw.revision or 1
  if gridOnly then
    return {id = id, name = name, level = level, kind = kind, source = "custom", playable = false, timedOnly = true,
      revision = revision, gridSlots = gridSlots, checkpoints = {}, boxes = {}, pitWaypoints = {}}
  end

  local checkpoints = normalizePoses(raw.checkpoints, level, kind == "circuit" and 3 or 2, 80, 6, false)
  if not checkpoints or kind == "circuit" and distanceSquared(checkpoints[1], checkpoints[#checkpoints]) < 6 ^ 2 then
    return nil, "Record distinct checkpoints in driving order on the same level. A circuit needs three and a stage needs two."
  end
  local checkpointRadius = raw.checkpointRadius or 12
  if not goodNumber(checkpointRadius, 3, 60) then return nil, "Checkpoint radius must be between 3 and 60 metres." end

  local start = raw.start and normalizePose(raw.start, level)
  if raw.start and not start then return nil, "Capture the starting position again on this level." end

  local pitSpeedKph, gateHalfWidth = raw.pitSpeedKph or 50, raw.gateHalfWidth or 6.5
  if not goodNumber(pitSpeedKph, 10, 160) or not goodNumber(gateHalfWidth, 2, 20) then
    return nil, "Pit speed must be 10 to 160 km/h and pit gate half-width must be 2 to 20 metres."
  end
  local boxes = normalizePoses(raw.boxes or {}, level, 0, 32, 4, true)
  local pitWaypoints = normalizePoses(raw.pitWaypoints or {}, level, 0, 40, 3, false)
  if not boxes or not pitWaypoints then
    return nil, "Record separate pit boxes and route points on the same level."
  end
  local entry, exit = normalizePose(raw.entry, level), normalizePose(raw.exit, level)
  if raw.entry or raw.exit or #boxes > 0 or #pitWaypoints > 0 then
    if not entry or not exit or #boxes == 0 then
      return nil, "A pit layout needs entry, exit, and at least one outdoor pit box."
    end
    if distanceSquared(entry, exit) < 12 ^ 2 then return nil, "Place pit entry and exit at least 12 metres apart." end
  end
  return {id = id, name = name, level = level, kind = kind, source = "custom", playable = true, timedOnly = true,
    revision = revision, checkpoints = checkpoints,
    checkpointRadius = checkpointRadius, start = start, entry = entry, exit = exit, boxes = boxes, pitWaypoints = pitWaypoints,
    gridSlots = gridSlots, pitSpeedKph = pitSpeedKph, gateHalfWidth = gateHalfWidth}
end

function M.load()
  if saved then return end
  saved = {version = 1, nextId = 1, layouts = {}}
  if not FS:fileExists(savePath) then return end
  local input = jsonReadFile(savePath)
  if type(input) ~= "table" or input.version ~= 1 or not goodNumber(input.nextId, 1, 1000000000)
      or input.nextId % 1 ~= 0 or type(input.layouts) ~= "table" or #input.layouts > 300 then
    loadError = "The saved custom track library could not be read."
    return
  end
  local ids, layouts = {}, {}
  for _, raw in ipairs(input.layouts) do
    local id = type(raw) == "table" and type(raw.id) == "string" and raw.id
    local sequence = id and id:match("^custom%-(%d+)$")
    local layout = sequence and tonumber(sequence) < input.nextId and normalizeLayout(raw, id)
    if not layout or ids[id] then
      loadError = "The saved custom track library contains an invalid layout."
      return
    end
    ids[id] = true
    layouts[#layouts + 1] = layout
  end
  saved.nextId, saved.layouts = input.nextId, layouts
end

local function nativeId(missionId)
  local hashA, hashB = 5381, 0
  for index = 1, #missionId do
    local char = missionId:byte(index)
    hashA = (hashA * 33 + char) % 2147483647
    hashB = (hashB * 257 + char) % 2147483629
  end
  return string.format("mission-%08x%08x", hashA, hashB)
end

function M.refresh()
  levels, nativeLayouts, nativeById = {}, {}, {}
  if not core_levels then return end
  local installed = {}
  for _, level in ipairs(core_levels.getList()) do
    local id = level.levelName
    if type(id) == "string" and id ~= "" then
      levels[#levels + 1] = {id = id, title = type(level.title) == "string" and level.title or id}
      installed[id:lower()] = id
    end
  end
  if not gameplay_missions_missions then return end
  for _, mission in ipairs(gameplay_missions_missions.getFilesData(true)) do
    local id, missionType = mission.id, mission.missionType
    local level = mission.startTrigger and type(mission.startTrigger.level) == "string" and installed[mission.startTrigger.level:lower()]
    if type(id) == "string" and (missionType == "timeTrial" or missionType == "generatedTimeTrial" or missionType == "aiRace")
        and level and not id:find("allRacingSim", 1, true) and mission.startTrigger.type ~= "none"
        and (not mission.careerSetup or mission.careerSetup.showInFreeroam ~= false) then
      local rules = mission.missionTypeData or {}
      local layout = {id = nativeId(id), missionId = id, missionType = missionType, level = level,
        name = type(mission.name) == "string" and mission.name or id,
        kind = (rules.closed == true or missionType == "aiRace" and rules.closed ~= false) and "circuit" or "stage",
        source = "native", playable = true,
        timedOnly = missionType ~= "aiRace"}
      if layout.kind == "circuit" then
        layout.lapLengthKm = validLapLength(rules.lapLengthKm)
        if missionType == "aiRace" then
          layout.raceFile = type(rules.raceFile) == "string" and rules.raceFile
            or ("/gameplay/missions/" .. id .. "/race.race.json")
          layout.missionFolder = mission.missionFolder or ("/gameplay/missions/" .. id)
          if layout.raceFile == stockRaceFile then layout.lapLengthKm = layout.lapLengthKm or stockLayout.lapLengthKm end
        end
      end
      nativeLayouts[#nativeLayouts + 1] = layout
      nativeById[layout.id] = layout
    end
  end
  table.sort(nativeLayouts, function(a, b)
    if a.level ~= b.level then return a.level < b.level end
    if a.name ~= b.name then return a.name < b.name end
    return a.id < b.id
  end)
end

local function findLayout(id)
  if id == stockLayout.id then return stockLayout end
  M.load()
  for _, layout in ipairs(saved.layouts) do
    if layout.id == id then return layout end
  end
  if not levels then M.refresh() end
  return nativeById[id]
end

function M.getLevel(id)
  local layout = findLayout(id)
  return layout and layout.level
end

local function currentLevel()
  local level = getCurrentLevelIdentifier and getCurrentLevelIdentifier()
  if type(level) == "string" and level ~= "" then return level end
end

local function onLevel(level)
  local current = currentLevel()
  return current and current:lower() == level:lower()
end

local function readRaceData(file, folder)
  if type(file) ~= "string" or file == "" then return end
  local candidate = folder and (folder .. "/" .. file)
  local path = FS:fileExists(file) and file or (candidate and FS:fileExists(candidate) and candidate)
  if path then return jsonReadFile(path) end
end

local function lapLength(layout)
  return layout.lapLengthKm or measuredLaps[layout.id] or nil
end

local function measureLap(layout)
  local data = readRaceData(layout.raceFile, layout.missionFolder)
  if type(data) ~= "table" or type(data.classification) ~= "table"
      or not data.classification.closed or data.classification.branching then return end
  local route = require("/lua/ge/extensions/gameplay/race/path")()
  route:onDeserialized(data)
  route:autoConfig()
  local waypoints = route:getAiPath()
  if #waypoints ~= #route.segments.sorted then return end
  return validLapLength(route.aiPathDistance / 1000)
end

local function measureAvailableLap(layout)
  if layout.kind ~= "circuit" or not layout.raceFile or lapLength(layout) or measuredLaps[layout.id] == false
      or not onLevel(layout.level) then return end
  local levelMap = map and map.getMap and map.getMap()
  if not levelMap or not levelMap.nodes or not next(levelMap.nodes) then return end
  local ok, value = pcall(measureLap, layout)
  measuredLaps[layout.id] = ok and value or false
end

function M.getLapLengthKm(id)
  local layout = findLayout(id)
  if not layout then return end
  measureAvailableLap(layout)
  return lapLength(layout)
end

local function copyLayout(layout)
  local result = deepcopy(layout)
  result.lapLengthKm = lapLength(layout)
  return result
end

function M.get(id)
  local layout = findLayout(id)
  return layout and copyLayout(layout)
end

local function sessionActive()
  local manager = gameplay_missions_missionManager
  return (manager and (manager.getForegroundMissionId()
      or manager.isCurrentlyProcessingStep and manager.isCurrentlyProcessingStep()))
    or (career_career and career_career.isActive())
    or (scenario_scenarios and scenario_scenarios.getScenario())
end

function M.getState()
  M.load()
  if not levels then M.refresh() end
  local active = sessionActive()
  if not active then
    measureAvailableLap(stockLayout)
    for _, layout in ipairs(nativeLayouts) do measureAvailableLap(layout) end
  end
  local layouts = {copyLayout(stockLayout)}
  for _, layout in ipairs(saved.layouts) do layouts[#layouts + 1] = copyLayout(layout) end
  for _, layout in ipairs(nativeLayouts) do layouts[#layouts + 1] = copyLayout(layout) end
  local level = currentLevel()
  if authoring and onLevel(authoring.level) then level = authoring.level end
  return {layouts = layouts, levels = deepcopy(levels), currentLevel = level,
    canCapture = level ~= nil and not active and not (authoring and authoring.loading)
      and be ~= nil and be:getPlayerVehicle(0) ~= nil,
    authoring = authoring and {level = authoring.level, loading = authoring.loading},
    previewActive = preview ~= nil, error = loadError}
end

function M.capture(target)
  local level = currentLevel()
  local vehicle = level and be and be:getPlayerVehicle(0)
  if not vehicle then return nil, "Load a level in Freeroam and park at the point you want to capture." end
  if sessionActive() then return nil, "Leave the active session before recording a track layout." end
  if authoring and onLevel(authoring.level) then level = authoring.level end
  if vehicle:getVelocity():squaredLength() > 1 or vehicle:getDirectionVectorUp().z < 0.5 then
    return nil, "Stop the car on its wheels and face the direction of travel before capturing."
  end

  local position, forward = vehicle:getPosition(), vehicle:getDirectionVector()
  if target == "gridSlots" then
    local bounds = vehicle:getSpawnWorldOOBB()
    if not bounds then return nil, "Wait for the car to finish spawning before capturing its grid position." end
    local frontLeft, frontRight = vec3(bounds:getPoint(0)), vec3(bounds:getPoint(3))
    position = (frontLeft + frontRight) * 0.5
  end
  local width = math.sqrt(forward.x ^ 2 + forward.y ^ 2)
  if width < 0.5 then return nil, "Point the car along the road before capturing." end
  local heading = vec3(forward.x / width, forward.y / width, 0)
  local waypoint
  local data = map and map.getMap()
  if data and data.nodes and map.findClosestRoad then
    -- Keep the captured position on the chosen surface. The navgraph hint is optional for off-lane boxes.
    local first, second, distance = map.findClosestRoad(position, 18)
    if first and second and data.nodes[first] and data.nodes[second] and distance and distance <= 18 then
      local a, b = data.nodes[first].pos, data.nodes[second].pos
      waypoint = (b - a):dot(heading) >= 0 and second or first
    end
  end
  return {x = position.x, y = position.y, z = position.z, nx = heading.x, ny = heading.y, level = level, waypoint = waypoint}
end

local function isLevelInstalled(id)
  if not levels then M.refresh() end
  for _, level in ipairs(levels) do
    if level.id == id then return true end
  end
  return false
end

local function levelLoading()
  return core_gamestate and core_gamestate.loading and core_gamestate.loading()
end

function M.openMap(raw)
  local level = type(raw) == "table" and raw.level
  if type(level) ~= "string" or not isLevelInstalled(level) then return nil, "Choose an installed map." end
  if sessionActive() then return nil, "Leave the active session before opening a layout map." end
  if levelLoading() or authoring and authoring.loading then return nil, "Wait for the current map to finish loading." end

  if onLevel(level) then
    authoring = {level = level, loading = false}
    return true
  end
  if not freeroam_freeroam or not freeroam_freeroam.startFreeroamByName then
    return nil, "BeamNG Freeroam is unavailable."
  end
  local started = freeroam_freeroam.startFreeroamByName(level)
  if not started then return nil, "Could not open the selected map in Freeroam." end
  authoring, preview = {level = level, loading = true, elapsed = 0}, nil
  return true
end

function M.endAuthoring()
  authoring, preview = nil, nil
  return true
end

local function buildPreview(level, entry, exit, boxes, waypoints, start, checkpoints, gridSlots, width, radius)
  local result = {level = level, lines = {}, labels = {}}
  local green, red, blue, yellow = ColorF(0.22, 1, 0.62, 1), ColorF(1, 0.43, 0.32, 1),
    ColorF(0.4, 0.83, 1, 1), ColorF(1, 0.79, 0.25, 1)
  local purple, up = ColorF(0.82, 0.65, 1, 1), vec3(0, 0, 1)
  local function line(from, to, color)
    result.lines[#result.lines + 1] = {from = from, to = to, color = color}
  end
  local function mark(pose, label, color, span, box, grid)
    local center = vec3(pose.x, pose.y, pose.z + 0.15)
    local forward = vec3(pose.nx, pose.ny, 0)
    local side = vec3(-pose.ny, pose.nx, 0)
    local arrow = center + forward * 3
    line(center, arrow, color)
    line(arrow, arrow - forward * 0.9 + side * 0.6, color)
    line(arrow, arrow - forward * 0.9 - side * 0.6, color)
    if box then
      local halfWidth = side * 1.5
      local front = grid and center or center + forward * 3
      local rear = center - forward * (grid and 5.5 or 3)
      local a, b = front + halfWidth, front - halfWidth
      local c, d = rear - halfWidth, rear + halfWidth
      line(a, b, color)
      line(b, c, color)
      line(c, d, color)
      line(d, a, color)
    elseif span then
      line(center - side * span, center + side * span, color)
    end
    result.labels[#result.labels + 1] = {text = label, position = center + up * 1.15}
    return center
  end
  local previous = entry and mark(entry, "Pit entry", green, width)
  for index, pose in ipairs(waypoints) do
    local center = mark(pose, "Pit lane " .. index, blue)
    if previous then line(previous, center, blue) end
    previous = center
  end
  if exit then
    local center = mark(exit, "Pit exit", red, width)
    if previous then line(previous, center, blue) end
  end
  for index, pose in ipairs(boxes) do mark(pose, "Pit box " .. index, yellow, nil, true) end
  for index, pose in ipairs(gridSlots) do mark(pose, "Grid " .. index, purple, nil, true, true) end
  if start then mark(start, "Start position", green) end
  for index, pose in ipairs(checkpoints) do mark(pose, "Checkpoint " .. index, blue, radius) end
  return result
end

function M.setPreview(raw)
  if raw == nil then
    preview = nil
    return true
  end
  local level = type(raw) == "table" and raw.level
  if type(level) ~= "string" or not onLevel(level) or sessionActive() or levelLoading() or authoring and authoring.loading then
    return nil, "Open this layout's map in Freeroam to preview its markings."
  end
  local entry, exit, start = normalizePose(raw.entry, level), normalizePose(raw.exit, level), normalizePose(raw.start, level)
  local boxes = normalizePoses(raw.boxes or {}, level, 0, 32, 0, false)
  local waypoints = normalizePoses(raw.pitWaypoints or {}, level, 0, 40, 0, false)
  local checkpoints = normalizePoses(raw.checkpoints or {}, level, 0, 80, 0, false)
  local gridSlots = normalizePoses(raw.gridSlots or {}, level, 0, 32, 0, false)
  if raw.entry and not entry or raw.exit and not exit or raw.start and not start or
      not boxes or not waypoints or not checkpoints or not gridSlots then
    return nil, "Preview requires valid points captured on this map."
  end
  local width = goodNumber(raw.gateHalfWidth, 2, 20) and raw.gateHalfWidth or 6.5
  local radius = goodNumber(raw.checkpointRadius, 3, 60) and raw.checkpointRadius or 12
  preview = buildPreview(level, entry, exit, boxes, waypoints, start, checkpoints, gridSlots, width, radius)
  return true
end

function M.update(dtReal)
  if authoring and authoring.loading then
    authoring.elapsed = authoring.elapsed + (dtReal or 0)
    if authoring.elapsed > loadTimeout then
      local message = authoring.playReady and "Spawn a car in Freeroam, then reopen layout capture."
        or "The layout map did not finish loading. Try opening it again."
      M.endAuthoring()
      return true, message
    end
    if not onLevel(authoring.level) or levelLoading() then return end
    local router = extensions and extensions.ui_router
    if not authoring.playReady then
      if router then
        if router.isNavigationProtected() then return end
        local route = router.getCurrent()
        if not route or not route.resolved or route.resolved.name ~= "play" then
          local navigation = router.navigate("play")
          if navigation and navigation.success == false then return end
        end
      end
      authoring.playReady = true
    end
    if not be or not be:getPlayerVehicle(0) then return end
    authoring.loading, authoring.elapsed, authoring.playReady = false, nil, nil
    return true
  end

  if authoring and (not onLevel(authoring.level) or sessionActive()) then
    return M.endAuthoring()
  elseif preview and (not onLevel(preview.level) or sessionActive()) then
    preview = nil
    return true
  end
  if not preview or not debugDrawer then return end
  local camera = core_camera and core_camera.getPosition()
  local function nearby(point) return not camera or distanceSquared(camera, point) <= previewRange ^ 2 end
  for _, line in ipairs(preview.lines) do
    if nearby(line.from) or nearby(line.to) then debugDrawer:drawLine(line.from, line.to, line.color) end
  end
  local white, background = ColorF(1, 1, 1, 1), ColorI(14, 33, 32, 232)
  for _, label in ipairs(preview.labels) do
    if nearby(label.position) then debugDrawer:drawTextAdvanced(label.position, label.text, white, true, false, background) end
  end
end

function M.save(raw)
  M.load()
  if loadError then return nil, loadError end
  local index
  if type(raw) == "table" and raw.id ~= nil then
    for i, layout in ipairs(saved.layouts) do
      if layout.id == raw.id then index = i; break end
    end
    if not index then return nil, "Choose one of your saved custom layouts to edit." end
  elseif #saved.layouts >= 300 or saved.nextId >= 1000000000 then
    return nil, "The custom track library is full."
  end
  local id = index and saved.layouts[index].id or ("custom-" .. saved.nextId)
  local layout, err = normalizeLayout(raw, id)
  if not layout then return nil, err end

  if not isLevelInstalled(layout.level) then return nil, "Install or enable the selected level before saving its layout." end
  layout.revision = index and saved.layouts[index].revision + 1 or 1
  local nextSave = deepcopy(saved)
  nextSave.layouts[index or (#saved.layouts + 1)] = layout
  if not index then nextSave.nextId = nextSave.nextId + 1 end
  if not FS:directoryExists(saveDir) then FS:directoryCreate(saveDir, true) end
  if not jsonWriteFile(savePath, nextSave, true, nil, true) then return nil, "Could not save the custom track layout." end
  saved = nextSave
  return deepcopy(layout)
end

local function buildRaceData(layout)
  local route = require("/lua/ge/extensions/gameplay/race/path")(layout.name)
  route.name, route.description, route.authors = layout.name, "AllRacingSim custom layout", "AllRacingSim"
  local previous
  for index, checkpoint in ipairs(layout.checkpoints) do
    local name = index == 1 and (layout.kind == "circuit" and "Start / finish" or "Stage start") or ("Checkpoint " .. index)
    if layout.kind == "stage" and index == #layout.checkpoints then name = "Stage finish" end
    local node = route.pathnodes:create(name)
    node:setManual(vec3(checkpoint.x, checkpoint.y, checkpoint.z), layout.checkpointRadius, vec3(checkpoint.nx, checkpoint.ny, 0))
    if previous then
      local segment = route.segments:create()
      segment:setFrom(previous)
      segment:setTo(node.id)
    end
    previous = node.id
  end
  if layout.kind == "circuit" then
    local segment = route.segments:create()
    segment:setFrom(previous)
    segment:setTo(route.startNode)
  else
    route.endNode = previous
  end

  local pose = layout.start or layout.checkpoints[1]
  local position = vec3(pose.x, pose.y, pose.z)
  local forward = vec3(pose.nx, pose.ny, 0)
  if not layout.start then position = position - forward * 8 end
  local start = route.startPositions:create("Race start")
  start:set(position, quatFromDir(forward, vec3(0, 0, 1)))
  for index, slot in ipairs(layout.gridSlots) do
    local gridStart = route.startPositions:create("Racer Start " .. index)
    gridStart:set(vec3(slot.x, slot.y, slot.z), quatFromDir(vec3(slot.nx, slot.ny, 0), vec3(0, 0, 1)))
  end
  if layout.kind == "circuit" then route.rollingStartPosition = start.id end
  local data = route:onSerialize()
  data.closed = data.classification.closed
  data.allowRollingStart = data.classification.allowRollingStart
  data.reversible = data.classification.reversible
  data.allRacingSimRevision = layout.revision
  return data
end

function M.exportRoute(id)
  local layout = M.get(id)
  if not layout or layout.source ~= "custom" then return nil, "Choose a saved custom layout to export." end
  if layout.kind == "grid" then return nil, "Use this starting grid with an AI race layout on the same map." end
  local file = exportDir .. id .. ".race.json"
  if not FS:directoryExists(exportDir) then FS:directoryCreate(exportDir, true) end
  if not jsonWriteFile(file, buildRaceData(layout), true, nil, true) then return nil, "Could not write the BeamNG race path." end
  return file
end

function M.prepareGridRoute(mission, gridLayout, count)
  local layout = type(gridLayout) == "string" and findLayout(gridLayout) or gridLayout
  local missionLevel = (mission.startTrigger or {}).level
  if type(layout) ~= "table" or layout.source ~= "custom" or type(missionLevel) ~= "string"
      or layout.level:lower() ~= missionLevel:lower() then
    return nil, "Choose a captured starting grid on this round's map."
  end
  if type(layout.gridSlots) ~= "table" or #layout.gridSlots < count then
    return nil, "Capture at least " .. count .. " starting-grid slots for the race entries."
  end
  local file = (mission.fgVariables or {}).raceFile or (mission.missionTypeData or {}).raceFile
  local data = readRaceData(file, mission.missionFolder)
  if type(data) ~= "table" or type(data.pathnodes) ~= "table" or #data.pathnodes < 2
      or type(data.segments) ~= "table" or #data.segments < 1 then
    return nil, "This AI race does not provide a readable BeamNG race path."
  end

  -- Keep every native ID and recovery location. Replace the numbered position names only.
  local grid, highestId = {}, 0
  for _, name in ipairs({"pathnodes", "segments", "startPositions", "pacenotes"}) do
    for _, item in ipairs(data[name] or {}) do highestId = math.max(highestId, tonumber(item.oldId) or 0) end
  end
  data.startPositions = data.startPositions or {}
  for _, position in ipairs(data.startPositions) do
    local name = type(position.name) == "string" and position.name:lower()
    local index = name and name:find("start", 1, true) and tonumber(name:match("(%d+)"))
    if index then
      if not grid[index] then grid[index] = position end
      position.name = "Original grid position " .. index
    end
  end
  for index, slot in ipairs(layout.gridSlots) do
    local position = grid[index]
    if not position then
      highestId = highestId + 1
      position = {oldId = highestId}
      data.startPositions[#data.startPositions + 1] = position
    end
    local heading = quatFromDir(vec3(slot.nx, slot.ny, 0), vec3(0, 0, 1))
    position.name, position.group = "Racer Start " .. index, "start"
    position.pos, position.rot = {slot.x, slot.y, slot.z}, {heading.x, heading.y, heading.z, heading.w}
  end

  local path = exportDir .. nativeId(mission.id) .. "-grid.race.json"
  if not FS:directoryExists(exportDir) then FS:directoryCreate(exportDir, true) end
  if not jsonWriteFile(path, data, true, nil, true) then
    return nil, "Could not apply the custom starting grid."
  end
  return path
end

local function resolveCustomTimeTrial(layout, missions)
  -- Give each saved circuit or stage a stable hidden mission. Its route file updates only when the layout changes.
  local id = layout.level .. "/timeTrial/allRacingSim-creator-" .. layout.id .. "-" .. layout.kind
  local directory = "/gameplay/missions/" .. id
  local file = directory .. "/race.race.json"
  local previous = FS:fileExists(file) and jsonReadFile(file)
  local updated = type(previous) ~= "table" or previous.allRacingSimRevision ~= layout.revision
  if updated then
    if not FS:directoryExists(directory) then FS:directoryCreate(directory, true) end
    if not jsonWriteFile(file, buildRaceData(layout), true, nil, true) then
      return nil, "Could not write the route for the custom time trial."
    end
  end

  local mission = missions.getMissionById(id)
  if not mission then
    local closed = layout.kind == "circuit"
    -- BeamNG's createMission appends to the full file cache.
    missions.getFilesData()
    local created, data = pcall(missions.createMission, id, {
      name = layout.name, description = "AllRacingSim custom timed route", author = "AllRacingSim", missionType = "timeTrial",
      startTrigger = {type = "none", level = layout.level},
      careerSetup = {showInCareer = false, showInFreeroam = false, defaultStarKeys = {"justFinish"},
        starsActive = {justFinish = true}, starRewards = {}},
      setupModules = {vehicles = {enabled = true, includePlayerVehicle = true, vehicles = {}}, traffic = {enabled = false}},
      missionTypeData = {closed = closed, defaultLaps = 1, canChangeLapAmount = closed, allowRollingStart = closed,
        reversible = false, allowFlip = false, allowRecover = false, mapPreviewMode = "none"}
    })
    if not created then
      log("E", "allRacingSimCreator", "Could not register " .. id .. ": " .. tostring(data))
      return nil, "BeamNG could not register the custom time trial."
    end
    if type(data) == "table" then
      -- The stock writer may construct its file cache using a directory with a doubled slash.
      data.id, data.missionFolder = id, directory
    end
    mission = missions.getMissionById(id)
  end
  if not mission then return nil, "BeamNG could not load the custom time trial." end
  mission.name = layout.name
  if updated then mission.cachedWorldPreviewRoute = nil end
  return mission
end

function M.resolveMission(layout, sessionKind)
  if type(layout) ~= "table" or not isLevelInstalled(layout.level) then return nil, "The level for this round is unavailable." end
  local missions = gameplay_missions_missions
  if not missions then return nil, "BeamNG's mission system is unavailable." end
  if layout.source == "custom" then
    if layout.kind == "grid" then return nil, "Use this starting grid alongside a race layout on the same map." end
    if sessionKind == "race" then
      return nil, "Use a timed session for an authored layout. Live grid races need a verified race mission and pit route."
    end
    local stored = M.get(layout.id)
    if not stored or stored.source ~= "custom" then return nil, "The authored layout is unavailable." end
    return resolveCustomTimeTrial(stored, missions)
  end
  if layout.source == "native" then
    if (sessionKind == "race") ~= (layout.missionType == "aiRace") then
      return nil, "The selected BeamNG mission does not support this session type."
    end
    local mission = missions.getMissionById(layout.missionId)
    if mission then return mission end
    return nil, "The selected BeamNG mission is unavailable. Check whether the track mod is enabled."
  end
  return nil, "Choose an installed race or time-trial layout."
end

return M
