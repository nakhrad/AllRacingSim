<template>
  <main ref="paddock" class="ars-paddock" :class="{ 'ars-compact': compact }" v-bng-on-ui-nav:back="compact ? null : handleBack">
    <div class="ars-shell">
      <header class="ars-header">
        <div>
          <h1>AllRacingSim</h1>
          <small v-if="!compact && state?.modVersion">Version {{ state.modVersion }}</small>
        </div>
        <BngButton v-if="!compact" accent="outlined" @click="handleBack">Back</BngButton>
      </header>

      <nav v-if="!compact && state" class="ars-navigation" aria-label="AllRacingSim modes">
        <BngButton v-for="destination in destinations" :key="destination.id"
          :accent="page === destination.id ? 'main' : 'outlined'" :aria-pressed="page === destination.id"
          @click="openPage(destination.id)">{{ destination.label }}</BngButton>
      </nav>

      <div v-if="!state" class="ars-load-status" role="status">
        <p>{{ error || 'Loading your racing profile…' }}</p>
        <BngButton v-if="error" :disabled="busy" @click="refresh">Retry</BngButton>
      </div>

      <SeasonPanel v-if="!compact && page === 'championship' && season" :season="season" :busy="busy" :can-manage="canStart"
        :ready-session="weekend?.seasonRound && weekend.canStart ? weekend.current : null"
        :error="requestedSession === 'season' ? error : ''" @action="runSeasonAction" />

      <SeriesPanel v-if="!compact && page === 'series' && series" :series="series" :templates="creator?.events"
        :busy="busy" :can-manage="canStart" :error="requestedSession === 'series' ? error : ''" @action="runSeriesAction" />

      <CreatorPanel v-if="!compact && creator" v-show="page === 'creator'" :creator="creator" :content="creatorContent"
        :busy="busy" :can-manage="canManageCreator" :can-advance="canAdvanceCreator"
        :editor-request="creatorEditorRequest" :saved-event-id="creatorSavedEventId" :vehicle-pick="creatorVehiclePick"
        :error="requestedSession === 'creator' ? error : ''"
        @action="runCreatorAction" @content="requestCreatorContent" />

      <div v-if="compact && (creator?.tracks?.canCapture || creator?.tracks?.authoring) && !running" class="ars-track-capture">
        <BngButton accent="outlined" :aria-expanded="showCapture" @click="showCapture = !showCapture">Track layouts</BngButton>
        <CreatorTracks v-if="showCapture" compact :tracks="creator.tracks" :busy="busy" :can-manage="canManageCreator"
          :message="creator.message" :error="requestedSession === 'creator' ? error : ''" @action="runCreatorAction" />
      </div>

      <div v-if="showWeekend">
        <WeekendPanel :weekend="weekend" :practice="practice" :compact="compact" :busy="busy"
          :can-manage="canManageWeekend" :error="requestedSession === 'weekend' ? error : ''" @action="runWeekendAction" />
      </div>

      <div v-if="state && (compact ? !showWeekend && !showCapture : page === 'events')" class="ars-panels">
        <div class="ars-events">
          <section v-for="session in visibleSessions" :key="session.id" class="ars-event"
            :aria-labelledby="`ars-event-${session.id}`">
            <div class="ars-event-details">
              <h2 :id="`ars-event-${session.id}`">{{ session.label }}</h2>
              <p class="ars-layout">{{ session.event.track }}<template v-if="session.event.layout"> · {{ session.event.layout }}</template></p>
            </div>

            <dl class="ars-specs">
              <div>
                <dt>Car</dt>
                <dd>{{ session.event.car }}</dd>
              </div>
              <div v-if="session.event.laps">
                <dt>Laps</dt>
                <dd>{{ session.event.laps }}</dd>
              </div>
              <div v-if="session.event.opponents">
                <dt>Opponents</dt>
                <dd>{{ session.event.opponents }}</dd>
              </div>
            </dl>

            <footer class="ars-event-footer">
              <p v-if="currentSession === session.id" class="ars-status"
                :class="{ 'ars-status-error': error || state?.status === 'error' }" role="status">
                {{ error || state?.message || 'Loading your racing profile…' }}
              </p>
              <p v-else class="ars-status">{{ session.description }}</p>
              <BngButton v-if="!compact" :disabled="!canStart" @click="startSession(session)">
                {{ startLabel(session) }}
              </BngButton>
            </footer>
          </section>
        </div>

        <div class="ars-readouts">
          <section v-if="showPractice" class="ars-results">
            <PracticeReadout :practice="practice" />
          </section>

          <RaceResults v-if="state?.rivals && (!compact || currentSession === 'rivals')"
            class="ars-results" title="Timed Rivals results" :results="state.rivals" />
          <RaceResults v-if="state?.clubRace && (!compact || currentSession === 'clubRace')"
            class="ars-results" title="GT Club Race results" :results="state.clubRace" />

          <section v-if="!compact || currentSession === 'timeTrial'" class="ars-results" aria-labelledby="ars-results-title">
            <h2 id="ars-results-title">Time Trial results</h2>
            <dl class="ars-results-summary">
              <div>
                <dt>Personal best</dt>
                <dd class="ars-best">{{ formatTime(state?.bestMs) }}</dd>
              </div>
              <div>
                <dt>Completed</dt>
                <dd>{{ state?.resultCount ?? '—' }}</dd>
              </div>
            </dl>
            <table v-if="recent.length" class="ars-history" aria-label="Recent results">
              <thead><tr><th scope="col">Date</th><th scope="col">Time</th></tr></thead>
              <tbody>
                <tr v-for="(result, index) in recent" :key="index">
                  <td>{{ formatDate(result.completedAt) }}</td>
                  <td>{{ formatTime(result.elapsedMs) }}</td>
                </tr>
              </tbody>
            </table>
            <p v-else-if="state" class="ars-empty">Complete a time trial to record your first time.</p>
          </section>
        </div>
      </div>
    </div>
  </main>
