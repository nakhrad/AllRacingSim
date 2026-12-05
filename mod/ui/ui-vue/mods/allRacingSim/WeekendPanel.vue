<template>
  <section class="ars-weekend" aria-labelledby="ars-weekend-title">
    <header class="ars-weekend-header">
      <div>
        <h2 id="ars-weekend-title">{{ title }}</h2>
        <p>
          <template v-if="weekend.creatorRound">Round {{ weekend.creatorRound.number }} · {{ weekend.creatorRound.name }} · </template>
          {{ weekend.track || 'Hirochi Raceway' }}<template v-if="roundDate"> · {{ roundDate }}</template>
        </p>
        <p v-if="currentWeather">{{ weekend.active ? 'Weather' : 'Forecast' }} · {{ currentWeather }}</p>
        <template v-if="currentStart && !weekend.active">
          <p>{{ currentStart.instructions }}</p>
          <p v-if="currentFormation">{{ currentFormation.instructions }}
            <template v-if="currentFormation.value === 'grid' && current.formationLaps > 1 && current.lapCount">
              Each formation lap after the first reduces the race by one lap.
            </template>
          </p>
          <p v-if="currentRollingRelease">{{ currentRollingRelease.instructions }}</p>
        </template>
      </div>
      <span v-if="formatLabel" class="ars-weekend-format">{{ formatLabel }}</span>
    </header>

    <div v-if="canStart || canSkip" class="ars-weekend-actions ars-weekend-launch">
      <template v-if="confirmAction === 'skip'">
        <p>Skip {{ current?.label || 'this session' }}? The other entries will be simulated and you will be marked absent.</p>
        <BngButton :disabled="busy" @click="perform('skip')">Confirm skip</BngButton>
        <BngButton :disabled="busy" accent="outlined" @click="confirmAction = null">Cancel</BngButton>
      </template>
      <template v-else>
        <BngButton v-if="canStart" :disabled="busy" @click="perform('start')">{{ current?.label ? `Start ${current.label}` : 'Resume weekend' }}</BngButton>
        <BngButton v-if="canSkip" :disabled="busy" accent="outlined" @click="confirmAction = 'skip'">Skip and simulate</BngButton>
      </template>
    </div>

    <div v-if="weekend.exists && weekend.pitFeatures !== false && weekend.recoveryAllowed !== false && (compact ? weekend.active : canManage)" class="ars-weekend-actions ars-weekend-launch">
      <BngButton :disabled="busy" accent="outlined" :aria-pressed="weekend.autoRecovery === true"
        @click="perform('autoRecovery', !weekend.autoRecovery)">
        Automatic recovery {{ weekend.autoRecovery ? 'on' : 'off' }}
      </BngButton>
      <p>Dispatches recovery when the damaged car stays stopped outside the pits for 10 seconds.</p>
    </div>

    <div v-if="compact && (weekend.canRetire || weekend.canFinish)" class="ars-weekend-actions ars-weekend-launch">
      <template v-if="confirmAction === 'retire' && weekend.canRetire">
        <p>Record your retirement and simulate the rest of this session?</p>
        <BngButton :disabled="busy" @click="perform('retire')">Confirm retirement</BngButton>
        <BngButton :disabled="busy" accent="outlined" @click="confirmAction = null">Keep driving</BngButton>
      </template>
      <template v-else-if="confirmAction === 'recovery' && weekend.canRecover">
        <p>{{ recoveryPrompt }} Resume after confirming so recovery can begin.</p>
        <BngButton :disabled="busy" @click="perform('recovery')">Confirm recovery</BngButton>
        <BngButton :disabled="busy" accent="outlined" @click="confirmAction = null">Cancel</BngButton>
      </template>
      <template v-else>
        <BngButton v-if="weekend.canRecover || weekend.recoveryReason" :disabled="busy || !weekend.canRecover"
          @click="confirmAction = 'recovery'">Request recovery</BngButton>
        <BngButton v-if="weekend.canRetire" :disabled="busy" accent="outlined" @click="confirmAction = 'retire'">Retire and simulate</BngButton>
        <BngButton v-if="weekend.canFinish" :disabled="busy" @click="perform('finish')">Save results and return</BngButton>
        <p v-if="weekend.recoveryReason" class="ars-weekend-note">{{ weekend.recoveryReason }}</p>
      </template>
    </div>

    <div v-if="compact && (spectatorCars.length || weekend.canAutoReturn)" class="ars-weekend-actions ars-weekend-launch"
      aria-label="Session controls">
      <BngButton v-if="weekend.canAutoReturn" :disabled="busy" @click="perform('autoReturn')">
        {{ weekend.playerAutoReturn ? 'Take control' : 'Auto-return to pits' }}
      </BngButton>
      <BngButton v-if="race?.spectatorId" :disabled="busy" @click="perform('watch', 0)">Back to my car</BngButton>
      <BngButton v-for="car in spectatorCars" :key="car.vehicleId" accent="outlined"
        :disabled="busy || race?.spectatorId === car.vehicleId" @click="perform('watch', car.vehicleId)">
        Watch {{ car.carNumber ? `#${car.carNumber} ` : '' }}{{ car.name }}
      </BngButton>
    </div>

    <div v-if="sessions.length" class="ars-weekend-sessions" aria-label="Weekend sessions">
      <component :is="session.result && !compact ? 'button' : 'div'" v-for="session in sessions" :key="session.id"
        class="ars-weekend-session" :type="session.result && !compact ? 'button' : undefined"
        :class="{ 'ars-weekend-current': session.id === current?.id }"
        :aria-current="session.id === current?.id ? 'step' : undefined"
        :aria-pressed="session.result && !compact ? selectedResult?.id === session.id : undefined"
        @click="session.result && !compact && (selectedSession = session.id)">
        <b>{{ session.label }}</b>
        <span>{{ sessionStatus(session) }}</span>
        <small v-if="raceLengthLabel(session)">{{ raceLengthLabel(session) }}</small>
        <small v-if="session.kind === 'race'">{{ raceStartProcedure(session.start, session.formationLaps).label }}</small>
        <small v-if="session.weatherLabel && session.id !== current?.id">{{ session.weatherLabel }}</small>
      </component>
    </div>

    <WeekendTiming v-if="race" :live="race" :session="current" />
    <p v-else-if="pitWindowLabel && current?.kind === 'race'" class="ars-weekend-note">
      Pit window {{ pitWindowLabel }}. Change all four tires<template v-if="current.driverChange !== false"> and swap drivers in the same stop</template>.
    </p>
    <PracticeReadout v-if="compact && current?.kind === 'practice' && practice?.active" class="ars-weekend-practice" :practice="practice" />

    <p v-if="message" class="ars-weekend-message" :class="{ 'ars-weekend-error': error }" role="status">{{ message }}</p>
    <p v-if="weekend.startUnavailable && !weekend.active" class="ars-weekend-note">{{ weekend.startUnavailable }}</p>
    <p v-if="current?.eligible === false && !weekend.active" class="ars-weekend-note">No valid qualifying time or practice exemption. Skip and simulate to continue the weekend.</p>

    <component :is="hasWeekend && !weekend.complete ? 'details' : 'div'" v-if="canConfigure" class="ars-weekend-controls">
      <summary v-if="hasWeekend && !weekend.complete">Set up a new weekend</summary>
      <fieldset v-if="formats.length" class="ars-weekend-choice">
        <legend>Weekend format</legend>
        <label v-for="format in formats" :key="format.id">
          <input v-model="selectedFormat" type="radio" name="ars-weekend-format" :value="format.id" :disabled="busy" />
          <span>
            {{ format.label }}
            <small v-if="format.description">{{ format.description }}</small>
          </span>
        </label>
      </fieldset>
      <div class="ars-weekend-actions">
        <template v-if="confirmAction === 'new'">
          <p>Replace the current weekend and its standings?</p>
          <BngButton :disabled="busy || !selectedFormat" @click="perform('new', selectedFormat)">Start new weekend</BngButton>
          <BngButton :disabled="busy" accent="outlined" @click="confirmAction = null">Keep weekend</BngButton>
        </template>
        <BngButton v-else :disabled="busy || !selectedFormat" @click="requestNew">
          {{ hasWeekend ? 'New weekend' : 'Create weekend' }}
        </BngButton>
      </div>
    </component>

    <div v-if="tables.length" class="ars-weekend-tables">
      <table v-for="table in tables" :key="table.label">
        <caption>{{ table.label }}</caption>
        <thead>
          <tr><th scope="col">{{ table.placeLabel }}</th><th scope="col">Entry</th><th scope="col">{{ table.valueLabel }}</th></tr>
        </thead>
        <tbody>
          <tr v-for="(entry, index) in table.entries" :key="entry.id || entry.name || index"
            :class="{ 'ars-weekend-player': entry.isPlayer }">
            <td>{{ table.live ? entry.position ?? '—' : entry.position ?? index + 1 }}</td>
            <th scope="row">
              {{ entry.isPlayer ? 'You' : entry.name || entry.label }}<small v-if="entry.team">{{ entry.team }}</small>
              <small v-if="table.live && entry.status">
                {{ entry.status }}<template v-if="entry.completedLaps > 0"> · {{ entry.completedLaps }} {{ entry.completedLaps === 1 ? 'lap' : 'laps' }}</template>
              </small>
              <small v-if="entry.garage && table.live">Bay {{ entry.garage }}</small>
              <small v-if="entry.pitStops > 0">Pit stops {{ entry.pitStops }} · Tire changes {{ entry.tireChanges || 0 }} · Repairs {{ entry.repairs || 0 }}</small>
              <small v-if="table.live && entry.penalties?.length">{{ entry.penalties.at(-1).label }}</small>
              <small v-if="!compact && entry.driver1 && entry.driver2">{{ entry.driver1 }} / {{ entry.driver2 }}</small>
              <small v-if="table.classification && entry.source === 'simulated'">Simulated</small>
            </th>
            <td>
              {{ table.value(entry) }}
              <small v-if="table.classification && Number.isFinite(entry.penaltyMs)">+{{ formatTime(entry.penaltyMs) }}</small>
              <small v-if="table.classification && (entry.penalty || entry.reason)">{{ entry.penalty || entry.reason }}</small>
              <template v-if="table.classification">
                <small v-for="(incident, incidentIndex) in entry.penalties" :key="incidentIndex">
                  {{ incident.label || incident.code }}<template v-if="incident.lap > 0"> · Lap {{ incident.lap }}</template>
                  <template v-if="incident.seconds > 0"> · +{{ incident.seconds }} s</template>
                  <template v-else-if="incident.outcome === 'lap_deleted'"> · Lap deleted</template>
                </small>
              </template>
            </td>
          </tr>
        </tbody>
      </table>
    </div>
  </section>
