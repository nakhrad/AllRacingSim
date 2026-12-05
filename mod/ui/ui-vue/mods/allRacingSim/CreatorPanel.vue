<template>
  <section class="ars-creator" aria-labelledby="ars-creator-title">
    <header class="ars-creator-header">
      <div>
        <h2 id="ars-creator-title">Event creator</h2>
        <p>Build a single race meeting or a multi-round tournament.</p>
      </div>
      <nav aria-label="Event creator views" class="ars-creator-tabs">
        <BngButton v-for="tab in tabs" :key="tab.id" :accent="view === tab.id ? 'main' : 'outlined'"
          :aria-pressed="view === tab.id" @click="view = tab.id">{{ tab.label }}</BngButton>
      </nav>
    </header>

    <p v-if="error || creator.message" class="ars-creator-message" :class="{ 'ars-creator-error': error }" role="status">
      {{ error || creator.message }}
    </p>

    <template v-if="view === 'events'">
      <section v-if="events.length" class="ars-creator-card" aria-label="Saved events">
        <h3>Saved events</h3>
        <div v-for="event in events" :key="event.id" class="ars-creator-item">
          <div>
            <strong>{{ event.name }}</strong>
            <small>{{ event.kind === 'tournament' ? `Round ${event.roundIndex} of ${event.roundCount}` : 'Single event' }}<template v-if="event.complete"> · Complete</template></small>
          </div>
          <div class="ars-creator-actions">
            <BngButton accent="outlined" :disabled="busy || !canManage" @click="emit('action', 'open', event.id)">
              {{ event.complete ? 'View results' : 'Open event' }}
            </BngButton>
            <BngButton accent="outlined" :disabled="busy || !canManage" @click="editSaved(event)">
              {{ event.canEdit ? 'Edit' : 'Edit a copy' }}
            </BngButton>
            <BngButton v-if="event.id === creator.selectedId && canAdvance" :disabled="busy || !canManage"
              @click="emit('action', 'advance')">Advance round</BngButton>
          </div>
        </div>
        <div v-if="standings.length" class="ars-creator-standings">
          <h4>{{ creator.selected?.name || 'Tournament' }} standings</h4>
          <table>
            <thead><tr><th scope="col">Place</th><th scope="col">Entry</th><th scope="col">Wins</th><th scope="col">Laps</th><th scope="col">Points</th></tr></thead>
            <tbody>
              <tr v-for="(row, index) in standings" :key="row.id ?? index">
                <td>{{ row.position ?? index + 1 }}</td>
                <th scope="row">{{ row.name || row.team }}<small v-if="row.name && row.team && row.name !== row.team">{{ row.team }}</small></th>
                <td>{{ row.wins ?? 0 }}</td>
                <td>{{ row.laps ?? 0 }}</td>
                <td>{{ row.points ?? 0 }}</td>
              </tr>
            </tbody>
          </table>
        </div>
        <section v-if="calendar.length > 1" class="ars-creator-results" aria-label="Tournament calendar">
          <h4>Tournament calendar</h4>
          <details v-for="round in calendar" :key="round.index">
            <summary>{{ round.index }} · {{ round.name }} <small>{{ round.date }}{{ round.complete ? ' · Complete' : '' }}</small></summary>
            <p v-if="!round.sessions?.length" class="ars-creator-note">Results become available as sessions finish.</p>
            <div v-for="session in round.sessions" :key="session.id" class="ars-creator-results-session">
              <strong>{{ session.label }}</strong>
              <small v-if="session.start">{{ raceStartProcedure(session.start, session.formationLaps).label }}</small>
              <small v-if="formatWeather(session.weather)">{{ formatWeather(session.weather) }}</small>
              <dl>
                <div v-for="row in session.classification" :key="row.id">
                  <dt>{{ row.position ? `P${row.position}` : row.status }} · {{ row.name }}</dt>
                  <dd>{{ row.points ?? 0 }} pts</dd>
                </div>
              </dl>
            </div>
          </details>
        </section>
      </section>

      <div v-if="draft" class="ars-creator-form">
        <section class="ars-creator-card">
          <div class="ars-creator-section-head">
            <h3>{{ draft.id ? 'Edit event' : 'Event setup' }}</h3>
            <BngButton v-if="draft.id" accent="outlined" :disabled="busy || !canManage" @click="newEvent">New event</BngButton>
          </div>
          <div class="ars-creator-fields">
            <div class="ars-creator-field">
              <span>Discipline</span>
              <BngDropdown :model-value="presetFamily" :items="presetFamilies" :disabled="busy"
                aria-label="Discipline" @update:model-value="changePresetFamily" />
            </div>
            <div class="ars-creator-field">
              <span>Rules preset</span>
              <BngDropdown :model-value="presetId" :items="presetChoices" :disabled="busy"
                aria-label="Rules preset" @update:model-value="loadPreset" />
            </div>
            <div class="ars-creator-field">
              <span>Event type</span>
              <BngDropdown v-model="draft.kind" :items="eventKinds" :disabled="busy" aria-label="Event type" />
            </div>
            <BngInput v-model="draft.name" class="ars-creator-wide" label="Name" :maxlength="100" required :show-external-button="false" />
          </div>
          <p v-if="activePreset?.summary">{{ activePreset.summary }}</p>
          <p v-if="presetScope" class="ars-creator-note">{{ presetScope }}</p>
          <a v-if="presetSource" :href="presetSource" target="_blank" rel="noopener noreferrer">Sporting regulations</a>
        </section>

        <section class="ars-creator-card">
          <div class="ars-creator-section-head">
            <h3>{{ draft.kind === 'tournament' ? 'Calendar' : 'Venue' }}</h3>
            <BngButton v-if="draft.kind === 'tournament'" accent="outlined" :disabled="draft.rounds.length >= 20"
              @click="addRound">Add round</BngButton>
          </div>
          <fieldset v-for="(round, index) in visibleRounds" :key="index">
            <legend>{{ draft.kind === 'tournament' ? `Round ${index + 1}` : 'Event venue' }}</legend>
            <div class="ars-creator-fields">
              <BngInput v-model="round.name" label="Round name" :maxlength="100" required :show-external-button="false" />
              <BngInput v-model="round.date" label="Date" placeholder="YYYY-MM-DD" :maxlength="10" :show-external-button="false" />
              <div class="ars-creator-field ars-creator-wide">
                <span>Default track and layout</span>
                <BngDropdown v-model="round.trackId" :items="withCurrentChoice(layoutChoices, round.trackId)"
                  show-search aria-label="Default track and layout" />
              </div>
              <div v-if="hasTimedSessions" class="ars-creator-field">
                <span>Practice and qualifying layout</span>
                <BngDropdown v-model="round.timedTrackId" :items="withCurrentChoice(timedChoices, round.timedTrackId)"
                  show-search aria-label="Practice and qualifying layout" />
              </div>
              <template v-for="stage in stageSessions" :key="stage.key">
                <div class="ars-creator-field">
                  <span>{{ stage.label }} route</span>
                  <BngDropdown v-model="round.stageTrackIds[stage.key]" :items="stageChoices" show-search
                    :aria-label="stage.label + ' route'" />
                </div>
                <BngInput v-model="round.stageDistancesKm[stage.key]" :label="stage.label + ' length (km)'"
                  type="number" :min="0.05" :max="1500" :show-external-button="false" />
              </template>
              <div v-if="hasRaces" class="ars-creator-field">
                <span>Race layout</span>
                <BngDropdown v-model="round.raceTrackId" :items="withCurrentChoice(raceChoices, round.raceTrackId)"
                  show-search aria-label="Race layout" />
              </div>
              <div v-if="hasRaces" class="ars-creator-field">
                <span>Starting grid layout</span>
                <BngDropdown v-model="round.gridLayoutId" :items="withCurrentChoice(startingGridChoices(round), round.gridLayoutId)"
                  aria-label="Starting grid layout" />
              </div>
              <BngInput v-if="hasDistanceRaces" v-model="round.lapLengthKm" label="Lap length override (km)"
                :placeholder="raceLayout(round)?.lapLengthKm ? String(raceLayout(round).lapLengthKm) : 'Enter track length'"
                type="number" :min="0.05" :max="200" :show-external-button="false" />
              <div class="ars-creator-field">
                <span>Weather</span>
                <BngDropdown v-model="round.weatherMode" :items="weatherChoices" :disabled="busy || !canManage"
                  aria-label="Weather" />
              </div>
              <div v-if="climateChoices.length > 1" class="ars-creator-field">
                <span>Venue climate</span>
                <BngDropdown v-model="round.climateId" :items="withCurrentChoice(climateChoices, round.climateId)"
                  :disabled="busy || !canManage" aria-label="Venue climate" />
              </div>
              <BngInput v-model="round.temperatureC" label="Air temperature (°C)" placeholder="Auto"
                type="number" :min="-50" :max="60" :disabled="busy || !canManage" :show-external-button="false" />
              <BngInput v-model="round.windKph" label="Wind speed (km/h)" placeholder="Auto"
                type="number" :min="0" :max="120" :disabled="busy || !canManage" :show-external-button="false" />
            </div>
            <p v-for="note in roundCompatibility(round)" :key="note" class="ars-creator-note">{{ note }}</p>
            <div v-if="draft.kind === 'tournament'" class="ars-creator-actions">
              <BngButton v-if="index > 0" accent="outlined" @click="move(draft.rounds, index, -1)">Move up</BngButton>
              <BngButton v-if="index + 1 < visibleRounds.length" accent="outlined" @click="move(draft.rounds, index, 1)">Move down</BngButton>
              <BngButton accent="outlined" :disabled="draft.rounds.length < 2" @click="draft.rounds.splice(index, 1)">Remove round</BngButton>
            </div>
          </fieldset>
        </section>

        <section class="ars-creator-card">
          <div class="ars-creator-section-head">
            <h3>Entry list</h3>
            <BngButton accent="outlined" :disabled="draft.roster.length >= 4" @click="addEntry">Add car</BngButton>
          </div>
          <p class="ars-creator-note">Choose your car and up to three rivals. Installed mod vehicles can be selected by model and configuration.</p>
          <fieldset v-for="(entry, index) in draft.roster" :key="index">
            <legend>{{ index === 0 ? 'Your entry' : `Rival ${index}` }}</legend>
            <div class="ars-creator-fields">
              <BngInput v-model="entry.team" label="Team" :maxlength="80" required :show-external-button="false" />
              <BngInput v-model="entry.carNumber" label="Car number" type="number" :min="1" :max="999" required :show-external-button="false" />
              <BngInput v-model="entry.driver1" label="Primary driver" :maxlength="80" required :show-external-button="false" />
              <BngInput v-model="entry.driver2" label="Relief driver" :maxlength="80" :show-external-button="false" />
              <CreatorVehiclePicker v-model:model="entry.model" v-model:config="entry.config"
                class="ars-creator-wide" :target="`entry-${index + 1}`"
                :label="index === 0 ? 'Choose your vehicle' : `Choose vehicle for rival ${index}`"
                :disabled="busy || !canManage" />
            </div>
            <div v-if="index > 0" class="ars-creator-actions">
              <BngButton accent="outlined" :disabled="draft.roster.length < 3" @click="draft.roster.splice(index, 1)">Remove rival</BngButton>
            </div>
          </fieldset>
        </section>

        <section class="ars-creator-card">
          <h3>Sporting rules</h3>
          <div v-if="hasRaces && draft.safetyCar" class="ars-creator-field">
            <span>Default safety car</span>
            <CreatorVehiclePicker v-model:model="draft.safetyCar.model" v-model:config="draft.safetyCar.config"
              target="safety-car" label="Choose default safety car" :disabled="busy || !canManage" />
          </div>
          <details>
            <summary>Edit event defaults</summary>
            <p class="ars-creator-note">Each session can use these defaults or have its own rules.</p>
            <CreatorRaceRules v-model="draft.raceRules" :defaults="creator.ruleDefaults" :disabled="busy || !canManage" />
          </details>
        </section>

        <section class="ars-creator-card">
          <div class="ars-creator-section-head">
            <h3>Session schedule</h3>
            <BngButton accent="outlined" :disabled="draft.sessions.length >= 12" @click="addSession">Add session</BngButton>
          </div>
          <details v-for="(session, index) in draft.sessions" :key="index"
            :open="draft.sessions.length === 1 || reopenedSession === index">
            <summary>{{ session.label || `Session ${index + 1}` }} <small>{{ sessionDescription(session) }}</small></summary>
            <div class="ars-creator-fields">
              <BngInput v-model="session.label" label="Session name" :maxlength="80" required :show-external-button="false" />
              <div class="ars-creator-field">
                <span>Type</span>
                <BngDropdown v-model="session.kind" :items="sessionKinds" aria-label="Session type" />
              </div>
              <BngInput v-if="session.kind !== 'race'" v-model="session.durationSeconds"
                :label="session.stagePoints ? 'Stage time limit (seconds)' : 'Duration (seconds)'"
                type="number" :min="1" :max="86400" required :show-external-button="false" />
              <BngSwitch v-if="session.kind === 'qualifying'" :model-value="session.stagePoints === true"
                label="Count toward stage total" @update:model-value="session.stagePoints = $event" />
              <div class="ars-creator-field">
                <span>Starting driver</span>
                <BngDropdown v-model="session.driver" :items="driverChoices" aria-label="Starting driver" />
              </div>
              <template v-if="session.kind === 'race'">
                <div class="ars-creator-field">
                  <span>Race distance</span>
                  <BngDropdown :model-value="session.distanceMode" :items="distanceChoices"
                    aria-label="Race distance" @update:model-value="changeDistance(session, $event)" />
                </div>
                <BngInput v-if="session.distanceMode === 'laps'" v-model="session.lapCount" label="Laps"
                  type="number" :min="1" :max="500" required :show-external-button="false" />
                <BngInput v-if="session.distanceMode === 'distance'" v-model="session.minDistanceKm" label="Minimum race distance (km)"
                  type="number" :min="0.1" :max="2500" required :show-external-button="false" />
                <BngSwitch v-if="session.distanceMode !== 'time'" :model-value="session.timeLimited !== false" label="Apply a time limit"
                  @update:model-value="session.timeLimited = $event" />
                <BngInput v-if="session.distanceMode === 'time' || session.timeLimited !== false"
                  :model-value="durationMinutes(session)" :label="session.distanceMode === 'time' ? 'Race duration (minutes)' : 'Time limit (minutes)'"
                  type="number" :min="0.01" :max="1440" required :show-external-button="false"
                  @update:model-value="session.durationSeconds = $event == null || $event === '' ? undefined : Math.round(Number($event) * 60)" />
                <BngInput v-if="session.timeLimited !== false" v-model="session.lapsAfterTimeLimit" label="Extra laps after time expires"
                  type="number" :min="0" :max="5" placeholder="0" :show-external-button="false" />
                <p v-if="session.distanceMode === 'distance'" class="ars-creator-note ars-creator-wide">
                  The lap count is the first whole number of laps that takes the race beyond this distance.
                </p>
                <div class="ars-creator-field">
                  <span>Start procedure</span>
                  <BngDropdown :model-value="raceStartProcedure(session.start).type" :items="startChoices"
                    aria-label="Start procedure" :disabled="busy || !canManage"
                    @update:model-value="changeStartProcedure(session, $event, raceStartProcedure(session.start).formationLap)" />
                </div>
                <BngSwitch :model-value="raceStartProcedure(session.start).formationLap" label="Formation lap"
                  :disabled="busy || !canManage"
                  @update:model-value="changeStartProcedure(session, raceStartProcedure(session.start).type, $event)" />
                <p class="ars-creator-note ars-creator-wide">{{ raceStartProcedure(session.start).instructions }}</p>
                <template v-if="raceStartProcedure(session.start).formationLap">
                  <div class="ars-creator-field">
                    <span>Formation laps</span>
                    <BngDropdown :model-value="session.formationLaps ?? 1" :items="formationLapChoices"
                      aria-label="Formation laps" :disabled="busy || !canManage"
                      @update:model-value="session.formationLaps = $event" />
                  </div>
                  <div class="ars-creator-field">
                    <span>Formation safety car</span>
                    <BngDropdown :model-value="formationSafetyCarProcedure(session.formationSafetyCar).value"
                      :items="formationSafetyCarChoices" aria-label="Formation safety car" :disabled="busy || !canManage"
                      @update:model-value="session.formationSafetyCar = $event" />
                  </div>
                  <p class="ars-creator-note ars-creator-wide">{{ formationSafetyCarProcedure(session.formationSafetyCar).instructions }}
                    <template v-if="session.formationSafetyCar === 'grid' && session.formationLaps > 1">
                      In a lap-counted race, each formation lap after the first reduces the race by one lap.
                    </template>
                  </p>
                  <template v-if="raceStartProcedure(session.start).type === 'rolling'">
                    <div class="ars-creator-field">
                      <span>Rolling release</span>
                      <BngDropdown :model-value="rollingReleaseProcedure(session.rollingRelease).value" :items="rollingReleaseChoices"
                        aria-label="Rolling release" :disabled="busy || !canManage"
                        @update:model-value="session.rollingRelease = $event" />
                    </div>
                    <p class="ars-creator-note">{{ rollingReleaseProcedure(session.rollingRelease).instructions }}</p>
                  </template>
                  <BngSwitch :model-value="session.formationTireWarmup === true" label="AI tire warm-up"
                    :disabled="busy || !canManage" @update:model-value="session.formationTireWarmup = $event" />
                  <p class="ars-creator-note">On slicks, AI drivers use short bursts of acceleration within grip limits when they have room.</p>
                </template>
                <div class="ars-creator-field">
                  <span>Starting grid</span>
                  <BngDropdown v-model="session.grid" :items="gridChoices" aria-label="Starting grid" />
                </div>
                <BngSwitch :model-value="session.mandatoryService" label="Mandatory tire service"
                  @update:model-value="changeMandatoryService(session, $event)" />
                <BngSwitch v-if="session.mandatoryService" v-model="session.driverChange" label="Driver change at the stop" />
                <template v-if="session.mandatoryService">
                  <BngInput v-model="session.pitWindowOpenSeconds" label="Pit window opens (seconds)"
                    type="number" :min="0" :max="session.timeLimited === false ? 86400 : session.durationSeconds" required :show-external-button="false" />
                  <BngInput v-model="session.pitWindowCloseSeconds" label="Pit window closes (seconds)"
                    type="number" :min="1" :max="session.timeLimited === false ? 86400 : session.durationSeconds" required :show-external-button="false" />
                </template>
                <BngInput v-model="session.pointsText" class="ars-creator-wide" label="Session points override"
                  placeholder="Use event points" :show-external-button="false" />
              </template>
            </div>
            <div class="ars-session-rules">
              <BngSwitch label="Use custom rules for this session" :model-value="Boolean(session.raceRules)"
                :disabled="busy || !canManage" @update:model-value="changeSessionRules(session, $event)" />
              <CreatorRaceRules v-if="session.raceRules" v-model="session.raceRules" :defaults="draft.raceRules"
                :kind="session.kind" :disabled="busy || !canManage" />
              <template v-if="session.kind === 'race' && draft.safetyCar">
                <BngSwitch label="Use a different safety car for this race" :model-value="Boolean(session.safetyCar)"
                  :disabled="busy || !canManage" @update:model-value="changeSessionSafetyCar(session, $event)" />
                <CreatorVehiclePicker v-if="session.safetyCar" v-model:model="session.safetyCar.model"
                  v-model:config="session.safetyCar.config" :target="'safety-car-' + index" label="Race safety car"
                  :disabled="busy || !canManage" />
              </template>
            </div>
            <div class="ars-creator-actions">
              <BngButton v-if="index > 0" accent="outlined" @click="move(draft.sessions, index, -1)">Move up</BngButton>
              <BngButton v-if="index + 1 < draft.sessions.length" accent="outlined" @click="move(draft.sessions, index, 1)">Move down</BngButton>
              <BngButton accent="outlined" :disabled="draft.sessions.length < 2" @click="draft.sessions.splice(index, 1)">Remove session</BngButton>
            </div>
          </details>
        </section>

        <section class="ars-creator-card">
          <h3>Scoring</h3>
          <div class="ars-creator-fields">
            <BngInput v-model="draft.pointsText" class="ars-creator-wide" label="Race points by finishing position"
              required aria-describedby="ars-creator-points-help" :show-external-button="false" />
            <p id="ars-creator-points-help" class="ars-creator-note ars-creator-wide">Enter comma-separated points from first place onward. Enter 0 for a position with no points.</p>
            <BngInput v-model="draft.polePoints" label="Pole points" type="number" :min="0" :max="10000"
              :step="0.001" required :show-external-button="false" />
            <BngInput v-model="draft.fastestLapPoints" label="Fastest-lap points" type="number" :min="0" :max="10000"
              :step="0.001" required :show-external-button="false" />
            <div v-if="draft.fastestLapPoints > 0" class="ars-creator-field">
              <span>Fastest-lap eligibility</span>
              <BngDropdown v-model="draft.fastestLapTop" :items="fastestLapChoices" aria-label="Fastest-lap eligibility" />
            </div>
            <BngInput v-model="draft.minimumFinishPercent" label="Minimum race distance classified (%)"
              type="number" :min="0" :max="100" :step="0.001" required :show-external-button="false" />
          </div>
        </section>

        <div class="ars-creator-actions">
          <BngButton :disabled="busy || !canManage" @click="saveEvent('save')">{{ draft.id ? 'Save changes' : 'Save event' }}</BngButton>
          <BngButton accent="outlined" :disabled="busy || !canManage" @click="saveEvent('addSeries')">Add to shared calendar</BngButton>
          <BngButton accent="outlined" @click="loadPreset(presetId, true)">Reset race rules to preset</BngButton>
          <p v-if="formError" class="ars-creator-error" role="status">{{ formError }}</p>
        </div>
      </div>
    </template>

    <CreatorTracks v-else :tracks="creator.tracks" :busy="busy" :can-manage="canManage" @action="trackAction" />
  </section>
