import { describe, it } from "node:test"
import assert from "node:assert/strict"
import {
  LocalNoteStore, STORAGE_PREFIX, autoTitle, clearAllLocalNotes, exportFilename, isLocalNoteId, localNoteUrl,
  newLocalNoteId, placement, rowsSignature, serverNoteDeleted, sidebarOrder, storageKey, switchConfirmKey
} from "../../app/javascript/lib/local_temporary_notes.js"

// A Storage stand-in; quotaAt makes setItem refuse values longer than that.
class MemoryStorage {
  constructor({ quotaAt = Infinity } = {}) {
    this.map = new Map()
    this.quotaAt = quotaAt
  }
  get length() { return this.map.size }
  key(index) { return [ ...this.map.keys() ][index] ?? null }
  getItem(key) { return this.map.has(key) ? this.map.get(key) : null }
  setItem(key, value) {
    if (value.length > this.quotaAt) throw Object.assign(new Error("full"), { name: "QuotaExceededError" })
    this.map.set(key, String(value))
  }
  removeItem(key) { this.map.delete(key) }
}

const ID_A = "a".repeat(32)
const ID_B = "b".repeat(32)
const ID_C = "c".repeat(32)
const folders = { 7: { notebook_id: 3, label: "Drafts / Prompts" }, 8: { notebook_id: 3, label: "Drafts / Mail" } }

function note(id, overrides = {}) {
  return { id, folder_id: "7", title: "T", title_customized: false, content: "", created_at: 1000, updated_at: 1000, ...overrides }
}

describe("storage key and ids", () => {
  it("keys the notes by user id", () => {
    assert.equal(storageKey(42), `${STORAGE_PREFIX}42`)
    assert.notEqual(storageKey(1), storageKey(2))
  })

  it("makes 32 lowercase hex characters from 16 random bytes", () => {
    const id = newLocalNoteId(() => Uint8Array.from({ length: 16 }, (_, index) => index * 17))
    assert.equal(id, "00112233445566778899aabbccddeeff")
    assert.ok(isLocalNoteId(id))
  })

  it("accepts only that shape as an id", () => {
    for (const bad of [ "", "A".repeat(32), "a".repeat(31), "a".repeat(33), "../etc", "<script>", null, 12 ]) {
      assert.equal(isLocalNoteId(bad), false, String(bad))
    }
  })
})

