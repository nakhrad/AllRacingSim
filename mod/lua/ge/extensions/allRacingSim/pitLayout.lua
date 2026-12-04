-- The stock Hirochi Raceway level uses this point for its spawn_pitlane marker.
local M = {
  x = -453.309113,
  y = 373.546265,
  z = 25.3623123,
  radius = 5,
  approachRadius = 125,
  speedLimitKph = 50,
  gateHalfWidth = 6.5,
  -- Timing loops on the pit road, apart from the parallel racing surface.
  entry = {x = -482.735, y = 408.063, z = 24.978, nx = 0.53, ny = -0.848},
  exit = {x = -385.866, y = 251.160, z = 25.002, nx = 0.164, ny = -0.986},
  -- These two timing planes cross the parallel pit road outside their stock radii.
  gateRadii = { ["Pathnode 15"] = 28, ["Pathnode 2"] = 23 }
}

function M.crossing(previous, position, gate)
  if not previous or (position - previous):squaredLength() > 3600 then return nil end
  local before = (previous.x - gate.x) * gate.nx + (previous.y - gate.y) * gate.ny
  local after = (position.x - gate.x) * gate.nx + (position.y - gate.y) * gate.ny
  if before >= 0 or after < 0 then return nil end

  local fraction = -before / (after - before)
  local hit = previous + (position - previous) * fraction
  local lateral = (hit.x - gate.x) * gate.ny - (hit.y - gate.y) * gate.nx
  if math.abs(lateral) <= M.gateHalfWidth and math.abs(hit.z - gate.z) < 3 then return fraction end
end

function M.isInReturnArea(vehicle)
  if not vehicle then return false end
  local p = vehicle:getPosition()
  return (p.x - M.x)^2 + (p.y - M.y)^2 <= 8.5^2 and math.abs(p.z - M.z) <= 3
end

return M
