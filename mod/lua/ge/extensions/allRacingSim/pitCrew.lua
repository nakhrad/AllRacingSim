local M = {}

local pitLayout = require("/lua/ge/extensions/allRacingSim/pitLayout")
local crewShape = "/levels/italy/art/shapes/buildings/human_scale_190.dae"
local trolleyShape = "/levels/hirochi_raceway/art/shapes/buildings/hr_tiretrolley.DAE"
local crewGroupId

local function placeProp(group, name, shape, alongLane, towardGarage, facing)
  if not FS:fileExists(shape) then return end

  -- Hirochi's pit lane and garage apron follow the stock pit-lane spawn orientation.
  local x = pitLayout.x - 0.53355 * alongLane + 0.84577 * towardGarage
  local y = pitLayout.y + 0.84577 * alongLane + 0.53355 * towardGarage
  local rayStart = vec3(x, y, pitLayout.z + 0.9)
  local distance = castRayStatic(rayStart, vec3(0, 0, -1), 2)
  if not distance or distance >= 2 then return end

  local object = createObject("TSStatic")
  object.canSave = false
  object:setField("shapeName", 0, shape)
  object:setField("collisionType", 0, "None")
  object:setField("decalType", 0, "None")
  local rotation = facing:toTorqueQuat()
  object:setField("rotation", 0, string.format("%g %g %g %g", rotation.x, rotation.y, rotation.z, rotation.w))
  object:setPosition(vec3(x, y, rayStart.z - distance + 0.02))
  object:registerObject(Sim.getUniqueName(name))
  group:addObject(object)
end

function M.stop()
  if not crewGroupId then return end
  local group = scenetree.findObjectById(crewGroupId)
  if group then group:delete() end
  crewGroupId = nil
end

function M.start()
  M.stop()
  if getCurrentLevelIdentifier() ~= "hirochi_raceway" or not scenetree.MissionGroup then return end

  local group = createObject("SimGroup")
  group.canSave = false
  group:registerObject(Sim.getUniqueName("AllRacingSimPitCrew"))
  scenetree.MissionGroup:addObject(group)
  crewGroupId = group:getID()

  -- The crew mesh faces local -Y. Point the figures toward the service box.
  local towardBox = quatFromDir(vec3(0.84577, 0.53355, 0))
  local alongLane = quatFromDir(vec3(-0.53355, 0.84577, 0))
  placeProp(group, "AllRacingSimPitCrewFront", crewShape, 1.6, 2.15, towardBox)
  placeProp(group, "AllRacingSimPitCrewRear", crewShape, -1.5, 2.1, towardBox)
  placeProp(group, "AllRacingSimPitTireTrolley", trolleyShape, -3.1, 2.5, alongLane)
end

return M
