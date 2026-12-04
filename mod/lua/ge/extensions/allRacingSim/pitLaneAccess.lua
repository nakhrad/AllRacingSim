local M = {}

local function blocksPitLane(shape, position, mode)
  local x, y, z = position.x, position.y, position.z
  if mode == "race" then
    return shape == "barrier_concrete2.dae" and x > -416.2 and x < -414.2
      and y > 449.8 and y < 456 and z > 32.9 and z < 33.8
  end

  if shape ~= "hr_plasticbarrier.dae" and shape ~= "hr_plasticbarrier_red.dae" then return false end
  -- The time trial closes the entry branch up the hill and the merge past the pit timing loop.
  local entry = x > -408.5 and x < -391.8 and y > 434.1 and y < 450.6 and z > 32.5 and z < 33.8
  local exit = x > -392 and x < -371 and y > 228 and y < 249.5 and z > 24 and z < 26
  return entry or exit
end

local function clearPitLane(prefabs, id, mode)
  local data = prefabs:getPrefab(id)
  local statics = data.allChildrenIds and data.allChildrenIds.TSStatic
  if not statics then return end

  local removed = false
  for index = #statics, 1, -1 do
    local object = scenetree.findObjectById(statics[index])
    if object then
      local shape = object:getField("shapeName", 0):lower():match("[^/]+$")
      if blocksPitLane(shape, object:getPosition(), mode) then
        object:delete()
        table.remove(statics, index)
        removed = true
      end
    end
  end
  if removed and not data.containsColliders then prefabs.mgr.modules.level:prefabLoaded(id) end
end

local function configure(manager, mode, onSetup)
  local prefabs = manager.modules.prefab
  if not prefabs.arsOpenPitLane then
    prefabs.arsOpenPitLane = true
    local originalAdd = prefabs.addPrefab
    prefabs.addPrefab = function(self, id, ...)
      originalAdd(self, id, ...)
      clearPitLane(self, id, mode)
    end
  end
  if onSetup then onSetup(manager) end
end

function M.prepareMission(mission, mode, onSetup)
  if mission.mgr then
    configure(mission.mgr, mode, onSetup)
    return
  end
  if mission.arsPitLanePrepared then return end
  mission.arsPitLanePrepared = true
  local originalSetup = mission.setupFlowgraphManager
  mission.setupFlowgraphManager = function(self, ...)
    self.setupFlowgraphManager = originalSetup
    self.arsPitLanePrepared = nil
    local failed = originalSetup(self, ...)
    if not failed then configure(self.mgr, mode, onSetup) end
    return failed
  end
end

return M
