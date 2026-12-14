<template>
  <section class="ars-series" aria-labelledby="ars-series-title">
    <header class="ars-series-header">
      <div>
        <h2 id="ars-series-title">Racing series</h2>
        <p>Run multiple championships on a shared calendar.</p>
      </div>
      <BngButton accent="outlined" @click="perform('creator')">Open Creator</BngButton>
    </header>

    <p v-if="error || series.message" class="ars-series-message" :class="{ 'ars-series-error': error }" role="status">
      {{ error || series.message }}
    </p>

    <nav v-if="championships.length" class="ars-series-actions" aria-label="Shared calendar views">
      <BngButton :accent="page === 'calendar' ? 'main' : 'outlined'" :aria-pressed="page === 'calendar'"
        @click="page = 'calendar'">Championships</BngButton>
      <BngButton :accent="page === 'career' ? 'main' : 'outlined'" :aria-pressed="page === 'career'"
        @click="openCareer()">Driver career</BngButton>
      <BngButton v-if="series.career?.market" :accent="page === 'market' ? 'main' : 'outlined'" :aria-pressed="page === 'market'"
        @click="page = 'market'">Driver market<template v-if="pendingOffers"> ({{ pendingOffers }})</template></BngButton>
    </nav>
    <DriverCareerPanel v-if="page === 'career' && !showChampionships" :career="series.career" :championships="championships"
      :detail="detail" :can-change="canChange" :preferred-round="preferredRound" @action="perform" />
    <DriverMarketPanel v-if="page === 'market' && series.career?.market" :market="series.career.market"
      :championships="championships" :series-id="detail?.id" :can-change="canChange" @action="perform" />

    <section v-if="showChampionships && championships.length" class="ars-series-card" aria-labelledby="ars-series-calendar-title">
      <div class="ars-series-header">
        <div>
          <h3 id="ars-series-calendar-title">Shared calendar</h3>
          <dl class="ars-series-dates">
            <div><dt>Current date</dt><dd>{{ displayDate(series.date) }}</dd></div>
            <div><dt>Next scheduled date</dt><dd>{{ displayDate(series.nextDate) }}</dd></div>
          </dl>
        </div>
        <BngButton :disabled="!canChange || !series.canAdvance" @click="perform('advance')">Advance calendar</BngButton>
      </div>
      <div class="ars-series-field">
        <span>Default driving series</span>
        <BngDropdown :model-value="series.playerSeriesId || noSeries" :items="playerChoices"
          :disabled="!canChange" aria-label="Default driving series" @update:model-value="choosePlayer" />
      </div>
      <p v-if="pendingPlayerRound">Complete or simulate your due rounds to advance the calendar.</p>
      <details v-if="calendar.length" class="ars-series-details">
        <summary>Upcoming rounds across series</summary>
        <div class="ars-series-table-wrap">
          <table aria-label="Upcoming rounds across series">
            <thead><tr><th scope="col">Date</th><th scope="col">Series</th><th scope="col">Round</th></tr></thead>
            <tbody>
              <tr v-for="round in calendar" :key="round.seriesId + '-' + round.index">
                <td>{{ displayDate(round.date) }}</td>
                <td>{{ round.seriesName || championshipById(round.seriesId)?.name }}</td>
                <td>{{ round.index }} · {{ round.name }}<small v-if="round.playerReserved" class="ars-series-highlight">Your round</small></td>
              </tr>
            </tbody>
          </table>
        </div>
      </details>
    </section>

    <div v-if="showChampionships" class="ars-series-grid">
      <section class="ars-series-card" aria-labelledby="ars-series-list-title">
        <h3 id="ars-series-list-title">Championships</h3>
        <div v-for="item in championships" :key="item.id" class="ars-series-entry">
          <div>
            <strong>{{ item.name }}</strong>
            <small>Season {{ item.season || 1 }} · {{ divisionLabel(item) }}</small>
            <small>{{ item.completedRounds ?? 0 }} / {{ item.roundCount }} rounds</small>
            <small v-if="item.id === series.playerSeriesId" class="ars-series-highlight">Default driving series</small>
            <small v-if="item.canPlayRound" class="ars-series-highlight">Your round is ready</small>
            <small v-if="item.complete">Season complete</small>
            <small v-else-if="item.nextRound?.date || item.nextDate">{{ displayDate(item.nextRound?.date || item.nextDate) }}</small>
          </div>
          <BngButton :accent="detail?.id === item.id ? 'main' : 'outlined'" :aria-pressed="detail?.id === item.id"
            :disabled="busy" @click="perform('view', item.id)">View</BngButton>
        </div>
        <p v-if="!championships.length">Add a championship from a saved Creator setup.</p>
      </section>

      <section class="ars-series-card" aria-labelledby="ars-series-add-title">
        <h3 id="ars-series-add-title">Add a series</h3>
        <p>Set cars, drivers, tracks and race rules in Creator, then select the saved setup here.</p>
        <div v-if="templateChoices.length" class="ars-series-form">
          <div class="ars-series-field">
            <span>Creator setup</span>
            <BngDropdown :model-value="setup.templateId" :items="templateChoices" :disabled="!canChange"
              aria-label="Creator setup" @update:model-value="chooseTemplate" />
          </div>
          <BngInput v-model="setup.name" label="Series name" :maxlength="100" :disabled="!canChange" :show-external-button="false" />
          <div class="ars-series-field">
            <span>Parent series</span>
            <BngDropdown v-model="setup.parentId" :items="parentChoices" :disabled="!canChange"
              aria-label="Parent series" />
          </div>
          <BngInput v-model="setup.startDate" label="First round date (optional)" placeholder="YYYY-MM-DD"
            :maxlength="10" :disabled="!canChange" :show-external-button="false" />
          <BngInput v-model="setup.roundIntervalDays" label="Days between undated rounds" type="number"
            :min="1" :max="365" :disabled="!canChange" :show-external-button="false" />
          <div class="ars-series-actions">
            <BngButton :disabled="!canChange || !setup.templateId || !setup.name.trim()" @click="addSeries">Add series</BngButton>
          </div>
        </div>
      </section>
    </div>

    <section v-if="showChampionships && detail" class="ars-series-card" aria-labelledby="ars-series-detail-title">
      <header class="ars-series-header">
        <div>
          <h3 id="ars-series-detail-title">{{ detail.name }}</h3>
          <p>Season {{ displayedSeason }} · {{ divisionLabel(detail) }}</p>
        </div>
        <div v-if="!viewingArchive && detail.nextRound" class="ars-series-actions">
          <BngButton v-if="detail.canPlayRound || detail.id === series.playerSeriesId" :disabled="!canChange || !series.canOpen"
            @click="perform('open', detail.id)">{{ detail.id === series.selectedId ? 'View open round' : 'Open round' }}</BngButton>
          <BngButton v-if="guestRound && !guestRound.playerConflict" accent="outlined" :disabled="!canChange"
            @click="openCareer(guestRound.index)">Book guest drive</BngButton>
          <BngButton v-if="series.canSimulate" accent="outlined" :disabled="!canChange" @click="perform('simulate', detail.id)">
            Simulate round
          </BngButton>
        </div>
      </header>
      <div v-if="seasonChoices.length > 1" class="ars-series-field">
        <span>Season results</span>
        <BngDropdown :model-value="displayedSeason" :items="seasonChoices" aria-label="Season results"
          :disabled="busy" @update:model-value="chooseSeason" />
      </div>
      <p v-if="!viewingArchive && detail.nextRound">
        Round {{ detail.nextRound.index }} · {{ detail.nextRound.name }} · {{ displayDate(detail.nextRound.date) }}
      </p>
      <p v-if="!viewingArchive && guestRound?.playerConflict">{{ guestRound.playerConflict }}</p>
      <details v-if="detail.canRenew && !viewingArchive" class="ars-series-details">
        <summary>Schedule next season</summary>
        <div class="ars-series-form">
          <BngInput v-model="renewDate" label="Opening date (optional)" placeholder="YYYY-MM-DD"
            :maxlength="10" :disabled="!canChange" :show-external-button="false" />
          <div class="ars-series-actions">
            <BngButton :disabled="!canChange" @click="renewSeason">Schedule season {{ displayedSeason + 1 }}</BngButton>
          </div>
        </div>
      </details>
      <details class="ars-series-details">
        <summary>Edit series name and division</summary>
        <div class="ars-series-form">
          <BngInput v-model="edit.name" label="Series name" :maxlength="100" :disabled="!canChange" :show-external-button="false" />
          <div class="ars-series-field">
            <span>Parent series</span>
            <BngDropdown v-model="edit.parentId" :items="editParentChoices" :disabled="!canChange" aria-label="Parent series" />
          </div>
          <div class="ars-series-actions">
            <BngButton :disabled="!canChange || !edit.name.trim() || !hasChanges" @click="saveSeries">Save changes</BngButton>
          </div>
        </div>
      </details>

      <nav class="ars-series-tabs" :aria-label="detail.name + ' views'">
        <BngButton v-for="tab in tabs" :key="tab.id" :accent="view === tab.id ? 'main' : 'outlined'"
          :aria-pressed="view === tab.id" @click="view = tab.id">{{ tab.label }}</BngButton>
      </nav>
      <div v-if="view === 'calendar'">
        <details v-for="round in detail.rounds" :key="round.index" class="ars-series-details">
          <summary>
            {{ round.index }} · {{ round.name }}
            <small>{{ displayDate(round.date) }} · {{ roundStatus(round) }}</small>
          </summary>
          <p v-if="!round.complete && formatWeather(round.forecast)">Next session forecast · {{ formatWeather(round.forecast) }}</p>
          <ul v-if="round.contracts?.length" class="ars-series-contracts" aria-label="Contracted drivers">
            <li v-for="contract in round.contracts" :key="contract.id">{{ contract.driverName }} · {{ contract.team }}</li>
          </ul>
          <p v-if="!round.sessions?.length">Results appear as sessions finish.</p>
          <div v-if="round.stageOverall?.length" class="ars-series-session ars-series-table-wrap">
            <h4>{{ round.stageOverallComplete ? 'Stage overall' : 'Provisional stage overall' }}</h4>
            <table aria-label="Stage overall classification">
              <thead><tr><th scope="col">Place</th><th scope="col">Crew</th><th scope="col">Total time</th><th scope="col">Points</th></tr></thead>
              <tbody>
                <tr v-for="entry in round.stageOverall" :key="entry.id">
                  <td>{{ entry.position ? `P${entry.position}` : '—' }}</td>
                  <th scope="row">{{ entry.name }}<small>{{ entry.team }}</small></th>
                  <td>{{ entry.elapsedMs ? formatTime(entry.elapsedMs) : entry.status }}</td>
                  <td>{{ entry.points }}</td>
                </tr>
              </tbody>
            </table>
          </div>
          <div v-for="session in round.sessions" :key="session.id" class="ars-series-session">
            <h4>{{ session.label }}</h4>
            <p v-if="session.start">{{ raceStartProcedure(session.start).label }}</p>
            <p v-if="session.kind === 'race' && raceLengthLabel(session)">{{ raceLengthLabel(session) }}</p>
            <p v-if="formatWeather(session.weather)">{{ formatWeather(session.weather) }}</p>
            <div v-if="session.classification?.length" class="ars-series-table-wrap">
              <table :aria-label="session.label + ' classification'">
                <thead><tr><th scope="col">Place</th><th scope="col">Driver or crew</th><th scope="col">Result</th><th scope="col">Points</th></tr></thead>
                <tbody>
                  <tr v-for="entry in session.classification" :key="entry.id">
                    <td>{{ entry.position ? 'P' + entry.position : '—' }}</td>
                    <th scope="row">{{ entry.name }}<small>{{ entry.team }}</small></th>
                    <td>
                      {{ sessionResult(entry, session.kind) }}
                      <small v-if="entry.source === 'simulated'">Simulated</small>
                      <small v-if="entry.penalty || entry.reason">{{ entry.penalty || entry.reason }}</small>
                      <small v-if="entry.penaltyMs > 0">+{{ formatTime(entry.penaltyMs) }}</small>
                      <small v-for="(incident, incidentIndex) in entry.penalties" :key="incidentIndex">
                        {{ incident.label || incident.code }}<template v-if="incident.lap > 0"> · Lap {{ incident.lap }}</template>
                        <template v-if="incident.seconds > 0"> · +{{ incident.seconds }} s</template>
                        <template v-else-if="incident.outcome === 'lap_deleted'"> · Lap deleted</template>
                      </small>
                    </td>
                    <td>{{ entry.points ?? 0 }}</td>
                  </tr>
                </tbody>
              </table>
            </div>
          </div>
        </details>
      </div>
      <div v-else-if="view === 'entries'">
        <div v-if="roster.length" class="ars-series-table-wrap">
          <table :aria-label="detail.name + ' entries'">
            <thead><tr><th scope="col">Car no.</th><th scope="col">Team</th><th scope="col">Drivers</th><th scope="col">Car</th></tr></thead>
            <tbody>
              <tr v-for="entry in roster" :key="entry.id">
                <td>{{ entry.carNumber ?? '—' }}</td>
                <th scope="row">{{ entry.team }}</th>
                <td>{{ driverNames(entry) }}</td>
                <td>{{ entry.model || '—' }}<small v-if="entry.config">{{ entry.config }}</small></td>
              </tr>
            </tbody>
          </table>
        </div>
        <p v-else>No entries to display.</p>
      </div>
      <div v-else>
        <div v-if="standings.length" class="ars-series-table-wrap">
          <table :aria-label="view === 'drivers' ? 'Driver standings' : 'Team standings'">
            <thead><tr><th scope="col">Place</th><th scope="col">{{ view === 'drivers' ? 'Driver' : 'Team' }}</th>
              <th scope="col">Wins</th><th scope="col">Podiums</th><th scope="col">Poles</th>
              <th scope="col">DNFs</th><th scope="col">Best lap</th><th scope="col">Points</th></tr></thead>
            <tbody>
              <tr v-for="(row, index) in standings" :key="row.id">
                <td>{{ row.position ?? index + 1 }}</td>
                <th scope="row" :class="{ 'ars-series-highlight': row.isPlayer }">
                  {{ row.name || row.team }}<small v-if="row.name && row.team && row.name !== row.team">{{ row.team }}</small>
                </th>
                <td>{{ row.wins ?? 0 }}</td>
                <td>{{ row.podiums ?? 0 }}</td>
                <td>{{ row.poles ?? 0 }}</td>
                <td>{{ row.dnf ?? 0 }}</td>
                <td>{{ formatTime(row.fastestLapMs) }}</td>
                <td>{{ row.points ?? 0 }}</td>
              </tr>
            </tbody>
          </table>
        </div>
        <p v-else>Standings appear after the first scoring session.</p>
      </div>
    </section>
  </section>
