<template>
  <section class="ars-season" aria-labelledby="ars-season-title">
    <header class="ars-season-header">
      <div>
        <h2 id="ars-season-title">GT Sprint Championship<span v-if="season.year"> {{ season.year }}</span></h2>
        <p v-if="season.exists" class="ars-season-meta">
          {{ completedCount }} of {{ calendar.length }} rounds complete<span v-if="formatLabel"> · {{ formatLabel }}</span>
        </p>
        <p v-else class="ars-season-meta">Ten weekends across one in-game year.</p>
      </div>
      <BngButton v-if="season.selected && !season.active" accent="outlined" :disabled="!canManage || busy"
        @click="perform('standalone')">Standalone weekend</BngButton>
    </header>

    <p v-if="message" class="ars-season-message" :class="{ 'ars-season-error': error }" role="status">{{ message }}</p>

    <div v-if="season.exists && season.currentRound" class="ars-season-next">
      <div>
        <span>{{ season.canAdvance ? 'Next round' : 'Current round' }}</span>
        <strong>Round {{ actionRound.number }} · {{ actionRound.name }}</strong>
        <span>{{ formatRoundDates(actionRound) }} · {{ actionRound.track }}</span>
      </div>
      <BngButton v-if="season.canAdvance" :disabled="!canManage || busy" @click="perform('advance')">Advance to next round</BngButton>
      <BngButton v-else-if="!season.selected" :disabled="!canManage || busy" @click="perform('open')">Open round</BngButton>
      <div v-else class="ars-season-round-actions">
        <BngButton v-if="readySession" :disabled="!canManage || busy" @click="perform('drive')">Start {{ readySession.label }}</BngButton>
        <BngButton accent="outlined" @click="perform('viewRound')">View round weekend</BngButton>
      </div>
    </div>

    <template v-if="season.exists || calendar.length">
      <nav class="ars-season-tabs" aria-label="Championship views">
        <button v-for="tab in tabs" :key="tab.id" type="button" :aria-pressed="view === tab.id" @click="changeView(tab.id)">
          {{ tab.label }}
        </button>
      </nav>

      <div v-if="view === 'calendar'" class="ars-season-content">
        <div class="ars-season-table-wrap">
          <table class="ars-season-table" aria-label="Championship calendar">
            <thead><tr><th scope="col">Round</th><th scope="col">Weekend</th><th scope="col">Date</th><th scope="col">Status</th></tr></thead>
            <tbody>
              <tr v-for="round in calendar" :key="round.number" :class="{ 'ars-season-selected': selectedRound?.number === round.number }">
                <td>{{ round.number }}</td>
                <th scope="row">
                  <button type="button" class="ars-season-row-button" :aria-pressed="selectedRound?.number === round.number"
                    @click="selectRound(round)">{{ round.name }}</button>
                  <small v-if="round.track">{{ round.track }}<template v-if="round.layout"> · {{ round.layout }}</template></small>
                </th>
                <td>{{ formatRoundDates(round) }}</td>
                <td>{{ formatRoundStatus(round.status) }}</td>
              </tr>
            </tbody>
          </table>
        </div>

        <section v-if="selectedRound" class="ars-season-detail" aria-label="Round results">
          <h3>Round {{ selectedRound.number }} · {{ selectedRound.name }}</h3>
          <template v-if="roundSessions.length">
            <div class="ars-season-tabs" aria-label="Session results">
              <button v-for="session in roundSessions" :key="session.id" type="button"
                :aria-pressed="selectedSession?.id === session.id" @click="selectedSessionId = session.id">{{ session.label }}</button>
            </div>
            <div v-if="selectedSession" class="ars-season-table-wrap">
              <table class="ars-season-table" :aria-label="`${selectedSession.label} classification`">
                <thead><tr><th scope="col">Place</th><th scope="col">Entry</th><th scope="col">Result</th><th scope="col">Points</th></tr></thead>
                <tbody>
                  <tr v-for="entry in selectedSession.classification" :key="entry.id" :class="{ 'ars-season-player': entry.isPlayer }">
                    <td>{{ formatPlace(entry.position) }}</td>
                    <th scope="row">{{ entry.name }}<small>{{ entry.team }}</small></th>
                    <td>
                      {{ formatResult(entry, selectedSession.kind) }}
                      <small v-if="Number.isFinite(entry.completedLaps)">{{ entry.completedLaps }} laps</small>
                      <small v-if="entry.source === 'simulated'">Simulated</small>
                      <small v-if="entry.penalty || entry.reason">{{ entry.penalty || entry.reason }}</small>
                      <small v-if="Number.isFinite(entry.penaltyMs) && entry.penaltyMs > 0">+{{ formatSeconds(entry.penaltyMs / 1000) }}</small>
                    </td>
                    <td>{{ entry.points ?? 0 }}</td>
                  </tr>
                </tbody>
              </table>
            </div>
          </template>
          <p v-else class="ars-season-meta">Results appear as sessions are completed.</p>
        </section>
      </div>

      <div v-else-if="view === 'drivers' || view === 'teams'" class="ars-season-content">
        <div class="ars-season-table-wrap">
          <table class="ars-season-table" :aria-label="view === 'drivers' ? 'Driver standings' : 'Team standings'">
            <thead><tr><th scope="col">Place</th><th scope="col">{{ view === 'drivers' ? 'Driver' : 'Team' }}</th><th scope="col">Wins</th><th scope="col">Points</th></tr></thead>
            <tbody>
              <tr v-for="entry in standings" :key="entry.id" :class="{ 'ars-season-player': entry.isPlayer, 'ars-season-selected': selectedEntry?.id === entry.id }">
                <td>{{ entry.position }}</td>
                <th scope="row">
                  <button type="button" class="ars-season-row-button" :aria-pressed="selectedEntry?.id === entry.id"
                    @click="selectedEntryId = entry.id">{{ entry.name }}</button>
                  <small v-if="view === 'drivers' && entry.team">{{ entry.team }}</small>
                  <small v-if="view === 'teams' && entry.drivers?.length">{{ entry.drivers.map(driver => driver.name).join(' / ') }}</small>
                </th>
                <td>{{ entry.wins ?? 0 }}</td>
                <td>{{ entry.points }}</td>
              </tr>
            </tbody>
          </table>
        </div>
        <section v-if="selectedEntry" class="ars-season-detail" aria-label="Entry season results">
          <h3>{{ selectedEntry.name }}</h3>
          <dl class="ars-season-stat-grid" aria-label="Season statistics">
            <div v-for="stat in entryStats" :key="stat.label"><dt>{{ stat.label }}</dt><dd>{{ stat.value }}</dd></div>
          </dl>
          <div v-if="entryResults.length" class="ars-season-table-wrap">
            <table class="ars-season-table" :aria-label="`${selectedEntry.name} season results`">
              <thead><tr><th scope="col">Round / session</th><th scope="col">Place</th><th scope="col">Time</th><th scope="col">Points</th></tr></thead>
              <tbody>
                <tr v-for="result in entryResults" :key="`${result.roundNumber}-${result.sessionId}`">
                  <th scope="row">{{ result.roundNumber }} · {{ result.roundName }}<small>{{ result.sessionLabel }}<template v-if="result.shared"> · Crew result</template></small></th>
                  <td>{{ formatFinish(result) }}</td>
                  <td>{{ formatResult(result, result.kind) }}<small v-if="result.source === 'simulated'">Simulated</small></td>
                  <td>{{ result.points ?? '—' }}</td>
                </tr>
              </tbody>
            </table>
          </div>
          <p v-else class="ars-season-meta">Round results will be listed here.</p>
        </section>
      </div>

      <section v-else aria-label="Penalty log">
        <div class="ars-season-filters">
          <label>Round
            <select v-model="penaltyRound">
              <option value="all">All rounds</option>
              <option v-for="round in calendar" :key="round.number" :value="round.number">{{ round.number }} · {{ round.name }}</option>
            </select>
          </label>
          <label>Team
            <select v-model="penaltyTeam">
              <option value="all">All teams</option>
              <option v-for="team in penaltyTeams" :key="team.id" :value="team.id">{{ team.name }}</option>
            </select>
          </label>
        </div>
        <div v-if="visiblePenalties.length" class="ars-season-table-wrap">
          <table class="ars-season-table" aria-label="Recorded penalties">
            <thead><tr><th scope="col">Round / session</th><th scope="col">Entry</th><th scope="col">Infringement</th><th scope="col">Decision</th></tr></thead>
            <tbody>
              <tr v-for="(incident, index) in visiblePenalties" :key="`${incident.roundNumber}-${incident.sessionId}-${incident.entryId}-${index}`">
                <th scope="row">
                  <button type="button" class="ars-season-row-button" @click="openIncident(incident)">{{ incident.roundNumber }} · {{ incident.roundName }}</button>
                  <small>{{ incident.sessionLabel }}<template v-if="Number.isFinite(incident.lap)"> · Lap {{ incident.lap }}</template><template v-if="Number.isFinite(incident.elapsedSeconds)"> · {{ formatTime(incident.elapsedSeconds * 1000) }}</template></small>
                </th>
                <td>{{ incident.driverName || incident.team }}<small v-if="incident.driverName && incident.team">{{ incident.team }}</small></td>
                <td>
                  {{ incident.label || incident.code }}
                  <small v-if="incident.detail">{{ incident.detail }}</small>
                  <small v-if="incident.source">{{ sourceLabel(incident.source) }}</small>
                </td>
                <td>{{ formatDecision(incident) }}</td>
              </tr>
            </tbody>
          </table>
        </div>
        <p v-else class="ars-season-meta">{{ recordedPenalties.length ? 'No recorded penalties match these filters.' : 'No penalties recorded this season.' }}</p>
        <p class="ars-season-meta">The log covers recorded decisions. Simulated drivers can have incomplete incident data.</p>
      </section>
    </template>

    <component v-if="season.canCreate !== false && canManage && !season.active" :is="season.exists ? 'details' : 'div'" class="ars-season-setup">
      <summary v-if="season.exists">Set up a new championship</summary>
      <fieldset>
        <legend>Race format</legend>
        <label v-for="format in formats" :key="format.id">
          <input v-model="selectedFormat" type="radio" name="ars-season-format" :value="format.id" :disabled="busy" />
          <span>{{ format.label }}<small>{{ format.description }}</small></span>
        </label>
      </fieldset>
      <div class="ars-season-buttons">
        <template v-if="confirmReplacement">
          <p>Replace this championship and its saved results?</p>
          <BngButton :disabled="busy" @click="createSeason">Replace championship</BngButton>
          <BngButton accent="outlined" :disabled="busy" @click="confirmReplacement = false">Keep championship</BngButton>
        </template>
        <BngButton v-else :disabled="busy" @click="requestSeason">{{ season.exists ? 'New championship' : 'Create championship' }}</BngButton>
      </div>
    </component>
  </section>
