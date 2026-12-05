local rallySource = "https://www.fia.com/system/files/documents/wrc_2026_sr_version_13_january_2026.pdf"
local regionalSource = "https://www.fia.com/system/files/documents/260623_2026_fia_regional_rally_sporting_regulations.pdf#page=16"
local raidSource = "https://www.fia.com/system/files/documents/260623_2026_cross-country_rally_sporting_regulations.pdf"
local rallyPoints = {25, 17, 15, 12, 10, 8, 6, 4, 2, 1}
local regionalPoints = {30, 24, 21, 19, 17, 15, 13, 11, 9, 7, 5, 4, 3, 2, 1}
local raidPoints = {30, 25, 20, 17, 15, 13, 11, 9, 8, 7, 6, 5, 4, 3, 2}
local marathonPoints = {50, 40, 30, 26, 23, 20, 17, 15, 13, 11, 9, 7, 6, 5, 4}

-- Stage timing uses the route's finish, without the circuit flag, pit and recovery systems.
local stageRules = {
  flags = {localYellow = false, doubleYellow = false, fullCourseYellow = false,
    safetyCar = false, red = false, blue = false, white = false},
  trackLimits = {enabled = false},
  pit = {enforceSpeed = false, enforceClosedExit = false},
  recovery = {allowed = false, practiceRejoin = false}
}

local rallyLimits = {"Staggered starts, stage red-flag times, time controls, service parks, and overnight restart penalties.",
  "Sunday, final-stage, and junior stage bonus points."}
local raidLimits = {"Roadbook navigation, waypoint and speed-zone penalties, and bivouac service limits.",
  "Start-order reseeding, stage bonuses, retirement points, and combined vehicle-class standings."}

local function stageSessions(briefing, stageLabel, count)
  -- The shared timed-session schema needs a duration. The stage ends at the route finish.
  local sessions = {{kind = "practice", label = briefing, durationSeconds = 86400}}
  for index = 1, count do
    sessions[#sessions + 1] = {kind = "qualifying", label = stageLabel .. " " .. index,
      durationSeconds = 86400, stagePoints = true}
  end
  return sessions
end

return {
  {
    id = "rally-club", label = "Club Rally", name = "Club Rally Trophy", family = "rally", tier = 4,
    summary = "Entry-level two-wheel-drive rally with a shakedown and three timed stages per round.",
    source = regionalSource, unsupported = rallyLimits, points = regionalPoints, minimumFinishPercent = 0,
    sessions = stageSessions("Shakedown", "Special Stage", 3), raceRules = stageRules, roundCount = 4, stageOnly = true
  },
  {
    id = "rally-junior", label = "Junior Rally", name = "Junior Gravel and Tarmac Cup", family = "rally", tier = 3,
    summary = "An entry-level four-wheel-drive rally class with five competitive stages per round.",
    source = rallySource .. "#page=111", unsupported = rallyLimits, points = rallyPoints, minimumFinishPercent = 0,
    sessions = stageSessions("Shakedown", "Special Stage", 5), raceRules = stageRules, roundCount = 5, stageOnly = true
  },
  {
    id = "rally-proam", label = "Rally Pro-Am", name = "Rally Pro-Am Championship", family = "rally", tier = 2,
    summary = "A higher-performance four-wheel-drive rally class with seven timed stages per round.",
    source = rallySource, unsupported = rallyLimits, points = rallyPoints, minimumFinishPercent = 0,
    sessions = stageSessions("Shakedown", "Special Stage", 7), raceRules = stageRules, roundCount = 7, stageOnly = true
  },
  {
    id = "rally", label = "Premier Rally", name = "Premier Rally Championship", family = "rally", tier = 1,
    summary = "A top-level rally template with ten timed stages and championship points for the overall rally result.",
    source = rallySource .. "#page=15", unsupported = rallyLimits, points = rallyPoints, minimumFinishPercent = 0,
    sessions = stageSessions("Shakedown", "Special Stage", 10), raceRules = stageRules, roundCount = 10, stageOnly = true
  },
  {
    id = "raid-production", label = "Production Raid", name = "Production Cross-Country Trophy", family = "raid", tier = 4,
    summary = "An entry template for production-based trucks and SUVs with three timed sections.",
    source = raidSource .. "#page=67", unsupported = raidLimits, points = raidPoints, minimumFinishPercent = 0,
    sessions = stageSessions("Prologue", "Selective Section", 3), raceRules = stageRules, roundCount = 3, stageOnly = true
  },
  {
    id = "raid-side-by-side", label = "Side-by-Side Raid", name = "Side-by-Side Raid Cup", family = "raid", tier = 3,
    summary = "A side-by-side template with a separate prologue and four competitive sections.",
    source = raidSource .. "#page=67", unsupported = raidLimits, points = raidPoints, minimumFinishPercent = 0,
    sessions = stageSessions("Prologue", "Selective Section", 4), raceRules = stageRules, roundCount = 4, stageOnly = true
  },
  {
    id = "raid-lightweight", label = "Lightweight Prototype Raid", name = "Lightweight Prototype Raid Cup", family = "raid", tier = 2,
    summary = "A five-section rally-raid template for lightweight cross-country prototypes.",
    source = raidSource .. "#page=67", unsupported = raidLimits, points = raidPoints, minimumFinishPercent = 0,
    sessions = stageSessions("Prologue", "Selective Section", 5), raceRules = stageRules, roundCount = 4, stageOnly = true
  },
  {
    id = "raid-marathon", label = "Prototype Marathon Raid", name = "Prototype Marathon Raid Championship", family = "raid", tier = 1,
    summary = "A prototype marathon template with ten timed sections and the marathon overall finish points table.",
    source = raidSource .. "#page=67", unsupported = raidLimits, points = marathonPoints, minimumFinishPercent = 0,
    sessions = stageSessions("Prologue", "Selective Section", 10), raceRules = stageRules, roundCount = 5, stageOnly = true
  }
}
