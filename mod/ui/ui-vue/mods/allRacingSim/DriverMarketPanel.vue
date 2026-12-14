<template>
  <section class="ars-market" aria-labelledby="ars-market-title">
    <header class="ars-market-header">
      <div>
        <h3 id="ars-market-title">Driver market</h3>
        <p v-if="market.date">{{ displayDate(market.date) }}</p>
      </div>
      <BngButton v-if="typeof market.enabled === 'boolean'" accent="outlined" :disabled="!canChange"
        @click="emit('action', 'setMarketEnabled', !market.enabled)">
        {{ market.enabled ? 'Pause automatic market' : 'Enable automatic market' }}
      </BngButton>
    </header>

    <section class="ars-market-card" aria-labelledby="ars-market-offers-title">
      <h4 id="ars-market-offers-title">Your offers</h4>
      <p v-if="!pendingOffers.length">No pending offers. Teams review your results and experience in their discipline after completed rounds.</p>
      <article v-for="offer in pendingOffers" :key="offer.id" class="ars-market-offer">
        <header class="ars-market-header">
          <div>
            <h5>{{ offer.team }}</h5>
            <p>{{ offer.seriesName }} · {{ offerLabels[offer.kind] || 'Contract offer' }}</p>
          </div>
          <strong v-if="Number.isFinite(offer.fitScore)" class="ars-market-emphasis">{{ offer.fitScore }} / 100 fit</strong>
        </header>
        <p v-if="offer.reason">{{ offer.reason }}</p>
        <dl class="ars-market-stats">
          <div v-if="offer.roundName || offer.lastRound">
            <dt>Term</dt><dd>{{ offerTerm(offer) }}</dd>
          </div>
          <div v-if="Number.isFinite(offer.salaryPerRound)">
            <dt>Salary per round</dt><dd>{{ credits(offer.salaryPerRound) }}</dd>
          </div>
          <div v-if="offer.buyoutCredits > 0">
            <dt>Estimated hiring team buyout</dt><dd>{{ credits(offer.buyoutCredits) }}</dd>
          </div>
          <div v-if="offer.deadline">
            <dt>Accept before</dt><dd>{{ displayDate(offer.deadline) }}</dd>
          </div>
        </dl>
        <details v-if="offer.evidence" class="ars-market-evidence">
          <summary>Scouting evidence</summary>
          <dl class="ars-market-stats">
            <div v-if="offer.evidence.family">
              <dt>Discipline</dt><dd>{{ disciplineLabels[offer.evidence.family] || offer.evidence.family }}</dd>
            </div>
            <div v-if="Number.isFinite(offer.evidence.starts)">
              <dt>Starts considered</dt><dd>{{ offer.evidence.starts }}</dd>
            </div>
            <div v-if="Number.isFinite(offer.evidence.paceScore)">
              <dt>Pace score</dt><dd>{{ offer.evidence.paceScore }} / 100</dd>
            </div>
            <div v-if="offer.evidence.starts > 0 && Number.isFinite(offer.evidence.finishRate)">
              <dt>Finish rate</dt><dd>{{ Math.round(offer.evidence.finishRate) }}%</dd>
            </div>
            <div v-if="Number.isFinite(offer.evidence.consistency)">
              <dt>Consistency score</dt><dd>{{ offer.evidence.consistency }} / 100</dd>
            </div>
            <div v-if="Number.isFinite(offer.evidence.clean)">
              <dt>Clean driving score</dt><dd>{{ offer.evidence.clean }} / 100</dd>
            </div>
          </dl>
        </details>
        <p v-if="offer.unavailableReason" role="status">{{ offer.unavailableReason }}</p>
        <div class="ars-market-actions">
          <BngButton :disabled="!canChange || offer.canAccept === false" @click="respond(offer, true)">Accept offer</BngButton>
          <BngButton accent="outlined" :disabled="!canChange" @click="respond(offer, false)">Decline</BngButton>
        </div>
      </article>
    </section>

    <section v-if="market.driverFinances" class="ars-market-card" aria-labelledby="ars-market-wallet-title">
      <h4 id="ars-market-wallet-title">Career finances</h4>
      <dl class="ars-market-stats">
        <div><dt>Balance</dt><dd class="ars-market-emphasis">{{ credits(market.driverFinances.balance) }}</dd></div>
        <div><dt>Salary earned</dt><dd>{{ credits(market.driverFinances.earnings) }}</dd></div>
        <div v-if="market.driverFinances.compensation > 0">
          <dt>Release compensation</dt><dd>{{ credits(market.driverFinances.compensation) }}</dd>
        </div>
        <div v-if="market.driverFinances.buyouts > 0">
          <dt>Buyouts paid</dt><dd>{{ credits(market.driverFinances.buyouts) }}</dd>
        </div>
      </dl>
    </section>

    <section class="ars-market-card" aria-labelledby="ars-market-teams-title">
      <h4 id="ars-market-teams-title">Transfer window and team goals</h4>
      <div v-if="seriesChoices.length" class="ars-market-field">
        <span>Championship</span>
        <BngDropdown :model-value="seriesId" :items="seriesChoices" :disabled="!canChange"
          aria-label="Market championship" @update:model-value="chooseSeries" />
      </div>
      <dl v-if="market.window" class="ars-market-stats">
        <div>
          <dt>Window</dt>
          <dd>{{ market.window.label || windowLabels[market.window.status] }}</dd>
        </div>
        <div v-if="market.window.closes"><dt>Closes</dt><dd>{{ displayDate(market.window.closes) }}</dd></div>
      </dl>
      <div v-if="teamChoices.length" class="ars-market-field">
        <span>Team</span>
        <BngDropdown v-model="selectedEntry" :items="teamChoices" :disabled="!canChange" aria-label="Team goals" />
      </div>
      <template v-if="team">
        <section v-if="Array.isArray(market.rounds)" class="ars-market-application" aria-labelledby="ars-market-application-title">
          <h5 id="ars-market-application-title">Approach {{ team.team }}</h5>
          <template v-if="roundChoices.length">
            <div class="ars-market-form">
              <div class="ars-market-field">
                <span>Contract term</span>
                <BngDropdown v-model="applicationTerm" :items="applicationTerms" :disabled="!canChange"
                  aria-label="Application contract term" />
              </div>
              <div v-if="applicationTerm === 'round'" class="ars-market-field">
                <span>Round</span>
                <BngDropdown v-model="applicationRound" :items="roundChoices" :disabled="!canChange"
                  aria-label="Application round" />
              </div>
            </div>
            <p v-if="applicationConflict">{{ applicationConflict }}</p>
            <p v-else>The team checks your fit for the seat. If it offers a contract, you can accept or decline it under Your offers.</p>
            <div>
              <BngButton :disabled="!canApproach" @click="approachTeam">Contact team</BngButton>
            </div>
          </template>
          <p v-else>The team can consider applications once it has a future round scheduled.</p>
        </section>
        <dl v-if="team.finances" class="ars-market-stats">
          <div><dt>Season budget</dt><dd>{{ credits(team.finances.budget) }}</dd></div>
          <div><dt>Salary paid</dt><dd>{{ credits(team.finances.paid) }}</dd></div>
          <div><dt>Committed salary</dt><dd>{{ credits(team.finances.committed) }}</dd></div>
          <div v-if="team.finances.settlements"><dt>Settlements</dt><dd>{{ credits(team.finances.settlements) }}</dd></div>
          <div><dt>Available</dt><dd class="ars-market-emphasis">{{ credits(team.finances.available) }}</dd></div>
        </dl>
        <div class="ars-market-form">
          <BngInput v-model="goals.targetPosition" label="Target average finish" type="number" :min="1" :max="gridSize"
            :disabled="!canChange" :show-external-button="false" />
          <BngInput v-model="goals.minFinishRate" label="Minimum finish rate (%)" type="number" :min="0" :max="100"
            :disabled="!canChange" :show-external-button="false" />
          <BngInput v-model="goals.minFit" label="Minimum driver fit score" type="number" :min="0" :max="100"
            :disabled="!canChange" :show-external-button="false" />
        </div>
        <div>
          <BngButton :disabled="!canSaveGoals" @click="saveGoals">Save team goals</BngButton>
        </div>
      </template>
    </section>

    <section v-if="activity.length" class="ars-market-card" aria-labelledby="ars-market-activity-title">
      <h4 id="ars-market-activity-title">Market activity</h4>
      <ol class="ars-market-activity">
        <li v-for="item in activity" :key="item.id">
          <time v-if="item.date" :datetime="item.date">{{ displayDate(item.date) }}</time>
          <strong>{{ item.title }}</strong>
          <p v-if="item.detail">{{ item.detail }}</p>
        </li>
      </ol>
    </section>
  </section>
