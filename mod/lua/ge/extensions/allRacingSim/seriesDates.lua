local M = {}

local monthLengths = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31}

local function daysBefore(year)
  local previous = year - 1
  return 365 * previous + math.floor(previous / 4) - math.floor(previous / 100) + math.floor(previous / 400)
end

local function daysInMonth(year, month)
  local leap = year % 4 == 0 and (year % 100 ~= 0 or year % 400 == 0)
  return monthLengths[month] + (month == 2 and leap and 1 or 0)
end

function M.parse(value)
  if type(value) ~= "string" then return end
  local year, month, day = value:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
  year, month, day = tonumber(year), tonumber(month), tonumber(day)
  if not year or year < 1 or month < 1 or month > 12 or day < 1 or day > daysInMonth(year, month) then return end
  local total = daysBefore(year) + day
  for index = 1, month - 1 do total = total + daysInMonth(year, index) end
  return total
end

function M.format(day)
  if day < 1 or day > daysBefore(10000) then return end
  local low, high = 1, 10000
  while high - low > 1 do
    local middle = math.floor((low + high) / 2)
    if daysBefore(middle) < day then low = middle else high = middle end
  end
  local month, inYear = 1, day - daysBefore(low)
  while inYear > daysInMonth(low, month) do
    inYear = inYear - daysInMonth(low, month)
    month = month + 1
  end
  return string.format("%04d-%02d-%02d", low, month, inYear)
end

function M.weekKey(date)
  local day = M.parse(date)
  return day and math.floor((day - 1) / 7) or nil
end

function M.weekStart(date)
  local week = M.weekKey(date)
  return week and M.format(week * 7 + 1) or nil
end

function M.schedule(rounds, firstDate, interval, defaultDate)
  local known, previous = {}, nil
  for index, round in ipairs(rounds) do
    if round.date then
      local day = M.parse(round.date)
      if previous and day < previous then return nil, "Round dates must be in calendar order in the Creator." end
      known[#known + 1] = {index = index, day = day}
      previous = day
    end
  end

  local assigned = {}
  if #known == 0 then
    local first = M.parse(firstDate or defaultDate)
    for index in ipairs(rounds) do assigned[index] = first + (index - 1) * interval end
  else
    local first = known[1]
    for index = 1, first.index do assigned[index] = first.day - (first.index - index) * interval end
    for position = 2, #known do
      local before, after = known[position - 1], known[position]
      local step = math.min(interval, math.floor((after.day - before.day) / (after.index - before.index)))
      for index = before.index + 1, after.index - 1 do assigned[index] = before.day + (index - before.index) * step end
      assigned[after.index] = after.day
    end
    local last = known[#known]
    for index = last.index + 1, #rounds do assigned[index] = last.day + (index - last.index) * interval end
    local shift = firstDate and (M.parse(firstDate) - assigned[1]) or 0
    for index, day in ipairs(assigned) do assigned[index] = day + shift end
  end

  local result = {}
  for index, day in ipairs(assigned) do
    result[index] = M.format(day)
    if not result[index] then return nil, "The round dates extend beyond the supported calendar." end
  end
  return result
end

return M
