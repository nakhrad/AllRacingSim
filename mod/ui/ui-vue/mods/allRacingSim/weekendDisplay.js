export function formatClock(seconds) {
  if (!Number.isFinite(seconds)) return "—"
  const value = Math.max(0, Math.ceil(seconds))
  if (value >= 3600) {
    return `${Math.floor(value / 3600)}:${String(Math.floor(value / 60) % 60).padStart(2, "0")}:${String(value % 60).padStart(2, "0")}`
  }
  return `${Math.floor(value / 60)}:${String(value % 60).padStart(2, "0")}`
}

export function raceLengthLabel(session) {
  if (!session) return ""
  if (session.stagePoints) return session.stageDistanceKm ? `${session.stageDistanceKm} km` : "Timed stage"
  const extra = session.lapsAfterTimeLimit > 0
    ? ` + ${session.lapsAfterTimeLimit} ${session.lapsAfterTimeLimit === 1 ? "lap" : "laps"}` : ""
  const duration = Number.isFinite(session.durationSeconds) ? `${formatClock(session.durationSeconds)}${extra}` : ""
  if (!session.lapCount) return duration
  const fields = [`${session.lapCount} ${session.lapCount === 1 ? "lap" : "laps"}`]
  if (session.minDistanceKm && session.lapLengthKm) {
    fields.push(`${(session.lapCount * Math.round(session.lapLengthKm * 1000) / 1000).toFixed(2)} km`)
  }
  if (session.timeLimited !== false && duration) fields.push(`${duration} cap`)
  return fields.join(" · ")
}

const startPhases = {
  formation: "Formation lap",
  rollingApproach: "Rolling approach",
  regroup: "Re-forming the grid",
  startCountdown: "Start countdown",
}

export function phaseLabel(value) {
  if (!value) return "—"
  if (Object.hasOwn(startPhases, value)) return startPhases[value]
  const label = String(value).replace(/[_-]/g, " ").replace(/([a-z])([A-Z])/g, "$1 $2")
  return label[0].toUpperCase() + label.slice(1)
}

const raceStarts = {
  standing: { type: "standing", formationLap: false, label: "Standing start",
    instructions: "Start from your grid slot when the lights go out." },
  standingFormation: { type: "standing", formationLap: true, label: "Standing start",
    instructions: "After formation, return to your grid slot and wait for lights out." },
  rollingApproach: { type: "rolling", formationLap: false, label: "Rolling start · short approach",
    instructions: "Hold grid order on the short rolling approach until green." },
  rolling: { type: "rolling", formationLap: true, label: "Rolling start",
    instructions: "Maintain grid order during formation." },
}

export function raceStartProcedure(start = "rolling", formationLaps = 1) {
  const procedure = Object.hasOwn(raceStarts, start) ? raceStarts[start] : raceStarts.rolling
  if (!procedure.formationLap) return procedure
  const formationLabel = formationLaps > 1 ? `${formationLaps} formation laps` : "formation lap"
  return { ...procedure, label: `${procedure.label} · ${formationLabel}` }
}

export const formationSafetyCarChoices = [
  { value: "standby", label: "Stay in pits", instructions: "The pole sitter leads the field during formation." },
  { value: "lead", label: "Lead from pit lane", instructions: "The safety car leaves the pits, leads the field, then returns to the pits." },
  { value: "grid", label: "Lead from the front of the grid", instructions: "The safety car starts ahead of pole for a wet-style formation and returns to the pits before the start." },
  { value: "scout", label: "Custom reconnaissance lap", instructions: "Wait on the grid while the safety car checks the circuit. It then leads the field and returns to the pits." },
]

export function formationSafetyCarProcedure(mode) {
  return formationSafetyCarChoices.find(choice => choice.value === mode) ?? formationSafetyCarChoices[0]
}

export const rollingReleaseChoices = [
  { value: "line", label: "Green at the line", instructions: "Hold formation until green is shown at the line." },
  { value: "gt", label: "GT pace build-up", instructions: "The leading car slows to 50 km/h before pulling in. The pole sitter then builds speed up to 110 km/h for green." },
  { value: "endurance", label: "Endurance pace hold", instructions: "The pole sitter maintains formation speed after the leading car pulls in, until green is shown." },
  { value: "wet", label: "Single-file safety car release", instructions: "The pole sitter takes over when the safety car’s lights go out. Stay in single file and wait until you cross the line to overtake." },
]

export function rollingReleaseProcedure(mode) {
  return rollingReleaseChoices.find(choice => choice.value === mode) ?? rollingReleaseChoices[0]
}

export function formatPitWindow(open, close) {
  if (!Number.isFinite(open) || !Number.isFinite(close)) return null
  return `${formatClock(open)}–${formatClock(close)}`
}

const weatherLabels = { clear: "Clear", cloudy: "Cloudy", rain: "Rain", snow: "Snow" }
const windDirections = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]

export function formatWeather(weather) {
  const label = weatherLabels[weather?.kind]
  if (!label) return ""
  const values = [label]
  if (Number.isFinite(weather.temperatureC)) values.push(`${Math.round(weather.temperatureC)} °C`)
  if (Number.isFinite(weather.windKph)) {
    const speed = Math.round(weather.windKph)
    const direction = Number.isFinite(weather.windDirection) && speed > 0
      ? ` ${windDirections[Math.round(weather.windDirection / 45) % 8]}` : ""
    values.push(`Wind${direction} ${speed} km/h`)
  }
  return values.join(" · ")
}