</template>

<script setup>
import { computed, reactive, ref, watch } from "vue"
import { BngButton, BngDropdown, BngInput } from "@/common/components/base"

const props = defineProps({
  market: { type: Object, required: true },
  championships: Array,
  seriesId: String,
  canChange: Boolean,
})
const emit = defineEmits(["action"])
const goals = reactive({ targetPosition: null, minFinishRate: null, minFit: null })
const selectedEntry = ref("")
const applicationTerm = ref("round")
const applicationRound = ref(null)
const applicationTerms = [{ value: "round", label: "One round" }, { value: "season", label: "Rest of season" }]
const list = value => Array.isArray(value) ? value : []
const offerLabels = { guest: "Guest drive", renewal: "Renewal", transfer: "Transfer", replacement: "Replacement seat" }
const windowLabels = { open: "Open", inSeason: "In season", awaitingCalendar: "Awaiting next season's calendar" }
const disciplineLabels = { formula: "Formula", gt: "GT", endurance: "Endurance", stock: "Stock car",
  karting: "Karting", rally: "Rally", raid: "Rally raid", custom: "Custom" }
const seriesChoices = computed(() => list(props.championships).map(series => ({ value: series.id, label: series.name })))
const teams = computed(() => list(props.market.teams).filter(item => item.seriesId === props.seriesId))
const teamChoices = computed(() => teams.value.map(item => ({
  value: item.entryId, label: item.carNumber ? "#" + item.carNumber + " · " + item.team : item.team,
})))
const team = computed(() => teams.value.find(item => item.entryId === selectedEntry.value))
const applicationRounds = computed(() => list(props.market.rounds))
const roundChoices = computed(() => applicationRounds.value.map(round => ({
  value: round.index, label: `${round.name} · ${displayDate(round.date)}${round.playerConflict ? " · Booked week" : ""}`,
})))
const selectedRound = computed(() => applicationRounds.value.find(round => round.index === applicationRound.value))
const applicationConflict = computed(() => applicationTerm.value === "round" ? selectedRound.value?.playerConflict : null)
const canApproach = computed(() => props.canChange && team.value && (applicationTerm.value === "season"
  ? roundChoices.value.length > 0 : Boolean(selectedRound.value) && !applicationConflict.value))