</template>

<script setup>
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from "vue"
import { useBridge } from "@/bridge"
import { runRaw, serialize } from "@/bridge/libs/Lua.js"
import { BngButton } from "@/common/components/base"
import { vBngOnUiNav } from "@/common/directives"
import CreatorPanel from "./CreatorPanel.vue"
import CreatorTracks from "./CreatorTracks.vue"
import PracticeReadout from "./PracticeReadout.vue"
import RaceResults from "./RaceResults.vue"
import SeasonPanel from "./SeasonPanel.vue"
import SeriesPanel from "./SeriesPanel.vue"
import WeekendPanel from "./WeekendPanel.vue"
import { formatDate, formatTime } from "./formatTime.js"
import { clearVehiclePickerDraft, getVehiclePickerDraft } from "./creatorVehicleSelection.js"

const props = defineProps({ compact: Boolean, initialPage: String })
const { lua, events } = useBridge()
const stateEvent = "AllRacingSimState"
const practiceEvent = "AllRacingSimPracticeState"
const weekendEvent = "AllRacingSimWeekendState"
const seasonEvent = "AllRacingSimSeasonState"
const state = ref(null)
const practice = ref(null)
const weekend = ref(null)
const season = ref(null)
const paddock = ref(null)
const page = ref(props.initialPage || "championship")
const busy = ref(false)
const error = ref("")
const requestedSession = ref(null)
const showCapture = ref(false)
const creatorEditorRequest = ref(null)
const creatorSavedEventId = ref(null)
const creatorVehiclePick = ref(null)
const creatorContent = ref({ models: [], configs: Object.create(null) })
const contentRequests = new Set()
const recent = computed(() => Array.isArray(state.value?.recent) ? state.value.recent : [])
const launching = computed(() => state.value?.status === "launching")
const running = computed(() => state.value?.session === "weekend" ? Boolean(weekend.value?.active) : state.value?.status === "running")
const canStart = computed(() => state.value && !busy.value && !launching.value && !running.value)
const canManageWeekend = computed(() => Boolean(state.value && !busy.value && (state.value.session === "weekend" || canStart.value)))
const creator = computed(() => state.value?.creator)
const series = computed(() => state.value?.series)
const canManageCreator = computed(() => Boolean(state.value && !launching.value && !running.value && creator.value?.canManage !== false))
const canAdvanceCreator = computed(() => creator.value?.progress?.canAdvance === true)
const authoringHere = computed(() => {
  const tracks = creator.value?.tracks
  return Boolean(tracks?.canCapture && tracks.authoring && !tracks.authoring.loading && tracks.authoring.level === tracks.currentLevel)
})
const currentSession = computed(() => {
  if (error.value || state.value?.status === "error") {
    return requestedSession.value || state.value?.session || "timeTrial"
  }
  return state.value?.session || "timeTrial"
})
const showPractice = computed(() => currentSession.value === "practice" && practice.value !== null)
const showWeekend = computed(() => weekend.value && (props.compact
  ? currentSession.value === "weekend" || weekend.value.active
  : page.value === "weekend"))
