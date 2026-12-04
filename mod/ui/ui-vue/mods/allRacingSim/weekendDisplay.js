export function formatClock(seconds) {
  if (!Number.isFinite(seconds)) return "—"
  const value = Math.max(0, Math.ceil(seconds))
  return `${Math.floor(value / 60)}:${String(value % 60).padStart(2, "0")}`
}

export function phaseLabel(value) {
  if (!value) return "—"
  const label = String(value).replace(/[_-]/g, " ").replace(/([a-z])([A-Z])/g, "$1 $2")
  return label[0].toUpperCase() + label.slice(1)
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
