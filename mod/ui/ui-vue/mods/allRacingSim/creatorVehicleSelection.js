const storageKey = "allRacingSim.creator.vehicleSelection"
let pendingDraft = null

export const creatorVehiclePickerContext = Symbol("AllRacingSim vehicle picker")

export function keepVehiclePickerDraft(draft, presetId, target) {
  pendingDraft = JSON.parse(JSON.stringify({ draft, presetId, target }))
  try {
    sessionStorage.setItem(storageKey, JSON.stringify(pendingDraft))
  } catch {
    // The in-memory copy handles navigation within the current UI.
  }
}

export function getVehiclePickerDraft() {
  if (pendingDraft) return pendingDraft
  try {
    return JSON.parse(sessionStorage.getItem(storageKey) || "null")
  } catch {
    return null
  }
}

export function clearVehiclePickerDraft() {
  pendingDraft = null
  try {
    sessionStorage.removeItem(storageKey)
  } catch {
    // A restricted browser may only have the in-memory copy.
  }
}