</template>

<script setup>
import { computed, ref } from "vue"
import { BngButton } from "@/common/components/base"
import PracticeReadout from "./PracticeReadout.vue"
import WeekendTiming from "./WeekendTiming.vue"
import { formatTime } from "./formatTime.js"
import { formatClock, formatPitWindow, formatWeather, formationSafetyCarProcedure, raceLengthLabel,
  raceStartProcedure, rollingReleaseProcedure } from "./weekendDisplay.js"

const props = defineProps({
  weekend: { type: Object, required: true },
  practice: Object,
  compact: Boolean,
  busy: Boolean,
  canManage: Boolean,
  error: String,
})

const emit = defineEmits(["action"])
const confirmAction = ref(null)
const selection = ref(null)
const selectedSession = ref(null)
const formats = [
  { id: "full", label: "Full weekend", description: "Two 60-minute races" },
  { id: "short", label: "Short weekend", description: "Two 18-minute races with a scaled pit window" },
]
// The game bridge encodes an empty Lua table as an object.
const completed = computed(() => Array.isArray(props.weekend.sessions) ? props.weekend.sessions : [])
const schedule = computed(() => Array.isArray(props.weekend.schedule) ? props.weekend.schedule : [])
const current = computed(() => props.weekend.current)
const currentWeather = computed(() => formatWeather(current.value?.weather))
const currentStart = computed(() => current.value?.kind === "race" && raceStartProcedure(current.value.start, current.value.formationLaps))
const currentFormation = computed(() => {
  if (!currentStart.value?.formationLap) return null
  const mode = props.weekend.pitFeatures === false ? "standby" : current.value.formationSafetyCar
  return formationSafetyCarProcedure(mode)
})
const currentRollingRelease = computed(() => currentStart.value?.formationLap && currentStart.value.type === "rolling"
  ? rollingReleaseProcedure(current.value.rollingRelease) : null)