</template>

<script setup>
import { computed, ref } from "vue"
import { BngButton } from "@/common/components/base"
import { formatTime } from "./formatTime.js"

const props = defineProps({
  season: { type: Object, required: true },
  canManage: Boolean,
  readySession: Object,
  busy: Boolean,
  error: String,
})
const emit = defineEmits(["action"])
const view = ref("calendar")
const selectedRoundNumber = ref(null)
const selectedSessionId = ref(null)
const selectedEntryId = ref(null)
const selectedFormat = ref("full")
const penaltyRound = ref("all")
const penaltyTeam = ref("all")
const confirmReplacement = ref(false)
const tabs = [
  { id: "calendar", label: "Calendar" },
  { id: "drivers", label: "Drivers" },
  { id: "teams", label: "Teams" },
  { id: "penalties", label: "Penalties" },
]
const formats = [
  { id: "full", label: "Full weekends", description: "Two 60-minute races each round" },
  { id: "short", label: "Short weekends", description: "Two 18-minute races each round" },
]
const calendar = computed(() => Array.isArray(props.season.calendar) ? props.season.calendar : [])
const completedCount = computed(() => props.season.completedRounds ?? calendar.value.filter(round => round.status === "complete").length)
const actionRound = computed(() => props.season.canAdvance
  ? calendar.value.find(round => round.number === props.season.currentRound.number + 1) || props.season.currentRound
  : props.season.currentRound)
