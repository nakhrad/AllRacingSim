<template>
  <section v-if="driver" class="ars-driver-debrief" aria-labelledby="ars-debrief-title">
    <header>
      <h3 id="ars-debrief-title">{{ result.label }} debrief</h3>
      <span v-if="driver.source === 'simulated'" class="ars-debrief-note">Simulated result</span>
      <span v-else-if="result.trackName" class="ars-debrief-note">{{ result.trackName }}</span>
    </header>
    <dl class="ars-debrief-facts">
      <div v-if="driver.name">
        <dt>Driver</dt>
        <dd>{{ driver.name }}<template v-if="driver.carNumber"> · #{{ driver.carNumber }}</template></dd>
      </div>
      <div><dt>Result</dt><dd>{{ classification }}</dd></div>
      <div v-if="result.startPosition > 0">
        <dt>Started</dt><dd>P{{ result.startPosition }}</dd>
      </div>
      <div v-if="positionChange !== null">
        <dt>Position change</dt><dd>{{ positionChange > 0 ? '+' : '' }}{{ positionChange }}</dd>
      </div>
      <div v-if="!result.stagePoints && Number.isFinite(driver.completedLaps)">
        <dt>Laps completed</dt><dd>{{ driver.completedLaps }}</dd>
      </div>
      <div v-if="driver.bestLapMs > 0">
        <dt>{{ result.stagePoints ? 'Stage time' : 'Best lap' }}</dt><dd>{{ formatTime(driver.bestLapMs) }}</dd>
      </div>
      <div v-if="result.kind === 'race' || driver.points > 0">
        <dt>Points</dt><dd>{{ driver.points ?? 0 }}</dd>
      </div>
      <div v-if="driver.penaltyMs > 0">
        <dt>Time penalty</dt><dd>+{{ formatSeconds(driver.penaltyMs / 1000) }} s</dd>
      </div>
    </dl>
    <p v-if="reason" class="ars-debrief-note">{{ reason }}</p>
    <details v-if="penalties.length">
      <summary>Steward decisions ({{ penalties.length }})</summary>
      <ul>
        <li v-for="(incident, index) in penalties" :key="index">
          {{ incident.label || incident.code }}<template v-if="incident.lap > 0"> · Lap {{ incident.lap }}</template>
          <template v-if="incident.seconds > 0"> · +{{ formatSeconds(incident.seconds) }} s</template>
          <template v-else-if="decisionLabels[incident.outcome]"> · {{ decisionLabels[incident.outcome] }}</template>
          <small v-if="incident.detail">{{ incident.detail }}</small>
        </li>
      </ul>
    </details>
    <details v-if="laps.length">
      <summary>{{ result.stagePoints ? 'Timed runs' : 'Lap history' }} ({{ laps.length }})</summary>
      <table>
        <thead>
          <tr>
            <th scope="col">{{ result.stagePoints ? 'Run' : 'Lap' }}</th>
            <th scope="col">Time</th>
            <th scope="col">{{ result.stagePoints ? 'Status' : 'Gap to own best' }}</th>
          </tr>
        </thead>
        <tbody>
          <tr v-for="lap in laps" :key="lap.number">
            <th scope="row">{{ lap.number }}</th>
            <td>{{ formatTime(lap.timeMs) }}</td>
            <td>{{ lapStatus(lap) }}</td>
          </tr>
        </tbody>
      </table>
    </details>
  </section>
</template>

<script setup>
import { computed } from "vue"
import { formatTime } from "./formatTime.js"

const props = defineProps({ result: { type: Object, required: true } })
const driver = computed(() => props.result.player
  ?? (Array.isArray(props.result.classification) ? props.result.classification.find(entry => entry.isPlayer) : null))
const classification = computed(() => driver.value?.position > 0 ? `P${driver.value.position}`
  : ({ DNF: "Retired (DNF)", DNS: "Did not start (DNS)", DSQ: "Disqualified", NC: "Unclassified", "NO TIME": "No valid time" })[driver.value?.status]
    || driver.value?.status || "—")
const positionChange = computed(() => props.result.startPosition > 0 && driver.value?.position > 0
  ? props.result.startPosition - driver.value.position : null)
const penalties = computed(() => Array.isArray(driver.value?.penalties) ? driver.value.penalties : [])
const reason = computed(() => {
  const detail = driver.value?.penalty || driver.value?.reason || props.result.reason
  return penalties.value.some(incident => incident.detail === detail) ? null : detail
})
const laps = computed(() => Array.isArray(props.result.driverLaps) ? props.result.driverLaps : [])
const bestLap = computed(() => laps.value.reduce((best, lap) => !lap.invalid && lap.timeMs > 0
  ? Math.min(best, lap.timeMs) : best, Infinity))
const decisionLabels = { warning: "Warning", lap_deleted: "Lap deleted", disqualification: "Disqualification" }
const seconds = new Intl.NumberFormat(undefined, { maximumFractionDigits: 3 })
const formatSeconds = value => seconds.format(value)

function lapStatus(lap) {
  if (lap.invalid) return "Invalid"
  if (props.result.stagePoints) return "Valid"
  if (lap.timeMs === bestLap.value) return "Best"
  return Number.isFinite(bestLap.value) && lap.timeMs > 0 ? `+${formatSeconds((lap.timeMs - bestLap.value) / 1000)} s` : "—"
}
</script>

<style scoped>
.ars-driver-debrief {
  margin-block-start: 0.9rem;
  padding: 0.85rem 1rem;
  border: 1px solid var(--ars-line);
  border-radius: 0.4rem;
}

.ars-driver-debrief header,
.ars-debrief-facts { display: flex; flex-wrap: wrap; gap: 0.4rem 1.4rem; }
.ars-driver-debrief header { justify-content: space-between; align-items: baseline; }
.ars-driver-debrief h3 { margin: 0; color: var(--ars-accent); font-size: 1.12rem; }
.ars-debrief-facts { margin: 0.65rem 0 0; font-variant-numeric: tabular-nums; }
.ars-debrief-facts dt,
.ars-debrief-note,
.ars-driver-debrief small { color: var(--ars-subtle); font-size: 0.83rem; }
.ars-debrief-facts dd { margin: 0; }
.ars-debrief-note,
.ars-driver-debrief details { margin-block: 0.55rem 0; }
.ars-driver-debrief summary { cursor: pointer; }
.ars-driver-debrief ul { margin: 0.4rem 0 0; padding-inline-start: 1.1rem; }
.ars-driver-debrief small { display: block; }
.ars-driver-debrief table { width: 100%; margin-block-start: 0.35rem; border-collapse: collapse; font-variant-numeric: tabular-nums; }
.ars-driver-debrief :is(th, td) { padding: 0.25rem 0.4rem 0.25rem 0; text-align: start; border-bottom: 1px solid var(--ars-line); }
</style>
