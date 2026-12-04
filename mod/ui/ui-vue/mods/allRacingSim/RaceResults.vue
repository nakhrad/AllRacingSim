<template>
  <section :aria-label="title">
    <h2>{{ title }}</h2>
    <dl class="ars-race-summary">
      <div>
        <dt>Best finish</dt>
        <dd>{{ formatPosition(results.bestPosition) }}</dd>
      </div>
      <div>
        <dt>Completed</dt>
        <dd>{{ results.resultCount ?? '—' }}</dd>
      </div>
    </dl>

    <table v-if="classification.length" class="ars-race-table">
      <caption>Latest classification</caption>
      <thead><tr><th scope="col">Place</th><th scope="col">Driver</th><th scope="col">Time</th></tr></thead>
      <tbody>
        <tr v-for="entry in classification" :key="entry.name" :class="{ 'ars-race-player': entry.isPlayer }">
          <td>{{ formatPosition(entry.position) }}</td>
          <th scope="row">
            {{ entry.isPlayer ? 'You' : entry.name }}
            <small v-if="entry.team">{{ entry.team }}</small>
          </th>
          <td>{{ formatTime(entry.elapsedMs) }}</td>
        </tr>
      </tbody>
    </table>

    <table v-else-if="targets.length" class="ars-race-table">
      <caption>Simulated rival times</caption>
      <thead><tr><th scope="col">Driver</th><th scope="col">Target</th></tr></thead>
      <tbody>
        <tr v-for="entry in targets" :key="entry.name">
          <th scope="row">
            {{ entry.name }}
            <small v-if="entry.team">{{ entry.team }}</small>
          </th>
          <td>{{ formatTime(entry.elapsedMs) }}</td>
        </tr>
      </tbody>
    </table>

    <table v-if="recent.length" class="ars-race-table">
      <caption>Recent finishes</caption>
      <thead><tr><th scope="col">Date</th><th scope="col">Finish</th><th scope="col">Time</th></tr></thead>
      <tbody>
        <tr v-for="(result, index) in recent" :key="index">
          <td>{{ formatDate(result.completedAt) }}</td>
          <td>{{ formatPosition(result.position, result.fieldSize) }}</td>
          <td>{{ formatTime(result.elapsedMs) }}</td>
        </tr>
      </tbody>
    </table>
    <p v-else-if="!targets.length" class="ars-race-empty">Complete a race to record your first finish.</p>
  </section>
</template>

<script setup>
import { computed } from "vue"
import { formatDate, formatTime } from "./formatTime.js"

const props = defineProps({
  title: { type: String, required: true },
  results: { type: Object, required: true },
})

const recent = computed(() => Array.isArray(props.results.recent) ? props.results.recent : [])
const classification = computed(() => {
  const entries = props.results.latest?.entries
  return Array.isArray(entries) ? entries : []
})
const targets = computed(() => Array.isArray(props.results.targets) ? props.results.targets : [])

function formatPosition(position, fieldSize) {
  if (!Number.isInteger(position) || position < 1) return "—"
  const total = Number.isInteger(fieldSize) && fieldSize >= position ? ` / ${fieldSize}` : ""
  return `P${position}${total}`
}
</script>

<style scoped>
h2 {
  margin: 0;
  font-size: 1.14rem;
}

.ars-race-summary {
  display: flex;
  flex-wrap: wrap;
  align-items: baseline;
  gap: 0.75rem 2rem;
  margin: 1rem 0;
}

.ars-race-summary dt,
.ars-race-table thead,
.ars-race-table small,
.ars-race-empty {
  color: var(--ars-subtle);
}

.ars-race-summary dt,
.ars-race-table {
  font-size: 0.9rem;
}

.ars-race-summary dd {
  margin: 0.2rem 0 0;
  font-size: 1.35rem;
  font-weight: 650;
}

.ars-race-summary dd,
.ars-race-table {
  font-variant-numeric: tabular-nums;
}

.ars-race-summary div:first-child dd,
.ars-race-player {
  color: var(--ars-accent);
}

.ars-race-table {
  width: 100%;
  border-collapse: collapse;
}

.ars-race-table + .ars-race-table {
  margin-top: 1rem;
}

.ars-race-table caption {
  margin-bottom: 0.45rem;
  font-weight: 650;
  text-align: left;
}

.ars-race-table :is(th, td) {
  padding: 0.45rem 0.5rem 0.45rem 0;
  border-top: 1px solid var(--ars-line);
  text-align: left;
}

.ars-race-table :is(th, td):last-child {
  padding-right: 0;
  text-align: right;
  white-space: nowrap;
}

.ars-race-table th {
  font-weight: 550;
}

.ars-race-table small {
  display: block;
}

.ars-race-empty {
  margin: 0;
}
</style>
