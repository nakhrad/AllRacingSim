local M = {}

local career = require("/lua/ge/extensions/allRacingSim/driverCareer")
local dates = require("/lua/ge/extensions/allRacingSim/seriesDates")
local finances = require("/lua/ge/extensions/allRacingSim/driverFinances")
local rules = require("/lua/ge/extensions/allRacingSim/weekendRules")

local minimumReviewRounds = 3
local recentReviewRounds = 4
local maxPlayerOffers = 4
local guestLeadDays = 80
local familyNames = {formula = "open-wheel", kart = "karting", karting = "karting", endurance = "endurance",
  gt = "GT", stock = "stock car", rally = "rally", raid = "rally raid", rallyraid = "rally raid", custom = "custom"}
local crossover = {
  formula = {kart = 0.83, karting = 0.83, gt = 0.86, endurance = 0.88, stock = 0.79},
  kart = {formula = 0.82, karting = 1},
  karting = {formula = 0.82, kart = 1},
  gt = {formula = 0.87, endurance = 0.95, stock = 0.85},
  endurance = {formula = 0.86, gt = 0.95, stock = 0.84},
  stock = {formula = 0.80, gt = 0.83, endurance = 0.82},
  rally = {raid = 0.87, rallyraid = 0.87},
  raid = {rally = 0.87, rallyraid = 1},
  rallyraid = {rally = 0.87, raid = 1},
}

local function season(series) return series.season or 1 end
local function clamp(value, low, high) return math.max(low, math.min(high, value)) end
local function rounded(value) return math.floor(value + 0.5) end

local function findSeries(state, id)
  for _, series in ipairs(state.series) do if series.id == id then return series end end
end

local function findEntry(series, id)
  for _, entry in ipairs(series.definition.roster) do if entry.id == id then return entry end end
end

local function nextRound(series) return #series.rounds + 1 end

local function completedRounds(series)
  local index = #series.rounds
  local last = series.rounds[index]
  return last and last.sessionIndex <= #series.definition.sessions and index - 1 or index
end

local function window(state, series)
  if not series then return {open = false, status = "awaitingCalendar", label = "Choose a championship"} end
  if completedRounds(series) == #series.dates then
    return {open = false, status = "awaitingCalendar", label = "Offseason. Schedule the next season to open bidding."}
  end
  local open = #series.rounds == 0 and (not state.date or state.date < series.dates[1])
  return {open = open, status = open and "open" or "inSeason",
    label = open and (season(series) > 1 and "Offseason transfer window" or "Preseason transfer window") or "In season",
    closes = open and series.dates[1] or nil, nextDate = series.dates[nextRound(series)]}
end

local function scheduleDate(state, series, index)
  return state.date or series.dates[index] or series.dates[1]
end

local function ensure(state)
  if not state.market then
    state.market = {version = 1, enabled = true, nextOfferId = 1, nextActivityId = 1,
      offers = {}, activity = {}, goals = {}, reviews = {}}
  end
  return state.market
end

local function goalKey(series, entry) return series.id .. ":" .. entry.id end

