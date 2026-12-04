<template>
  <div class="ars-practice" :class="{ 'ars-practice-hud': hud }">
    <header class="ars-practice-header">
      <h2>{{ hud ? 'GT Practice' : 'Practice telemetry' }}<span v-if="practice.lap"> · Lap {{ practice.lap }}</span></h2>
      <dl class="ars-practice-times">
        <div v-if="!hud">
          <dt>Elapsed</dt>
          <dd>{{ formatTime(practice.elapsedMs) }}</dd>
        </div>
        <div>
          <dt>Best lap</dt>
          <dd>{{ formatTime(practice.bestLapMs) }}</dd>
        </div>
      </dl>
    </header>

    <table v-if="tires.length" class="ars-practice-tires">
      <caption>{{ hud ? 'Tire model' : 'Modeled tire temperature, wear and grip' }}</caption>
      <thead>
        <tr>
          <th scope="col">Tire</th>
          <th scope="col">Temp</th>
          <th scope="col">Wear</th>
          <th scope="col" title="Multiplier of stock tire friction">Grip</th>
        </tr>
      </thead>
      <tbody>
        <tr v-for="tire in tires" :key="tire.label">
          <th scope="row">{{ tire.label }}</th>
          <td>{{ finiteValue(tire.temperatureC, 0, ' °C') }}</td>
          <td>{{ finiteValue(tire.wear * 100, 0, '%') }}</td>
          <td>{{ finiteValue(tire.grip, 2, '×') }}</td>
        </tr>
      </tbody>
    </table>
    <p v-else class="ars-practice-note">
      {{ practice.tireStatus === 'unavailable' ? 'Tire telemetry unavailable.' : 'Connecting to the tire model…' }}
    </p>

    <footer v-if="pit" class="ars-practice-pit" :class="{ 'ars-practice-pit-service': pit.status === 'servicing' }">
      <div class="ars-practice-pit-label">
        <span>Pit service</span>
        <span>{{ pit.stops ?? 0 }} {{ (pit.stops ?? 0) === 1 ? 'stop' : 'stops' }}</span>
      </div>
      <p v-if="pit.message" class="ars-practice-note">{{ pit.message }}</p>
      <span v-if="pit.status === 'servicing' && Number.isFinite(pit.remainingSeconds)">
        {{ finiteValue(pit.remainingSeconds, 1, ' s') }} remaining
      </span>
    </footer>
  </div>
</template>

<script setup>
import { computed } from "vue"
import { formatTime } from "./formatTime.js"

const props = defineProps({
  practice: { type: Object, required: true },
  hud: Boolean,
})

const tires = computed(() => Array.isArray(props.practice.tires) ? props.practice.tires : [])
const pit = computed(() => props.practice.pit)

function finiteValue(value, digits, suffix) {
  return Number.isFinite(value) ? `${value.toFixed(digits)}${suffix}` : "—"
}
</script>

<style scoped>
.ars-practice {
  --ars-ink: #f2f5f4;
  --ars-subtle: #bed0d2;
  --ars-line: #3c5055;
  --ars-accent: #9febcb;
  box-sizing: border-box;
  color: var(--ars-ink);
  font-variant-numeric: tabular-nums;
}

.ars-practice-header,
.ars-practice-times,
.ars-practice-pit-label {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: 0.5rem 1rem;
}

.ars-practice-header {
  flex-wrap: wrap;
  margin-bottom: 0.5rem;
}

.ars-practice-header h2 {
  margin: 0;
  font-size: 1.12rem;
}

.ars-practice-header h2 span {
  color: var(--ars-subtle);
  font-weight: 500;
}

.ars-practice-times {
  margin: 0;
}

.ars-practice-times dt,
.ars-practice-note,
.ars-practice-tires :is(thead, caption) {
  color: var(--ars-subtle);
}

.ars-practice-times dt,
.ars-practice-tires caption {
  font-size: 0.85em;
}

.ars-practice-times dd {
  margin: 0;
  color: var(--ars-accent);
  font-weight: 650;
}

.ars-practice-tires {
  width: 100%;
  border-collapse: collapse;
  text-align: right;
}

.ars-practice-tires caption {
  padding-bottom: 0.3em;
  text-align: left;
}

.ars-practice-tires :is(th, td) {
  padding: 0.24em 0.35em;
  border-top: 1px solid var(--ars-line);
  white-space: nowrap;
}

.ars-practice-tires th:first-child {
  padding-left: 0;
  text-align: left;
}

.ars-practice-note {
  margin: 0;
}

.ars-practice-pit {
  margin-top: 0.55rem;
  padding-top: 0.45rem;
  border-top: 1px solid var(--ars-line);
  font-size: 0.9em;
}

.ars-practice-pit-service .ars-practice-pit-label {
  color: var(--ars-accent);
}

.ars-practice-pit-label {
  flex-wrap: wrap;
  margin-bottom: 0.15rem;
  font-weight: 650;
}

.ars-practice-hud {
  width: 100%;
  padding: 0.55rem 0.7rem;
  border: 1px solid var(--ars-line);
  border-left: 3px solid var(--ars-accent);
  border-radius: 0.35rem;
  background: rgba(13, 23, 26, 0.94);
  font-size: 0.85rem;
  line-height: 1.2;
  pointer-events: none;
}

.ars-practice-hud .ars-practice-header h2 {
  font-size: 1em;
}
</style>