</template>

<script setup>
import { computed, provide, ref, watch } from "vue"
import { BngButton, BngDropdown, BngInput, BngSwitch } from "@/common/components/base"
import CreatorRaceRules from "./CreatorRaceRules.vue"
import CreatorTracks from "./CreatorTracks.vue"
import CreatorVehiclePicker from "./CreatorVehiclePicker.vue"
import { clearVehiclePickerDraft, creatorVehiclePickerContext, getVehiclePickerDraft, keepVehiclePickerDraft } from "./creatorVehicleSelection.js"
import { formatWeather, formationSafetyCarChoices, formationSafetyCarProcedure, raceStartProcedure,
  rollingReleaseChoices, rollingReleaseProcedure } from "./weekendDisplay.js"

const props = defineProps({
  creator: { type: Object, required: true },
  content: { type: Object, default: () => ({}) },
  busy: Boolean,
  canManage: Boolean,
  canAdvance: Boolean,
  editorRequest: Object,
  savedEventId: String,
  vehiclePick: Object,
  error: String,
})
const emit = defineEmits(["action", "content"])
const tabs = [{ id: "events", label: "Events" }, { id: "tracks", label: "Track layouts" }]
const eventKinds = [{ value: "event", label: "Single event" }, { value: "tournament", label: "Tournament" }]
const sessionKinds = [
  { value: "practice", label: "Practice" },
  { value: "qualifying", label: "Qualifying" },
  { value: "race", label: "Race" },
]
const driverChoices = [{ value: 1, label: "Primary" }, { value: 2, label: "Relief" }]
const distanceChoices = [
  { value: "time", label: "Timed" }, { value: "laps", label: "Lap count" }, { value: "distance", label: "Minimum distance" },
]
const startChoices = [{ value: "standing", label: "Standing start" }, { value: "rolling", label: "Rolling start" }]
const formationLapChoices = Array.from({ length: 5 }, (_, index) => ({ value: index + 1, label: String(index + 1) }))
const gridChoices = [
  { value: "qualifying", label: "Qualifying order" },
  { value: "reverseQualifying", label: "Reverse qualifying order" },
  { value: "roster", label: "Entry order" },
  { value: "reversePrevious", label: "Reverse previous race" },
  { value: "previous", label: "Previous race result" },
]
const fastestLapChoices = [
  { value: 0, label: "Any classified finisher" },
  ...Array.from({ length: 4 }, (_, index) => ({ value: index + 1, label: `Top ${index + 1}` })),
]
const defaultLayoutChoice = { value: "", label: "Use default layout" }
const weatherChoices = [
  { value: "auto", label: "Season and location" },
  { value: "clear", label: "Clear" },
  { value: "cloudy", label: "Cloudy" },
  { value: "rain", label: "Rain" },
  { value: "snow", label: "Snow" },
]
const automaticClimate = { value: "auto", label: "Use track location" }
const view = ref("events")
const pickerDraft = getVehiclePickerDraft()
if (pickerDraft) clearVehiclePickerDraft()
const draft = ref(pickerDraft?.draft ?? null)
const presetId = ref(pickerDraft?.presetId ?? "")
const reopenedSession = Number(pickerDraft?.target?.match(/^safety-car-(\d+)$/)?.[1] ?? -1)
const formError = ref("")
const list = value => Array.isArray(value) ? value : []
const events = computed(() => list(props.creator.events))
const presets = computed(() => list(props.creator.presets))
const standRows = computed(() => props.creator.standings)
const standings = computed(() => list(standRows.value?.teams ?? standRows.value))
const calendar = computed(() => list(props.creator.rounds))
const layouts = computed(() => list(props.creator.tracks?.layouts))
const activePreset = computed(() => presets.value.find(item => item.id === presetId.value))
const presetFamily = computed(() => activePreset.value?.family ?? "gt")
const presetFamilies = [
  {value: "karting", label: "Karting"}, {value: "gt", label: "GT"}, {value: "endurance", label: "Endurance"},
  {value: "formula", label: "Formula"}, {value: "stock", label: "Stock car"}, {value: "rally", label: "Rally"},
  {value: "raid", label: "Rally raid"},
]
function presetsFor(family) {
  return presets.value.filter(item => item.family === family).sort((a, b) => b.tier - a.tier)
}
const presetChoices = computed(() => presetsFor(presetFamily.value).map(preset => ({ value: preset.id, label: preset.label })))
const presetScope = computed(() => {
  const scope = activePreset.value?.unsupported
  return Array.isArray(scope) ? scope.join(" ") : (typeof scope === "string" ? scope : "")
})
const presetSource = computed(() => {
  const source = activePreset.value?.source
  return typeof source === "string" && /^https:\/\//.test(source) ? source : null
})
const visibleRounds = computed(() => draft.value.kind === "event" ? draft.value.rounds.slice(0, 1) : draft.value.rounds)
const hasTimedSessions = computed(() => draft.value?.sessions.some(session => session.kind !== "race"))
const hasRaces = computed(() => draft.value?.sessions.some(session => session.kind === "race"))
const hasDistanceRaces = computed(() => draft.value?.sessions.some(session => session.kind === "race" && session.distanceMode === "distance"))
const requiresPits = computed(() => draft.value?.sessions.some(session => session.kind === "race" && session.mandatoryService))
const requiresMappedStart = computed(() => draft.value?.sessions.some(session => session.kind === "race"
  && (session.start === "standingFormation" || session.start === "rollingApproach")))
