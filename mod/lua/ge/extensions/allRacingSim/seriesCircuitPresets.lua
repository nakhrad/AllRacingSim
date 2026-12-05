local kartingPoints = {50, 44, 38, 34, 30, 26, 22, 18, 14, 10, 8, 6, 4, 2, 1}
local heatPoints = {25, 22, 19, 17, 15, 13, 11, 9, 7, 6, 5, 4, 3, 2, 1}
local circuitPoints = {25, 18, 15, 12, 10, 8, 6, 4, 2, 1}
local sprintPoints = {16.5, 12, 9.5, 7.5, 6, 4.5, 3, 2, 1, 0.5}
local gtRules = "https://europeregs.sporting.gt-world-challenge.com/assets/2026GTWCSportingRegulations.pdf"

local function timed(kind, label, minutes, driver)
  return {kind = kind, label = label, durationSeconds = minutes * 60, driver = driver}
end

local function kartRace(label, km, start, points, formationLaps, grid)
  return {kind = "race", label = label, durationSeconds = 3600, minDistanceKm = km, timeLimited = false,
    start = start, formationSafetyCar = "standby", formationLaps = formationLaps, points = points, grid = grid}
end

local function karting(id, label, tier, roundCount, source, junior, gearbox)
  local start = gearbox and "standingFormation" or "rolling"
  local formationLaps = gearbox and 2 or 1
  local finalKm = junior and 25 or 30
  return {
    id = id, family = "karting", tier = tier, roundCount = roundCount, label = label, name = label,
    summary = string.format("Six-minute qualifying, a heat, a super heat and a %d km %s final.",
      finalKm, gearbox and "standing-start" or "rolling-start"),
    source = source,
    unsupported = {"Grouped heats, cumulative seeding, SLOW neutralization, start-corridor and front-fairing penalties, and the final-only fastest-lap bonus. Select an installed kart for representative handling."},
    points = kartingPoints, minimumFinishPercent = 0,
    raceRules = {flags = {safetyCar = false, fullCourseYellow = false}},
    sessions = {
      timed("practice", "Free Practice", 10),
      timed("qualifying", "Qualifying Practice", 6),
      kartRace("Qualifying Heat", junior and 12 or 15, start, heatPoints, formationLaps),
      kartRace("Super Heat", junior and 15 or 20, start, heatPoints, formationLaps, "previous"),
      kartRace("Final", finalKm, start, nil, formationLaps, "previous")
    }
  }
end

local function sprintRace(index)
  return {kind = "race", label = "Race " .. index, durationSeconds = 3600, driver = index,
    start = "rolling", formationSafetyCar = "lead", rollingRelease = "gt",
    mandatoryService = true, driverChange = true, pitWindowOpenSeconds = 1500, pitWindowCloseSeconds = 2100}
end

local function sprintSessions()
  return {
    timed("practice", "Free Practice 1", 60), timed("practice", "Free Practice 2", 60, 2),
    timed("qualifying", "Qualifying 1", 10), sprintRace(1),
    timed("qualifying", "Qualifying 2", 10, 2), sprintRace(2)
  }
end

local function enduranceRace(hours, formationLaps, release)
  return {kind = "race", label = hours .. "-Hour Race", durationSeconds = hours * 3600,
    start = "rolling", formationSafetyCar = "lead", rollingRelease = release or "endurance",
    formationLaps = formationLaps}
end

local enduranceRules = {pit = {speedKph = 60}, flags = {fullCourseYellowKph = 80}}