describe("LocalNoteStore", () => {
  it("never shows one account's notes to another in the same tab", () => {
    const storage = new MemoryStorage()
    new LocalNoteStore(storage, 1).create({ folderId: 7, title: "Mine", content: "secret" }, 5, ID_A)

    assert.deepEqual(new LocalNoteStore(storage, 2).all(), [])
    assert.equal(new LocalNoteStore(storage, 1).find(ID_A).content, "secret")
  })

  it("stores the spec's shape with the folder id as a string", () => {
    const store = new LocalNoteStore(new MemoryStorage(), 1)
    const { note: created } = store.create({ folderId: 7, title: "Draft", content: "body" }, 5, ID_A)

    assert.deepEqual(created, { id: ID_A, folder_id: "7", title: "Draft", title_customized: false, content: "body", created_at: 5, updated_at: 5 })
    assert.deepEqual(store.all(), [ created ])
  })

  it("keeps any number of notes", () => {
    const store = new LocalNoteStore(new MemoryStorage(), 1)
    store.create({ folderId: 7, title: "1" }, 1, ID_A)
    store.create({ folderId: 7, title: "2" }, 2, ID_B)
    store.create({ folderId: 8, title: "3" }, 3, ID_C)
    assert.equal(store.all().length, 3)
  })

  it("moves updated_at on a content or title edit but not on a move", () => {
    const store = new LocalNoteStore(new MemoryStorage(), 1)
    store.create({ folderId: 7, title: "Draft" }, 5, ID_A)

    assert.equal(store.update(ID_A, { content: "x" }, 9).note.updated_at, 9)
    assert.equal(store.update(ID_A, { folder_id: "8" }, 20).note.updated_at, 9)
    assert.equal(store.find(ID_A).folder_id, "8")
  })

  it("reports a quota refusal instead of throwing, and keeps the last good copy", () => {
    const store = new LocalNoteStore(new MemoryStorage({ quotaAt: 200 }), 1)
    store.create({ folderId: 7, title: "Draft", content: "short" }, 5, ID_A)

    const outcome = store.update(ID_A, { content: "あ".repeat(500) }, 6)
    assert.deepEqual(outcome, { ok: false, error: "quota" })
    assert.equal(store.find(ID_A).content, "short")
  })

  it("reports a missing storage as a failed write and reads nothing", () => {
    const store = new LocalNoteStore(null, 1)
    assert.deepEqual(store.all(), [])
    assert.deepEqual(store.create({ folderId: 7, title: "x" }, 1, ID_A), { ok: false, error: "storage" })
  })

  it("says when a note it was asked to update is gone", () => {
    assert.deepEqual(new LocalNoteStore(new MemoryStorage(), 1).update(ID_A, { content: "x" }, 1), { ok: false, error: "missing" })
  })

  it("tells the page after each successful write only", () => {
    const changes = []
    const store = new LocalNoteStore(new MemoryStorage({ quotaAt: 200 }), 1, { onChange: (notes) => changes.push(notes.length) })
    store.create({ folderId: 7, title: "Draft" }, 1, ID_A)
    store.update(ID_A, { content: "x".repeat(500) }, 2)
    store.remove(ID_A)
    assert.deepEqual(changes, [ 1, 0 ])
  })

  it("drops the storage key once the last note is removed", () => {
    const storage = new MemoryStorage()
    const store = new LocalNoteStore(storage, 1)
    store.create({ folderId: 7, title: "Draft" }, 1, ID_A)
    store.remove(ID_A)
    assert.equal(storage.length, 0)
  })

  it("ignores corrupt or foreign data under its key", () => {
    const storage = new MemoryStorage()
    storage.setItem(storageKey(1), "{not json")
    assert.deepEqual(new LocalNoteStore(storage, 1).all(), [])

    storage.setItem(storageKey(1), JSON.stringify([ { id: "../x", title: "t", content: "c" }, note(ID_A) ]))
    assert.deepEqual(new LocalNoteStore(storage, 1).all().map((entry) => entry.id), [ ID_A ])
  })
})

describe("clearAllLocalNotes", () => {
  it("clears every account's notes and leaves other keys alone", () => {
    const storage = new MemoryStorage()
    new LocalNoteStore(storage, 1).create({ folderId: 7, title: "a" }, 1, ID_A)
    new LocalNoteStore(storage, 2).create({ folderId: 7, title: "b" }, 1, ID_B)
    storage.setItem("editorMode", "split")

    clearAllLocalNotes(storage)

    assert.deepEqual([ ...storage.map.keys() ], [ "editorMode" ])
  })
})

describe("autoTitle", () => {
  it("takes the first non-blank line, stripped", () => {
    assert.equal(autoTitle("\n  \n  先生へのメッセージ  \nbody", "Untitled"), "先生へのメッセージ")
  })

  it("falls back when there is no text", () => {
    assert.equal(autoTitle("", "Untitled"), "Untitled")
    assert.equal(autoTitle(" \n\t\n", "Untitled"), "Untitled")
  })

  it("cuts at 30 characters like Rails' truncate, counting surrogate pairs once", () => {
    assert.equal(autoTitle("x".repeat(30), "U"), "x".repeat(30))
    assert.equal(autoTitle("x".repeat(31), "U"), `${"x".repeat(27)}...`)
    assert.equal(autoTitle("😀".repeat(31), "U"), `${"😀".repeat(27)}...`)
  })
})

