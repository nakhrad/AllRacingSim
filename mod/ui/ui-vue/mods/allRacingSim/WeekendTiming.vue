<template>
  <section class="ars-timing" :class="{ 'ars-timing-hud': hud }" aria-label="Weekend timing">
    <header v-if="hud" class="ars-timing-header">
      <div>
        <h2>{{ session?.label || 'GT Sprint Weekend' }}</h2>
        <span v-if="live.phase && !flag" :data-phase="live.phase">{{ phaseLabel(live.phase) }}</span>
      </div>
      <strong v-if="live.timedStage">{{ formatClock(live.elapsedSeconds) }}</strong>
      <strong v-else-if="Number.isFinite(live.remainingSeconds)">{{ formatClock(live.remainingSeconds) }}</strong>
      <strong v-else-if="live.lapCount">{{ live.completedLaps }} / {{ live.lapCount }} laps</strong>
    </header>

    <div v-if="flag" class="ars-timing-flag" :data-flag="flag.code">
      <span class="ars-timing-flag-swatch" aria-hidden="true"></span>
      <div class="ars-timing-flag-text">
        <div role="status">
          <strong>{{ flag.label }}</strong>
          <span v-if="flag.sector" class="ars-timing-flag-sector"> · {{ flag.sector }}</span>
          <p v-if="flag.message && !(radio?.source === 'flag' && radio.text === flag.message)">{{ flag.message }}</p>
        </div>
        <div v-if="flag.speedLimit || flag.countdown" class="ars-timing-flag-data">
          <span v-if="flag.speedLimit">{{ flag.speedLimit }} km/h limit</span>
          <span v-if="flag.countdown">{{ flag.countdown }} remaining</span>
        </div>
      </div>
    </div>

    <div v-if="hud" role="status" :class="{ 'ars-timing-radio': radio }">
      <template v-if="radio">
        <strong>Race engineer</strong>
        <p>{{ radio.text }}</p>
      </template>
    </div>

    <dl>
      <div v-if="!hud && live.timedStage">
        <dt>Stage elapsed</dt>
        <dd>{{ formatClock(live.elapsedSeconds) }}</dd>
      </div>
      <div v-if="!hud && live.phase && !flag">
        <dt>Track state</dt>
        <dd>{{ phaseLabel(live.phase) }}</dd>
      </div>
      <div v-if="!hud && Number.isFinite(live.remainingSeconds)">
        <dt>Session remaining</dt>
        <dd>{{ formatClock(live.remainingSeconds) }}</dd>
      </div>
      <div v-if="Number.isFinite(live.position)">
        <dt>Position</dt>
        <dd>P{{ live.position }}</dd>
      </div>
      <div v-if="live.formationLaps > 1">
        <dt>Formation lap</dt>
        <dd>{{ live.formationLap }} / {{ live.formationLaps }}</dd>
      </div>
      <div v-else-if="!live.timedStage && Number.isFinite(live.completedLaps)">
        <dt>Laps complete</dt>
        <dd>{{ live.completedLaps }}<template v-if="live.lapCount || session?.lapCount"> / {{ live.lapCount || session.lapCount }}</template></dd>
      </div>
      <div v-if="Number.isFinite(live.bestLapMs)">
        <dt>Best lap</dt>
        <dd>{{ formatTime(live.bestLapMs) }}</dd>
      </div>
      <div v-if="!live.timedStage && lastLap?.timeMs > 0">
        <dt>Last timed lap</dt>
        <dd>
          {{ formatTime(lastLap.timeMs) }}
          <span v-if="lastLap.invalid" class="ars-timing-penalty"> · Invalid</span>
          <template v-else-if="lastLapGap > 0"> · +{{ (lastLapGap / 1000).toFixed(3) }} s</template>
        </dd>
      </div>
      <div v-if="live.watching">
        <dt>Watching</dt>
        <dd>{{ live.watching }}</dd>
      </div>
      <div v-if="live.pitReturn">
        <dt>Rivals parked</dt>
        <dd>{{ live.pitReturn.parked }} / {{ live.pitReturn.total }}</dd>
      </div>
      <div v-if="!live.recovery && live.pitReturn?.remainingSeconds > 0">
        <dt>Pit return deadline</dt>
        <dd>{{ formatClock(live.pitReturn.remainingSeconds) }}</dd>
      </div>
      <div v-if="pitWindow">
        <dt>Pit window</dt>
        <dd>{{ pitWindow }}</dd>
      </div>
      <div v-if="session?.mandatoryService !== false && (live.pitStatus || live.serviceCompleted === true)">
        <dt>Mandatory stop</dt>
        <dd>{{ live.serviceCompleted ? 'Complete' : phaseLabel(live.pitStatus) }}<template v-if="Number.isFinite(live.pitRemainingSeconds)"> · {{ formatClock(live.pitRemainingSeconds) }}</template></dd>
      </div>
      <div v-if="Number.isFinite(live.recovery?.arrivalSeconds)">
        <dt>{{ live.recovery.arrivalLabel || 'Truck arrival' }}</dt>
        <dd>{{ formatClock(live.recovery.arrivalSeconds) }}</dd>
      </div>
      <div v-if="live.recovery?.phase === 'loading' && Number.isFinite(live.recovery.remainingSeconds)">
        <dt>Loading</dt>
        <dd>{{ formatClock(live.recovery.remainingSeconds) }}</dd>
      </div>
      <div v-if="Number.isFinite(live.recovery?.completionSeconds)">
        <dt>Recovery completion estimate</dt>
        <dd>{{ formatClock(live.recovery.completionSeconds) }}</dd>
      </div>
      <div v-if="!live.recovery && live.repair?.status === 'inspecting' && Number.isFinite(live.repair.remainingSeconds)">
        <dt>Inspection remaining</dt>
        <dd>{{ formatClock(live.repair.remainingSeconds) }}</dd>
      </div>
      <div v-if="repairTimer">
        <dt>{{ repairTimer.label }}</dt>
        <dd>{{ formatClock(repairTimer.seconds) }}</dd>
      </div>
      <div v-if="live.driverName || session?.startingDriver">
        <dt>Driving</dt>
        <dd>{{ live.driverName || session.startingDriver }}</dd>
      </div>
      <div v-if="Number.isFinite(live.penaltySeconds) && live.penaltySeconds > 0" class="ars-timing-penalty">
        <dt>Time penalties</dt>
        <dd>+{{ roundedSeconds(live.penaltySeconds) }} s</dd>
      </div>
    </dl>
    <p v-if="live.pitMessage && !(radio?.source === 'pit' && radio.text === live.pitMessage)" class="ars-timing-note">{{ live.pitMessage }}</p>
    <p v-if="live.trackLimitsUnavailable" class="ars-timing-note">Track limits are unavailable on this layout.</p>
    <p v-if="!live.recovery && live.repair?.message" class="ars-timing-note" :data-repair="live.repair.severity">
      {{ live.repair.message }}
    </p>
    <p v-if="live.recovery && radio?.source !== 'recovery'" class="ars-timing-note" role="status">{{ live.recovery.message }}</p>
    <p v-if="latestPenalty" class="ars-timing-note ars-timing-penalty">
      {{ latestPenalty.label || latestPenalty.code }}<template v-if="latestPenalty.lap"> · Lap {{ latestPenalty.lap }}</template>
    </p>
    <div v-if="tires.length" class="ars-timing-tires" aria-label="Modeled tire temperatures">
      <span v-for="tire in tires" :key="tire.label">{{ tire.label }} {{ Math.round(tire.temperatureC) }}°C</span>
    </div>
  </section>
