<template>
  <section class="ars-career" aria-labelledby="ars-career-title">
    <section class="ars-career-card">
      <h3 id="ars-career-title">Driver career</h3>
      <div v-if="driverChoices.length" class="ars-career-field">
        <span>Driver</span>
        <BngDropdown v-model="driverId" :items="driverChoices" aria-label="Career driver" />
      </div>
      <p v-if="profile?.homeSeries || profile?.team">Career origin · {{ [profile.team, profile.homeSeries].filter(Boolean).join(' · ') }}</p>

      <template v-if="profile">
        <template v-if="profile.traits">
          <h4>Modeled skills</h4>
          <dl class="ars-career-stats">
            <div><dt>Pace</dt><dd>{{ profile.traits.pace }} / 100</dd></div>
            <div><dt>Consistency</dt><dd>{{ profile.traits.consistency }} / 100</dd></div>
            <div><dt>Wet pace</dt><dd>{{ profile.traits.wet }} / 100</dd></div>
            <div><dt>Reliability</dt><dd>{{ profile.traits.reliability }} / 100</dd></div>
          </dl>
        </template>
        <h4>Measured driving</h4>
        <dl v-if="metrics.length" class="ars-career-stats">
          <div v-for="metric in metrics" :key="metric.label">
            <dt>{{ metric.label }}</dt>
            <dd>{{ displayPercent(metric.value) }}<small>{{ metric.samples }} {{ metric.samples === 1 ? 'session' : 'sessions' }}</small></dd>
          </div>
        </dl>
        <p v-else>Measurements appear after recorded timed laps and race sessions.</p>

        <div v-if="record.length" class="ars-career-table-wrap">
          <table aria-label="Driver career record">
            <thead>
              <tr><th scope="col">Result source</th><th scope="col">Starts</th><th scope="col">Wins</th>
                <th scope="col">Podiums</th><th scope="col">Poles</th><th scope="col">DNFs</th><th scope="col">Points</th></tr>
            </thead>
            <tbody>
              <tr v-for="row in record" :key="row.label">
                <th scope="row">{{ row.label }}</th><td>{{ row.stats.starts ?? 0 }}</td><td>{{ row.stats.wins ?? 0 }}</td>
                <td>{{ row.stats.podiums ?? 0 }}</td><td>{{ row.stats.poles ?? 0 }}</td><td>{{ row.stats.dnf ?? 0 }}</td>
                <td>{{ displayPoints(row.stats.points) }}</td>
              </tr>
            </tbody>
          </table>
        </div>
        <div v-if="disciplines.length" class="ars-career-table-wrap">
          <table aria-label="Results by discipline">
            <thead><tr><th scope="col">Discipline</th><th scope="col">Starts</th><th scope="col">Wins</th>
              <th scope="col">Points</th><th scope="col">Measured pace</th>
              <th v-if="profile.traits" scope="col">Modeled pace</th></tr></thead>
            <tbody>
              <tr v-for="entry in disciplines" :key="entry.family">
                <th scope="row">{{ disciplineLabels[entry.family] || entry.family }}</th>
                <td>{{ entry.stats.starts ?? 0 }}</td><td>{{ entry.stats.wins ?? 0 }}</td>
                <td>{{ displayPoints(entry.stats.points) }}</td>
                <td>{{ displayPercent(entry.stats.pacePercent) }}</td>
                <td v-if="profile.traits">{{ entry.traits?.pace ?? '—' }}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </template>
    </section>

    <section v-if="dueChampionships.length" class="ars-career-card" aria-labelledby="ars-career-rounds-title">
      <h3 id="ars-career-rounds-title">Your due rounds</h3>
      <div v-for="item in dueChampionships" :key="item.id" class="ars-career-row">
        <div>
          <strong>{{ item.name }}</strong>
          <small v-if="item.nextRound">{{ item.nextRound.name }} · {{ displayDate(item.nextRound.date) }}</small>
        </div>
        <BngButton :disabled="!canChange" @click="emit('action', 'open', item.id)">Open round</BngButton>
      </div>
    </section>

    <section class="ars-career-card" aria-labelledby="ars-career-contract-title">
      <h3 id="ars-career-contract-title">Contracts</h3>
      <template v-if="regularSeats.length">
        <h4>Regular seats</h4>
        <div v-for="item in regularSeats" :key="`${item.seriesId}/${item.entryId}/${item.slot}`" class="ars-career-row">
          <div>
            <strong>#{{ item.carNumber }} · {{ item.team }}</strong>
            <small>{{ item.seriesName }} · Seat {{ item.slot }}</small>
          </div>
          <BngButton accent="outlined" :disabled="!canChange" @click="requestSeatRelease(item)">Release driver</BngButton>
        </div>
      </template>
      <template v-if="releases.length">
        <h4>Released seats</h4>
        <div v-for="item in releases" :key="`${item.seriesId}/${item.entryId}`" class="ars-career-row">
          <div>
            <strong>#{{ item.carNumber }} · {{ item.team }}</strong>
            <small>{{ item.seriesName }} · From Season {{ item.fromSeason }}, Round {{ item.fromRound }}</small>
          </div>
        </div>
      </template>
      <div v-if="contracts.length" class="ars-career-table-wrap">
        <table aria-label="Contracts for selected driver">
          <thead><tr><th scope="col">Series and team</th><th scope="col">Term</th>
            <th scope="col">Dates</th><th scope="col">Salary</th><th scope="col">Status</th><th scope="col">Actions</th></tr></thead>
          <tbody>
            <tr v-for="contract in contracts" :key="contract.id">
              <th scope="row">
                {{ contract.seriesName }}<small>{{ contract.team }} · Season {{ contract.season }}</small>
              </th>
              <td>{{ contract.term === 'season' ? 'Season' : 'One round' }}</td>
              <td>{{ contractDates(contract) }}</td>
              <td>
                <template v-if="contract.salaryPerRound > 0">
                  {{ displayCredits(contract.salaryPerRound) }} / round
                  <small v-if="contract.earnedSalary > 0">{{ displayCredits(contract.earnedSalary) }} earned</small>
                </template>
                <template v-else>—</template>
              </td>
              <td>
                {{ contractStatuses[contract.status] || contract.status }}
                <small v-if="contract.releasedFromRound">
                  From Round {{ contract.releasedFromRound }}<template v-if="contract.releaseDate"> · {{ displayDate(contract.releaseDate) }}</template>
                </small>
                <small v-if="contract.settlement?.amount > 0">{{ displayCredits(contract.settlement.amount) }} settlement</small>
              </td>
              <td>
                <BngButton v-if="contract.canRelease" accent="outlined" :disabled="!canChange"
                  @click="requestContractRelease(contract)">End contract</BngButton>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
      <p v-else>No signed contracts for this driver.</p>

      <div v-if="pendingRelease" class="ars-career-confirm" aria-labelledby="ars-career-release-title">
        <h4 id="ars-career-release-title">
          {{ pendingRelease.regular ? 'Release driver from their regular seat?' : 'End this contract?' }}
        </h4>
        <p>{{ profile.name }} · {{ pendingRelease.team }} · {{ pendingRelease.seriesName }}</p>
        <p v-if="pendingRelease.regular">
          A reserve takes the seat from Season {{ pendingRelease.season }}, Round {{ pendingRelease.fromRound }} until a new driver signs.
        </p>
        <p v-else>The contract ends before its next unopened round.</p>
        <p v-if="pendingRelease.buyout > 0">
          {{ isPlayer ? 'You pay' : 'The team pays' }} {{ displayCredits(pendingRelease.buyout) }} for early release.
        </p>
        <div class="ars-career-actions">
          <BngButton :disabled="!canChange" @click="releaseDriver">Confirm release</BngButton>
          <BngButton accent="outlined" @click="pendingRelease = null">Cancel</BngButton>
        </div>
      </div>

      <h4>Sign a contract</h4>
      <div class="ars-career-form">
        <div class="ars-career-field">
          <span>Championship</span>
          <BngDropdown :model-value="detail?.id" :items="seriesChoices" aria-label="Contract championship"
            :disabled="!canChange" @update:model-value="chooseSeries" />
        </div>
        <div class="ars-career-field">
          <span>Term</span>
          <BngDropdown v-model="term" :items="terms" aria-label="Contract term" :disabled="!canChange" />
        </div>
        <div v-if="term === 'round' && roundChoices.length" class="ars-career-field">
          <span>Race weekend</span>
          <BngDropdown v-model="round" :items="roundChoices" aria-label="Contract race weekend" :disabled="!canChange" />
        </div>
        <div v-if="seatChoices.length" class="ars-career-field">
          <span>Team and seat</span>
          <BngDropdown v-model="seat" :items="seatChoices" aria-label="Contract seat" :disabled="!canChange" />
        </div>
      </div>
      <p v-if="!roundChoices.length">This series has no unopened rounds in its current season.</p>
      <p v-else-if="bookingConflict" role="status">{{ bookingConflict }}</p>
      <p v-else-if="isPlayer && term === 'round'">A guest drive reserves Monday to Sunday. Keep your default series and book a free week.</p>
      <div>
        <BngButton :disabled="!canSign" @click="signContract">Sign contract</BngButton>
      </div>
    </section>
  </section>