</template>

<script setup>
import { computed, reactive, ref, watch } from "vue"
import { BngButton, BngDropdown, BngInput } from "@/common/components/base"
import DriverCareerPanel from "./DriverCareerPanel.vue"
import DriverMarketPanel from "./DriverMarketPanel.vue"
import { formatTime } from "./formatTime.js"
import { formatWeather, raceLengthLabel, raceStartProcedure } from "./weekendDisplay.js"

const props = defineProps({
  series: { type: Object, required: true },
  templates: Array,
  busy: Boolean,
  canManage: Boolean,
  error: String,
})
const emit = defineEmits(["action"])
const noSeries = "__none"
const independent = { value: noSeries, label: "Independent series" }
const tabs = [
  { id: "calendar", label: "Round results" },
  { id: "drivers", label: "Driver standings" },
  { id: "teams", label: "Team standings" },
  { id: "entries", label: "Teams and cars" },
]
const setup = reactive({ templateId: "", name: "", parentId: noSeries, startDate: "", roundIntervalDays: 28 })
const edit = reactive({ name: "", parentId: noSeries })
const page = ref("calendar")
const view = ref("calendar")
const preferredRound = ref(null)
const renewDate = ref("")
const list = value => Array.isArray(value) ? value : []
const championships = computed(() => list(props.series.series))
const showChampionships = computed(() => page.value === "calendar" || !championships.value.length)
const pendingOffers = computed(() => list(props.series.career?.market?.offers).filter(offer => offer.status === "pending").length)
const detail = computed(() => props.series.detail)
const canChange = computed(() => props.canManage && !props.busy && props.series.canManage !== false)
const championshipById = id => championships.value.find(item => item.id === id)
const pendingPlayerRound = computed(() => !props.series.canAdvance && list(props.series.pendingPlayerRounds).length > 0)
const displayedSeason = computed(() => detail.value?.viewedSeason || detail.value?.season || 1)
const viewingArchive = computed(() => displayedSeason.value < (detail.value?.season || 1))
const guestRound = computed(() => {
  const next = detail.value?.nextRound
  if (!next || next.playerReserved) return null
  return list(detail.value.contractRounds).find(round => round.index === next.index)
})
const seasonChoices = computed(() => list(detail.value?.seasons).map(number => ({
  value: number,
  label: number === detail.value.season ? `Season ${number} · Current` : `Season ${number}`,
})))
const templates = computed(() => list(props.templates))
const templateChoices = computed(() => templates.value.map(event => ({ value: event.id, label: event.name })))
const seriesChoice = item => ({ value: item.id, label: item.name })
const playerChoices = computed(() => [{ value: noSeries, label: "No default series" }, ...championships.value.map(seriesChoice)])
const parentChoices = computed(() => [independent, ...championships.value.map(seriesChoice)])
const editParentChoices = computed(() => [independent, ...championships.value.filter(canBeParent).map(seriesChoice)])
const hasChanges = computed(() => edit.name.trim() !== detail.value?.name || (edit.parentId === noSeries ? "" : edit.parentId) !== (detail.value?.parentId || ""))
const calendar = computed(() => {
  const rounds = Array.isArray(props.series.calendar) ? props.series.calendar
    : championships.value.flatMap(item => item.nextRound ? [{ ...item.nextRound, seriesId: item.id }] : [])
  return rounds.filter(round => !round.complete && round.date).sort((a, b) => a.date.localeCompare(b.date))
})
const roster = computed(() => list((viewingArchive.value ? null : detail.value?.nextRoster) || detail.value?.roster))
const standings = computed(() => list(view.value === "drivers" ? detail.value?.standings : detail.value?.teamStandings))
const dateFormat = new Intl.DateTimeFormat(undefined, { dateStyle: "medium", timeZone: "UTC" })

