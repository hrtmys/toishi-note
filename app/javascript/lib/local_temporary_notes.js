// Browser-only temporary notes (docs/product/temporary-note.md §3): kept in
// this tab's sessionStorage, never sent to the server. Pure over an injected
// Storage, so the controllers do the DOM work and the tests use a stub.

export const STORAGE_PREFIX = "toishi-note:temporary-notes:"
export const LOCAL_NOTE_PARAM = "local_note"
const ID_PATTERN = /^[0-9a-f]{32}$/
const TITLE_LIMIT = 30

// Per user, so a second account in the same tab never reads the first's notes.
export function storageKey(userId) {
  return `${STORAGE_PREFIX}${userId}`
}

export function isLocalNoteId(value) {
  return typeof value === "string" && ID_PATTERN.test(value)
}

// crypto.getRandomValues, unlike randomUUID, also works over plain http.
export function newLocalNoteId(randomBytes = (length) => crypto.getRandomValues(new Uint8Array(length))) {
  return Array.from(randomBytes(16), (byte) => byte.toString(16).padStart(2, "0")).join("")
}

// Same rule as Note#auto_set_title: the first non-blank line, stripped,
// cut to 30 characters with "..." the way Rails' truncate counts them.
export function autoTitle(content, fallback) {
  const line = String(content ?? "").split("\n").find((candidate) => candidate.trim() !== "")
  if (!line) return fallback

  const chars = Array.from(line.trim())
  return chars.length > TITLE_LIMIT ? `${chars.slice(0, TITLE_LIMIT - 3).join("")}...` : chars.join("")
}

function isNote(value) {
  return value && isLocalNoteId(value.id) && typeof value.content === "string" && typeof value.title === "string"
}

// A refused write (quota) reports why instead of throwing, so the caller
// can warn and keep the text in the editor.
function writeOutcome(write) {
  try {
    write()
    return { ok: true }
  } catch (error) {
    return { ok: false, error: error?.name === "QuotaExceededError" ? "quota" : "storage" }
  }
}

export class LocalNoteStore {
  constructor(storage, userId, { onChange = () => {} } = {}) {
    this.storage = storage
    this.key = storageKey(userId)
    this.onChange = onChange
  }

  all() {
    try {
      const parsed = JSON.parse(this.storage.getItem(this.key) || "[]")
      return Array.isArray(parsed) ? parsed.filter(isNote) : []
    } catch (_) {
      return []
    }
  }

  find(id) {
    return this.all().find((note) => note.id === id) || null
  }

  create({ folderId, title, titleCustomized = false, content = "" }, now, id = newLocalNoteId()) {
    const note = {
      id,
      folder_id: folderId == null || folderId === "" ? null : String(folderId),
      title,
      title_customized: titleCustomized,
      content,
      created_at: now,
      updated_at: now
    }
    const outcome = this.save([ ...this.all(), note ])
    return outcome.ok ? { ok: true, note } : outcome
  }

  update(id, changes, now) {
    const notes = this.all()
    const index = notes.findIndex((note) => note.id === id)
    if (index === -1) return { ok: false, error: "missing" }

    const note = { ...notes[index], ...changes }
    if ("content" in changes || "title" in changes) note.updated_at = now
    notes[index] = note
    const outcome = this.save(notes)
    return outcome.ok ? { ok: true, note } : outcome
  }

  remove(id) {
    const notes = this.all()
    if (!notes.some((note) => note.id === id)) return { ok: true }
    return this.save(notes.filter((note) => note.id !== id))
  }

  save(notes) {
    const outcome = writeOutcome(() => {
      if (notes.length === 0) this.storage.removeItem(this.key)
      else this.storage.setItem(this.key, JSON.stringify(notes))
    })
    if (outcome.ok) this.onChange(notes)
    return outcome
  }
}

// Sign-out clears every account's notes in this tab, not only the current one's.
export function clearAllLocalNotes(storage) {
  const keys = []
  for (let index = 0; index < storage.length; index++) {
    const key = storage.key(index)
    if (key?.startsWith(STORAGE_PREFIX)) keys.push(key)
  }
  keys.forEach((key) => storage.removeItem(key))
}

// The sidebar section lists this tab's notes after the timed ones, newest first.
export function sidebarOrder(notes) {
  return [ ...notes ].sort((a, b) => (b.updated_at - a.updated_at) || (b.created_at - a.created_at))
}

// Where each note shows: the open folder's file list, the sidebar section
// (always), and Organize's "not in a folder" group when its folder is gone.
export function placement(notes, folders, currentFolderId) {
  const current = currentFolderId ? String(currentFolderId) : null
  return {
    fileList: notes.filter((note) => current && note.folder_id === current && folders[note.folder_id]),
    sidebar: sidebarOrder(notes),
    orphans: sidebarOrder(notes.filter((note) => !folders[note.folder_id]))
  }
}

// Opens the note in its own folder when the folder still exists.
export function localNoteUrl(note, folders) {
  const params = new URLSearchParams()
  const folder = folders[note.folder_id]
  if (folder) {
    params.set("notebook_id", folder.notebook_id)
    params.set("folder_id", note.folder_id)
  }
  params.set(LOCAL_NOTE_PARAM, note.id)
  return `/?${params}`
}

// A row's render-relevant state: rows are rebuilt only when this changes,
// not on every keystroke of content.
export function rowsSignature(notes) {
  return JSON.stringify(sidebarOrder(notes).map((note) => [ note.id, note.title, note.folder_id ]))
}

// Export's file name, by the same rule as Exportable#export_basename.
export function exportFilename(title) {
  const base = String(title ?? "").trim().replace(/[/\\:*?"<>|]/g, "_").replace(/\.\.+/g, "_")
  return `${Array.from(base).slice(0, 60).join("") || "untitled"}.md`
}

// §6's confirm: images can't live in sessionStorage, so a note with any says they go.
export function switchConfirmKey(hasImages) {
  return hasImages ? "temporary_notes.local.switch_confirm_images" : "temporary_notes.local.switch_confirm"
}

// Only a 204 means the server note is gone; a redirect may be the sign-in page.
export function serverNoteDeleted(response) {
  return response?.status === 204
}