</template>

<script setup>
import { computed, ref, watch } from "vue"
import { BngButton, BngDropdown } from "@/common/components/base"

const props = defineProps({
  career: Object,
  championships: Array,
  detail: Object,
  canChange: Boolean,
  preferredRound: Number,
})
const emit = defineEmits(["action"])
const playerId = computed(() => props.career?.playerId || "career-player")
const driverId = ref("")
const term = ref("round")
const round = ref(null)
const seat = ref("")
const pendingRelease = ref(null)
const terms = [{ value: "round", label: "One round" }, { value: "season", label: "Rest of season" }]
const contractStatuses = { scheduled: "Scheduled", active: "Active", complete: "Complete", released: "Released" }
const disciplineLabels = { formula: "Formula", gt: "GT", endurance: "Endurance", stock: "Stock car",
  karting: "Karting", rally: "Rally", raid: "Rally raid", custom: "Custom" }
const list = value => Array.isArray(value) ? value : []
const profiles = computed(() => list(props.career?.profiles))
const profile = computed(() => profiles.value.find(item => item.id === driverId.value))
const isPlayer = computed(() => driverId.value === playerId.value)
const driverChoices = computed(() => profiles.value.map(item => ({
  value: item.id, label: item.homeSeries ? `${item.name} · ${item.homeSeries}` : item.name,
})))
const seriesChoices = computed(() => list(props.championships).map(item => ({ value: item.id, label: item.name })))
const dueChampionships = computed(() => list(props.championships).filter(item => item.canPlayRound))
const contractRounds = computed(() => list(props.detail?.contractRounds))
const roundChoices = computed(() => contractRounds.value.map(item => {
  const label = `${item.index} · ${item.name} · ${displayDate(item.date)}`
  const availability = item.playerConflict ? "Booked week" : "Free week"
  return { value: item.index, label: isPlayer.value ? `${label} · ${availability}` : label }
}))
const bookingConflict = computed(() => {
  if (!isPlayer.value) return null
  const selected = term.value === "season" ? contractRounds.value.find(item => item.playerConflict)
    : contractRounds.value.find(item => item.index === round.value)
  return selected?.playerConflict
})
const slots = computed(() => props.detail?.hasSecondSeat === false ? [1] : [1, 2])
const seats = computed(() => list(props.detail?.roster).flatMap(entry => slots.value.map(slot => ({
  slot, entryId: entry.id, team: entry.team, carNumber: entry.carNumber,
}))).filter(item => !isPlayer.value || item.slot === 1))
const seatValue = item => `${item.entryId}/${item.slot}`
const seatChoices = computed(() => seats.value.map(item => ({
  value: seatValue(item), label: `#${item.carNumber} · ${item.team} · Seat ${item.slot}`,
})))
const chosenSeat = computed(() => seats.value.find(item => seatValue(item) === seat.value))
const canSign = computed(() => props.canChange && profile.value && props.detail?.id && roundChoices.value.length && !bookingConflict.value
  && chosenSeat.value && (term.value === "season" || round.value !== null))