watch(templates, events => {
  if (!events.some(event => event.id === setup.templateId)) chooseTemplate(events[0]?.id || "")
}, { immediate: true })
watch(() => [detail.value?.id, detail.value?.name, detail.value?.parentId], ([id, name, parentId], previous) => {
  edit.name = name || ""
  edit.parentId = parentId || noSeries
  if (id !== previous?.[0]) view.value = "calendar"
}, { immediate: true })
watch([() => detail.value?.id, () => detail.value?.season], () => { renewDate.value = "" })

function perform(action, value) {
  if (action === "view") preferredRound.value = null
  emit("action", action, value)
}

function openCareer(round = null) {
  preferredRound.value = round
  page.value = "career"
}

function chooseTemplate(id) {
  const previous = templates.value.find(event => event.id === setup.templateId)
  if (!setup.name.trim() || setup.name === previous?.name) setup.name = templates.value.find(event => event.id === id)?.name || ""
  setup.templateId = id
}

function choosePlayer(id) {
  perform("player", id === noSeries ? "" : id)
}

function chooseSeason(season) {
  perform("viewSeason", { id: detail.value.id, season })
}

function renewSeason() {
  perform("renewSeason", { id: detail.value.id, startDate: renewDate.value.trim() || undefined })
}

function addSeries() {
  const { templateId, name, parentId, startDate, roundIntervalDays } = setup
  perform("add", { templateId, name: name.trim(), parentId: parentId === noSeries ? "" : parentId,
    startDate: startDate.trim() || undefined, roundIntervalDays: Number(roundIntervalDays) || undefined })
}

