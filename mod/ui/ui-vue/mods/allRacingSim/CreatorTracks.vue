<template>
  <section class="ars-layouts" aria-label="Track layout editor">
    <header class="ars-layouts-header">
      <div>
        <h3>{{ compact ? 'Track layout capture' : 'Track layouts' }}</h3>
        <p v-if="compact && tracks.currentLevel">{{ currentTitle }}</p>
      </div>
      <div class="ars-layouts-actions">
        <BngButton v-if="!compact" accent="outlined" :disabled="busy" @click="emit('action', 'refreshTracks')">Refresh installed tracks</BngButton>
        <BngButton accent="outlined" :disabled="busy" @click="resetDraft">New layout</BngButton>
      </div>
    </header>

    <div v-if="customLayouts.length && !compact" class="ars-layouts-saved">
      <div v-for="layout in customLayouts" :key="layout.id">
        <span>
          <strong>{{ layout.name }}</strong>
          <small>
            {{ levelTitle(layout.level) }}<template v-if="layout.kind !== 'grid' && layout.timedOnly"> · Timed sessions</template>
            <template v-if="layout.gridSlots?.length"> · {{ layout.gridSlots.length }} grid slots</template>
          </small>
        </span>
        <div class="ars-layouts-actions">
          <BngButton accent="outlined" :disabled="busy" @click="editLayout(layout)">Edit</BngButton>
          <BngButton v-if="layout.kind !== 'grid'" accent="outlined" :disabled="busy"
            @click="emit('action', 'exportTrack', layout.id)">Export race path</BngButton>
        </div>
      </div>
    </div>

    <div class="ars-layouts-editor">
      <div class="ars-layouts-fields">
        <BngInput label="Layout name" v-model="draft.name" :maxlength="100" :show-external-button="false" :disabled="busy" />
        <div class="ars-layouts-field">
          <span>Map</span>
          <BngDropdown v-model="draft.level" :items="mapOptions" show-search :disabled="busy || hasPoints" aria-label="Map" />
        </div>
        <div class="ars-layouts-field">
          <span>Route type</span>
          <BngDropdown v-model="draft.kind" :items="routeTypes" :disabled="busy" aria-label="Route type" />
        </div>
        <BngInput v-if="!gridOnly" label="Checkpoint radius (m)" v-model="draft.checkpointRadius" type="number" :min="3" :max="60"
          :show-external-button="false" :disabled="busy" />
      </div>

      <div class="ars-layouts-map" v-if="!compact || !onDraftMap || loadingMap">
        <div>
          <p v-if="loadingMap">Opening {{ levelTitle(tracks.authoring.level) }} in Freeroam…</p>
          <p v-else-if="!compact">Drive to each position, stop, then open <strong>Pause → Mods → AllRacingSim</strong> to mark it. The draft follows you to the map.</p>
          <p v-else-if="!onDraftMap">Open the selected map to capture points for this layout.</p>
        </div>
        <BngButton v-if="!compact || !onDraftMap" :disabled="!canLaunchMap" @click="openMap">
          {{ loadingMap ? 'Loading map…' : 'Go to map' }}
        </BngButton>
      </div>
      <div v-if="compact && onDraftMap" class="ars-layouts-map">
        <p>Resume, drive to a point, and stop facing the direction of travel. Return here to capture it from your car.</p>
        <div class="ars-layouts-actions" v-if="hasPoints || tracks.previewActive">
          <BngButton accent="outlined" :disabled="busy || !canManage" @click="showPreview(tracks.previewActive ? null : draft)">
            {{ tracks.previewActive ? 'Hide map markers' : 'Show map markers' }}
          </BngButton>
        </div>
      </div>

      <fieldset v-if="!gridOnly">
        <legend>Track checkpoints</legend>
        <p>{{ draft.kind === 'circuit' ? 'Capture the start/finish line first, then add checkpoints in driving order around the lap.' : 'Capture the stage start first, then add checkpoints in driving order through the finish.' }}</p>
        <div class="ars-layouts-actions">
          <BngButton v-if="compact" accent="outlined" :disabled="!captureAllowed" @click="capture('checkpoints')">Add checkpoint</BngButton>
          <BngButton v-if="compact" accent="outlined" :disabled="!captureAllowed" @click="capture('start')">Set start position</BngButton>
          <BngButton v-if="draft.start" accent="outlined" :disabled="busy" @click="draft.start = null">Clear start position</BngButton>
        </div>
        <p v-if="draft.start" class="ars-layouts-note">Start position · {{ describePose(draft.start) }}</p>
        <PointRows :items="draft.checkpoints" @remove="draft.checkpoints.splice($event, 1)" />
      </fieldset>

      <fieldset>
        <legend>Starting grid</legend>
        <p>Park with the front of your car at the grid line, facing the start direction. Mark pole position first, then the remaining boxes in starting order. Capture one box per car.</p>
        <div v-if="compact" class="ars-layouts-actions">
          <BngButton v-if="draft.gridSlots.length < 32" accent="outlined" :disabled="!captureAllowed" @click="capture('gridSlots')">
            Mark grid slot {{ draft.gridSlots.length + 1 }}
          </BngButton>
        </div>
        <PointRows :items="draft.gridSlots" label="Grid slot" reorderable :disabled="busy || !canManage"
          @move="moveGridSlot" @remove="draft.gridSlots.splice($event, 1)" />
        <p v-if="!compact && draft.gridSlots.length" class="ars-layouts-note">Choose this saved layout under <strong>Starting grid layout</strong> for a race on the same map.</p>
      </fieldset>

      <fieldset v-if="!gridOnly">
        <legend>Pit lane and service boxes</legend>
        <p>Mark pit entry where the speed limit begins and pit exit where it ends. Add lane waypoints between the gates in driving order. For each outdoor box, stop off the travel lane and face the direction the car should park.</p>
        <div class="ars-layouts-fields">
          <BngInput label="Pit speed (km/h)" v-model="draft.pitSpeedKph" type="number" :min="10" :max="160"
            :show-external-button="false" :disabled="busy" />
          <BngInput label="Gate half-width (m)" v-model="draft.gateHalfWidth" type="number" :min="2" :max="20" :step="0.1"
            :show-external-button="false" :disabled="busy" />
        </div>
        <dl class="ars-layouts-gates">
          <div v-for="gate in gates" :key="gate.id">
            <dt>{{ gate.label }}</dt>
            <dd>{{ describePose(draft[gate.id]) }}</dd>
            <div class="ars-layouts-actions">
              <BngButton v-if="compact" accent="outlined" :disabled="!captureAllowed" @click="capture(gate.id)">
                {{ draft[gate.id] ? 'Update' : 'Mark' }} {{ gate.label.toLowerCase() }}
              </BngButton>
              <BngButton v-if="draft[gate.id]" accent="outlined" :disabled="busy" @click="draft[gate.id] = null">Clear</BngButton>
            </div>
          </div>
        </dl>
        <div class="ars-layouts-point-group">
          <div><strong>Lane waypoints</strong><BngButton v-if="compact" accent="outlined" :disabled="!captureAllowed" @click="capture('pitWaypoints')">Mark lane waypoint</BngButton></div>
          <PointRows :items="draft.pitWaypoints" @remove="draft.pitWaypoints.splice($event, 1)" />
        </div>
        <div class="ars-layouts-point-group">
          <div><strong>Outdoor boxes</strong><BngButton v-if="compact" accent="outlined" :disabled="!captureAllowed" @click="capture('boxes')">Mark pit box</BngButton></div>
          <PointRows :items="draft.boxes" @remove="draft.boxes.splice($event, 1)" />
        </div>
      </fieldset>

      <p v-if="error" class="ars-layouts-error" role="alert">{{ error }}</p>
      <p v-else-if="compact && message" class="ars-layouts-note" role="status">{{ message }}</p>
      <div class="ars-layouts-actions">
        <BngButton :disabled="busy || !canManage || loadingMap || (gridOnly && !draft.gridSlots.length)" @click="saveLayout">Save layout</BngButton>
        <BngButton v-if="compact && (tracks.authoring || tracks.previewActive)" accent="outlined" :disabled="busy || !canManage"
          @click="emit('action', 'endAuthoring')">Done</BngButton>
        <small v-if="!gridOnly" class="ars-layouts-note">Captured routes support timed sessions. Custom pit markings can be previewed on the map. Live pit service is available on Hirochi Short Course.</small>
      </div>
    </div>
  </section>