const contracts = computed(() => list(props.career?.contracts).filter(item => item.driverId === driverId.value))
const regularSeats = computed(() => list(props.career?.regularSeats).filter(item => item.driverId === driverId.value))
const releases = computed(() => list(props.career?.releases).filter(item => item.driverId === driverId.value))
const stats = computed(() => profile.value?.stats)
const disciplines = computed(() => list(profile.value?.disciplines).filter(item => item.stats?.sessions > 0))
const metrics = computed(() => [
  { label: "Pace vs. fastest measured driver", value: stats.value?.pacePercent, samples: stats.value?.paceSamples },
  { label: "Lap consistency", value: stats.value?.consistencyPercent, samples: stats.value?.consistencySamples },
  { label: "Sessions with no recorded penalties", value: stats.value?.cleanPercent, samples: stats.value?.cleanSamples },
].filter(item => Number.isFinite(item.value)))
const record = computed(() => [
  { label: "Measured", stats: stats.value?.measured },
  { label: "Partly simulated", stats: stats.value?.mixed },
  { label: "Simulated", stats: stats.value?.simulated },
].filter(item => item.stats?.sessions > 0 || item.stats?.starts > 0))
const dateFormat = new Intl.DateTimeFormat(undefined, { dateStyle: "medium", timeZone: "UTC" })
const percentFormat = new Intl.NumberFormat(undefined, { style: "percent", maximumFractionDigits: 1 })
const pointsFormat = new Intl.NumberFormat(undefined, { maximumFractionDigits: 2 })
const creditsFormat = new Intl.NumberFormat(undefined, { maximumFractionDigits: 0 })