function saveSeries() {
  perform("edit", { id: detail.value.id, name: edit.name.trim(), parentId: edit.parentId === noSeries ? "" : edit.parentId })
}

function canBeParent(item) {
  let parent = item
  for (let i = 0; parent && i <= championships.value.length; i++) {
    if (parent.id === detail.value?.id) return false
    parent = championshipById(parent.parentId)
  }
  return !parent
}

function divisionLabel(item) {
  const parentName = championshipById(item.parentId)?.name
  return parentName ? `Division ${item.division} · Under ${parentName}` : "Division 1"
}

function displayDate(value) {
  if (typeof value !== "string") return "—"
  const date = new Date(`${value}T00:00:00Z`)
  return Number.isFinite(date.getTime()) ? dateFormat.format(date) : "—"
}

function sessionResult(entry, kind) {
  if (["DNF", "DNS", "DSQ", "NC", "NO TIME"].includes(entry.status)) return entry.status
  return formatTime((kind === "race" ? entry.elapsedMs : entry.bestLapMs) ?? entry.bestLapMs ?? entry.elapsedMs)
}

function roundStatus(round) {
  if (round.complete) return "Complete"
  if (round.sessions?.length) return "In progress"
  if (round.date === props.series.date) return "Due"
  return "Scheduled"
}