const formatLabel = computed(() => formats.find(format => format.id === props.season.format)?.label)
const message = computed(() => props.error || props.season.message)
const selectedRound = computed(() => calendar.value.find(round => round.number === selectedRoundNumber.value)
  || props.season.currentRound || calendar.value.findLast(round => round.status === "complete") || calendar.value[0])
const roundSessions = computed(() => Array.isArray(selectedRound.value?.results?.sessions) ? selectedRound.value.results.sessions : [])
const selectedSession = computed(() => roundSessions.value.find(session => session.id === selectedSessionId.value) || roundSessions.value.at(-1))
const standings = computed(() => {
  const entries = view.value === "drivers" ? props.season.driverStandings : props.season.teamStandings
  return Array.isArray(entries) ? entries : []
})
const selectedEntry = computed(() => standings.value.find(entry => entry.id === selectedEntryId.value) || standings.value[0])
const entryResults = computed(() => {
  const results = view.value === "drivers" ? props.season.driverResults : props.season.teamResults
  const entries = results?.[selectedEntry.value?.id]
  return Array.isArray(entries) ? entries : []
})
const entryStats = computed(() => {
  const entry = selectedEntry.value
  if (!entry) return []
  return [
    { label: "Starts", value: entry.starts ?? 0 },
    { label: "Wins", value: entry.wins ?? 0 },
    { label: "Podiums", value: entry.podiums ?? 0 },
    { label: "Poles", value: entry.poles ?? 0 },
    { label: "Classified finishes", value: entry.classifiedFinishes ?? 0 },
    { label: "DNF / DNS / DSQ / NC", value: `${entry.dnfs ?? 0} / ${entry.dns ?? 0} / ${entry.dsqs ?? 0} / ${entry.unclassified ?? 0}` },
    { label: "Car laps", value: entry.laps ?? 0 },
    { label: "Best lap", value: entry.bestLapMs && entry.bestLapRound
      ? `${formatTime(entry.bestLapMs)} · R${entry.bestLapRound}${entry.bestLapSource === "simulated" ? " (sim.)" : ""}`
      : formatTime(entry.bestLapMs) },
    { label: "Average finish", value: Number.isFinite(entry.averageFinish) ? entry.averageFinish.toFixed(1) : "—" },
    { label: "Penalties", value: `${entry.penaltyCount ?? 0} · ${formatSeconds(entry.penaltySeconds ?? 0)}` },
  ]
})
const recordedPenalties = computed(() => Array.isArray(props.season.penalties) ? props.season.penalties : [])
const penaltyTeams = computed(() => Array.isArray(props.season.teamStandings) ? props.season.teamStandings : [])
const visiblePenalties = computed(() => recordedPenalties.value.filter(incident => {
  return (penaltyRound.value === "all" || incident.roundNumber === penaltyRound.value)
    && (penaltyTeam.value === "all" || incident.entryId === penaltyTeam.value)
}))

