local M = {}

local career = require("/lua/ge/extensions/allRacingSim/driverCareer")
local dates = require("/lua/ge/extensions/allRacingSim/seriesDates")

local salaryBase = {karting = 1700, rally = 3200, raid = 4000, gt = 3900, endurance = 4900, formula = 4700, stock = 4300}
local openingBalance = 25000
local buyoutShare = 0.35

local function findSeries(state, id)
  for _, series in ipairs(state.series) do
    if series.id == id then return series end
  end
end

local function teamFor(series, entryId)
  for _, entry in ipairs(series.definition.roster) do
    if entry.id == entryId then return entry.team end
  end
end

local function calendarFor(series, season)
  if season == (series.season or 1) then return series end
  return series.history and series.history[season]
end

local function finalPaidRound(contract)
  return math.min(contract.lastRound, (contract.releasedFromRound or contract.lastRound + 1) - 1)
end

local function paidRounds(series, calendar, contract)
  local slots, paid = #series.definition.sessions, 0
  for index = contract.firstRound, finalPaidRound(contract) do
    local round = calendar.rounds[index]
    if not round or round.sessionIndex <= slots then break end
    paid = paid + 1
  end
  return paid
end

function M.quote(series, fit, term)
  local base = salaryBase[career.family(series.definition)] or 3500
  local ability = math.max(0, math.min(100, fit or 50))
  local premium = term == "round" and 1.2 or 1
  return math.floor(base * (0.65 + ability * 0.009) * premium / 50 + 0.5) * 50
end

function M.buyout(contract, firstUnopened)
  local last = finalPaidRound(contract)
  local remaining = math.max(0, last - math.max(firstUnopened, contract.firstRound) + 1)
  return math.ceil(remaining * (contract.salaryPerRound or 0) * buyoutShare)
end

local function amount(value)
  return type(value) == "number" and value >= 0 and value <= 100000000 and value % 1 == 0
end

function M.validContract(contract)
  if contract.salaryPerRound ~= nil and not amount(contract.salaryPerRound) then return false end
  local item = contract.settlement
  if item == nil then return true end
  if type(item) ~= "table" or not contract.releasedFromRound or not amount(item.amount)
      or item.date ~= nil and not dates.parse(item.date) then return false end
  if item.payer == "team" or item.payer == "driver" then return true end
  return item.payer == "hiringTeam" and type(item.seriesId) == "string" and type(item.entryId) == "string"
    and amount(item.season) and item.season >= 1
end

function M.summary(state, seriesId, season, entryId)
  local series = findSeries(state, seriesId)
  local calendar = series and calendarFor(series, season)
  local team = calendar and teamFor(series, entryId)
  local result = {budget = 0, paid = 0, committed = 0, settlements = 0, available = 0}
  if not team then return result end
  local cars = 0
  for _, entry in ipairs(series.definition.roster) do
    if entry.team == team then cars = cars + 1 end
  end
  local perRound = salaryBase[career.family(series.definition)] or 3500
  result.budget = cars * (30000 + math.floor(perRound * 3.2) * #calendar.dates)
  for _, contract in ipairs(state.contracts or {}) do
    local settlement = contract.settlement
    if contract.seriesId == seriesId and contract.season == season and teamFor(series, contract.entryId) == team then
      local salary = contract.salaryPerRound or 0
      local paid = paidRounds(series, calendar, contract)
      local covered = math.max(0, finalPaidRound(contract) - contract.firstRound + 1)
      result.paid = result.paid + paid * salary
      result.committed = result.committed + (covered - paid) * salary
      if settlement then
        result.settlements = result.settlements + settlement.amount * (settlement.payer == "team" and 1 or -1)
      end
    end
    if settlement and settlement.payer == "hiringTeam" and settlement.seriesId == seriesId
        and settlement.season == season and teamFor(series, settlement.entryId) == team then
      result.settlements = result.settlements + settlement.amount
    end
  end
  result.available = result.budget - result.paid - result.committed - result.settlements
  return result
end

function M.earnedSalary(state, contract)
  local series = findSeries(state, contract.seriesId)
  local calendar = series and calendarFor(series, contract.season)
  return calendar and paidRounds(series, calendar, contract) * (contract.salaryPerRound or 0) or 0
end

function M.driverSummary(state, driverId)
  local initial = driverId == career.playerId and openingBalance or 0
  local result = {openingBalance = initial, earnings = 0, buyouts = 0, compensation = 0, balance = initial}
  for _, contract in ipairs(state.contracts or {}) do
    if contract.driverId == driverId then
      result.earnings = result.earnings + M.earnedSalary(state, contract)
      local settlement = contract.settlement
      if settlement and settlement.payer == "driver" then
        result.buyouts = result.buyouts + settlement.amount
      elseif settlement and settlement.payer == "team" then
        result.compensation = result.compensation + settlement.amount
      end
    end
  end
  result.balance = initial + result.earnings + result.compensation - result.buyouts
  return result
end

return M