return {
  karting("karting-junior", "Junior Kart Cup", 3, 4,
    "https://www.fiakarting.com/sites/default/files/2026-01/5.7_RS%20Euro%20OK-Junior%202026_0.pdf", true),
  karting("karting-senior", "Senior Kart Cup", 2, 4,
    "https://www.fiakarting.com/sites/default/files/2026-01/5.4_RS%20Euro%20OK%202026_0.pdf"),
  karting("karting-gearbox", "Gearbox Kart Cup", 1, 3,
    "https://www.fiakarting.com/sites/default/files/2026-01/5.6_RS%20Euro%20KZ2%202026.pdf", false, true),
  {
    id = "gt-club", family = "gt", tier = 3, roundCount = 4, label = "Club Sports Car Cup", name = "Club Sports Car Cup",
    summary = "A short single-make feeder with a timed qualifier and a 25-minute rolling race.",
    source = "https://www.gt4europeanseries.com/about/regulations",
    unsupported = {"This is a fictional feeder based on common GT formats. Vehicle eligibility and class-specific ballast are selectable by the organizer."},
    model = "bolide", config = "vehicles/bolide/clubracer.pc",
    points = circuitPoints, minimumFinishPercent = 70,
    sessions = {
      timed("practice", "Free Practice", 25), timed("qualifying", "Qualifying", 10),
      {kind = "race", label = "Club Race", durationSeconds = 1500, start = "rolling",
        formationSafetyCar = "lead", rollingRelease = "gt"}
    }
  },
  {
    id = "gt4", family = "gt", tier = 2, roundCount = 6, label = "GT4 Sprint Cup", name = "GT4 Sprint Cup",
    summary = "Two one-hour races with a separate 10-minute qualifier per driver and a 25–35 minute handover window.",
    source = "https://www.gt4europeanseries.com/images/25_GT4ES%20Season%20Review.pdf#page=10",
    unsupported = {"Qualifying group splits, driver-rating cups, tire allocations, pit-stop minimums and event-specific penalty schedules. The mod's mandatory handover also requires four tires."},
    model = "etkc", config = "vehicles/etkc/race_DCT.pc",
    points = circuitPoints, minimumFinishPercent = 70, sessions = sprintSessions()
  },
  {
    id = "gt", family = "gt", tier = 1, roundCount = 5, label = "GT3 Sprint Cup", name = "GT3 Sprint Cup",
    summary = "Two one-hour races with one grid per driver, a 25–35 minute pit window and sprint-specific points.",
    source = gtRules .. "#page=108",
    unsupported = {"Driver-rating cups, split or delayed pit windows, minimum stop times and tire allocations. The mod's mandatory handover also requires four tires."},
    points = sprintPoints, polePoints = 1, minimumFinishPercent = 70, sessions = sprintSessions()
  },
  {
    id = "gt-endurance", family = "gt", tier = 1, roundCount = 3, label = "GT3 Endurance Cup", name = "GT3 Endurance Cup",
    summary = "Three-hour rolling races with a leading car and the three-hour class points scale.",
    source = gtRules .. "#page=73",
    unsupported = {"Averaged multi-driver qualifying, driver stint limits, minimum refuelling times, category scoring and the separate six- and 24-hour formats."},
    points = circuitPoints, polePoints = 1, minimumFinishPercent = 70,
    sessions = {
      timed("practice", "Free Practice 1", 90), timed("practice", "Free Practice 2", 90, 2),
      timed("qualifying", "Qualifying", 20), enduranceRace(3, 1, "gt")
    }
  },
  {
    id = "endurance-entry", family = "endurance", tier = 3, roundCount = 6,
    label = "Prototype & GT Trophy", name = "Prototype & GT Trophy",
    summary = "Two one-hour practices, a 15-minute qualifier and a two-hour race paced by a leading car.",
    source = "https://www.lemanscup.com/en/page/regulations-3",
    unsupported = {"Class-specific qualifying and results, driver ratings, minimum driver times, eligible service and the three-hour invitational."},
    points = circuitPoints, polePoints = 1, minimumFinishPercent = 70, raceRules = enduranceRules,
    sessions = {
      timed("practice", "Free Practice 1", 60), timed("practice", "Free Practice 2", 60, 2),
      timed("qualifying", "Qualifying", 15), enduranceRace(2, 2)
    }
  },
  {
    id = "endurance-continental", family = "endurance", tier = 2, roundCount = 6,
    label = "Continental Endurance Cup", name = "Continental Endurance Cup",
    summary = "Ninety-minute practices, a 15-minute qualifier and a four-hour rolling race.",
    source = "https://www.europeanlemansseries.com/en/page/regulations-2",
    unsupported = {"Separate category races within the field, Bronze eligibility and test, stint minimums, fuel and class-specific penalties."},
    points = circuitPoints, polePoints = 1, minimumFinishPercent = 70, raceRules = enduranceRules,
    sessions = {
      timed("practice", "Free Practice 1", 90), timed("practice", "Free Practice 2", 90, 2),
      timed("qualifying", "Qualifying", 15), enduranceRace(4, 1)
    }
  },
  {
    id = "endurance", family = "endurance", tier = 1, roundCount = 8,
    label = "World Endurance Cup", name = "World Endurance Cup",
    summary = "A six-hour timed race, three practice sessions and a rolling start that holds the pole sitter's pace to the line.",
    source = "https://api.fia.com/system/files/documents/2026_fia_world_endurance_championship_sporting_regulations_clean_v1.2wmsc.pdf",
    unsupported = {"Hyperpole elimination, multiclass scoring, 8/10/24-hour points tables, driver stints, energy limits, and the safety-car pass-around."},
    points = circuitPoints, polePoints = 1, minimumFinishPercent = 70, raceRules = enduranceRules,
    sessions = {
      timed("practice", "Free Practice 1", 90), timed("practice", "Free Practice 2", 90, 2),
      timed("practice", "Free Practice 3", 60), timed("qualifying", "Qualifying", 12), enduranceRace(6, 1)
    }
  }
}