const gridSize = computed(() => team.value?.fieldSize || 4)
const pendingOffers = computed(() => list(props.market.offers).filter(offer => offer.status === "pending"))
const activity = computed(() => list(props.market.activity).slice(0, 12))
const dateFormat = new Intl.DateTimeFormat(undefined, { dateStyle: "medium", timeZone: "UTC" })
const creditsFormat = new Intl.NumberFormat(undefined, { maximumFractionDigits: 0 })
const validGoal = (value, min, max) => (typeof value === "number" || typeof value === "string" && value.trim()) && Number.isInteger(Number(value))
  && Number(value) >= min && Number(value) <= max
const canSaveGoals = computed(() => props.canChange && team.value && validGoal(goals.targetPosition, 1, gridSize.value)
  && validGoal(goals.minFinishRate, 0, 100) && validGoal(goals.minFit, 0, 100)
  && Object.keys(goals).some(key => Number(goals[key]) !== team.value[key]))

watch(teamChoices, choices => {
  if (!choices.some(item => item.value === selectedEntry.value)) selectedEntry.value = choices[0]?.value ?? ""
}, { immediate: true })
watch([() => props.seriesId, applicationRounds], ([seriesId, rounds], previous) => {
  if (seriesId !== previous?.[0] || !rounds.some(round => round.index === applicationRound.value)) {
    applicationRound.value = (rounds.find(round => !round.playerConflict) || rounds[0])?.index ?? null
  }
}, { immediate: true })
watch([() => team.value?.seriesId, () => team.value?.entryId, () => team.value?.targetPosition,
  () => team.value?.minFinishRate, () => team.value?.minFit],
  ([, , targetPosition, minFinishRate, minFit]) => {
    Object.assign(goals, { targetPosition, minFinishRate, minFit })
  }, { immediate: true })

