export function formatTime(milliseconds) {
  if (!Number.isFinite(milliseconds) || milliseconds < 0) return "—"
  const time = Math.floor(milliseconds)
  const minutes = Math.floor(time / 60000)
  const seconds = String(Math.floor(time / 1000) % 60).padStart(2, "0")
  const fraction = String(time % 1000).padStart(3, "0")
  return `${minutes}:${seconds}.${fraction}`
}

const dateFormat = new Intl.DateTimeFormat(undefined, { year: "numeric", month: "short", day: "numeric" })

export function formatDate(seconds) {
  if (!Number.isFinite(seconds) || seconds <= 0) return "—"
  const date = new Date(seconds * 1000)
  return Number.isFinite(date.getTime()) ? dateFormat.format(date) : "—"
}