</template>

<script setup>
import { computed, defineComponent, h, ref, watch } from "vue"
import { BngButton, BngDropdown, BngInput } from "@/common/components/base"

const props = defineProps({
  tracks: { type: Object, default: () => ({}) },
  busy: Boolean,
  canManage: Boolean,
  compact: Boolean,
  error: String,
  message: String,
})
const emit = defineEmits(["action"])
const list = value => Array.isArray(value) ? value : []
const layouts = computed(() => list(props.tracks.layouts))
const customLayouts = computed(() => layouts.value.filter(layout => layout.source === "custom"))
const levels = computed(() => list(props.tracks.levels))
const canCapture = computed(() => Boolean(props.tracks.canCapture && props.tracks.currentLevel))
const onDraftMap = computed(() => canCapture.value && draft.value.level === props.tracks.currentLevel)
const loadingMap = computed(() => Boolean(props.tracks.authoring?.loading))
const captureAllowed = computed(() => props.canManage && onDraftMap.value && !props.busy && !loadingMap.value)
const currentTitle = computed(() => levelTitle(props.tracks.currentLevel))
const captureTarget = ref(null)
const savingLayout = ref(false)
const previewDirty = ref(false)
const gates = [{ id: "entry", label: "Pit entry" }, { id: "exit", label: "Pit exit" }]
const routeTypes = [{ value: "circuit", label: "Circuit" }, { value: "stage", label: "Point-to-point" },
  { value: "grid", label: "Starting grid only" }]
