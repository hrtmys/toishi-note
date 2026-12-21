// Pure decisions behind the temporary-note modal (docs/product/temporary-note.md §7).
// Times are Date objects or ISO strings; the controller does the DOM work.

const pad = (number) => String(number).padStart(2, "0")

// A datetime-local input's value ("YYYY-MM-DDTHH:MM") for +date+ in the browser's own zone.
export function localInputValue(date) {
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}T${pad(date.getHours())}:${pad(date.getMinutes())}`
}

// What the custom field starts at when nothing was picked yet: one day ahead.
export function defaultCustomValue(now) {
  return localInputValue(new Date(now.getTime() + 24 * 60 * 60 * 1000))
}

// The custom field's local value as an absolute ISO time, or null when it
// is empty, unparseable, or not in the future.
export function customExpiryIso(localValue, now) {
  if (!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}/.test(localValue || "")) return null
  const date = new Date(localValue)
  if (Number.isNaN(date.getTime()) || date.getTime() <= now.getTime()) return null
  return date.toISOString()
}

// What Create/Save does: hand a browser-only note to the local hook,
// refuse an invalid custom time, or submit the form to the server.
export function submitDecision({ mode, expiry, customValue, now }) {
  if (mode === "local") return { action: "local" }
  if (expiry !== "custom") return { action: "submit", expiresAt: "" }

  const expiresAt = customExpiryIso(customValue, now)
  return expiresAt ? { action: "submit", expiresAt } : { action: "invalid" }
}