function chooseSeries(id) {
  if (id !== props.seriesId) emit("action", "view", id)
}

function respond(offer, accept) {
  if (props.canChange && (!accept || offer.canAccept !== false)) {
    emit("action", "respondMarketOffer", { id: offer.id, accept })
  }
}

function approachTeam() {
  if (!canApproach.value) return
  emit("action", "approachMarketTeam", { seriesId: team.value.seriesId, entryId: team.value.entryId,
    term: applicationTerm.value, round: applicationTerm.value === "round" ? applicationRound.value : undefined })
}

function saveGoals() {
  if (!canSaveGoals.value) return
  emit("action", "setMarketGoals", { seriesId: team.value.seriesId, entryId: team.value.entryId,
    targetPosition: Number(goals.targetPosition), minFinishRate: Number(goals.minFinishRate), minFit: Number(goals.minFit) })
}

function offerTerm(offer) {
  if (offer.term === "round" && offer.roundName) return offer.roundName
  const first = offer.firstRound || offer.round
  return first === offer.lastRound ? "Round " + first : "Rounds " + first + "–" + offer.lastRound
}

function displayDate(value) {
  const date = new Date(value + "T00:00:00Z")
  return Number.isFinite(date.getTime()) ? dateFormat.format(date) : "—"
}

function credits(value) {
  return Number.isFinite(value) ? creditsFormat.format(value) + " cr" : "—"
}
</script>

<style scoped>
.ars-market { display: grid; gap: 1rem; }
.ars-market-card, .ars-market-offer {
  display: grid; min-width: 0; gap: 0.75rem; padding: 1rem;
  background: var(--ars-panel); border: 1px solid var(--ars-line); border-radius: 0.65rem;
}
.ars-market-offer { border-inline-start: 2px solid var(--ars-accent); }
.ars-market :is(h3, h4, h5, p, dd, dl) { margin: 0; }
.ars-market h5 { font-size: 1rem; }
.ars-market :is(p, dt, time) { color: var(--ars-subtle); }
.ars-market-header, .ars-market-actions, .ars-market-stats { display: flex; flex-wrap: wrap; gap: 0.6rem 1.2rem; }
.ars-market-header { justify-content: space-between; align-items: flex-start; }
.ars-market-stats { font-variant-numeric: tabular-nums; }
.ars-market-stats dd { font-weight: 650; }
.ars-market-emphasis { color: var(--ars-accent); }
.ars-market-evidence summary { cursor: pointer; margin-bottom: 0.35rem; }
.ars-market-application { display: grid; gap: 0.6rem; padding-block: 0.75rem; border-block: 1px solid var(--ars-line); }
.ars-market-field { display: grid; gap: 0.35rem; max-width: min(100%, 30rem); }
.ars-market-form { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 0.75rem 1rem; }
.ars-market-activity { margin: 0; padding: 0; list-style: none; }
.ars-market-activity li { border-top: 1px solid var(--ars-line); padding: 0.55rem 0; }
.ars-market-activity time { margin-inline-end: 0.6rem; }
.ars-market-activity p { margin-top: 0.2rem; }
@media (max-width: 650px) {
  .ars-market-form { grid-template-columns: minmax(0, 1fr); }
}
</style>