const draftKey = "allRacingSim.creator.trackDraft"
const draft = ref(restoreDraft() ?? emptyDraft())
const gridOnly = computed(() => draft.value.kind === "grid")
const mapOptions = computed(() => {
  const options = levels.value.map(({ id, title }) => ({ value: id, label: title }))
  if (draft.value.level && !options.some(option => option.value === draft.value.level)) {
    options.unshift({ value: draft.value.level, label: draft.value.level })
  }
  return options
})
const hasPoints = computed(() => {
  const layout = draft.value
  return Boolean(layout.start || layout.entry || layout.exit || layout.checkpoints.length || layout.pitWaypoints.length
    || layout.boxes.length || layout.gridSlots.length)
})
const canLaunchMap = computed(() => props.canManage && !props.busy && !loadingMap.value
  && levels.value.some(level => level.id === draft.value.level))

const PointRows = defineComponent({
  props: {
    items: { type: Array, required: true },
    label: { type: String, default: "Point" },
    reorderable: Boolean,
    disabled: Boolean,
  },
  emits: ["move", "remove"],
  setup(pointProps, { emit: emitRow }) {
    return () => pointProps.items.length ? h("ol", { class: "ars-layouts-points" }, pointProps.items.map((point, index) =>
      h("li", { key: index }, [
        h("span", describePose(point)),
        pointProps.reorderable && h("span", { class: "ars-layouts-point-actions" }, [
          h(BngButton, { accent: "outlined", disabled: pointProps.disabled || index === 0,
            "aria-label": `Move ${pointProps.label.toLowerCase()} ${index + 1} up`, onClick: () => emitRow("move", index, index - 1) },
          { default: () => "Move up" }),
          h(BngButton, { accent: "outlined", disabled: pointProps.disabled || index === pointProps.items.length - 1,
            "aria-label": `Move ${pointProps.label.toLowerCase()} ${index + 1} down`, onClick: () => emitRow("move", index, index + 1) },
          { default: () => "Move down" }),
        ]),
        h(BngButton, { accent: "outlined", disabled: pointProps.disabled,
          "aria-label": `Remove ${pointProps.label.toLowerCase()} ${index + 1}`, onClick: () => emitRow("remove", index) },
        { default: () => "Remove" }),
      ]))) : null
  },
})

