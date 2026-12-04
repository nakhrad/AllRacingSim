<template>
  <PracticeReadout v-if="practice?.active" :practice="practice" hud />
</template>

<script setup>
import { onMounted, onUnmounted, ref } from "vue"
import { useBridge } from "@/bridge"
import { runRaw } from "@/bridge/libs/Lua.js"
import PracticeReadout from "../../../ui-vue/mods/allRacingSim/PracticeReadout.vue"

const { events } = useBridge()
const practice = ref(null)
let receivedInitialEvent = false

function receivePractice(snapshot) {
  receivedInitialEvent = true
  practice.value = snapshot ?? null
}

function receiveSession(state) {
  receivePractice(state?.practice)
}

onMounted(async () => {
  events.on("AllRacingSimState", receiveSession)
  events.on("AllRacingSimPracticeState", receivePractice)
  try {
    const snapshot = await runRaw("allRacingSim and allRacingSim.getState().practice")
    if (!receivedInitialEvent) receivePractice(snapshot)
  } catch (error) {
    console.error("Could not read the AllRacingSim practice session.", error)
  }
})

onUnmounted(() => {
  events.off("AllRacingSimState", receiveSession)
  events.off("AllRacingSimPracticeState", receivePractice)
})
</script>