const usesSafetyCar = computed(() => draft.value?.sessions.some(session => session.kind === "race"
  && (session.raceRules ?? draft.value.raceRules)?.flags?.safetyCar))
const usesFormationSafetyCar = computed(() => draft.value?.sessions.some(session => session.kind === "race"
  && raceStartProcedure(session.start).formationLap && formationSafetyCarProcedure(session.formationSafetyCar).value !== "standby"))
const timedLayouts = computed(() => layouts.value.filter(track => track.playable !== false && track.missionType !== "aiRace"))
const raceLayouts = computed(() => layouts.value.filter(track => track.playable !== false
  && (track.source === "stock" || track.missionType === "aiRace")))
const layoutChoices = computed(() => layouts.value.filter(track => track.playable !== false).map(layoutChoice))
const timedChoices = computed(() => [defaultLayoutChoice, ...timedLayouts.value.map(layoutChoice)])
const stageChoices = computed(() => [defaultLayoutChoice, ...timedLayouts.value.filter(track => track.kind === "stage").map(layoutChoice)])
const stageSessions = computed(() => (draft.value?.sessions ?? []).flatMap((session, index) =>
  session.kind === "qualifying" && session.stagePoints ? [{ key: `session${index + 1}`, label: session.label }] : []))
const raceChoices = computed(() => [defaultLayoutChoice, ...raceLayouts.value.map(layoutChoice)])
const climateChoices = computed(() => [
  automaticClimate,
  ...list(props.creator.climateOptions).filter(climate => climate.id && climate.id !== "auto")
    .map(climate => ({ value: climate.id, label: climate.label })),
])

