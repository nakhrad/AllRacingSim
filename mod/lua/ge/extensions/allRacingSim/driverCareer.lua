local M = {}

M.playerId = "career-player"
local player = {id = M.playerId, name = "You", isPlayer = true}
local traitNames = {"pace", "consistency", "wet", "reliability"}
local modulus = 2147483647

local function copy(entry)
  local result = {}
  for field, value in pairs(entry) do result[field] = value end
  return result
end

local function baseDriverId(series, entry, slot)
  if slot == 2 and entry.driver2 == entry.driver1 then slot = 1 end
  return string.format("%s:%s:%d", series.id, entry.id, slot)
end

local function reserveId(driverId)
  return driverId .. ":reserve"
end

function M.isReleased(state, series, roundIndex, entryId, driverId)
  local season = series.season or 1
  for _, release in ipairs(state and state.releases or {}) do
    if release.seriesId == series.id and release.entryId == entryId and release.driverId == driverId
        and (season > release.fromSeason or season == release.fromSeason and roundIndex >= release.fromRound) then
      return true
    end
  end
  return false
end

function M.coversRound(contract, roundIndex)
  return roundIndex >= contract.firstRound and roundIndex <= contract.lastRound
    and (not contract.releasedFromRound or roundIndex < contract.releasedFromRound)
end

function M.family(definition)
  return (definition.preset or "custom"):match("^%a+") or "custom"
end

local function unit(key)
  local value = 1
  for index = 1, #key do value = (value * 131 + key:byte(index)) % modulus end
  return (value * 48271 % modulus) * 16807 % modulus / modulus
end

function M.traits(driverId, family)
  local attributes = {}
  for _, name in ipairs(traitNames) do
    local key = driverId .. "|" .. name
    local general = 46 + unit(key) * 44
    local specialty = family and (unit(key .. "|" .. family) - 0.5) * 18 or 0
    attributes[name] = math.floor(general + specialty + 0.5)
  end
  return attributes
end