watch(draft, value => {
  try {
    localStorage.setItem(draftKey, JSON.stringify(value))
  } catch (error) {
    console.warn("AllRacingSim could not keep the track draft between views", error)
  }
}, { deep: true, flush: "sync" })

watch(() => {
  const { kind, checkpoints, boxes, pitWaypoints, gridSlots, start, entry, exit, gateHalfWidth, checkpointRadius } = draft.value
  return [kind, checkpoints, boxes, pitWaypoints, gridSlots, start, entry, exit, gateHalfWidth, checkpointRadius]
}, () => {
  if (props.tracks.previewActive && onDraftMap.value) previewDirty.value = true
}, { deep: true })

watch([() => props.busy, previewDirty], ([busy, dirty]) => {
  if (busy || !dirty) return
  previewDirty.value = false
  if (props.tracks.previewActive) showPreview(hasPoints.value ? draft.value : null)
})

watch(() => props.tracks.currentLevel, (level) => {
  if (level && !draft.value.level) draft.value.level = level
}, { immediate: true })

watch(() => props.tracks.captureSequence, () => {
  const target = captureTarget.value
  const pose = props.tracks.capturedPose
  if (!target || !pose || !Number.isFinite(pose.x)) return
  captureTarget.value = null
  if (Array.isArray(draft.value[target])) draft.value[target].push(pose)
  else draft.value[target] = pose
})

watch(() => props.tracks.savedLayoutSequence, () => {
  if (!savingLayout.value || !props.tracks.savedLayoutId) return
  draft.value.id = props.tracks.savedLayoutId
  savingLayout.value = false
})

watch(() => props.busy, (busy) => {
  if (!busy) {
    captureTarget.value = null
    savingLayout.value = false
  }
})

function describePose(pose) {
  if (!pose) return "Unset"
  const coords = [pose.x, pose.y, pose.z].map(value => Number(value).toFixed(1)).join(", ")
  return pose.waypoint ? `${pose.waypoint} · ${coords}` : coords
}

function emptyDraft() {
  return {
    name: "", level: props.tracks.currentLevel || "", kind: "circuit", checkpointRadius: 12,
    pitSpeedKph: 50, gateHalfWidth: 6.5, checkpoints: [], boxes: [], pitWaypoints: [], gridSlots: [],
    start: null, entry: null, exit: null,
  }
}

function restorePoseLists(data) {
  return { ...emptyDraft(), ...data, checkpoints: list(data.checkpoints), boxes: list(data.boxes),
    pitWaypoints: list(data.pitWaypoints), gridSlots: list(data.gridSlots) }
}

function restoreDraft() {
  try {
    const data = JSON.parse(localStorage.getItem(draftKey))
    if (!data || typeof data !== "object") return null
    return restorePoseLists(data)
  } catch {
    return null
  }
}

function levelTitle(id) {
  return levels.value.find(level => level.id === id)?.title || id
}

function resetDraft() {
  draft.value = emptyDraft()
}

function editLayout(layout) {
  draft.value = restorePoseLists(JSON.parse(JSON.stringify(layout)))
}

function moveGridSlot(from, to) {
  const slots = draft.value.gridSlots
  slots.splice(to, 0, slots.splice(from, 1)[0])
}