const appliedVehicle = ref(false)
provide(creatorVehiclePickerContext, {
  content: computed(() => props.content),
  load: requestContent,
  result: computed(() => !appliedVehicle.value && props.vehiclePick?.target === pickerDraft?.target ? props.vehiclePick : null),
  clearResult: () => { appliedVehicle.value = true },
  open(target) {
    if (props.busy || !props.canManage || !draft.value) return
    keepVehiclePickerDraft(draft.value, presetId.value, target)
    emit("action", "openVehiclePicker", target)
  },
})
watch(presets, available => {
  if (!draft.value && available.length) {
    loadPreset(available.find(preset => preset.id === "gt")?.id ?? available[0].id)
  }
}, { immediate: true })

watch(() => props.editorRequest, request => {
  if (request && request.id === props.creator.selectedId && props.creator.selected) {
    editDefinition(props.creator.selected, request)
  }
})

watch(() => props.savedEventId, id => {
  if (id && draft.value && !draft.value.id) draft.value.id = id
})

function textForPoints(points) {
  return list(points).join(", ")
}

function clone(value) {
  return JSON.parse(JSON.stringify(value))
}

function changePresetFamily(family) {
  loadPreset(presetsFor(family)[0]?.id)
}

function loadPreset(id, preserveDraft = false) {
  const preset = presets.value.find(item => item.id === id)
  if (!preset?.defaults) return
  const current = draft.value
  if (!current || (!current.id && !preserveDraft)) {
    applyDefinition(preset.defaults)
    return
  }
  const { name, kind, rounds, roster, safetyCar } = current
  applyDefinition(preset.defaults, { id: current.id, name, kind, rounds, roster, safetyCar })
}

