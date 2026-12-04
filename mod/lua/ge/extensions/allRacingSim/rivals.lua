local M = {}

-- Simulated targets for one standing-start lap of the Hirochi Short Course.
local rivals = {
  {name = "Mira Vale", team = "Kestrel Motorsport", elapsedMs = 58400},
  {name = "Leon Sato", team = "Alder Racing", elapsedMs = 74250},
  {name = "Nadia Rook", team = "Kestrel Motorsport", elapsedMs = 94600},
  {name = "Tomas Ivers", team = "Mason Competition", elapsedMs = 125800},
  {name = "Amal Reyes", team = "Alder Racing", elapsedMs = 167500}
}

function M.getEntries()
  local entries = {}
  for index, rival in ipairs(rivals) do
    entries[index] = {name = rival.name, team = rival.team, elapsedMs = rival.elapsedMs}
  end
  return entries
end

function M.classify(playerMs)
  if type(playerMs) ~= "number" or not (playerMs > 0 and playerMs < math.huge) or playerMs % 1 ~= 0 then
    return nil
  end

  local entries = M.getEntries()
  local player = {name = "You", team = "Private entry", elapsedMs = playerMs, isPlayer = true}
  entries[#entries + 1] = player
  table.sort(entries, function(first, second)
    if first.elapsedMs ~= second.elapsedMs then return first.elapsedMs < second.elapsedMs end
    if first.isPlayer ~= second.isPlayer then return not first.isPlayer end
    return first.name < second.name
  end)

  local position, previousMs
  for index, entry in ipairs(entries) do
    -- Exact millisecond ties share a position. The next position counts every driver above it.
    if entry.elapsedMs ~= previousMs then position = index end
    entry.position = position
    entry.isPlayer = entry == player
    previousMs = entry.elapsedMs
  end

  return {position = player.position, fieldSize = #entries, entries = entries}
end

return M