const destinations = computed(() => [
  { id: "championship", label: "Championship" },
  { id: "series", label: "Series" },
  { id: "weekend", label: weekend.value?.seriesRound ? "Series weekend" : weekend.value?.creatorRound ? "Event weekend"
    : season.value?.selected ? "Round weekend" : "Standalone weekend" },
  { id: "events", label: "Single events" },
  { id: "creator", label: "Creator" },
])
const visibleSessions = computed(() => {
  const sessions = [
    {
      id: "timeTrial",
      label: "GT Time Trial",
      event: state.value?.event || { track: "Hirochi Raceway", car: "Civetta Scintilla Race (Sequential)" },
      description: "Set a personal best over one timed lap.",
      start: "Start time trial",
      operation: "startSession",
    },
  ]
  if (state.value?.practiceEvent) {
    sessions.push({
      id: "practice",
      label: "GT Practice",
      event: state.value.practiceEvent,
      description: "Manage tire wear and stop in the pit box for fresh tires.",
      start: "Start practice",
      operation: "startPractice",
    })
  }
  if (state.value?.rivalsEvent) {
    sessions.push({
      id: "rivals",
      label: "Timed Rivals",
      event: state.value.rivalsEvent,
      description: "Drive solo and compare your time with simulated rivals.",
      start: "Start timed rivals",
      operation: "startRivals",
    })
  }
  if (state.value?.clubRaceEvent) {
    sessions.push({
      id: "clubRace",
      label: "GT Club Race",
      event: state.value.clubRaceEvent,
      description: "Race a live AI grid in matching stock Scintillas.",
      start: "Start club race",
      operation: "startClubRace",
    })
  }
  return props.compact ? sessions.filter(session => session.id === currentSession.value) : sessions
})

function startLabel(session) {
  if (currentSession.value === session.id) {
    if (launching.value) return "Starting…"
    if (running.value) return "Session in progress"
  }
  return session.start
}

function receiveState(payload) {
  if (!payload || typeof payload.status !== "string") return false
  if (!state.value && !props.compact && !props.initialPage) {
    if (getVehiclePickerDraft()) page.value = "creator"
    else if (payload.series?.series?.length) page.value = "series"
    else if (payload.creator?.selectedId) page.value = "creator"
  }
  state.value = payload
  practice.value = payload.practice ?? null
  weekend.value = payload.weekend ?? null
  season.value = payload.season ?? null
  error.value = ""
  return true
}

function receivePractice(payload) {
  practice.value = payload ?? null
}

function receiveWeekend(payload) {
  if (payload && typeof payload.exists === "boolean") weekend.value = payload
}

function receiveSeason(payload) {
  if (payload && typeof payload.exists === "boolean") season.value = payload
}

async function callCareer(request, failureMessage) {
  if (busy.value) return
  busy.value = true
  error.value = ""
  let timeout
  try {
    const payload = await Promise.race([
      request(),
      new Promise(resolve => { timeout = setTimeout(() => resolve(null), 5000) }),
    ])
    if (!receiveState(payload)) error.value = failureMessage
    else return payload
  } catch (exception) {
    error.value = failureMessage
    console.error("AllRacingSim game bridge request failed", exception)
  } finally {
    clearTimeout(timeout)
    busy.value = false
  }
}

function refresh() {
  return callCareer(async () => {
    await lua.extensions.load("allRacingSim")
    if (!props.compact && getVehiclePickerDraft()) {
      creatorVehiclePick.value = await runRaw("extensions.allRacingSim.consumeCreatorVehiclePick()")
    }
    return runRaw("extensions.allRacingSim and extensions.allRacingSim.getState()")
  }, "Could not load your racing profile.")
}