local function registeredDrivers(state)
  local drivers, known = {player}, {[M.playerId] = player}
  local released = {}
  for _, release in ipairs(state.releases or {}) do released[release.driverId] = true end
  for _, series in ipairs(state.series) do
    for _, entry in ipairs(series.definition.roster) do
      for slot = 1, 2 do
        local id = baseDriverId(series, entry, slot)
        if not known[id] then
          local identity = {id = id, name = entry["driver" .. slot], homeSeries = series.name, team = entry.team}
          known[id], drivers[#drivers + 1] = identity, identity
          if released[id] then
            local name = "Reserve #" .. entry.carNumber
            if entry.driver1 ~= entry.driver2 then name = name .. " · Seat " .. slot end
            local reserve = {id = reserveId(id), name = name, homeSeries = series.name, team = entry.team}
            known[reserve.id], drivers[#drivers + 1] = reserve, reserve
          end
        end
      end
    end
  end
  return drivers, known
end

function M.findDriver(state, id)
  local _, known = registeredDrivers(state)
  return known[id]
end

function M.roster(series, roundIndex, contracts, state)
  local roster, entries = {}, {}
  local known
  local function driverById(id)
    if not known then
      local _, identities = registeredDrivers(state or {series = {series}})
      known = identities
    end
    return known[id]
  end

  local function assign(entry, slot, driver)
    local key = "driver" .. slot
    entry[key], entry[key .. "Id"] = driver.name, driver.id
  end

  for index, entry in ipairs(series.definition.roster) do
    local driver = copy(entry)
    driver.driver1Id = baseDriverId(series, entry, 1)
    driver.driver2Id = baseDriverId(series, entry, 2)
    for slot = 1, 2 do
      local id = driver["driver" .. slot .. "Id"]
      if M.isReleased(state, series, roundIndex, entry.id, id) then
        assign(driver, slot, driverById(reserveId(id)))
      end
    end
    roster[index], entries[entry.id] = driver, driver
  end

  for _, contract in ipairs(contracts or {}) do
    local entry = entries[contract.entryId]
    if entry and contract.seriesId == series.id and contract.season == (series.season or 1)
        and M.coversRound(contract, roundIndex) then
      local driver = driverById(contract.driverId)
      if driver then assign(entry, contract.slot, driver) end
    end
  end
  return roster
end

function M.playerRoster(roster, targetEntryId)
  local lineup, targetIndex = {}, nil
  for index, entry in ipairs(roster) do
    lineup[index] = copy(entry)
    if entry.id == targetEntryId then targetIndex = index end
  end
  if not targetIndex then return nil end
  if targetIndex ~= 1 then
    local regular, target = lineup[1], lineup[targetIndex]
    regular.originalEntryId, target.originalEntryId = regular.id, target.id
    regular.id, target.id = target.id, regular.id
    lineup[1], lineup[targetIndex] = target, regular
  end
  return lineup
end

local function totals()
  return {sessions = 0, starts = 0, classifiedFinishes = 0, wins = 0, podiums = 0, poles = 0, dnf = 0, points = 0}
end

local function statistics()
  local stats = totals()
  stats.measured, stats.simulated, stats.mixed = totals(), totals(), totals()
  stats.paceSamples, stats.consistencySamples, stats.cleanSamples = 0, 0, 0
  return stats
end

local function addResult(totals, row, kind)
  totals.points = totals.points + (row.points or 0)
  if kind == "qualifying" and row.position == 1 then totals.poles = totals.poles + 1 end
  if kind == "race" or kind == "stageOverall" then
    totals.starts = totals.starts + 1
    if row.status == "CLASSIFIED" then totals.classifiedFinishes = totals.classifiedFinishes + 1 end
    if row.status == "DNF" then totals.dnf = totals.dnf + 1 end
    if row.position == 1 then totals.wins = totals.wins + 1 end
    if row.position and row.position <= 3 then totals.podiums = totals.podiums + 1 end
  end
  if kind ~= "stageOverall" then totals.sessions = totals.sessions + 1 end
end

local function sourceFor(row)
  if row.source == "live" or row.source == "player" then return "measured" end
  if row.source == "simulated" then return "simulated" end
  return "mixed"
end

local function addSample(stats, field, value)
  local countField, valueField = field .. "Samples", field .. "Percent"
  local count = stats[countField] + 1
  stats[countField] = count
  stats[valueField] = (stats[valueField] or 0) + (value - (stats[valueField] or 0)) / count
end

local function lapRepeatability(laps)
  if type(laps) ~= "table" then return end
  local shortest, longest, samples = math.huge, 0, 0
  for _, lap in ipairs(laps) do
    if type(lap) == "table" and not lap.invalid and type(lap.timeMs) == "number"
        and lap.timeMs > 0 and lap.timeMs < math.huge then
      shortest, longest = math.min(shortest, lap.timeMs), math.max(longest, lap.timeMs)
      samples = samples + 1
    end
  end
  if samples >= 2 then return shortest / longest * 100 end
end

local function measure(stats, row, reference, laps)
  if reference and row.bestLapMs and row.bestLapMs > 0 then
    addSample(stats, "pace", reference / row.bestLapMs * 100)
  end
  if laps then addSample(stats, "consistency", laps) end
  addSample(stats, "clean", type(row.penalties) == "table" and #row.penalties > 0 and 0 or 100)
end

local function credit(profile, family, row, kind, reference, laps)
  if not profile or row.status == "DNS" then return end
  local discipline = profile.disciplines[family]
  if not discipline then
    discipline = {family = family, stats = statistics(), traits = not profile.isPlayer and M.traits(profile.id, family) or nil}
    profile.disciplines[family] = discipline
  end
  local source = sourceFor(row)
  for _, stats in ipairs({profile.stats, discipline.stats}) do
    addResult(stats, row, kind)
    addResult(stats[source], row, kind)
    if source == "measured" and kind ~= "stageOverall" and not row.reliefDriverId then
      measure(stats, row, reference, laps)
    end
  end
end

local function historicalDriver(series, entries, row, slot)
  if row.driverId then return row.driverId end
  if row.isPlayer and row.source == "player" then return M.playerId end
  local entry = entries[row.id]
  if entry then return baseDriverId(series, entry, row.name == entry.driver1 and 1 or (slot or 2)) end
end

local function measuredReference(rows)
  local fastest, count = math.huge, 0
  for _, row in ipairs(rows) do
    if sourceFor(row) == "measured" and not row.reliefDriverId and row.bestLapMs and row.bestLapMs > 0 then
      fastest = math.min(fastest, row.bestLapMs)
      count = count + 1
    end
  end
  if count >= 2 then return fastest end
end

local function readRound(profiles, series, round, definition, entries, family, stageOverall)
  local stageDrivers = {}
  for index, session in ipairs(round.sessions) do
    local kind = session.stagePoints and "stage" or session.kind
    local reference = measuredReference(session.classification)
    local spec = definition.sessions[index]
    local repeatability = not session.reliefDriverId and lapRepeatability(session.driverLaps) or nil
    for _, row in ipairs(session.classification) do
      local id = historicalDriver(series, entries, row, spec and spec.driver)
      credit(profiles[id], family, row, kind, reference, row.isPlayer and repeatability or nil)
      if row.reliefDriverId and row.reliefDriverId ~= id then
        credit(profiles[row.reliefDriverId], family, row, kind)
      end
      if session.stagePoints and row.status ~= "DNS" and id then
        local first = stageDrivers[row.id]
        if first == nil or first == id then stageDrivers[row.id] = id else stageDrivers[row.id] = false end
      end
    end
  end
  local stageRows, complete = stageOverall(round, definition)
  if complete then
    for _, row in ipairs(stageRows) do
      local id = stageDrivers[row.id]
      if id then credit(profiles[id], family, row, "stageOverall") end
    end
  end
end

function M.getProfiles(state)
  local drivers = registeredDrivers(state)
  local profiles, byId = {}, {}
  for index, identity in ipairs(drivers) do
    local profile = copy(identity)
    profile.stats, profile.disciplines = statistics(), {}
    if not profile.isPlayer then profile.traits = M.traits(profile.id) end
    profiles[index], byId[profile.id] = profile, profile
  end
  local stageOverall = require("/lua/ge/extensions/allRacingSim/weekendRules").getStageOverall
  for _, series in ipairs(state.series) do
    local definition = series.definition
    local family, entries = M.family(definition), {}
    for _, entry in ipairs(definition.roster) do
      entries[entry.id] = entry
    end
    for _, round in ipairs(series.rounds) do
      readRound(byId, series, round, definition, entries, family, stageOverall)
    end
    for _, season in ipairs(series.history or {}) do
      for _, round in ipairs(season.rounds) do
        readRound(byId, series, round, definition, entries, family, stageOverall)
      end
    end
  end
  for _, profile in ipairs(profiles) do
    local disciplines = {}
    for _, discipline in pairs(profile.disciplines) do disciplines[#disciplines + 1] = discipline end
    table.sort(disciplines, function(a, b) return a.family < b.family end)
    profile.disciplines = disciplines
  end
  return profiles
end

return M