const title = computed(() => {
  const { creatorRound, seasonRound } = props.weekend
  if (creatorRound) return creatorRound.eventName
  return seasonRound ? `Round ${seasonRound.number} · ${seasonRound.name}` : "GT Sprint Weekend"
})
const roundDate = computed(() => props.weekend.creatorRound?.date ?? props.weekend.seasonRound?.date)
const sessions = computed(() => schedule.value.map(session => {
  const result = completed.value.find(result => result.id === session.id)
  return { ...session, result, weatherLabel: formatWeather(result ? result.weather : session.weather) }
}))
const selectedFormat = computed({
  get: () => selection.value || props.weekend.format || formats[0].id,
  set: value => { selection.value = value },
})
const selectedResult = computed(() => completed.value.find(session => session.id === selectedSession.value) || completed.value.at(-1))
const formatLabel = computed(() => formats.find(format => format.id === props.weekend.format)?.label)
const race = computed(() => props.weekend.live)
const spectatorCars = computed(() => Array.isArray(props.weekend.spectatorCars)
  ? props.weekend.spectatorCars.filter(car => Number.isSafeInteger(car.vehicleId) && car.vehicleId > 0) : [])
const message = computed(() => props.error || props.weekend.message || (canStart.value ? "Resume your saved weekend with the next session." : null))
const hasWeekend = computed(() => Boolean(props.weekend.exists))
const canConfigure = computed(() => !props.compact && props.canManage && !props.weekend.active
  && !props.weekend.seasonRound && props.weekend.canCreate !== false)
