import { formatTime } from "./formatTime.js"

const cautionFlags = new Set(["yellow", "double_yellow", "fcy", "sc", "red", "blue", "white", "pit_closed"])
const restartFlags = new Set(["formation", "fcy", "sc", "red"])
const changingInstructions = new Set(["fcy", "sc", "red"])

function call(text, priority = 1, source) {
  return { text, priority, source }
}

function flagCall(previous, live) {
  const flag = live.flag
  if (!flag) return null

  const prior = previous.flag
  if (cautionFlags.has(flag.code) && flag.message && (flag.code !== prior?.code || flag.sector !== prior?.sector
      || changingInstructions.has(flag.code) && flag.message !== prior?.message)) {
    return call(flag.message, 3, "flag")
  }
  if (flag.code === "green" && restartFlags.has(prior?.code)) {
    return call(prior.code === "formation" ? "Green, green. We’re racing." : "Green again. Back to racing.", 3)
  }
  if (flag.code === "pit_open" && prior?.code === "pit_closed") {
    const limit = flag.speedLimit ? ` Keep to ${flag.speedLimit} km/h.` : ""
    return call(`Pit exit is open.${limit}`, 2)
  }
  if (flag.code === "out_lap" && prior?.code === "pit_open") {
    return call("Build tire temperature on the out-lap. Leave a gap before your timed lap.")
  }
  return null
}

function penaltyCall(previous, live) {
  const penalties = Array.isArray(live.penalties) ? live.penalties : []
  if (!penalties.length) return null
  const previousPenalties = Array.isArray(previous.penalties) ? previous.penalties : []
  const latest = penalties.at(-1)
  const prior = previousPenalties.at(-1)
  if (!latest?.label || penalties.length < previousPenalties.length || penalties.length === previousPenalties.length
      && latest.code === prior?.code && latest.outcome === prior?.outcome && latest.seconds === prior?.seconds) return null

  if (latest.seconds > 0) return call(`${latest.label}. ${latest.seconds}-second time penalty.`, 2)
  if (latest.outcome === "lap_deleted") return call(`${latest.label}. Lap deletion recorded.`, 2)
  return call(`${latest.label}.`, 2)
}

function wornTires(live) {
  return Array.isArray(live.tires) && live.tires.some(tire => tire.wear >= 0.7 && !tire.damaged)
}

export function getEngineerCall(previous, live, session) {
  if (!previous || !live || !session || previous.spectatorId || live.spectatorId || live.phase === "loading") return null

  if (live.phase === "returning" && previous.phase !== "returning") {
    return call(live.pitReturn ? "Finish recorded. Bring the car back to your box."
      : "Finish recorded. Wait for the rest of the field.", 3)
  }
  if (live.flag?.code === "chequered" && previous.flag?.code !== "chequered") {
    return call(live.flag.message || "Chequered flag. Finish this lap.", 3, "flag")
  }
  if (live.recovery?.phase && live.recovery.phase !== previous.recovery?.phase && live.recovery.message) {
    return call(live.recovery.message, 3, "recovery")
  }
  const flag = flagCall(previous, live)
  if (flag) return flag

  if (live.serviceCompleted && !previous.serviceCompleted) return call("Mandatory stop complete.", 2)
  const windowChanged = live.pitStatus === "open" && previous.pitStatus === "closed"
    || live.pitStatus === "closed" && previous.pitStatus === "open"
  if (windowChanged && live.pitMessage && !live.serviceCompleted) {
    return call(live.pitMessage, 2, "pit")
  }
  const penalty = penaltyCall(previous, live)
  if (penalty) return penalty

  const driving = (live.phase === "green" || live.phase === "running") && !live.recovery
  if (!driving) return null
  const crossedLine = live.completedLaps > previous.completedLaps
  if (crossedLine && live.lapCount && live.lapCount - live.completedLaps === 1) {
    return call("You’re on your final scheduled lap.", 2)
  }
  if (live.remainingSeconds > 0 && live.remainingSeconds <= 60 && previous.remainingSeconds > 60) {
    return call(session.kind === "race" ? "One minute to the time limit." : "One minute left in the session.")
  }
  if (crossedLine && previous.bestLapMs > 0 && live.bestLapMs > 0 && live.bestLapMs < previous.bestLapMs) {
    const gain = ((previous.bestLapMs - live.bestLapMs) / 1000).toFixed(3)
    return call(`Personal best. ${formatTime(live.bestLapMs)}, ${gain} seconds quicker.`)
  }
  if (tireWearCallAllowed(live) && wornTires(live) && !wornTires(previous)) {
    return call("The tires are wearing. Expect less grip.")
  }
  return null
}

function tireWearCallAllowed(live) {
  return live.flag?.code === "green" && ["track", "open", "closed", "completed"].includes(live.pitStatus)
}
