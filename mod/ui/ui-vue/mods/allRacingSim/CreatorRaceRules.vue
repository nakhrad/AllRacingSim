<template>
  <div class="ars-race-rules">
    <fieldset v-if="kind === 'event' || kind === 'race'">
      <legend>Flags and race control</legend>
      <div class="ars-rules-grid">
        <BngSwitch v-for="flag in flags" :key="flag.key" :label="flag.label" :disabled="disabled"
          :model-value="rules.flags[flag.key]" @update:model-value="update('flags', flag.key, $event)" />
      </div>
      <div class="ars-rules-grid">
        <BngInput v-for="limit in activeLimits" :key="limit.key" :label="limit.label" :disabled="disabled"
          :model-value="rules.flags[limit.key]" type="number" :min="20" :max="160" :show-external-button="false"
          @update:model-value="update('flags', limit.key, $event)" />
        <BngInput v-if="rules.flags.enforceSpeed" label="Caution speeding penalty (seconds)" :disabled="disabled"
          :model-value="rules.flags.speedPenaltySeconds" type="number" :min="0" :max="120" :show-external-button="false"
          @update:model-value="update('flags', 'speedPenaltySeconds', $event)" />
        <BngInput v-if="rules.flags.enforcePass" label="Caution overtaking penalty (seconds)" :disabled="disabled"
          :model-value="rules.flags.passPenaltySeconds" type="number" :min="0" :max="120" :show-external-button="false"
          @update:model-value="update('flags', 'passPenaltySeconds', $event)" />
        <BngInput v-if="rules.flags.safetyCar && rules.flags.enforcePass" label="Penalty for passing the safety car (seconds)"
          :disabled="disabled" :model-value="rules.flags.safetyCarPassPenaltySeconds" type="number" :min="0" :max="120"
          :show-external-button="false" @update:model-value="update('flags', 'safetyCarPassPenaltySeconds', $event)" />
        <BngInput v-if="rules.flags.safetyCar" label="Safety car dispatch delay (seconds)" :disabled="disabled"
          :model-value="rules.flags.safetyCarDelaySeconds" type="number" :min="0" :max="180" :show-external-button="false"
          @update:model-value="update('flags', 'safetyCarDelaySeconds', $event)" />
        <BngInput v-if="rules.flags.safetyCar" label="Minimum time behind safety car (seconds)" :disabled="disabled"
          :model-value="rules.flags.safetyCarMinimumSeconds" type="number" :min="0" :max="300" :show-external-button="false"
          @update:model-value="update('flags', 'safetyCarMinimumSeconds', $event)" />
        <BngInput v-if="rules.flags.red" label="Minimum red-flag suspension (seconds)" :disabled="disabled"
          :model-value="rules.flags.redMinimumSeconds" type="number" :min="0" :max="180" :show-external-button="false"
          @update:model-value="update('flags', 'redMinimumSeconds', $event)" />
        <BngInput label="Rolling-start formation speed (km/h)" :disabled="disabled" :model-value="rules.flags.formationSpeedKph"
          type="number" :min="20" :max="160" :show-external-button="false"
          @update:model-value="update('flags', 'formationSpeedKph', $event)" />
        <BngInput label="Formation speeding or overtaking penalty (seconds)" :disabled="disabled"
          :model-value="rules.flags.formationPenaltySeconds" type="number" :min="0" :max="120" :show-external-button="false"
          @update:model-value="update('flags', 'formationPenaltySeconds', $event)" />
      </div>
    </fieldset>

    <fieldset>
      <legend>Track limits</legend>
      <div class="ars-rules-grid">
        <BngSwitch label="Enforce track limits" :disabled="disabled" :model-value="rules.trackLimits.enabled"
          @update:model-value="update('trackLimits', 'enabled', $event)" />
      </div>
      <div v-if="rules.trackLimits.enabled && (kind === 'event' || kind === 'race')" class="ars-rules-grid">
        <BngInput label="Offences per time penalty (0 disables)" :disabled="disabled" :model-value="rules.trackLimits.warningsPerPenalty"
          type="number" :min="0" :max="30" :show-external-button="false"
          @update:model-value="update('trackLimits', 'warningsPerPenalty', $event)" />
        <BngInput v-if="rules.trackLimits.warningsPerPenalty > 0" label="Repeated offence penalty (seconds)"
          :disabled="disabled" :model-value="rules.trackLimits.timePenaltySeconds"
          type="number" :min="0" :max="120" :show-external-button="false"
          @update:model-value="update('trackLimits', 'timePenaltySeconds', $event)" />
        <BngInput label="Corner-cutting penalty (seconds)" :disabled="disabled" :model-value="rules.trackLimits.cornerCutSeconds"
          type="number" :min="0" :max="120" :show-external-button="false"
          @update:model-value="update('trackLimits', 'cornerCutSeconds', $event)" />
      </div>
    </fieldset>

    <fieldset>
      <legend>Pit lane and recovery</legend>
      <div class="ars-rules-grid">
        <BngInput label="Pit speed limit (km/h)" :disabled="disabled" :model-value="rules.pit.speedKph"
          type="number" :min="15" :max="120" :show-external-button="false"
          @update:model-value="update('pit', 'speedKph', $event)" />
        <BngSwitch label="Penalize pit speeding" :disabled="disabled" :model-value="rules.pit.enforceSpeed"
          @update:model-value="update('pit', 'enforceSpeed', $event)" />
        <BngInput v-if="rules.pit.enforceSpeed && (kind === 'event' || kind === 'race')"
          label="Fixed pit speeding penalty (0 uses time brackets)" :disabled="disabled" :model-value="rules.pit.fixedSpeedPenaltySeconds"
          type="number" :min="0" :max="120" :show-external-button="false"
          @update:model-value="update('pit', 'fixedSpeedPenaltySeconds', $event)" />
        <BngSwitch label="Penalize leaving a closed pit exit" :disabled="disabled" :model-value="rules.pit.enforceClosedExit"
          @update:model-value="update('pit', 'enforceClosedExit', $event)" />
        <BngInput v-if="rules.pit.enforceClosedExit && (kind === 'event' || kind === 'race')" label="Closed pit exit penalty (seconds)"
          :disabled="disabled" :model-value="rules.pit.closedExitPenaltySeconds" type="number" :min="0" :max="120"
          :show-external-button="false" @update:model-value="update('pit', 'closedExitPenaltySeconds', $event)" />
        <BngSwitch label="Allow recovery" :disabled="disabled" :model-value="rules.recovery.allowed"
          @update:model-value="update('recovery', 'allowed', $event)" />
        <BngSwitch v-if="rules.recovery.allowed && (kind === 'event' || kind === 'practice')"
          label="Allow practice rejoin after recovery" :disabled="disabled" :model-value="rules.recovery.practiceRejoin"
          @update:model-value="update('recovery', 'practiceRejoin', $event)" />
      </div>
      <p>Pit enforcement and assisted recovery use the mapped pit lane at Hirochi Short Course.</p>
    </fieldset>
  </div>