const roundDateFormat = new Intl.DateTimeFormat(undefined, { month: "short", day: "numeric", timeZone: "UTC" })

function parseRoundDate(value) {
  if (typeof value !== "string") return null
  const date = new Date(`${value}T00:00:00Z`)
  return Number.isFinite(date.getTime()) ? date : null
}

function formatRoundDates(round) {
  const start = parseRoundDate(round?.date)
  const end = parseRoundDate(round?.endDate)
  if (!start) return round?.date || "—"
  return end && end >= start ? roundDateFormat.formatRange(start, end) : roundDateFormat.format(start)
}

function formatRoundStatus(status) {
  return { complete: "Complete", current: "Current", open: "In progress", upcoming: "Upcoming", pending: "Upcoming" }[status] || "Scheduled"
}

function formatResult(entry, kind) {
  if (["DNF", "DNS", "DSQ", "NC", "NO TIME"].includes(entry.status)) return entry.status
  return formatTime((kind === "race" ? entry.elapsedMs : entry.bestLapMs) ?? entry.bestLapMs ?? entry.elapsedMs)
}

function formatFinish(result) {
  if (Number.isInteger(result?.position)) return formatPlace(result.position)
  return result?.status || "—"
}

function formatPlace(position) {
  return Number.isInteger(position) && position > 0 ? `P${position}` : "—"
}

function formatSeconds(seconds) {
  return `${Math.round(seconds * 100) / 100} s`
}

function formatDecision(incident) {
  const time = Number.isFinite(incident.seconds) && incident.seconds > 0 ? `+${formatSeconds(incident.seconds)}` : null
  if (!incident.outcome || ["time", "time_penalty"].includes(incident.outcome)) return time || "—"
  const outcome = {
    drive_through_converted: "Converted drive-through",
    disqualified: "Disqualified",
    lap_deleted: "Lap deleted",
    warning: "Warning",
  }[incident.outcome] || incident.outcome
  return time ? `${outcome} · ${time}` : outcome
}

function sourceLabel(source) {
  return { live: "Live timing", player: "Player timing", measured: "Measured", rule: "Rule assessment", simulated: "Simulated", legacy: "Previous save" }[source] || source
}

function selectRound(round) {
  selectedRoundNumber.value = round.number
  selectedSessionId.value = null
}

function changeView(nextView) {
  view.value = nextView
  selectedEntryId.value = null
}

function openIncident(incident) {
  changeView("calendar")
  selectedRoundNumber.value = incident.roundNumber
  selectedSessionId.value = incident.sessionId
}

function requestSeason() {
  if (props.season.exists) confirmReplacement.value = true
  else createSeason()
}

function createSeason() {
  confirmReplacement.value = false
  changeView("calendar")
  selectedRoundNumber.value = null
  selectedSessionId.value = null
  penaltyRound.value = "all"
  penaltyTeam.value = "all"
  emit("action", "new", selectedFormat.value)
}

function perform(action) {
  if (action === "advance") {
    changeView("calendar")
    selectedRoundNumber.value = null
    selectedSessionId.value = null
  }
  emit("action", action)
}
</script>

