local formulaPoints = {25, 18, 15, 12, 10, 8, 6, 4, 2, 1}
local stockPoints = {55}
for place = 2, 40 do stockPoints[place] = math.max(1, 37 - place) end
local stockSource = "https://www.nascar.com/news-media/2026/01/12/nascar-returns-to-chase-championship-format-for-2026/"
local formulaSource = "https://www.fia.com/system/files/documents/fia_2026_f1_regulations_-_section_b_sporting_-_iss_06_-_2026-04-28.pdf"

local function timed(kind, minutes, label)
  return {kind = kind, label = label or (kind == "practice" and "Free Practice" or "Qualifying"), durationSeconds = minutes * 60}
end

local function standing(label, minutes, settings)
  local race = {kind = "race", label = label, durationSeconds = minutes * 60, start = "standingFormation"}
  for key, value in pairs(settings or {}) do race[key] = value end
  return race
end

local function stock(id, tier, name, count, laps)
  return {id = id, tier = tier, family = "stock", label = name, name = name, roundCount = count,
    summary = "A pace-car rolling start and a fixed-lap race. Set the lap count for your chosen oval or circuit.",
    source = stockSource, points = stockPoints, minimumFinishPercent = 0,
    unsupported = {"Stage scoring, choose-lane restarts, overtime, postseason reseeding and points for retirees."},
    sessions = {timed("practice", 30), timed("qualifying", 15), {kind = "race", label = "Main Race",
      durationSeconds = 3600, lapCount = laps, timeLimited = false, start = "rolling", formationSafetyCar = "lead"}}}
end

return {
  {id = "formula-entry", family = "formula", tier = 5, label = "Formula Entry", name = "Formula Entry Cup", roundCount = 5,
    summary = "Entry-level single-seater weekends with timed qualifying and two standing-start races.",
    source = "https://www.fia.com/regulation/category/2157", points = formulaPoints, minimumFinishPercent = 75,
    unsupported = {"The compact schedule is editable. The exact race lengths and grid rules vary by national series."},
    sessions = {timed("practice", 30), timed("qualifying", 20), standing("Race 1", 25), standing("Race 2", 25)}},
  {id = "formula-regional", family = "formula", tier = 4, label = "Formula Regional", name = "Formula Regional Cup", roundCount = 8,
    summary = "Two qualifying sessions, two 30-minute-plus-one-lap standing races, and pole and fastest-lap points.",
    source = "https://www.fia.com/system/files/documents/2026_fia_frec_sporting_regulations_v2_clean.pdf#page=5",
    points = formulaPoints, polePoints = 2, fastestLapPoints = 1, minimumFinishPercent = 90,
    unsupported = {"Event-specific qualifying groups and shortened-race points are pending."},
    sessions = {timed("practice", 40), timed("qualifying", 15, "Qualifying 1"), standing("Race 1", 30, {lapsAfterTimeLimit = 1}),
      timed("qualifying", 15, "Qualifying 2"), standing("Race 2", 30, {lapsAfterTimeLimit = 1})}},
  {id = "formula-international", family = "formula", tier = 3, label = "Formula International", name = "Formula International Cup", roundCount = 8,
    summary = "Reverse-grid sprint and qualifying-order feature races with separate points tables.",
    source = "https://www.fiaformula3.com/en/information/the-rules-and-regulations-f3.6Iosy860VzDs0INyfKw37E",
    points = formulaPoints, polePoints = 2, fastestLapPoints = 1, minimumFinishPercent = 90,
    unsupported = {"The starter grid reverses its available entries. Full-size reversal and shortened-race points are pending."},
    sessions = {timed("practice", 45), timed("qualifying", 30), standing("Sprint", 40,
      {grid = "reverseQualifying", lapsAfterTimeLimit = 1, points = {10, 9, 8, 7, 6, 5, 4, 3, 2, 1}}),
      standing("Feature", 45, {lapsAfterTimeLimit = 1})}},
  {id = "formula-premier", family = "formula", tier = 2, label = "Formula Premier", name = "Formula Premier Cup", roundCount = 10,
    summary = "120 km sprint and 170 km feature targets with time caps, sprint reversal and a featured tire stop.",
    source = "https://www.fiaformula2.com/en/information/the-regulations-f2.DyImndAsBNFcqYOOm4yWS",
    points = formulaPoints, polePoints = 2, fastestLapPoints = 1, minimumFinishPercent = 90,
    unsupported = {"Compound changes, venue distance exceptions and shortened-race points are pending. The editable feature pit window is a mod setting."},
    sessions = {timed("practice", 45), timed("qualifying", 30), standing("Sprint", 45, {minDistanceKm = 120,
      lapsAfterTimeLimit = 1, grid = "reverseQualifying", points = {10, 8, 6, 5, 4, 3, 2, 1}}),
      standing("Feature", 60, {minDistanceKm = 170, lapsAfterTimeLimit = 1, mandatoryService = true})}},
  {id = "formula", family = "formula", tier = 1, label = "Open-Wheel Grand Prix", name = "Open-Wheel Grand Prix", roundCount = 10,
    summary = "Three one-hour practice sessions, timed qualifying and a distance-based Grand Prix with a two-hour race limit.",
    source = formulaSource, points = formulaPoints, minimumFinishPercent = 90,
    unsupported = {"Knockout qualifying, tire-compound mandates, sprint weekends, circuit distance exceptions and shortened-race points are pending."},
    sessions = {timed("practice", 60, "Free Practice 1"), timed("practice", 60, "Free Practice 2"),
      timed("practice", 60, "Free Practice 3"), timed("qualifying", 48), standing("Grand Prix", 120, {minDistanceKm = 305})}},
  {id = "stock-regional", family = "stock", tier = 4, label = "Regional Stock Cars", name = "Regional Stock Car Cup", roundCount = 5,
    summary = "A feeder-style rolling race for small grids. Set lap counts and points for your local rules.",
    source = "https://www.arcaracing.com/arca-menards-series/", points = formulaPoints, minimumFinishPercent = 0,
    unsupported = {"This regional starter uses editable local points and lap counts. Official field sizes and regional pit breaks are pending."},
    sessions = {timed("practice", 20), timed("qualifying", 10), {kind = "race", label = "Regional Race",
      durationSeconds = 1800, lapCount = 40, timeLimited = false, start = "rolling", formationSafetyCar = "lead"}}},
  stock("stock-trucks", 3, "Stock Truck Tour", 6, 60),
  stock("stock-national", 2, "National Stock Cars", 8, 75),
  stock("stock", 1, "Stock Car Cup", 10, 100)
}