const canStart = computed(() => !props.compact && props.canManage && Boolean(props.weekend.canStart))
const canSkip = computed(() => !props.compact && props.canManage && Boolean(props.weekend.canSkip))
const recoveryPrompt = computed(() => {
  if (props.weekend.canFinish) return "Marshals will recover the car and your recorded result will stand."
  if (current.value?.kind === "practice" && race.value?.remainingSeconds > 0) {
    return "Marshals will recover the car for inspection. Rejoin if the crew clears it while practice is still open."
  }
  return "A tow to the paddock ends your session."
})
const pitWindowLabel = computed(() => current.value?.mandatoryService !== false
  && formatPitWindow(current.value?.pitWindowOpenSeconds, current.value?.pitWindowCloseSeconds))
const tables = computed(() => {
  const data = []
  if (Array.isArray(race.value?.practiceOrder) && race.value.practiceOrder.length) {
    data.push({ label: `${current.value?.label || 'Session'} opponents`, placeLabel: "Place", valueLabel: "Best lap",
      live: true, entries: race.value.practiceOrder, value: entry => formatTime(entry.bestLapMs) })
  }
  const grid = props.weekend.grid ?? current.value?.grid
  if (grid?.length) {
    data.push({ label: "Starting grid", placeLabel: "Grid", valueLabel: "Qualifying", entries: grid,
      value: entry => resultValue(entry, true) })
  }
  if (selectedResult.value?.classification?.length) {
    const timedLap = selectedResult.value.kind !== "race"
    data.push({ label: `${selectedResult.value.label || "Latest"} results`, placeLabel: "Place", valueLabel: "Result",
      classification: true, entries: selectedResult.value.classification, value: entry => resultValue(entry, timedLap) })
  }
  if (props.weekend.stageOverall?.length) {
    data.push({ label: props.weekend.stageOverallComplete ? "Stage overall" : "Provisional stage overall",
      placeLabel: "Place", valueLabel: "Total time", classification: true, entries: props.weekend.stageOverall,
      value: entry => entry.elapsedMs ? formatTime(entry.elapsedMs) : entry.status })
  }
  if (props.weekend.standings?.length) {
    data.push({ label: "Weekend standings", placeLabel: "Place", valueLabel: "Points", entries: props.weekend.standings,
      value: entry => entry.points ?? "—" })
  }
  return data
})

function sessionStatus(session) {
  if (session.result) {
    return { retired: "Retired", skipped: "Skipped" }[session.result.status] || "Complete"
  }
  if (session.id === current.value?.id) {
    if (props.weekend.active) return "In progress"
    return props.weekend.startUnavailable ? "Layout unavailable" : "Ready"
  }
  return "Upcoming"
}