</template>

<script setup>
import { computed, onUnmounted, ref, watch } from "vue"
import { getEngineerCall } from "./engineerRadio.js"
import { formatTime } from "./formatTime.js"
import { formatClock, formatPitWindow, phaseLabel } from "./weekendDisplay.js"

const props = defineProps({
  live: { type: Object, required: true },
  session: Object,
  hud: Boolean,
})

const flagAliases = {
  local_yellow: "yellow",
  full_course_yellow: "fcy",
  safety_car: "sc",
  checkered: "chequered",
}
const flagLabels = {
  formation: "Formation",
  green: "Green flag",
  yellow: "Local yellow",
  double_yellow: "Double yellow",
  fcy: "Full-course yellow",
  sc: "Safety car",
  red: "Red flag",
  blue: "Blue flag",
  white: "White flag",
  chequered: "Chequered flag",
  black: "Black flag",
  black_white: "Black and white flag",
  black_orange: "Black and orange flag",
  yellow_red: "Yellow and red flag",
}
const flag = computed(() => {
  const { flag: active, speedLimitKph } = props.live
  if (!active || typeof active.code !== "string") return null
  const rawCode = active.code.trim().replace(/([a-z])([A-Z])/g, "$1_$2").replace(/[\s-]+/g, "_").toLowerCase()
  if (!rawCode) return null
  const code = Object.hasOwn(flagAliases, rawCode) ? flagAliases[rawCode] : rawCode
  const label = active.label || (Object.hasOwn(flagLabels, code) ? flagLabels[code] : phaseLabel(code))
  const speed = speedLimitKph ?? active.speedLimitKph
  const sector = Number.isFinite(active.sector) ? `Sector ${active.sector}` : active.sector
  return {
    code,
    label,
    sector,
    message: active.message,
    speedLimit: Number.isFinite(speed) && speed > 0 ? Math.round(speed) : null,
    countdown: Number.isFinite(active.remainingSeconds) ? formatClock(active.remainingSeconds) : null,
  }
})