function startSession(session) {
  if (!canStart.value) return
  requestedSession.value = session.id
  return callCareer(
    () => runRaw(`extensions.allRacingSim and extensions.allRacingSim.${session.operation}()`),
    "The game did not confirm the session start.",
  )
}

function runWeekendAction(action, format) {
  let expression
  switch (action) {
    case "new":
      if (format === "full") expression = "newWeekend('full')"
      if (format === "short") expression = "newWeekend('short')"
      break
    case "start": expression = "startWeekendSession()"; break
    case "retire": expression = "retireWeekendSession()"; break
    case "finish": expression = "finishWeekendCooldown()"; break
    case "recovery": expression = "requestWeekendRecovery()"; break
    case "watch":
      if (Number.isSafeInteger(format) && format >= 0) expression = `watchWeekendCar(${format})`
      break
    case "autoReturn": expression = "toggleWeekendAutoReturn()"; break
    case "autoRecovery":
      if (typeof format === "boolean") expression = format ? "setAutoRecovery(true)" : "setAutoRecovery(false)"
      break
    case "skip": expression = "skipWeekendSession()"; break
  }
  if (!expression || busy.value) return
  requestedSession.value = "weekend"
  return callCareer(
    () => runRaw(`extensions.allRacingSim and extensions.allRacingSim.${expression}`),
    "The game did not confirm the weekend action.",
  )
}

function openPage(destination) {
  page.value = destination
  nextTick(() => {
    if (paddock.value) paddock.value.scrollTop = 0
  })
}

watch(page, destination => {
  if (destination === "creator") {
    requestCreatorContent()
    requestCreatorContent("scintilla")
  }
})

watch(running, active => {
  if (active) showCapture.value = false
})

watch(authoringHere, active => {
  if (props.compact && active && !running.value) showCapture.value = true
})

async function requestCreatorContent(model) {
  const key = model || ""
  if ((model && !/^[a-zA-Z0-9_.-]+$/.test(model)) || contentRequests.has(key)) return
  if (model ? Object.hasOwn(creatorContent.value.configs, key) : creatorContent.value.models.length) return
  contentRequests.add(key)
  try {
    const payload = await runRaw(`extensions.allRacingSim.getCreatorContent(${model ? serialize(model) : ""})`)
    if (Array.isArray(payload?.models) && payload.models.length) creatorContent.value.models = payload.models
    if (model) creatorContent.value.configs[key] = Array.isArray(payload?.configs) ? payload.configs : []
  } catch (exception) {
    console.error("AllRacingSim could not read installed vehicles", exception)
  } finally {
    contentRequests.delete(key)
  }
}

async function runCreatorAction(action, value) {
  let method, argument
  switch (action) {
    case "save": method = "saveCreatorEvent"; argument = JSON.stringify(value); break
    case "addSeries": method = "addSeries"; argument = JSON.stringify({ definition: value }); break
    case "open": method = "openCreatorEvent"; argument = value; break
    case "edit": method = "openCreatorEvent"; argument = value.id; break
    case "advance": method = "advanceCreatorRound"; break
    case "refreshTracks": method = "refreshCreatorTracks"; break
    case "openVehiclePicker": method = "openCreatorVehiclePicker"; argument = value; break
    case "openMap": method = "openCreatorMap"; argument = JSON.stringify(value); break
    case "previewLayout": method = "previewCreatorLayout"; argument = value == null ? undefined : JSON.stringify(value); break
    case "endAuthoring": method = "endCreatorAuthoring"; break
    case "capturePose": method = "captureCreatorPose"; argument = value; break
    case "saveTrack": method = "saveCreatorTrack"; argument = JSON.stringify(value); break
    case "exportTrack": method = "exportCreatorTrack"; argument = value; break
  }
  if (!method || busy.value) return
  const existingEvents = action === "save" && !value.id
    ? new Set((Array.isArray(creator.value?.events) ? creator.value.events : []).map(event => event.id)) : null
  requestedSession.value = "creator"
  const response = await callCareer(
    () => runRaw(`extensions.allRacingSim.${method}(${argument === undefined ? "" : serialize(argument)})`),
    "The game did not confirm the creator action.",
  )
  if (action === "addSeries" && response) {
    if (response.actionSucceeded) openPage("series")
    else error.value = response.series?.message || "Could not add the series."
  }
  if (action === "openVehiclePicker" && !response?.actionSucceeded) clearVehiclePickerDraft()
  if (response?.actionSucceeded && (action === "open" || action === "advance")) openPage("weekend")
  if (response?.actionSucceeded && action === "endAuthoring") showCapture.value = false
  if (response?.actionSucceeded && action === "edit") {
    creatorEditorRequest.value = { ...value }
    openPage("creator")
  }
  if (response && action === "save") {
    if (response.actionSucceeded && existingEvents && Array.isArray(response.creator?.events)) {
      creatorSavedEventId.value = response.creator.events.find(event => !existingEvents.has(event.id))?.id
    }
    openPage("creator")
  }
}