function driverNames(entry) {
  if (detail.value?.hasSecondSeat === false || entry.driver1 === entry.driver2) return entry.driver1 || "—"
  return [entry.driver1, entry.driver2].filter(Boolean).join(" / ") || "—"
}
</script>

<style scoped>
.ars-series { display: grid; gap: 1rem; }
.ars-series-header, .ars-series-entry, .ars-series-actions, .ars-series-tabs {
  display: flex; align-items: flex-start; flex-wrap: wrap; gap: 0.65rem;
}
.ars-series-header, .ars-series-entry { justify-content: space-between; }
.ars-series h2, .ars-series h3, .ars-series h4, .ars-series p { margin: 0; }
.ars-series p, .ars-series small, .ars-series dt { color: var(--ars-subtle); }
.ars-series :is(h2, h3) + p { margin-top: 0.35rem; }
.ars-series small { display: block; }
.ars-series-message { padding: 0.65rem 0.8rem; border: 1px solid var(--ars-line); border-radius: 0.5rem; }
.ars-series .ars-series-error { color: #ffada6; }
.ars-series-grid, .ars-series-form { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 1rem; }
.ars-series-card {
  min-width: 0; display: grid; align-content: start; gap: 0.75rem; padding: 1rem;
  background: var(--ars-panel); border: 1px solid var(--ars-line); border-radius: 0.65rem;
}
.ars-series-entry, .ars-series-details { padding: 0.65rem 0; border-top: 1px solid var(--ars-line); }
.ars-series-entry { align-items: center; }
.ars-series-dates { display: flex; flex-wrap: wrap; gap: 0.65rem 2rem; margin: 0.65rem 0 0; }
.ars-series-dates dd { margin: 0; font-weight: 700; color: var(--ars-accent); }
.ars-series-field { display: grid; gap: 0.35rem; max-width: 100%; align-content: start; }
.ars-series-card > .ars-series-field { max-width: min(100%, 24rem); }
.ars-series-form > .ars-series-actions { align-self: end; }
.ars-series-tabs { border-top: 1px solid var(--ars-line); padding-top: 0.75rem; }
.ars-series .ars-series-highlight { color: var(--ars-accent); }
.ars-series-details summary { cursor: pointer; font-weight: 600; }
.ars-series-details summary small { display: inline; margin-inline-start: 0.5rem; font-weight: 400; }
.ars-series-details[open] > :not(summary) { margin-top: 0.75rem; }
.ars-series-contracts { margin: 0; padding-inline-start: 1.25rem; }
.ars-series-session { display: grid; gap: 0.5rem; }
.ars-series-table-wrap { overflow-x: auto; }
.ars-series table { width: 100%; border-collapse: collapse; }
.ars-series :is(th, td) { padding: 0.4rem; border-top: 1px solid var(--ars-line); text-align: start; }
.ars-series th[scope="row"] { font-weight: 600; }
@media (max-width: 1050px) { .ars-series-grid { grid-template-columns: minmax(0, 1fr); } }
@media (max-width: 650px) { .ars-series-form { grid-template-columns: minmax(0, 1fr); } }
</style>
