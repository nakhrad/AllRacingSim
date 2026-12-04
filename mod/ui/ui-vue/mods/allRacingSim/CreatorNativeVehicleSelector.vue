<template>
  <VehicleSelector v-if="available" />
</template>

<script setup>
import { onMounted } from "vue"
import { useBridge } from "@/bridge"
import VehicleSelector from "@/modules/vehicleselect/views/VehicleSelector.vue"
import { getVehiclePickerDraft } from "./creatorVehicleSelection.js"

const { lua } = useBridge()
const available = Boolean(getVehiclePickerDraft())

onMounted(() => {
  if (!available) lua.extensions.ui_router.navigate("menu.allRacingSim")
})
</script>