</template>

<script setup>
import { computed } from "vue"
import { BngInput, BngSwitch } from "@/common/components/base"

const props = defineProps({
  modelValue: { type: Object, default: () => ({}) },
  defaults: { type: Object, default: () => ({}) },
  kind: { type: String, default: "event" },
  disabled: Boolean,
})
const emit = defineEmits(["update:modelValue"])
const flags = [
  { key: "localYellow", label: "Local yellow flags" },
  { key: "doubleYellow", label: "Double yellow flags" },
  { key: "fullCourseYellow", label: "Full-course yellow" },
  { key: "safetyCar", label: "Safety car deployments" },
  { key: "red", label: "Red flags" },
  { key: "blue", label: "Blue flags" },
  { key: "white", label: "White flags" },
  { key: "enforceSpeed", label: "Penalize speeding under caution" },
  { key: "enforcePass", label: "Penalize overtaking under caution" },
]
const speedLimits = [
  { flag: "localYellow", key: "localYellowKph", label: "Local yellow speed limit (km/h)" },
  { flag: "doubleYellow", key: "doubleYellowKph", label: "Double yellow speed limit (km/h)" },
  { flag: "fullCourseYellow", key: "fullCourseYellowKph", label: "Full-course yellow speed limit (km/h)" },
  { flag: "safetyCar", key: "safetyCarKph", label: "Safety car speed limit (km/h)" },
]
const groups = ["flags", "trackLimits", "pit", "recovery"]
const rules = computed(() => Object.fromEntries(groups.map(group => [
  group, { ...props.defaults[group], ...props.modelValue[group] },
])))
const activeLimits = computed(() => speedLimits.filter(limit => rules.value.flags[limit.flag]))

function update(group, key, value) {
  emit("update:modelValue", {
    ...rules.value,
    [group]: { ...rules.value[group], [key]: value },
  })
}
</script>

<style scoped>
.ars-race-rules { display: grid; gap: 0.75rem; }
.ars-race-rules fieldset { min-width: 0; margin: 0; padding: 0.65rem 0.8rem 0.8rem; border: 1px solid var(--ars-line); border-radius: 0.45rem; }
.ars-race-rules legend { padding-inline: 0.28rem; }
.ars-race-rules p { margin: 0.65rem 0 0; color: var(--ars-subtle); }
.ars-rules-grid { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); align-items: center; gap: 0.55rem 0.75rem; }
.ars-rules-grid + .ars-rules-grid:not(:empty) { margin-top: 0.65rem; }
.ars-rules-grid > :deep(.bng-input) { min-width: 0; }
@media (max-width: 620px) { .ars-rules-grid { grid-template-columns: 1fr; } }
</style>
