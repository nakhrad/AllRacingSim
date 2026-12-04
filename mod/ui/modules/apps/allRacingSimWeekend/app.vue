<template>
  <WeekendTiming v-if="weekend?.active && weekend.live" :live="weekend.live" :session="weekend.current" hud />
</template>

<script setup>
import { onMounted, onUnmounted, ref } from "vue"
import { useBridge } from "@/bridge"
import { runRaw } from "@/bridge/libs/Lua.js"
import WeekendTiming from "../../../ui-vue/mods/allRacingSim/WeekendTiming.vue"

const { events } = useBridge()
const weekend = ref(null)
let receivedEvent = false
let mounted = false

function receiveWeekend(snapshot) {
  receivedEvent = true
  weekend.value = snapshot ?? null
}

function receiveState(state) {
  receiveWeekend(state?.weekend)
}

onMounted(async () => {
  mounted = true
  events.on("AllRacingSimState", receiveState)
  events.on("AllRacingSimWeekendState", receiveWeekend)
  try {
    const snapshot = await runRaw("allRacingSim and allRacingSim.getState().weekend")
    if (mounted && !receivedEvent) receiveWeekend(snapshot)
  } catch (error) {
    if (mounted) console.error("Could not read the AllRacingSim weekend session.", error)
  }
})

onUnmounted(() => {
  mounted = false
  events.off("AllRacingSimState", receiveState)
  events.off("AllRacingSimWeekendState", receiveWeekend)
})
</script>
