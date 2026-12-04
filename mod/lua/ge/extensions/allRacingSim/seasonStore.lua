local M = {}

local season = require("/lua/ge/extensions/allRacingSim/season")
local saveDir = "/settings/allracingsim/"
local savePath = saveDir .. "season.json"
local saved, view, currentWeekend
local selected = false
local loadError = false
local message = "Create a ten-round GT Sprint season."

local function useSave(nextSave)
  saved = nextSave
  view = season.getState(saved)
  currentWeekend = season.getWeekend(saved)
end

local function write(nextSave)
  if not FS:directoryExists(saveDir) then FS:directoryCreate(saveDir, true) end
  if not jsonWriteFile(savePath, nextSave, true, nil, true) then
    message = "Could not write the season save."
    return false
  end
  useSave(nextSave)
  return true
end

function M.load()
  if not FS:fileExists(savePath) then return end
  local existing = jsonReadFile(savePath)
  if not season.validate(existing) then
    loadError = true
    message = "The season save could not be read. Check settings/allracingsim/season.json."
    return
  end
  useSave(existing)
  selected = true
  message = "Saved season loaded."
end

function M.isSelected() return selected end

function M.getWeekend()
  return currentWeekend
end

function M.getRound()
  local round = selected and view and view.currentRound
  if not round then return nil end
  return {number = round.number, name = round.name, date = round.date, endDate = round.endDate}
end

function M.getState(isBusy)
  local state = {}
  for key, value in pairs(view or {}) do state[key] = value end
  state.exists = saved ~= nil
  state.selected = selected
  state.active = selected and isBusy
  state.canCreate = not loadError and not isBusy
  state.canAdvance = state.canAdvance == true and not isBusy
  state.message = message
  return state
end

function M.create(format)
  if loadError or (format ~= "full" and format ~= "short") then return false end
  local year = view and (view.year + (view.complete and 1 or 0)) or 2027
  local nextSave, err = season.new(format, year)
  if not nextSave then
    message = err or "Could not create the season."
    return false
  end
  if not write(nextSave) then return false end
  selected = true
  message = "Season saved. Round 1 is open."
  return true
end

function M.openRound()
  if not saved then return false end
  selected = true
  message = "Showing the current championship round."
  return true
end

function M.closeRound()
  selected = false
  return true
end

function M.saveWeekend(nextWeekend)
  local nextSave, err = season.updateWeekend(saved, nextWeekend)
  if not nextSave then
    message = err or "Could not apply the session result to the season."
    return false
  end
  if not write(nextSave) then return false end
  if view.complete then
    message = "Season complete. Final drivers’ and teams’ standings saved."
  elseif view.canAdvance then
    message = "Round complete. Advance to the next date when ready."
  else
    message = "Session results and standings saved."
  end
  return true
end

function M.advance()
  if not saved then return false end
  local nextSave, err = season.advanceRound(saved)
  if not nextSave then
    message = err or "Complete the current round before advancing."
    return false
  end
  if not write(nextSave) then return false end
  selected = true
  message = string.format("Calendar advanced to Round %d.", view.roundIndex)
  return true
end

return M