describe("ordering and placement", () => {
  const older = note(ID_A, { updated_at: 100, created_at: 100 })
  const newer = note(ID_B, { updated_at: 300, created_at: 200, folder_id: "8" })
  const orphan = note(ID_C, { updated_at: 200, created_at: 50, folder_id: "99" })

  it("lists the sidebar newest first", () => {
    assert.deepEqual(sidebarOrder([ older, orphan, newer ]).map((entry) => entry.id), [ ID_B, ID_C, ID_A ])
  })

  it("puts only the open folder's notes in the file list, and every note in the sidebar", () => {
    const placed = placement([ older, newer, orphan ], folders, "7")
    assert.deepEqual(placed.fileList.map((entry) => entry.id), [ ID_A ])
    assert.equal(placed.sidebar.length, 3)
  })

  it("keeps a note whose folder is gone in the sidebar and Organize's orphan group", () => {
    const placed = placement([ orphan ], folders, "99")
    assert.deepEqual(placed.fileList, [])
    assert.deepEqual(placed.sidebar.map((entry) => entry.id), [ ID_C ])
    assert.deepEqual(placed.orphans.map((entry) => entry.id), [ ID_C ])
  })

  it("places nothing in the file list when no folder is open", () => {
    assert.deepEqual(placement([ older ], folders, "").fileList, [])
  })
})

describe("localNoteUrl", () => {
  it("opens the note in its folder, carrying only its random id", () => {
    assert.equal(localNoteUrl(note(ID_A, { title: "secret title", content: "secret" }), folders), `/?notebook_id=3&folder_id=7&local_note=${ID_A}`)
  })

  it("opens a note whose folder is gone without a folder", () => {
    assert.equal(localNoteUrl(note(ID_A, { folder_id: "99" }), folders), `/?local_note=${ID_A}`)
  })
})

describe("rowsSignature", () => {
  it("changes with a title or folder, not with content", () => {
    const base = rowsSignature([ note(ID_A) ])
    assert.equal(rowsSignature([ note(ID_A, { content: "typed" }) ]), base)
    assert.notEqual(rowsSignature([ note(ID_A, { title: "New" }) ]), base)
    assert.notEqual(rowsSignature([ note(ID_A, { folder_id: "8" }) ]), base)
  })
})

describe("exportFilename", () => {
  it("follows the server's export rule", () => {
    assert.equal(exportFilename("a/b:c?"), "a_b_c_.md")
    assert.equal(exportFilename(".."), "_.md")
    assert.equal(exportFilename("  "), "untitled.md")
    assert.equal(exportFilename("x".repeat(70)), `${"x".repeat(60)}.md`)
  })
})

describe("switchConfirmKey", () => {
  it("warns that images go when the note has any", () => {
    assert.equal(switchConfirmKey(true), "temporary_notes.local.switch_confirm_images")
  })

  it("uses the plain confirm otherwise", () => {
    assert.equal(switchConfirmKey(false), "temporary_notes.local.switch_confirm")
    assert.equal(switchConfirmKey(undefined), "temporary_notes.local.switch_confirm")
  })
})

describe("serverNoteDeleted", () => {
  it("is true only for the switch's 204", () => {
    assert.equal(serverNoteDeleted({ status: 204, type: "basic" }), true)
  })

  it("is false for an unfollowed redirect, such as an expired sign-in", () => {
    assert.equal(serverNoteDeleted({ status: 0, type: "opaqueredirect" }), false)
  })

  it("is false for a followed redirect that landed on a page, and for errors", () => {
    assert.equal(serverNoteDeleted({ status: 200, type: "basic", redirected: true }), false)
    assert.equal(serverNoteDeleted({ status: 404, type: "basic" }), false)
    assert.equal(serverNoteDeleted({ status: 422, type: "basic" }), false)
    assert.equal(serverNoteDeleted(undefined), false)
  })
})