function newEvent() {
  if (activePreset.value?.defaults) applyDefinition(activePreset.value.defaults)
}

function applyDefinition(definition, edits = {}) {
  const next = { ...clone(definition), ...edits }
  presetId.value = next.preset
  next.pointsText = textForPoints(next.points)
  next.fastestLapTop ??= 0
  next.raceRules ??= clone(props.creator.ruleDefaults || {})
  if (!next.safetyCar && props.creator.defaultSafetyCar) next.safetyCar = clone(props.creator.defaultSafetyCar)
  for (const round of next.rounds) {
    round.stageTrackIds ??= {}
    round.stageDistancesKm ??= {}
    round.timedTrackId ??= ""
    round.raceTrackId ??= ""
    round.gridLayoutId ??= ""
    round.weatherMode ||= "auto"
    round.climateId ||= "auto"
  }
  for (const session of next.sessions) {
    session.start ??= "rolling"
    session.grid ??= "qualifying"
    session.mandatoryService ??= false
    session.driverChange ??= false
    session.distanceMode = session.minDistanceKm != null ? "distance" : session.lapCount != null ? "laps" : "time"
    session.pointsText = textForPoints(session.points)
  }
  draft.value = next
  formError.value = ""
}

function editDefinition(definition, event) {
  applyDefinition(definition, event.canEdit ? { id: event.id } : { name: `${definition.name.slice(0, 95)} copy` })
  view.value = "events"
  for (const entry of draft.value.roster) requestContent(entry.model)
}