local function goals(state, series, entry)
  local saved = state.market and state.market.goals[goalKey(series, entry)]
  return saved or {targetPosition = math.max(1, math.ceil(#series.definition.roster * 0.65)),
    minFinishRate = 75, minFit = 63}
end

local function addActivity(state, series, kind, title, detail)
  local market = ensure(state)
  market.activity[#market.activity + 1] = {id = market.nextActivityId, date = scheduleDate(state, series, nextRound(series)),
    seriesId = series.id, kind = kind, title = title, detail = detail}
  market.nextActivityId = market.nextActivityId + 1
end

local function scoreEvidence(profile, discipline, targetFamily, requirements)
  local stats = discipline.stats
  local relation = discipline.family == targetFamily and 1 or (crossover[discipline.family] or {})[targetFamily]
  if not relation then return end
  local results = profile.isPlayer and stats.measured or stats
  local starts, sessions = results.starts, results.sessions
  if profile.isPlayer then
    if sessions < 3 or starts < 1 and stats.paceSamples < 2 then return end
  elseif starts < 1 and sessions < 3 then
    return
  end
  local traits = not profile.isPlayer and career.traits(profile.id, targetFamily)
  local finishRate = starts > 0 and clamp(100 * (results.classifiedFinishes or (starts - results.dnf)) / starts, 0, 100)
    or traits and traits.reliability or 78
  local resultsScore = starts > 0 and clamp(65 + (results.podiums * 28 + results.wins * 7) / starts, 0, 100) or 65
  local lapPace = stats.pacePercent and clamp((stats.pacePercent - 82) * 5.5, 0, 100)
  local pace = lapPace and (0.76 * lapPace + 0.24 * resultsScore) or traits and (0.7 * traits.pace + 0.3 * resultsScore) or resultsScore
  local consistency = stats.consistencyPercent and clamp((stats.consistencyPercent - 76) * 4, 0, 100)
    or traits and traits.consistency or 68
  local clean = stats.cleanPercent or traits and traits.reliability or 72
  local endurance = targetFamily == "endurance" or targetFamily == "raid" or targetFamily == "rallyraid"
  local reliabilityWeight = (endurance and 0.28 or 0.20) + (requirements.minFinishRate - 75) / 500
  local positionWeight = 0.08 + (4 - requirements.targetPosition) * 0.025
  local paceWeight = 0.68 - reliabilityWeight - positionWeight
  local fit = (pace * paceWeight + finishRate * reliabilityWeight + consistency * 0.2 + clean * 0.12 + resultsScore * positionWeight) * relation
  if starts > 0 and finishRate < requirements.minFinishRate - 15 then return end
  return {score = rounded(fit), starts = starts, family = discipline.family, measured = profile.isPlayer == true,
    paceScore = rounded(pace), finishRate = rounded(finishRate), consistency = rounded(consistency),
    clean = rounded(clean), paceSamples = stats.paceSamples}
end

function M.fit(profile, family, requirements)
  local best
  for _, discipline in ipairs(profile.disciplines) do
    local evidence = scoreEvidence(profile, discipline, family, requirements)
    if evidence and (not best or evidence.score > best.score) then best = evidence end
  end
  return best
end

local function driverResult(entry, driverId, roster, session)
  if not session or type(session.classification) ~= "table" then return end
  for _, row in ipairs(session.classification) do
    if row.carNumber == entry.carNumber then
      local id = row.driverId or (row.isPlayer and row.source == "player" and career.playerId)
        or (row.name == roster.driver2 and roster.driver2Id or roster.driver1Id)
      if (id == driverId or row.reliefDriverId == driverId) and row.status ~= "DNS"
          and (driverId ~= career.playerId or row.source == "player" or row.source == "mixed") then
        return row
      end
    end
  end
end

local function roundPerformance(series, round, entry, driverId, regular)
  local current = regular
  for _, car in ipairs(round.roster or {}) do
    if car.carNumber == entry.carNumber then current = car; break end
  end
  local starts, classified, positionTotal = 0, 0, 0
  local function measure(session)
    local row = driverResult(entry, driverId, current, session)
    if not row then return end
    starts = starts + 1
    if row.position and row.status == "CLASSIFIED" then classified = classified + 1 end
    positionTotal = positionTotal + (row.position or #series.definition.roster + 1)
  end
  for _, session in ipairs(round.sessions) do
    if session.kind == "race" then measure(session) end
  end
  local stages, complete = rules.getStageOverall(round, series.definition)
  if complete then measure({classification = stages}) end
  return starts, classified, positionTotal
end

local function form(series, rounds, count, entry, driverId, regular, limit)
  local samples, starts, classified, positionTotal = 0, 0, 0, 0
  for index = count, 1, -1 do
    local roundStarts, roundFinished, roundPosition = roundPerformance(series, rounds[index], entry, driverId, regular)
    if roundStarts > 0 then
      samples, starts = samples + 1, starts + roundStarts
      classified, positionTotal = classified + roundFinished, positionTotal + roundPosition
    end
    if samples == limit then break end
  end
  if starts == 0 then return {samples = 0} end
  return {samples = samples, starts = starts, finishRate = 100 * classified / starts, averagePosition = positionTotal / starts}
end

local function meetsGoal(reading, requirement)
  return reading.finishRate >= requirement.minFinishRate and reading.averagePosition <= requirement.targetPosition
end

local function signedInSeat(state, series, entry, slot, index)
  for _, contract in ipairs(state.contracts or {}) do
    if contract.seriesId == series.id and contract.season == season(series) and contract.entryId == entry.id
        and contract.slot == slot and career.coversRound(contract, index) then return contract end
  end
end

local function slotsFor(series)
  for _, session in ipairs(series.definition.sessions) do
    if session.driver == 2 or session.kind == "race" and session.mandatoryService and session.driverChange then return 2 end
  end
  return 1
end

local function baseByEntry(series)
  local entries = {}
  for _, entry in ipairs(career.roster(series, 1)) do entries[entry.id] = entry end
  return entries
end

local function reviewSeat(state, series, entry, regular, slot, completed, hooks)
  local driverId = entry["driver" .. slot .. "Id"]
  local nextIndex = nextRound(series)
  local contract = signedInSeat(state, series, entry, slot, nextIndex)
  if contract and contract.term == "round" or not contract and driverId:match(":reserve$") then return end
  local market = state.market
  local key = goalKey(series, entry) .. ":" .. season(series) .. ":" .. slot .. ":" .. driverId
  local previous = market.reviews[key]
  if previous and previous.round >= completed then return end
  local reading = form(series, series.rounds, completed, entry, driverId, regular, recentReviewRounds)
  if reading.samples < minimumReviewRounds then return end
  local target = goals(state, series, entry)
  local met = meetsGoal(reading, target)
  local misses = met and 0 or (previous and previous.misses or 0) + 1
  market.reviews[key] = {round = completed, misses = misses, samples = reading.samples, averagePosition = reading.averagePosition,
    finishRate = reading.finishRate}
  if misses == 0 or nextIndex > #series.dates then return end
  local name = entry["driver" .. slot]
  local detail = ("Averaged P%.1f with %d%% classified finishes over %d rounds. Team targets are P%d and %d%%."):format(
    reading.averagePosition, rounded(reading.finishRate), reading.samples, target.targetPosition, target.minFinishRate)
  if misses == 1 then
    addActivity(state, series, "warning", entry.team .. " put " .. name .. " under review", detail)
  else
    local options = contract and {contractId = contract.id}
      or {seriesId = series.id, entryId = entry.id, slot = slot, driverId = driverId}
    options.reason = "performance"
    options.alsoReleaseRegular = contract ~= nil and regular["driver" .. slot .. "Id"] == driverId or nil
    local released, err = hooks.release(state, options)
    if released then
      addActivity(state, series, "release", entry.team .. " released " .. name, detail)
    elseif misses == 2 and err then
      addActivity(state, series, "warning", entry.team .. " deferred a decision on " .. name, err)
    end
  end
end

local function assessTeams(state, series, hooks)
  local completed = completedRounds(series)
  if completed < minimumReviewRounds or nextRound(series) > #series.dates then return end
  local latest = series.rounds[completed]
  local base = baseByEntry(series)
  for _, entry in ipairs(hooks.roster(state, series, nextRound(series))) do
    local current
    for _, row in ipairs(latest.roster or {}) do if row.carNumber == entry.carNumber then current = row; break end end
    for slot = 1, slotsFor(series) do
      local id = entry["driver" .. slot .. "Id"]
      if (slot == 1 or id ~= entry.driver1Id) and (not current or id == current["driver" .. slot .. "Id"]) then
        reviewSeat(state, series, entry, base[entry.id], slot, completed, hooks)
      end
    end
  end
end

local function priorDriver(state, series, entry, slot, regular)
  local archive = (series.history or {})[season(series) - 1]
  if not archive then return end
  local seen = {}
  for _, round in ipairs(archive.rounds) do
    for _, saved in ipairs(round.roster or {}) do
      if saved.carNumber == entry.carNumber then
        local id = saved["driver" .. slot .. "Id"]
        if id then seen[id] = (seen[id] or 0) + 1 end
        break
      end
    end
  end
  local best, appearances
  for id, count in pairs(seen) do
    if not best or count > appearances or count == appearances and id < best then best, appearances = id, count end
  end
  best = best or regular["driver" .. slot .. "Id"]
  if career.isReleased(state, series, 1, entry.id, best) then return best, false end
  local proof = form(series, archive.rounds, #archive.rounds, entry, best, regular, nil)
  return best, proof.samples < minimumReviewRounds or meetsGoal(proof, goals(state, series, entry))
end

local function checkOffer(state, options, hooks, allowBuyout)
  local okay = hooks.check(state, options)
  if okay then return true end
  if not allowBuyout or not hooks.findBuyout then return end
  local id, cost = hooks.findBuyout(state, options)
  if id and cost then
    options.buyOutContractId, options.buyoutCredits = id, cost
    return true
  end
end

local function offerOptions(series, entry, slot, driver, kind, fit, round)
  local term = kind == "guest" and "round" or "season"
  return {seriesId = series.id, entryId = entry.id, slot = slot, driverId = driver.id, term = term, round = round,
    salaryPerRound = finances.quote(series, fit.score, term), marketKind = kind}
end

local function offerKey(offer, round, number)
  if offer.term == "round" then return table.concat({offer.seriesId, number, round, offer.term}, ":") end
  return table.concat({offer.seriesId, number, offer.entryId, offer.slot, round, offer.term}, ":")
end

local function nextOfferId(state)
  return "offer-" .. state.market.nextOfferId
end

local function pendingOffers(state)
  local reserved, pending, seen, awaiting = {}, 0, {}, {}
  for _, offer in ipairs(state.market.offers) do
    seen[offer.key] = true
    if offer.status == "pending" then
      pending = pending + 1
      reserved[offer.seriesId] = true
      awaiting[offer.key] = true
    end
  end
  return reserved, pending, seen, awaiting
end

local function fitReason(fit, family)
  local experience = family == fit.family and ("Experience in " .. (familyNames[family] or family))
    or ("Transferable " .. (familyNames[fit.family] or fit.family) .. " experience")
  local source = fit.measured and "measured" or "recorded"
  return ("%s. %d %s race starts, %d%% finish rate and %d/100 pace score."):format(
    experience, fit.starts, source, fit.finishRate, fit.paceScore)
end

local function presentOffer(state, series, entry, options, driver, fit, kind, index, key, application)
  local market = state.market
  local offer = {id = nextOfferId(state), key = key, status = "pending", kind = kind, driverId = driver.id,
    driverName = driver.name, seriesId = series.id, seriesName = series.name, team = entry.team, entryId = entry.id,
    slot = options.slot, term = options.term, season = season(series), round = index, roundName = series.definition.rounds[index].name,
    deadline = series.dates[index], date = scheduleDate(state, series, index), firstRound = index,
    lastRound = options.term == "round" and index or #series.dates, salaryPerRound = options.salaryPerRound,
    buyOutContractId = options.buyOutContractId, buyoutCredits = options.buyoutCredits, evidence = fit,
    fitScore = fit.score, starts = fit.starts, reason = fitReason(fit, career.family(series.definition)),
    application = application}
  market.nextOfferId = market.nextOfferId + 1
  market.offers[#market.offers + 1] = offer
  local title = application and (entry.team .. " offered you a seat after your approach")
    or (entry.team .. " approached " .. driver.name)
  addActivity(state, series, application and "application" or kind, title, offer.reason)
  return offer
end

local function formerDrivers(state, series, entry, index)
  local teamEntries, departed = {}, {}
  for _, car in ipairs(series.definition.roster) do
    if car.team == entry.team then teamEntries[car.id] = true end
  end
  local currentSeason = season(series)
  for _, release in ipairs(state.releases or {}) do
    if release.seriesId == series.id and teamEntries[release.entryId]
        and (release.fromSeason < currentSeason or release.fromSeason == currentSeason and release.fromRound <= index) then
      departed[release.driverId] = true
    end
  end
  for _, contract in ipairs(state.contracts or {}) do
    if contract.seriesId == series.id and contract.season == currentSeason and teamEntries[contract.entryId]
        and contract.releasedFromRound and contract.releasedFromRound <= index then
      departed[contract.driverId] = true
    end
  end
  if series.playerReleasedSeason == currentSeason and teamEntries.player then departed[career.playerId] = true end
  return departed
end

local function chooseCandidate(state, series, entry, slot, profiles, kind, index, hooks, playerOnly, preferred, excluded)
  local teamGoal = goals(state, series, entry)
  local family = career.family(series.definition)
  local departed = formerDrivers(state, series, entry, index)
  local ranked = {}
  for _, driver in ipairs(profiles) do
    if (not playerOnly or driver.isPlayer) and driver.id ~= excluded and not departed[driver.id]
        and (slot == 1 or not driver.isPlayer) then
      local fit = M.fit(driver, family, teamGoal)
      if fit and fit.score >= teamGoal.minFit then
        ranked[#ranked + 1] = {driver = driver, fit = fit,
          priority = fit.score + (driver.id == preferred and 16 or 0)}
      end
    end
  end
  table.sort(ranked, function(a, b)
    return a.priority > b.priority or a.priority == b.priority and a.driver.id < b.driver.id
  end)
  for _, candidate in ipairs(ranked) do
    local picked = candidate.driver.id == preferred and "renewal" or kind
    local options = offerOptions(series, entry, slot, candidate.driver, picked, candidate.fit, index)
    if candidate.driver.isPlayer then options.marketOfferId = nextOfferId(state) end
    if checkOffer(state, options, hooks, kind == "transfer") then
      return candidate.driver, candidate.fit, picked, options
    end
  end
end

local function fillSeat(state, series, entry, regular, slot, profiles, transferOpen, reserved, pending, seen, awaiting, hooks)
  local index = nextRound(series)
  if signedInSeat(state, series, entry, slot, index) then return end
  local id = entry["driver" .. slot .. "Id"]
  local vacancy = id:match(":reserve$") ~= nil
  local previous, keep
  if transferOpen and season(series) > 1 then previous, keep = priorDriver(state, series, entry, slot, regular) end
  if not vacancy and not previous then return end
  if slot == 2 and id == entry.driver1Id
      and (not previous or previous == priorDriver(state, series, entry, 1, regular)) then return end
  local key = offerKey({seriesId = series.id, entryId = entry.id, slot = slot, term = "season"}, index, season(series))
  if awaiting[key] then return end
  local availableForPlayer = pending < maxPlayerOffers and not reserved[series.id] and not seen[key]
  local marketProfiles = profiles
  if not availableForPlayer then
    marketProfiles = {}
    for _, profile in ipairs(profiles) do if not profile.isPlayer then marketProfiles[#marketProfiles + 1] = profile end end
  end
  local kind = transferOpen and "transfer" or "replacement"
  local driver, fit, picked, options = chooseCandidate(state, series, entry, slot, marketProfiles, kind, index, hooks,
    false, keep and previous or nil, not keep and previous or nil)
  if not driver then return end
  if driver.isPlayer then
    presentOffer(state, series, entry, options, driver, fit, picked, index, key)
    return true
  end
  local signed = hooks.sign(state, options)
  if signed then
    local verb = picked == "renewal" and " renewed " or " signed "
    addActivity(state, series, picked, entry.team .. verb .. driver.name, fitReason(fit, career.family(series.definition)))
  end
end

local function guestOpportunity(state, series, profiles, hooks, seen)
  local now = dates.parse(state.date)
  if not now then return end
  for index = nextRound(series), #series.dates do
    local lead = dates.parse(series.dates[index]) - now
    if lead > guestLeadDays then return end
    if lead > 0 and (not hooks.playerConflict or not hooks.playerConflict(state, series, index)) then
      local optionsFound, driverFound, fitFound, entryFound, keyFound
      for _, entry in ipairs(hooks.roster(state, series, index)) do
        local key = offerKey({seriesId = series.id, entryId = entry.id, slot = 1, term = "round"}, index, season(series))
        if entry.driver1Id ~= career.playerId and not seen[key] and not signedInSeat(state, series, entry, 1, index) then
          local driver, fit, _, options = chooseCandidate(state, series, entry, 1, profiles, "guest", index, hooks, true)
          if driver and (not fitFound or fit.score > fitFound.score) then
            driverFound, fitFound, optionsFound, entryFound, keyFound = driver, fit, options, entry, key
          end
        end
      end
      if driverFound then
        presentOffer(state, series, entryFound, optionsFound, driverFound, fitFound, "guest", index, keyFound)
        return true
      end
    end
  end
end

local function bookAiGuest(state, series, profiles, hooks)
  local now = dates.parse(state.date)
  if not now then return end
  local visitors, bookedRounds, hosted, awaiting = {}, {}, {}, {}
  for _, profile in ipairs(profiles) do
    if not profile.isPlayer and profile.id:sub(1, #series.id + 1) ~= series.id .. ":" then
      visitors[#visitors + 1] = profile
    end
  end
  if #visitors == 0 then return end
  for _, contract in ipairs(state.contracts or {}) do
    if contract.seriesId == series.id and contract.season == season(series) and contract.automaticGuest
        and career.coversRound(contract, contract.firstRound) then
      bookedRounds[contract.firstRound] = true
      hosted[findEntry(series, contract.entryId).team] = true
    end
  end
  for _, offer in ipairs(state.market.offers) do
    if offer.seriesId == series.id and offer.season == season(series) and offer.status == "pending" then
      for index = offer.firstRound, offer.lastRound do
        local key = offerKey({seriesId = series.id, entryId = offer.entryId, slot = offer.slot, term = "round"}, index, season(series))
        awaiting[key] = true
      end
    end
  end
  local slot = slotsFor(series)
  for index = nextRound(series), #series.dates do
    local lead = dates.parse(series.dates[index]) - now
    if lead > guestLeadDays then return end
    if lead > 0 and not bookedRounds[index] then
      for _, entry in ipairs(hooks.roster(state, series, index)) do
        local key = offerKey({seriesId = series.id, entryId = entry.id, slot = slot, term = "round"}, index, season(series))
        if not hosted[entry.team] and not awaiting[key] and not signedInSeat(state, series, entry, slot, index) then
          local current = entry["driver" .. slot .. "Id"]
          local driver, fit, _, options = chooseCandidate(state, series, entry, slot, visitors, "guest", index, hooks,
            false, nil, current)
          if driver then
            options.automaticGuest = true
            if hooks.sign(state, options) then
              addActivity(state, series, "guest", entry.team .. " booked " .. driver.name .. " as a guest",
                series.definition.rounds[index].name .. " · " .. fitReason(fit, career.family(series.definition)))
              return true
            end
          end
        end
      end
    end
  end
end

local function fromOffer(offer)
  return {seriesId = offer.seriesId, driverId = offer.driverId, entryId = offer.entryId, slot = offer.slot,
    term = offer.term, round = offer.round, salaryPerRound = offer.salaryPerRound, marketOfferId = offer.id,
    marketKind = offer.kind, buyOutContractId = offer.buyOutContractId}
end

local function expired(state, series, offer)
  return season(series) ~= offer.season or offer.round < nextRound(series)
    or state.date and state.date >= offer.deadline
end

function M.update(state, hooks)
  if not hooks or #state.series == 0 then return end
  local market = ensure(state)
  for _, offer in ipairs(market.offers) do
    local series = findSeries(state, offer.seriesId)
    if offer.status == "pending" and (not series or expired(state, series, offer)) then offer.status = "expired" end
  end
  if market.enabled == false then return end

  for _, series in ipairs(state.series) do assessTeams(state, series, hooks) end
  local profiles = career.getProfiles(state)
  local reserved, pending, seen, awaiting = pendingOffers(state)
  for _, series in ipairs(state.series) do
    local index = nextRound(series)
    if index <= #series.dates then
      local base = baseByEntry(series)
      local transferOpen = window(state, series).open
      for _, entry in ipairs(hooks.roster(state, series, index)) do
        for slot = 1, slotsFor(series) do
          if fillSeat(state, series, entry, base[entry.id], slot, profiles, transferOpen, reserved, pending, seen, awaiting, hooks) then
            pending = pending + 1
            reserved[series.id] = true
          end
        end
      end
      if not reserved[series.id] and pending < maxPlayerOffers and guestOpportunity(state, series, profiles, hooks, seen) then
        pending = pending + 1
        reserved[series.id] = true
      end
      bookAiGuest(state, series, profiles, hooks)
    end
  end
end

function M.respond(state, options, hooks)
  if type(options) ~= "table" or type(options.accept) ~= "boolean" or not state.market then
    return nil, "Choose a driver offer."
  end
  for _, offer in ipairs(state.market.offers) do
    if offer.id == options.id and offer.driverId == career.playerId and offer.status == "pending" then
      local series = findSeries(state, offer.seriesId)
      if not series or expired(state, series, offer) then return nil, "That offer has expired." end
      if options.accept then
        local okay, message = hooks.sign(state, fromOffer(offer))
        if not okay then return nil, message or "The team can no longer complete this deal." end
        offer.status = "accepted"
        addActivity(state, series, "accepted", "You signed with " .. offer.team, offer.roundName)
        return true, message
      else
        offer.status = "declined"
        addActivity(state, series, "declined", "You declined " .. offer.team, offer.roundName)
      end
      return true
    end
  end
  return nil, "Choose a pending driver offer."
end

local function integer(value, low, high)
  return type(value) == "number" and value >= low and value <= high and value % 1 == 0
end

function M.approach(state, options, hooks)
  local series = type(options) == "table" and findSeries(state, options.seriesId)
  local entry = series and findEntry(series, options.entryId)
  if not entry then return nil, "Choose a team to approach." end
  local term = options.term
  if term ~= "round" and term ~= "season" then return nil, "Choose a guest drive or a season seat." end
  local index = term == "season" and nextRound(series) or tonumber(options.round)
  if not integer(index, nextRound(series), #series.dates) or state.date and state.date >= series.dates[index] then
    return nil, "Choose a future unopened round."
  end
  local kind = "guest"
  if term == "round" and hooks.playerConflict then
    local conflict = hooks.playerConflict(state, series, index)
    if conflict then return nil, conflict end
  end
  if term == "season" then
    kind = "transfer"
    if not window(state, series).open then
      local openSeat
      for _, car in ipairs(hooks.roster(state, series, index)) do
        if car.id == entry.id then openSeat = car.driver1Id:match(":reserve$") ~= nil; break end
      end
      if not openSeat then return nil, "Apply for a guest drive while the transfer window is closed." end
      kind = "replacement"
    end
  end
  ensure(state)
  local key = offerKey({seriesId = series.id, entryId = entry.id, slot = 1, term = term}, index, season(series))
  for _, offer in ipairs(state.market.offers) do
    if offer.key == key then return nil, "This team has already considered you for that seat and term." end
  end
  local profile
  for _, driver in ipairs(career.getProfiles(state)) do
    if driver.isPlayer then profile = driver; break end
  end
  local target = goals(state, series, entry)
  local fit = M.fit(profile, career.family(series.definition), target)
  if not fit or fit.score < target.minFit then
    return nil, entry.team .. " declined your approach. Build results in a relevant discipline and meet the team's targets."
  end
  if formerDrivers(state, series, entry, index)[career.playerId] then
    return nil, entry.team .. " plans to use another driver after your departure."
  end
  local proposal = offerOptions(series, entry, 1, profile, kind, fit, index)
  proposal.marketOfferId = nextOfferId(state)
  if not checkOffer(state, proposal, hooks, kind == "transfer") then
    local _, reason = hooks.check(state, proposal)
    return nil, reason or "The seat is unavailable."
  end
  presentOffer(state, series, entry, proposal, profile, fit, kind, index, key, true)
  return true, entry.team .. " replied with an offer."
end

function M.setGoals(state, options)
  local series = type(options) == "table" and findSeries(state, options.seriesId)
  local entry = series and findEntry(series, options.entryId)
  if not entry then return nil, "Choose a team." end
  local position, finish, fit = tonumber(options.targetPosition), tonumber(options.minFinishRate), tonumber(options.minFit)
  if not integer(position, 1, #series.definition.roster) or not integer(finish, 0, 100) or not integer(fit, 0, 100) then
    return nil, "Enter a position within the field and percentages from 0 to 100."
  end
  ensure(state).goals[goalKey(series, entry)] = {targetPosition = position, minFinishRate = finish, minFit = fit}
  return true
end

function M.setEnabled(state, enabled)
  if type(enabled) ~= "boolean" then return nil, "Choose whether to run the automatic driver market." end
  ensure(state).enabled = enabled
  return true
end

function M.getState(state, viewedSeriesId, hooks)
  local series = findSeries(state, viewedSeriesId) or state.series[1]
  local view = {enabled = not state.market or state.market.enabled ~= false, date = state.date,
    window = window(state, series), offers = {}, activity = {}, teams = {}, rounds = {},
    driverFinances = finances.driverSummary(state, career.playerId)}
  if series then
    for index = nextRound(series), #series.dates do
      local date = series.dates[index]
      if not state.date or state.date < date then
        view.rounds[#view.rounds + 1] = {index = index, name = series.definition.rounds[index].name, date = date,
          playerConflict = hooks and hooks.playerConflict and hooks.playerConflict(state, series, index)}
      end
    end
    for _, entry in ipairs(series.definition.roster) do
      local target = goals(state, series, entry)
      view.teams[#view.teams + 1] = {seriesId = series.id, entryId = entry.id, team = entry.team, carNumber = entry.carNumber,
        fieldSize = #series.definition.roster, targetPosition = target.targetPosition, minFinishRate = target.minFinishRate,
        minFit = target.minFit, finances = finances.summary(state, series.id, season(series), entry.id)}
    end
  end
  if not state.market then return view end
  for index = #state.market.offers, 1, -1 do
    local offer = state.market.offers[index]
    local employer = findSeries(state, offer.seriesId)
    local row = {}
    for key, value in pairs(offer) do row[key] = value end
    if employer then row.seriesName = employer.name end
    row.canAccept = offer.status == "pending" and employer and not expired(state, employer, offer)
    if row.canAccept and hooks and hooks.check then
      local okay, err = hooks.check(state, fromOffer(offer))
      row.canAccept, row.unavailableReason = okay == true, err
    end
    view.offers[#view.offers + 1] = row
  end
  for index = #state.market.activity, math.max(1, #state.market.activity - 39), -1 do
    view.activity[#view.activity + 1] = state.market.activity[index]
  end
  return view
end

local function array(list)
  if type(list) ~= "table" then return false end
  for key in pairs(list) do if not integer(key, 1, #list) then return false end end
  for index = 1, #list do if list[index] == nil then return false end end
  return true
end

function M.validate(state)
  local market = state.market
  if market == nil then return true end
  if type(market) ~= "table" or market.version ~= 1 or type(market.enabled) ~= "boolean"
      or not array(market.offers) or not array(market.activity) or type(market.goals) ~= "table"
      or type(market.reviews) ~= "table" or market.nextOfferId ~= #market.offers + 1
      or market.nextActivityId ~= #market.activity + 1 then return false end
  local statuses = {pending = true, accepted = true, declined = true, expired = true}
  for index, offer in ipairs(market.offers) do
    if type(offer) ~= "table" or offer.id ~= "offer-" .. index or offer.driverId ~= career.playerId
        or not statuses[offer.status] or not integer(offer.season, 1, math.huge) or not integer(offer.round, 1, math.huge)
        or not integer(offer.salaryPerRound, 1, math.huge) or not dates.parse(offer.deadline)
        or type(offer.key) ~= "string" or type(offer.reason) ~= "string" then return false end
    local series = findSeries(state, offer.seriesId)
    local calendar = series and (offer.season == season(series) and series or (series.history or {})[offer.season])
    if not calendar or not findEntry(series, offer.entryId) or calendar.dates[offer.round] ~= offer.deadline then return false end
  end
  for index, item in ipairs(market.activity) do
    if type(item) ~= "table" or item.id ~= index or not dates.parse(item.date) or type(item.title) ~= "string"
        or type(item.detail) ~= "string" then return false end
  end
  for key, target in pairs(market.goals) do
    if type(key) ~= "string" or type(target) ~= "table" or not integer(target.targetPosition, 1, 4)
        or not integer(target.minFinishRate, 0, 100) or not integer(target.minFit, 0, 100) then return false end
  end
  for key, review in pairs(market.reviews) do
    if type(key) ~= "string" or type(review) ~= "table" or not integer(review.round, 1, math.huge)
        or not integer(review.misses, 0, math.huge) then return false end
  end
  return true
end

return M
