local M = {}

local defaults = {
  flags = {localYellow = true, doubleYellow = true, fullCourseYellow = true, safetyCar = true,
    red = true, blue = true, white = true, enforceSpeed = true, enforcePass = true,
    localYellowKph = 90, doubleYellowKph = 65, fullCourseYellowKph = 80, safetyCarKph = 70,
    speedPenaltySeconds = 10, passPenaltySeconds = 10, safetyCarPassPenaltySeconds = 20,
    safetyCarDelaySeconds = 10, safetyCarMinimumSeconds = 16, redMinimumSeconds = 12,
    formationSpeedKph = 80, formationPenaltySeconds = 5},
  trackLimits = {enabled = true, warningsPerPenalty = 3, timePenaltySeconds = 5, cornerCutSeconds = 5},
  pit = {speedKph = 50, enforceSpeed = true, fixedSpeedPenaltySeconds = 0,
    enforceClosedExit = true, closedExitPenaltySeconds = 20},
  recovery = {allowed = true, practiceRejoin = true}
}

local bounds = {
  flags = {localYellowKph = {20, 160}, doubleYellowKph = {20, 160}, fullCourseYellowKph = {20, 160},
    safetyCarKph = {20, 160}, speedPenaltySeconds = {0, 120}, passPenaltySeconds = {0, 120},
    safetyCarPassPenaltySeconds = {0, 120}, safetyCarDelaySeconds = {0, 180}, safetyCarMinimumSeconds = {0, 300},
    redMinimumSeconds = {0, 180}, formationSpeedKph = {20, 160}, formationPenaltySeconds = {0, 120}},
  trackLimits = {warningsPerPenalty = {0, 30}, timePenaltySeconds = {0, 120}, cornerCutSeconds = {0, 120}},
  pit = {speedKph = {15, 120}, fixedSpeedPenaltySeconds = {0, 120}, closedExitPenaltySeconds = {0, 120}}
}

local sections = {flags = "Race Control", trackLimits = "Track limits", pit = "Pit lane", recovery = "Recovery"}

function M.normalize(input, inherited)
  if input ~= nil and type(input) ~= "table" then return nil, "Choose valid sporting rules." end
  local output = {}
  for group, standard in pairs(defaults) do
    local values = input and input[group]
    if values ~= nil and type(values) ~= "table" then return nil, "Check the " .. sections[group] .. " settings." end
    local current = {}
    for key, default in pairs(standard) do
      local value = values and values[key]
      if value == nil then value = inherited and inherited[group][key] end
      if value == nil then value = default end
      if type(default) == "boolean" then
        if type(value) ~= "boolean" then return nil, "Check the toggles in " .. sections[group] .. "." end
      else
        value = (type(value) == "number" or type(value) == "string") and tonumber(value)
        local limit = bounds[group][key]
        if not value or not (value >= limit[1] and value <= limit[2]) or value % 1 ~= 0 then
          return nil, string.format("Use whole numbers within the displayed limits in %s.", sections[group])
        end
      end
      current[key] = value
    end
    output[group] = current
  end
  return output
end

function M.defaultSafetyCar()
  return {model = "etkc", config = "vehicles/etkc/kc6x_360_A.pc"}
end

return M