function editSaved(event) {
  if (event.id === props.creator.selectedId && props.creator.selected) editDefinition(props.creator.selected, event)
  else emit("action", "edit", event)
}

function sessionDescription(session) {
  const type = session.kind === "race" ? raceStartProcedure(session.start, session.formationLaps).label
    : session.kind[0].toUpperCase() + session.kind.slice(1)
  const length = session.kind !== "race" ? `${session.durationSeconds} s`
    : session.distanceMode === "distance" ? `${session.minDistanceKm ?? "—"} km minimum`
    : session.distanceMode === "laps" ? `${session.lapCount ?? "—"} laps`
    : `${durationMinutes(session) ?? "—"} min`
  return [type, length].join(" · ")
}

function requestContent(model) {
  if (model) emit("content", model)
}

function trackName(track) {
  const level = list(props.creator.tracks?.levels).find(item => item.id === track.level)
  return track.source === "native" && level && !track.name.includes(level.title) ? `${level.title} · ${track.name}` : track.name
}

function layoutChoice(track) {
  const name = trackName(track)
  let label = name
  if (track.playable === false) label = `${name} (layout only)`
  else if (track.timedOnly) label = `${name} (timed sessions)`
  else if (track.missionType === "aiRace") label = `${name} (AI race)`
  return { value: track.id, label }
}

function raceLayout(round) {
  return raceLayouts.value.find(track => track.id === (round.raceTrackId || round.trackId))
}

function startingGridChoices(round) {
  const venue = raceLayout(round)
  return [{ value: "", label: "Use race layout’s grid" }, ...layouts.value
    .filter(track => track.level === venue?.level && (track.gridSlotCount ?? list(track.gridSlots).length) > 0)
    .map(track => ({ value: track.id, label: `${track.name} · ${track.gridSlotCount ?? list(track.gridSlots).length} slots` }))]
}

function roundCompatibility(round) {
  const notes = []
  const timedId = round.timedTrackId || round.trackId
  if (hasTimedSessions.value && !timedLayouts.value.some(track => track.id === timedId)) {
    notes.push("Choose a time trial or captured route to drive practice and qualifying here.")
  }
  if (hasRaces.value) {
    const track = raceLayout(round)
    if (!track) notes.push("Choose an installed AI race layout to drive wheel-to-wheel races here.")
    else if (requiresPits.value && track.source !== "stock") {
      notes.push("Choose the Hirochi Short Course or turn off mandatory tire service to drive this race.")
    }
    if (track && track.source !== "stock" && !round.gridLayoutId && requiresMappedStart.value) {
      notes.push("Choose a captured grid on this circuit for a standing start after formation or a short rolling approach.")
    }
    if (track && track.id !== "hirochi-short" && usesFormationSafetyCar.value) {
      notes.push("Physical safety-car deployments use the Hirochi Short Course pit route. The pole sitter leads formation here.")
    } else if (track && track.source !== "stock" && usesSafetyCar.value) {
      notes.push("Physical safety-car deployments use the Hirochi Short Course pit route.")
    }
    if (hasDistanceRaces.value) {
      const length = Number(round.lapLengthKm || track?.lapLengthKm)
      if (track?.kind === "stage") notes.push("Minimum-distance races use circuit layouts.")
      else if (!Number.isFinite(length) || length < 0.05) notes.push("Enter the lap length to calculate the race distance for this round.")
      else for (const session of draft.value.sessions) {
        if (session.kind !== "race" || session.distanceMode !== "distance" || !(Number(session.minDistanceKm) >= 0.1)) continue
        const lapMetres = Math.round(length * 1000)
        const laps = Math.floor(Math.round(Number(session.minDistanceKm) * 1000) / lapMetres) + 1
        notes.push(laps <= 500 ? `${session.label} · ${laps} laps · ${(lapMetres * laps / 1000).toFixed(2)} km`
          : `${session.label} would need ${laps} laps, above the 500-lap limit.`)
      }
    }
  }
  return notes
}