const radio = ref(null)
let radioTimer

function clearRadio() {
  clearTimeout(radioTimer)
  radio.value = null
}

watch([() => props.live, flag, () => props.session?.id, () => props.hud],
  ([live, activeFlag, sessionId, hud], [previous, priorFlag, previousSessionId]) => {
    if (!hud) return
    if (!previous || sessionId !== previousSessionId || live.spectatorId || live.phase === "loading") {
      clearRadio()
      return
    }
    if (radio.value?.source === "flag" && radio.value.text !== activeFlag?.message
        || radio.value?.source === "pit" && radio.value.text !== live.pitMessage
        || radio.value?.source === "recovery" && radio.value.text !== live.recovery?.message) clearRadio()

    const next = getEngineerCall({ ...previous, flag: priorFlag }, { ...live, flag: activeFlag }, props.session)
    if (!next || (radio.value && (next.text === radio.value.text || next.priority < radio.value.priority))) return
    clearRadio()
    radio.value = next
    radioTimer = setTimeout(clearRadio, 8000)
  })
onUnmounted(clearRadio)

const pitWindow = computed(() => props.session?.mandatoryService !== false && formatPitWindow(
  props.live.pitWindowOpenSeconds ?? props.session?.pitWindowOpenSeconds,
  props.live.pitWindowCloseSeconds ?? props.session?.pitWindowCloseSeconds,
))
const repairTimer = computed(() => {
  const { recovery, repair, repairEstimateSeconds } = props.live
  if (!recovery && repair?.status === "repairing" && Number.isFinite(repair.remainingSeconds)) {
    return { label: "Repairs remaining", seconds: repair.remainingSeconds }
  }
  if (!recovery && repair?.status === "hold" && Number.isFinite(repair.remainingSeconds)) {
    return { label: "Repairs on hold", seconds: repair.remainingSeconds }
  }
  if (Number.isFinite(repairEstimateSeconds) && (repair?.status === "inspecting" || recovery && props.session?.kind === "practice")) {
    return { label: "Repair estimate", seconds: repairEstimateSeconds }
  }
  return null
})
const tires = computed(() => Array.isArray(props.live.tires)
  ? props.live.tires.filter(tire => Number.isFinite(tire.temperatureC)) : [])
const latestPenalty = computed(() => Array.isArray(props.live.penalties) ? props.live.penalties.at(-1) : null)
const lastLap = computed(() => props.live.latestDriverLap)
const lastLapGap = computed(() => lastLap.value && props.live.bestLapMs > 0 ? lastLap.value.timeMs - props.live.bestLapMs : null)

function roundedSeconds(value) {
  return Math.round(value * 100) / 100
}
</script>