async function runSeriesAction(action, value) {
  if (action === "creator") return openPage("creator")
  let method, argument
  switch (action) {
    case "add": method = "addSeries"; argument = JSON.stringify(value); break
    case "edit": method = "editSeries"; argument = JSON.stringify(value); break
    case "contract": method = "signSeriesContract"; argument = JSON.stringify(value); break
    case "releaseDriver": method = "releaseSeriesDriver"; argument = JSON.stringify(value); break
    case "respondMarketOffer": method = "respondSeriesMarketOffer"; argument = JSON.stringify(value); break
    case "approachMarketTeam": method = "approachSeriesMarketTeam"; argument = JSON.stringify(value); break
    case "setMarketGoals": method = "setSeriesMarketGoals"; argument = JSON.stringify(value); break
    case "setMarketEnabled": method = "setSeriesMarketEnabled"; argument = JSON.stringify({ enabled: value }); break
    case "renewSeason": method = "renewSeriesSeason"; argument = JSON.stringify(value); break
    case "viewSeason": method = "viewSeriesSeason"; argument = JSON.stringify(value); break
    case "player": method = "setPlayerSeries"; argument = value; break
    case "view": method = "viewSeries"; argument = value; break
    case "advance": method = "advanceSeriesCalendar"; break
    case "simulate": method = "simulateSeriesRound"; argument = value; break
    case "open": method = "openSeriesRound"; argument = value; break
  }
  if (!method || busy.value) return
  requestedSession.value = "series"
  const response = await callCareer(
    () => runRaw(`extensions.allRacingSim.${method}(${argument === undefined ? "" : serialize(argument)})`),
    "The game did not confirm the series action.",
  )
  if (action === "open" && response?.actionSucceeded) openPage("weekend")
}

async function runSeasonAction(action, format) {
  if (action === "viewRound") return openPage("weekend")

  let expression
  switch (action) {
    case "new":
      if (format === "full") expression = "newSeason('full')"
      if (format === "short") expression = "newSeason('short')"
      break
    case "open": expression = "openSeasonRound()"; break
    case "advance": expression = "advanceSeasonRound()"; break
    case "standalone": expression = "openStandaloneWeekend()"; break
  }
  if (!expression || busy.value) return
  requestedSession.value = "season"
  const response = await callCareer(
    () => runRaw(`extensions.allRacingSim and extensions.allRacingSim.${expression}`),
    "The game did not confirm the championship action.",
  )
  if (response?.actionSucceeded) openPage("weekend")
}

function handleBack() {
  if (!props.compact) lua.extensions.ui_router.back()
}

onMounted(() => {
  events.on(stateEvent, receiveState)
  events.on(practiceEvent, receivePractice)
  events.on(weekendEvent, receiveWeekend)
  events.on(seasonEvent, receiveSeason)
  refresh()
})
onUnmounted(() => {
  events.off(stateEvent, receiveState)
  events.off(practiceEvent, receivePractice)
  events.off(weekendEvent, receiveWeekend)
  events.off(seasonEvent, receiveSeason)
})
</script>