function resultValue(entry, preferBestLap) {
  const status = String(entry.status || "").toUpperCase()
  if (["DNF", "DNS", "DSQ", "NC", "NO TIME"].includes(status)) return status
  return formatTime((preferBestLap ? entry.bestLapMs : entry.elapsedMs) ?? entry.elapsedMs ?? entry.bestLapMs)
}

function requestNew() {
  if (hasWeekend.value) confirmAction.value = "new"
  else perform("new", selectedFormat.value)
}

function perform(action, value) {
  confirmAction.value = null
  emit("action", action, value)
}
</script>

<style scoped>
.ars-weekend {
  padding: clamp(1.2rem, 2.6vw, 2rem);
  border: 1px solid var(--ars-line);
  border-left: 3px solid var(--ars-accent);
  border-radius: 0.65rem;
  background: var(--ars-panel);
  margin-block-end: 1rem;
}

.ars-weekend-header,
.ars-weekend-actions,
.ars-weekend-choice {
  display: flex;
  gap: 0.7rem 1rem;
  flex-wrap: wrap;
  align-items: center;
}

.ars-weekend-header { justify-content: space-between; }

.ars-weekend-launch,
.ars-weekend-practice { margin-block-start: 0.85rem; }

.ars-weekend-header h2 {
  margin: 0;
  color: var(--ars-accent);
  font-size: clamp(1.4rem, 2.3vw, 2rem);
  line-height: 1.05;
}

.ars-weekend-header p,
.ars-weekend-actions p { margin: 0.3rem 0 0; }

.ars-weekend-format,
.ars-weekend-header p,
.ars-weekend-session span,
.ars-weekend-session small,
.ars-weekend-note,
.ars-weekend-choice small,
.ars-weekend-tables small,
.ars-weekend-tables thead { color: var(--ars-subtle); }

.ars-weekend-sessions,
.ars-weekend-tables {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(min(100%, 8rem), 1fr));
  gap: 0.6rem;
  margin-block: 1rem;
}

.ars-weekend-session {
  display: grid;
  gap: 0.2rem;
  padding: 0.65rem;
  border: 1px solid var(--ars-line);
  border-radius: 0.35rem;
}

.ars-weekend-current { border-color: var(--ars-accent); }

button.ars-weekend-session {
  color: inherit;
  background: transparent;
  font: inherit;
  text-align: start;
  cursor: pointer;
}

button.ars-weekend-session:is(:hover, :focus-visible, [aria-pressed="true"]) { border-color: var(--ars-accent); }

.ars-weekend-current b,
.ars-weekend-player { color: var(--ars-accent); }

.ars-weekend-session span,
.ars-weekend-tables { font-size: 0.86rem; }

.ars-weekend-message { margin-block: 0.8rem; }
.ars-weekend-error { color: #ffadac; }

.ars-weekend-controls { margin-block-start: 0.8rem; }

.ars-weekend-controls summary {
  color: var(--ars-subtle);
  margin-block-end: 0.65rem;
  cursor: pointer;
}

.ars-weekend-choice {
  padding: 0;
  margin: 0 0 0.75rem;
  border: 0;
}

.ars-weekend-choice legend { padding: 0; margin-block-end: 0.45rem; }

.ars-weekend-choice label {
  display: flex;
  gap: 0.4rem;
  align-items: baseline;
}

.ars-weekend-choice input { accent-color: var(--ars-accent); }
.ars-weekend-choice small, .ars-weekend-tables small { display: block; }

.ars-weekend-tables {
  grid-template-columns: repeat(auto-fit, minmax(min(100%, 15rem), 1fr));
  align-items: start;
  gap: 0.75rem 1rem;
  margin-block-end: 0;
}

.ars-weekend-tables table { width: 100%; border-collapse: collapse; font-variant-numeric: tabular-nums; }
.ars-weekend-tables caption { text-align: start; font-weight: 650; margin-block-end: 0.4rem; }
.ars-weekend-tables :is(th, td) { padding: 0.35rem 0.5rem 0.35rem 0; border-top: 1px solid var(--ars-line); text-align: start; }
.ars-weekend-tables :is(th, td):last-child { padding-inline-end: 0; text-align: end; white-space: nowrap; }
.ars-weekend-tables th[scope="row"] { font-weight: 550; }
.ars-weekend-tables td small { white-space: normal; }
</style>