function trackAction(action, value) {
  emit("action", action, value)
}

function withCurrentChoice(items, value) {
  if (!value || items.some(item => item.value === value)) return items
  return [{ value, label: value }, ...items]
}

function addRound() {
  const venue = draft.value.rounds[0]
  draft.value.rounds.push({
    name: `Round ${draft.value.rounds.length + 1}`,
    trackId: venue?.trackId ?? "hirochi-short", timedTrackId: venue?.timedTrackId ?? "", raceTrackId: venue?.raceTrackId ?? "",
    gridLayoutId: venue?.gridLayoutId ?? "", lapLengthKm: venue?.lapLengthKm,
    stageTrackIds: { ...venue?.stageTrackIds },
    stageDistancesKm: { ...venue?.stageDistancesKm },
    weatherMode: "auto", climateId: venue?.climateId ?? "auto",
  })
}

function addEntry() {
  const player = draft.value.roster[0]
  const numbers = new Set(draft.value.roster.map(entry => entry.carNumber))
  let carNumber = 22
  while (numbers.has(carNumber)) carNumber++
  draft.value.roster.push({
    team: `Team ${carNumber}`, driver1: `Driver ${carNumber}`, driver2: `Relief ${carNumber}`, carNumber,
    model: player.model, config: player.config,
  })
}

function addSession() {
  draft.value.sessions.push({
    label: `Race ${draft.value.sessions.filter(session => session.kind === "race").length + 1}`,
    kind: "race", driver: 1, durationSeconds: 900, distanceMode: "time", start: "rolling", grid: "roster",
    mandatoryService: false, driverChange: false, pointsText: "",
  })
}

function changeDistance(session, type) {
  if (session.distanceMode === type) return
  session.distanceMode = type
  session.lapCount = type === "laps" ? 10 : undefined
  session.minDistanceKm = type === "distance" ? 305 : undefined
  session.durationSeconds ??= 3600
  session.timeLimited = type !== "distance" && type !== "laps"
}

function durationMinutes(session) {
  return Number(session.durationSeconds) > 0 ? Number((session.durationSeconds / 60).toFixed(3)) : undefined
}

function changeStartProcedure(session, type, formationLap) {
  session.start = type === "standing" ? (formationLap ? "standingFormation" : "standing")
    : (formationLap ? "rolling" : "rollingApproach")
}

function changeMandatoryService(session, enabled) {
  session.mandatoryService = enabled
  if (enabled) {
    session.pitWindowOpenSeconds ??= 0
    session.pitWindowCloseSeconds ??= session.durationSeconds
  }
}

function changeSessionRules(session, enabled) {
  session.raceRules = enabled ? clone(draft.value.raceRules) : undefined
}

function changeSessionSafetyCar(session, enabled) {
  session.safetyCar = enabled ? clone(draft.value.safetyCar) : undefined
}

function move(items, index, step) {
  const destination = index + step
  if (destination >= 0 && destination < items.length) {
    const [item] = items.splice(index, 1)
    items.splice(destination, 0, item)
  }
}

function parsePoints(text, label) {
  const values = text.split(",").map(entry => entry.trim())
  if (values.length > 64 || values.some(entry => !entry || !Number.isFinite(Number(entry)) || Number(entry) < 0 || Number(entry) > 10000)) {
    throw new Error(`${label} accepts up to 64 comma-separated numbers from 0 to 10,000.`)
  }
  return values.map(Number)
}

function optionalWholeNumber(value, label, minimum, maximum) {
  if (value == null || String(value).trim() === "") return undefined
  const number = Number(value)
  if (!Number.isInteger(number) || number < minimum || number > maximum) {
    throw new Error(`${label} must be a whole number between ${minimum} and ${maximum}.`)
  }
  return number
}

function optionalDecimalNumber(value, label, minimum, maximum) {
  if (value == null || String(value).trim() === "") return undefined
  const number = Number(value)
  if (!Number.isFinite(number) || number < minimum || number > maximum) {
    throw new Error(`${label} must be between ${minimum} and ${maximum}.`)
  }
  return number
}