<style scoped>
.ars-paddock {
  --ars-ink: #f2f5f4;
  --ars-subtle: #b1c0c3;
  --ars-line: #344449;
  --ars-accent: #9febcb;
  --ars-panel: #17262a;
  box-sizing: border-box;
  min-height: 100%;
  min-height: 100dvh;
  max-height: 100dvh;
  padding: clamp(1.5rem, 6vw, 6rem);
  overflow: auto;
  background: radial-gradient(ellipse at 15% 0%, #28453f, transparent 58%), #101b21;
  color: var(--ars-ink);
  pointer-events: auto;
}

.ars-shell {
  width: min(100%, 66rem);
  margin-inline: auto;
}

.ars-header {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 1rem;
  padding-bottom: 1rem;
  border-bottom: 1px solid var(--ars-line);
  margin-bottom: 1.5rem;
}

.ars-header h1 {
  margin: 0;
  font-size: 1.25rem;
  letter-spacing: 0.02em;
}

.ars-header small { color: var(--ars-subtle); }

.ars-navigation {
  display: flex;
  flex-wrap: wrap;
  gap: 0.5rem;
  margin-block-end: 1rem;
}

.ars-load-status p { margin: 0 0 0.7rem; }

.ars-track-capture { display: grid; gap: 0.7rem; justify-items: start; margin-bottom: 1rem; }
.ars-track-capture section { justify-self: stretch; }

.ars-panels {
  display: grid;
  grid-template-columns: minmax(0, 5fr) minmax(0, 4fr);
  gap: 1rem;
  align-items: start;
}

.ars-events,
.ars-readouts {
  display: grid;
  gap: 1rem;
}

.ars-events {
  grid-template-columns: repeat(2, minmax(0, 1fr));
}

.ars-event,
.ars-results {
  padding: clamp(1.2rem, 2.6vw, 2.25rem);
  border: 1px solid var(--ars-line);
  border-radius: 0.65rem;
  background: var(--ars-panel);
}

.ars-event {
  display: flex;
  min-width: 0;
  flex-direction: column;
  border-left: 3px solid var(--ars-accent);
}

.ars-event h2 {
  margin: 0;
  color: var(--ars-accent);
  font-size: clamp(1.3rem, 2.2vw, 1.9rem);
  line-height: 1.05;
  letter-spacing: -0.035em;
}

.ars-layout {
  margin: 0.5rem 0 0;
  color: var(--ars-subtle);
}

.ars-specs,
.ars-results-summary {
  display: flex;
  flex-wrap: wrap;
  align-items: baseline;
  gap: 0.75rem 2rem;
  margin: 1.3rem 0;
}

.ars-specs dt,
.ars-results-summary dt {
  color: var(--ars-subtle);
  font-size: 0.85rem;
}

.ars-specs dd,
.ars-results-summary dd {
  margin: 0.2rem 0 0;
  font-weight: 650;
}

.ars-event-footer {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 0.6rem 1rem;
  margin-top: auto;
  padding-top: 0.9rem;
  border-top: 1px solid var(--ars-line);
}

.ars-status,
.ars-empty {
  margin: 0;
  color: var(--ars-subtle);
  line-height: 1.45;
}

.ars-status {
  flex: 1 1 11rem;
}

.ars-status-error {
  color: #ffc6ae;
}

.ars-results h2 {
  margin: 0;
  font-size: 1.14rem;
}

.ars-results-summary dd {
  font-size: 1.35rem;
  font-variant-numeric: tabular-nums;
}

.ars-results-summary .ars-best {
  color: var(--ars-accent);
  font-size: 1.65rem;
}

.ars-history {
  width: 100%;
  border-collapse: collapse;
  font-size: 0.9rem;
  font-variant-numeric: tabular-nums;
}

.ars-history th,
.ars-history td {
  padding: 0.55rem 0;
  border-top: 1px solid var(--ars-line);
  text-align: left;
}

.ars-history th {
  color: var(--ars-subtle);
  font-weight: 550;
}

.ars-history :is(th, td):last-child {
  text-align: right;
}

.ars-compact {
  min-height: 0;
  max-height: 100%;
  padding: 1rem;
  background: transparent;
}

.ars-compact .ars-panels,
.ars-compact .ars-events {
  grid-template-columns: minmax(0, 1fr);
}

.ars-compact .ars-event,
.ars-compact .ars-results {
  min-height: 0;
  padding: 1rem;
}

.ars-compact .ars-event h2 {
  font-size: 1.45rem;
}

@media (max-width: 52rem) {
  .ars-panels {
    grid-template-columns: minmax(0, 1fr);
  }
}

@media (max-width: 32rem) {
  .ars-events {
    grid-template-columns: minmax(0, 1fr);
  }
}
</style>
