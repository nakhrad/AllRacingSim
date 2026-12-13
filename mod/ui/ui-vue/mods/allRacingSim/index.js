import { useBridge } from "@/bridge"
import Paddock from "./Paddock.vue"
import CreatorNativeVehicleSelector from "./CreatorNativeVehicleSelector.vue"

const sourceId = "allRacingSim.routes"
const pauseButtonId = "allRacingSim-paddock"
const route = {
  name: "menu.allRacingSim",
  path: "/all-racing-sim",
  component: Paddock,
  meta: { luaRoute: { title: "AllRacingSim", backTarget: "menu.others" } },
}
const debriefRoute = {
  ...route,
  name: "menu.allRacingSimDebrief",
  path: "/all-racing-sim-debrief",
  props: { initialPage: "weekend" },
}
const vehiclePickerRoute = {
  name: "menu.allRacingSimVehiclePicker",
  path: "/all-racing-sim-vehicle-picker",
  component: CreatorNativeVehicleSelector,
  meta: {
    clickThrough: true,
    infoBar: { visible: true, showSysInfo: false },
    uiApps: { shown: false },
    topBar: { visible: true },
    gridSelector: {
      backendName: "vehicleSelector",
      routePath: "/all-racing-sim-vehicle-picker",
      defaultPath: { keys: ["allModels"] },
    },
    luaRoute: {
      title: "Choose vehicle",
      backTarget: route.name,
      onEnter: "ui_gridSelectorRouteLifecycleCallbacks.onRouteEnter",
      onMount: "ui_gridSelectorRouteLifecycleCallbacks.onRouteMount",
      onLeave: "ui_gridSelectorRouteLifecycleCallbacks.onRouteLeave",
      scopeTree: { "grid-selector-grid": {
        "grid-selector-details": { backTarget: "grid-selector-grid", backTargetType: "scope" },
      } },
    },
  },
}

function addMainMenuButton(addButton) {
  addButton({ title: "AllRacingSim", iconId: "stopwatchArrows02", action: route.name })
}

export async function onLoad() {
  const { lua, events } = useBridge()
  const routes = [route, debriefRoute, vehiclePickerRoute]
  window.bngRoutes.add([{ path: sourceId, routes }])
  const registration = await lua.extensions.ui_router_routeManager.registerModRoutes(sourceId,
    routes.map(({ name, path, meta }) => ({ name, path, meta })))
  if (registration?.success) {
    events.on("MainMenuButtons", addMainMenuButton)
    events.emit("BroadcastMainMenuButtons")
  } else {
    window.bngRoutes.remove([sourceId])
    console.error("AllRacingSim menu registration failed", registration?.errors)
  }

  const pauseRegistration = await lua.extensions.ui_pause_actions.registerModButton({
    id: pauseButtonId,
    tabId: "mods",
    label: "AllRacingSim",
    icon: "stopwatchArrows02",
    componentName: "/ui/ui-vue/mods/allRacingSim/Paddock.vue",
    props: { compact: true },
  })
  if (!pauseRegistration?.success) console.error("AllRacingSim pause button registration failed", pauseRegistration?.reason)
}

export async function onUnload() {
  const { lua, events } = useBridge()
  events.off("MainMenuButtons", addMainMenuButton)
  window.bngRoutes.remove([sourceId])
  await Promise.all([
    lua.extensions.ui_router_routeManager.unregisterModRoutes(sourceId, { fallbackRoute: "menu" }),
    lua.extensions.ui_pause_actions.unregisterModButton(pauseButtonId),
  ])
}