function saveEvent(action) {
  if (props.busy || !props.canManage || !draft.value) return
  const { pointsText, ...event } = draft.value
  try {
    event.points = parsePoints(pointsText, "Race points")
    event.rounds = visibleRounds.value.map(round => ({
      ...round,
      climateId: round.climateId === "auto" ? undefined : round.climateId,
      weatherMode: round.weatherMode === "auto" ? undefined : round.weatherMode,
      temperatureC: optionalWholeNumber(round.temperatureC, `${round.name} air temperature`, -60, 60),
      windKph: optionalWholeNumber(round.windKph, `${round.name} wind speed`, 0, 120),
      lapLengthKm: optionalDecimalNumber(round.lapLengthKm, `${round.name} lap length`, 0.05, 200),
      stageTrackIds: Object.fromEntries(stageSessions.value.filter(stage => round.stageTrackIds[stage.key])
        .map(stage => [stage.key, round.stageTrackIds[stage.key]])),
      stageDistancesKm: Object.fromEntries(stageSessions.value.map(stage => [stage.key,
        optionalDecimalNumber(round.stageDistancesKm[stage.key], `${stage.label} length`, 0.05, 1500)])
        .filter(([, value]) => value !== undefined)),
      resolvedLapLengthKm: undefined,
    }))
    event.roster = event.roster.map(entry => ({ ...entry, driver2: entry.driver2 || entry.driver1 }))
    event.sessions = event.sessions.map(({ pointsText: sessionPoints, distanceMode, ...session }) => {
      if (session.kind === "race") {
        const start = raceStartProcedure(session.start)
        session.lapCount = distanceMode === "laps" ? optionalWholeNumber(session.lapCount, `${session.label} laps`, 1, 500) : undefined
        session.minDistanceKm = distanceMode === "distance"
          ? optionalDecimalNumber(session.minDistanceKm, `${session.label} minimum distance`, 0.1, 2500) : undefined
        if (distanceMode === "laps" && session.lapCount == null) throw new Error(`Enter the lap count for ${session.label}.`)
        if (distanceMode === "distance" && session.minDistanceKm == null) throw new Error(`Enter the minimum distance for ${session.label}.`)
        session.timeLimited = distanceMode === "time" || session.timeLimited !== false
        session.lapsAfterTimeLimit = session.timeLimited
          ? optionalWholeNumber(session.lapsAfterTimeLimit, `${session.label} extra laps`, 0, 5) : undefined
        session.formationSafetyCar = start.formationLap ? formationSafetyCarProcedure(session.formationSafetyCar).value : undefined
        session.formationLaps = start.formationLap ? optionalWholeNumber(session.formationLaps, `${session.label} formation laps`, 1, 5) ?? 1 : undefined
        session.formationTireWarmup = start.formationLap ? session.formationTireWarmup === true : undefined
        session.rollingRelease = start.formationLap && start.type === "rolling"
          ? rollingReleaseProcedure(session.rollingRelease).value : undefined
        if (session.timeLimited === false && !(session.durationSeconds >= 1 && session.durationSeconds <= 86400)) {
          session.durationSeconds = 3600
        }
        session.points = sessionPoints ? parsePoints(sessionPoints, session.label) : undefined
        if (!session.mandatoryService) {
          delete session.pitWindowOpenSeconds
          delete session.pitWindowCloseSeconds
          session.driverChange = false
        }
        return session
      }
      return { label: session.label, kind: session.kind, driver: session.driver, durationSeconds: session.durationSeconds,
        raceRules: session.raceRules, stagePoints: session.kind === "qualifying" && session.stagePoints === true }
    })
    formError.value = ""
    emit("action", action, event)
  } catch (error) {
    formError.value = error.message
  }
}
</script>

<style scoped>
.ars-creator { display: grid; gap: 1rem; }
.ars-creator h2, .ars-creator h3, .ars-creator h4 { margin: 0; }
.ars-creator h2 { color: var(--ars-accent); font-size: clamp(1.7rem, 3vw, 2.55rem); letter-spacing: -0.03em; }
.ars-creator-header, .ars-creator-section-head, .ars-creator-item { display: flex; align-items: center; justify-content: space-between; gap: 1rem; flex-wrap: wrap; }
.ars-creator-header p, .ars-creator small, .ars-creator-note { color: var(--ars-subtle); }
.ars-creator-header p { margin: 0.28rem 0 0; }
.ars-creator-form { display: grid; gap: 1rem; }
.ars-creator-card { display: grid; gap: 0.8rem; min-width: 0; padding: clamp(1rem, 2.5vw, 1.55rem); border: 1px solid var(--ars-line); border-radius: 0.65rem; background: var(--ars-panel); }
.ars-creator-card p, .ars-creator-message { margin: 0; }
.ars-creator-card a { justify-self: start; color: var(--ars-accent); }
.ars-creator-item { border-top: 1px solid var(--ars-line); padding-top: 0.7rem; }
.ars-creator-item small, .ars-creator-standings small { display: block; }
.ars-creator-tabs, .ars-creator-actions { display: flex; gap: 0.45rem; flex-wrap: wrap; align-items: center; }
.ars-creator-fields { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 0.7rem; }
.ars-creator-wide { grid-column: 1 / -1; }
.ars-creator-field { display: grid; align-content: start; gap: 0.3rem; min-width: 0; font-size: 0.94rem; }
.ars-creator-fields > :deep(.bng-input) { min-width: 0; }
.ars-creator :is(summary, button):focus-visible { outline: 2px solid var(--ars-accent); outline-offset: 2px; }
.ars-creator fieldset, .ars-creator details { margin: 0; min-width: 0; padding: 0.65rem 0.8rem 0.8rem; border: 1px solid var(--ars-line); border-radius: 0.45rem; }
.ars-creator legend { padding-inline: 0.28rem; }
.ars-creator summary { cursor: pointer; font-weight: 650; }
.ars-creator summary small { margin-left: 0.45rem; font-weight: 400; }
.ars-creator details[open] summary { margin-bottom: 0.7rem; }
.ars-session-rules { display: grid; gap: 0.7rem; margin-top: 0.8rem; }
.ars-creator details > .ars-creator-note + :deep(.ars-race-rules) { margin-top: 0.65rem; }
.ars-creator :is(fieldset, details) .ars-creator-actions { margin-top: 0.7rem; }
.ars-creator-error { color: #ffb8ae; }
.ars-creator-standings table { width: 100%; border-collapse: collapse; margin-top: 0.55rem; }
.ars-creator-standings :is(th, td) { padding: 0.4rem; text-align: left; border-top: 1px solid var(--ars-line); }
.ars-creator-standings :is(th, td):last-child { text-align: right; }
.ars-creator-results { display: grid; gap: 0.45rem; }
.ars-creator-results-session { margin-top: 0.45rem; }
.ars-creator-results-session small { display: block; }
.ars-creator-results-session dl { margin: 0.3rem 0; }
.ars-creator-results-session dl > div { display: flex; justify-content: space-between; gap: 0.5rem; padding: 0.2rem 0; }
.ars-creator-results-session dd { margin: 0; }

@media (max-width: 620px) {
  .ars-creator-fields { grid-template-columns: 1fr; }
}
</style>