function capture(target) {
  if (!captureAllowed.value) return
  captureTarget.value = target
  if (target === "gridSlots") emit("action", "capturePose", target)
  else emit("action", "capturePose")
}

function layoutPayload() {
  const { id, name, level, kind, checkpointRadius, pitSpeedKph, gateHalfWidth, checkpoints, boxes, pitWaypoints,
    gridSlots, start, entry, exit } = draft.value
  if (gridOnly.value) return { id, name: String(name ?? "").trim(), level, kind, gridSlots }
  return { id, name: String(name ?? "").trim(), level, kind, checkpointRadius, pitSpeedKph, gateHalfWidth, checkpoints, boxes, pitWaypoints,
    gridSlots, start: start || undefined, entry: entry || undefined, exit: exit || undefined }
}

function openMap() {
  if (canLaunchMap.value) emit("action", "openMap", layoutPayload())
}

function showPreview(layout) {
  if (!props.busy && props.canManage && onDraftMap.value) emit("action", "previewLayout", layout ? layoutPayload() : null)
}

function saveLayout() {
  if (props.busy || !props.canManage || loadingMap.value || (gridOnly.value && !draft.value.gridSlots.length)) return
  savingLayout.value = true
  emit("action", "saveTrack", layoutPayload())
}
</script>

<style scoped>
.ars-layouts { min-width: 0; display: grid; gap: 0.85rem; padding: clamp(0.95rem, 2.5vw, 1.5rem); border: 1px solid var(--ars-line); border-radius: 0.65rem; background: var(--ars-panel); }
.ars-layouts h3, .ars-layouts p { margin: 0; }
.ars-layouts-header, .ars-layouts-actions, .ars-layouts-map, .ars-layouts-saved > div, .ars-layouts-point-group > div { display: flex; justify-content: space-between; align-items: center; gap: 0.55rem; flex-wrap: wrap; }
.ars-layouts-header p, .ars-layouts-note, .ars-layouts-saved small { color: var(--ars-subtle); }
.ars-layouts-saved small { display: block; }
.ars-layouts-saved { display: grid; gap: 0.65rem; }
.ars-layouts-saved > div { border-bottom: 1px solid var(--ars-line); padding-block: 0.35rem; }
.ars-layouts-editor { display: grid; gap: 0.85rem; }
.ars-layouts-fields, .ars-layouts-gates { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 0.7rem; }
.ars-layouts fieldset { margin: 0; min-width: 0; display: grid; gap: 0.65rem; padding: 0.65rem 0.8rem 0.8rem; border: 1px solid var(--ars-line); border-radius: 0.45rem; }
.ars-layouts legend { padding-inline: 0.28rem; }
.ars-layouts-field { display: grid; gap: 0.3rem; min-width: 0; font-size: 0.94rem; }
.ars-layouts-map { padding: 0.7rem 0.85rem; border: 1px solid var(--ars-line); border-radius: 0.45rem; }
.ars-layouts-map p { color: var(--ars-subtle); line-height: 1.45; }
.ars-layouts-gates { margin: 0; }
.ars-layouts-gates dd { margin: 0 0 0.3rem; color: var(--ars-subtle); overflow-wrap: anywhere; }
.ars-layouts-gates .ars-layouts-actions { justify-content: start; }
.ars-layouts :deep(.ars-layouts-points) { display: grid; gap: 0.2rem; margin: 0.2rem 0; padding-left: 1.6rem; }
.ars-layouts :deep(.ars-layouts-points li) { min-width: 0; overflow-wrap: anywhere; }
.ars-layouts :deep(.ars-layouts-points li span) { margin-right: 0.5rem; }
.ars-layouts :deep(.ars-layouts-point-actions) { display: inline-flex; gap: 0.25rem; }
.ars-layouts-error { color: #ffb8ae; }

@media (max-width: 620px) {
  .ars-layouts-fields, .ars-layouts-gates { grid-template-columns: 1fr; }
}
</style>
