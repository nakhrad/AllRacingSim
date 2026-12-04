<template>
  <div class="ars-vehicle-choice">
    <img v-if="preview && !failedPreview" :src="preview" alt="" @error="failedPreview = true">
    <div>
      <strong>{{ configLabel }}</strong>
      <small v-if="modelLabel && modelLabel !== configLabel">{{ modelLabel }}</small>
    </div>
    <BngButton accent="outlined" :aria-label="label"
      :disabled="disabled || !picker" @click="picker?.open(target)">Choose vehicle</BngButton>
  </div>
</template>

<script setup>
import { computed, inject, ref, watch } from "vue"
import { BngButton } from "@/common/components/base"
import { creatorVehiclePickerContext } from "./creatorVehicleSelection.js"

const props = defineProps({
  model: String,
  config: String,
  target: { type: String, required: true },
  label: { type: String, default: "Choose vehicle" },
  disabled: Boolean,
})
const emit = defineEmits(["update:model", "update:config"])
const picker = inject(creatorVehiclePickerContext, null)
const failedPreview = ref(false)
const modelInfo = computed(() => picker?.content.value.models?.find(item => item.id === props.model))
const configInfo = computed(() => picker?.content.value.configs?.[props.model]?.find(item => item.id === props.config))
const modelLabel = computed(() => modelInfo.value?.label || props.model)
const configLabel = computed(() => configInfo.value?.label || props.config?.split("/").at(-1)?.replace(/\.pc$/i, "") || "Choose a configuration")
const preview = computed(() => {
  const path = configInfo.value?.preview || modelInfo.value?.preview
  return typeof path === "string" && (path.startsWith("/vehicles/") || path.startsWith("/ui/")) ? path : ""
})

watch(() => props.model, model => { if (model) picker?.load(model) }, { immediate: true })
watch(preview, () => { failedPreview.value = false })
watch(() => picker?.result.value, result => {
  if (result?.target !== props.target || !result.model || !result.config) return
  emit("update:model", result.model)
  emit("update:config", result.config)
  picker.clearResult()
}, { immediate: true })
</script>

<style scoped>
.ars-vehicle-choice {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 0.65rem;
  min-width: 0;
  padding: 0.55rem;
  border: 1px solid var(--ars-line);
  border-radius: 0.4rem;
  background: #101b21;
}
.ars-vehicle-choice img {
  width: 6.35rem;
  max-height: 3.6rem;
  object-fit: cover;
  border-radius: 0.25rem;
}
.ars-vehicle-choice > div { display: grid; flex: 1 1 auto; overflow-wrap: anywhere; }
.ars-vehicle-choice small { color: var(--ars-subtle); }
</style>