<style scoped>
.ars-timing {
  color: var(--ars-ink, #f2f5f4);
  padding: 0.65rem;
  border-block: 1px solid var(--ars-line, #344449);
  font-variant-numeric: tabular-nums;
}

.ars-timing-header,
.ars-timing dl,
.ars-timing-tires {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 0.4rem 0.8rem;
}

.ars-timing-header {
  justify-content: space-between;
  margin-bottom: 0.55rem;
}

.ars-timing-header h2 { margin: 0; font-size: 1.05em; }
.ars-timing-header span, .ars-timing dt { color: var(--ars-subtle, #b1c0c3); font-size: 0.85em; }
.ars-timing-header span[data-phase="green"] { color: var(--ars-accent, #9febcb); }
.ars-timing-header span:is([data-phase="formation"], [data-phase="rollingApproach"], [data-phase="regroup"], [data-phase="startCountdown"]) { color: #ffcf8b; }
.ars-timing-header strong { font-size: 1.55em; }
.ars-timing-flag {
  --ars-flag-color: #d4e1e5;
  --ars-flag-fill: var(--ars-flag-color);
  display: flex;
  align-items: flex-start;
  gap: 0.5rem;
  margin-block-end: 0.55rem;
  padding: 0.45rem 0.55rem;
  border: 1px solid var(--ars-flag-color);
  border-radius: 0.3rem;
  background: #142429;
}

.ars-timing-flag[data-flag="green"],
.ars-timing-flag[data-flag="pit_open"] { --ars-flag-color: #9febcb; }
.ars-timing-flag[data-flag="formation"],
.ars-timing-flag[data-flag="yellow"],
.ars-timing-flag[data-flag="double_yellow"],
.ars-timing-flag[data-flag="fcy"] { --ars-flag-color: #ffdc77; }
.ars-timing-flag[data-flag="sc"],
.ars-timing-flag[data-flag="black_orange"] { --ars-flag-color: #ffb879; }
.ars-timing-flag[data-flag="red"],
.ars-timing-flag[data-flag="pit_closed"] { --ars-flag-color: #ff9b9b; }
.ars-timing-flag[data-flag="blue"] { --ars-flag-color: #95c7ff; }
.ars-timing-flag[data-flag="white"],
.ars-timing-flag[data-flag="chequered"] { --ars-flag-color: #f2f5f4; }
.ars-timing-flag[data-flag="black"] { --ars-flag-fill: #080b0c; }
.ars-timing-flag[data-flag="black_white"] { --ars-flag-fill: linear-gradient(135deg, #080b0c 50%, #f2f5f4 50%); }
.ars-timing-flag[data-flag="black_orange"] { --ars-flag-fill: radial-gradient(circle, #ffb879 25%, #080b0c 27%); }
.ars-timing-flag[data-flag="yellow_red"] {
  --ars-flag-color: #ffdc77;
  --ars-flag-fill: repeating-linear-gradient(90deg, #ffdc77 0 3px, #e36666 3px 6px);
}
.ars-timing-flag[data-flag="chequered"] {
  --ars-flag-fill: repeating-conic-gradient(#080b0c 0% 25%, #f2f5f4 0% 50%) 0 0 / 0.5rem 0.5rem;
}

.ars-timing-flag-swatch {
  box-sizing: border-box;
  flex: 0 0 1rem;
  height: 0.8rem;
  margin-top: 0.14rem;
  border: 1px solid var(--ars-flag-color);
  border-radius: 0.12rem;
  background: var(--ars-flag-fill);
}

.ars-timing-flag-text { min-width: 0; }
.ars-timing-flag strong { color: var(--ars-flag-color); }
.ars-timing-flag-sector,
.ars-timing-flag-data { color: var(--ars-subtle, #b1c0c3); }
.ars-timing-flag p { margin: 0.18rem 0 0; }
.ars-timing-flag-data {
  display: flex;
  flex-wrap: wrap;
  gap: 0.1rem 0.6rem;
  margin-top: 0.18rem;
}
.ars-timing-radio {
  border-inline-start: 2px solid var(--ars-accent, #9febcb);
  background: rgba(159, 235, 203, 0.08);
  margin-block-end: 0.55rem;
  padding: 0.4rem 0.55rem;
}
.ars-timing-radio strong { color: var(--ars-accent, #9febcb); font-size: 0.85em; }
.ars-timing-radio p { margin: 0.12rem 0 0; }
.ars-timing dl { margin: 0; }
.ars-timing dd { margin: 0.1rem 0 0; }
.ars-timing-note { margin: 0.45rem 0 0; }
.ars-timing-note[data-repair="heavy"] { color: #ff9b9b; }
.ars-timing-penalty { color: #ffcf8b; }
.ars-timing-tires { gap: 0.25rem 0.5rem; margin-top: 0.45rem; font-size: 0.85em; color: var(--ars-subtle, #b1c0c3); }
.ars-timing-tires span { white-space: nowrap; }

.ars-timing-hud {
  box-sizing: border-box;
  width: 100%;
  border: 1px solid var(--ars-line, #344449);
  border-left: 3px solid var(--ars-accent, #9febcb);
  border-radius: 0.35rem;
  background: rgba(13, 23, 26, 0.94);
  font-size: 0.86rem;
  pointer-events: none;
}
</style>