watch(driverChoices, choices => {
  if (!choices.some(item => item.value === driverId.value)) {
    driverId.value = choices.find(item => item.value === playerId.value)?.value ?? choices[0]?.value ?? ""
  }
}, { immediate: true })
watch(roundChoices, choices => {
  if (!choices.some(item => item.value === round.value)) round.value = defaultRound()
}, { immediate: true })
watch(seatChoices, choices => {
  if (!choices.some(item => item.value === seat.value)) seat.value = choices[0]?.value ?? ""
}, { immediate: true })
watch(() => props.detail?.id, () => {
  round.value = defaultRound()
  seat.value = seatChoices.value[0]?.value ?? ""
})
watch(driverId, () => {
  pendingRelease.value = null
  round.value = defaultRound()
})

function defaultRound() {
  const rounds = contractRounds.value
  return (rounds.find(item => item.index === props.preferredRound)
    ?? rounds.find(item => !isPlayer.value || !item.playerConflict)
    ?? rounds[0])?.index ?? null
}

function chooseSeries(id) {
  if (id !== props.detail?.id) emit("action", "view", id)
}

function signContract() {
  if (!canSign.value) return
  emit("action", "contract", { seriesId: props.detail.id, driverId: driverId.value, term: term.value,
    round: term.value === "round" ? round.value : undefined, entryId: chosenSeat.value.entryId, slot: chosenSeat.value.slot })
}

function requestSeatRelease(item) {
  const { seriesId, entryId, slot, driverId } = item
  pendingRelease.value = { ...item, regular: true, request: { seriesId, entryId, slot, driverId } }
}

function requestContractRelease(contract) {
  pendingRelease.value = { ...contract, request: { contractId: contract.id } }
}

function releaseDriver() {
  if (!props.canChange || !pendingRelease.value) return
  emit("action", "releaseDriver", pendingRelease.value.request)
  pendingRelease.value = null
}

function displayDate(value) {
  if (typeof value !== "string") return "—"
  const date = new Date(`${value}T00:00:00Z`)
  return Number.isFinite(date.getTime()) ? dateFormat.format(date) : "—"
}

function displayPercent(value) {
  return Number.isFinite(value) ? percentFormat.format(value / 100) : "—"
}

function displayPoints(value) {
  return Number.isFinite(value) ? pointsFormat.format(value) : "0"
}

function displayCredits(value) {
  return creditsFormat.format(value) + " cr"
}

function contractDates(contract) {
  if (contract.firstDate === contract.lastDate) return displayDate(contract.firstDate)
  return `${displayDate(contract.firstDate)} – ${displayDate(contract.lastDate)}`
}
</script>

<style scoped>
.ars-career { display: grid; gap: 1rem; }
.ars-career-card {
  min-width: 0; display: grid; align-content: start; gap: 0.8rem; padding: 1rem;
  background: var(--ars-panel); border: 1px solid var(--ars-line); border-radius: 0.65rem;
}
.ars-career :is(h3, h4, p, dd) { margin: 0; }
.ars-career dt, .ars-career small, .ars-career p { color: var(--ars-subtle); }
.ars-career small { display: block; }
.ars-career-field { display: grid; gap: 0.35rem; max-width: min(100%, 30rem); }
.ars-career-form { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 0.75rem 1rem; }
.ars-career-stats, .ars-career-row { display: flex; flex-wrap: wrap; align-items: center; gap: 0.65rem 1.5rem; }
.ars-career-stats { margin: 0; }
.ars-career-stats dd { font-weight: 650; color: var(--ars-accent); }
.ars-career-row { justify-content: space-between; border-top: 1px solid var(--ars-line); padding-top: 0.65rem; }
.ars-career-confirm { display: grid; gap: 0.45rem; border: 1px solid var(--ars-line); padding: 0.75rem; border-radius: 0.4rem; }
.ars-career-actions { display: flex; flex-wrap: wrap; gap: 0.5rem; }
.ars-career-table-wrap { overflow-x: auto; }
.ars-career table { width: 100%; border-collapse: collapse; font-variant-numeric: tabular-nums; }
.ars-career :is(th, td) { padding: 0.4rem; border-top: 1px solid var(--ars-line); text-align: start; }
.ars-career th[scope="row"] { font-weight: 600; }
@media (max-width: 650px) {
  .ars-career-form { grid-template-columns: minmax(0, 1fr); }
}
</style>