<style scoped>
.ars-season-round-actions {
  display: flex;
  flex-wrap: wrap;
  gap: 0.5rem;
}
.ars-season {
  padding: clamp(1.2rem, 2.6vw, 2rem);
  border: 1px solid var(--ars-line);
  border-left: 3px solid var(--ars-accent);
  border-radius: 0.65rem;
  background: var(--ars-panel);
  margin-block-end: 1rem;
  font-variant-numeric: tabular-nums;
}

.ars-season-header,
.ars-season-next,
.ars-season-tabs,
.ars-season-buttons,
.ars-season-setup fieldset {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 0.65rem 1rem;
}

.ars-season-header,
.ars-season-next { justify-content: space-between; }

.ars-season-header h2 {
  margin: 0;
  color: var(--ars-accent);
  font-size: clamp(1.4rem, 2.3vw, 2rem);
}

.ars-season-meta,
.ars-season-table small,
.ars-season-table thead,
.ars-season-next span,
.ars-season-setup small,
.ars-season-setup summary { color: var(--ars-subtle); }

.ars-season-meta { margin: 0.25rem 0 0; }
.ars-season-message { margin-block: 0.75rem; }
.ars-season-error { color: #ffadac; }

.ars-season-next,
.ars-season-detail {
  margin-block: 1rem;
  padding: 0.8rem;
  border: 1px solid var(--ars-line);
  border-radius: 0.4rem;
}

.ars-season-content {
  display: grid;
  grid-template-columns: minmax(0, 1.15fr) minmax(0, 1fr);
  gap: 1rem;
  align-items: start;
}

.ars-season-content .ars-season-detail { margin-block: 0; }

.ars-season-next :is(span, strong),
.ars-season-table small,
.ars-season-setup small { display: block; }

.ars-season-next span { font-size: 0.86rem; }
.ars-season-detail h3 { margin: 0 0 0.45rem; font-size: 1.05rem; }
.ars-season-tabs { margin-block: 0.6rem; gap: 0.4rem; }

.ars-season-tabs button,
.ars-season-row-button {
  border: 1px solid transparent;
  background: transparent;
  color: inherit;
  cursor: pointer;
  font: inherit;
  text-align: start;
}

.ars-season-tabs button { padding: 0.35rem 0.7rem; border-color: var(--ars-line); border-radius: 0.35rem; }
.ars-season-row-button { padding: 0; font-weight: 650; }
.ars-season-tabs button:is(:focus-visible, :hover, [aria-pressed="true"]) { border-color: var(--ars-accent); }
.ars-season-row-button:is(:hover, :focus-visible) { text-decoration: underline; }
.ars-season-selected :is(.ars-season-row-button, td:first-child), .ars-season-player { color: var(--ars-accent); }

.ars-season-table-wrap { overflow: auto; }
.ars-season-table { width: 100%; border-collapse: collapse; font-size: 0.9rem; }
.ars-season-table :is(th, td) { padding: 0.48rem 0.5rem; border-top: 1px solid var(--ars-line); text-align: start; }
.ars-season-table :is(th, td):last-child { text-align: end; }
.ars-season-table th { font-weight: 550; }
.ars-season-stat-grid {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(6.1rem, 1fr));
  gap: 0.6rem;
  margin-block: 0.75rem;
}
.ars-season-stat-grid dt { color: var(--ars-subtle); font-size: 0.79rem; }
.ars-season-stat-grid dd { margin: 0.16rem 0 0; font-weight: 650; }
.ars-season-filters { display: flex; flex-wrap: wrap; gap: 0.8rem; margin-block: 0.75rem; }
.ars-season-filters label { display: grid; gap: 0.3rem; font-size: 0.86rem; }
.ars-season-filters select {
  max-width: min(24rem, 80vw);
  padding: 0.3rem;
  border: 1px solid var(--ars-line);
  border-radius: 0.35rem;
  background: var(--ars-panel);
  color: inherit;
  font: inherit;
}
.ars-season-setup { margin-block-start: 0.9rem; }
.ars-season-setup summary { cursor: pointer; margin-block-end: 0.6rem; }
.ars-season-setup fieldset { margin: 0 0 0.6rem; padding: 0; border: 0; }
.ars-season-setup legend { padding: 0; margin-block-end: 0.45rem; }
.ars-season-setup label { display: flex; gap: 0.4rem; align-items: baseline; }
.ars-season-setup input { accent-color: var(--ars-accent); }
.ars-season-buttons p { margin: 0; }

@media (max-width: 900px) {
  .ars-season-content { grid-template-columns: minmax(0, 1fr); }
}
</style>
