local M = {maxLaps = 500}

local function metres(km)
  if type(km) == "number" and km > 0 and km <= 2500 then return math.floor(km * 1000 + 0.5) end
end

function M.laps(minimumKm, lapLengthKm)
  local target, lap = metres(minimumKm), metres(lapLengthKm)
  if not target or not lap or lap == 0 then return end
  -- Choose the least number of complete laps that exceeds the selected distance.
  return math.floor(target / lap) + 1
end

function M.timeLimitMs(session)
  return session.timeLimited == false and math.huge or session.durationSeconds * 1000
end

function M.afterSafetyCarFormation(laps, formationLaps)
  if laps then return math.max(1, laps - math.max(0, (formationLaps or 1) - 1)) end
end

function M.validTarget(session)
  if not session.minDistanceKm and session.timeLimited ~= false then return true end
  local count = session.lapCount
  return type(count) == "number" and count >= 1 and count <= M.maxLaps and count % 1 == 0
end

return M
