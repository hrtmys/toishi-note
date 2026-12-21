import { Controller } from "@hotwired/stimulus"
import { t } from "../lib/translations"
import {
  LocalNoteStore, autoTitle, exportFilename, isLocalNoteId, localNoteUrl, placement, rowsSignature,
  serverNoteDeleted, switchConfirmKey
} from "../lib/local_temporary_notes"
import { settleNoteSaves } from "./autosave_controller"

const CHANGED_EVENT = "local-temporary-notes:changed"

function sessionStorageOrNull() {
  try {
    return window.sessionStorage
  } catch (_) {
    return null // storage disabled: every read is empty, every write reports a failure
  }
}

// This tab's browser-only notes for the signed-in account. Every write
// tells the page, so rows anywhere follow edits made anywhere else.
export function openLocalNoteStore() {
  const userId = document.querySelector('meta[name="current-user-id"]')?.content || ""
  return new LocalNoteStore(sessionStorageOrNull(), userId, {
    onChange: () => window.dispatchEvent(new CustomEvent(CHANGED_EVENT))
  })
}

export function toast(message) {
  window.dispatchEvent(new CustomEvent("toast:show", { detail: { message } }))
}

// The visit replaces the toast container, so the toast waits for the new page.
export function visitWithToast(url, message) {
  document.addEventListener("turbo:load", () => setTimeout(() => toast(message)), { once: true })
  window.Turbo.visit(url)
}

// Built in the browser from this tab's copy, so it works offline and sends nothing.
export function downloadMarkdown(title, content) {
  const url = URL.createObjectURL(new Blob([ content ], { type: "text/markdown" }))
  const link = Object.assign(document.createElement("a"), { href: url, download: exportFilename(title) })
  link.dataset.turbo = "false"
  document.body.append(link)
  link.click()
  link.remove()
  setTimeout(() => URL.revokeObjectURL(url))
}

export function defaultLocalTitle() {
  return t("temporary_notes.local.default_title")
}

// Places this tab's browser-only temporary notes (docs/product/temporary-note.md
// §3) into the server-rendered file list, sidebar section and Organize view, and
// handles what the modal hands over: creating one, or moving a server note into one.
export default class extends Controller {
  static targets = [ "fileRowTemplate", "sidebarRowTemplate", "organizeRowTemplate", "emptyFiles", "organizeOrphans" ]
  static values = { folders: Object, currentFolderId: String, currentId: String, handedOff: String }

  connect() {
    this.store = openLocalNoteStore()
    // The server took this note's content (§5, §6); only now is the copy dropped.
    if (isLocalNoteId(this.handedOffValue)) this.store.remove(this.handedOffValue)

    this.signature = null
    this.renderBound = () => this.render()
    window.addEventListener(CHANGED_EVENT, this.renderBound)
    this.render()
  }

  disconnect() {
    window.removeEventListener(CHANGED_EVENT, this.renderBound)
  }

  // Rebuilt only when a title, folder or the set of notes changes, not on every keystroke.
  render() {
    const notes = this.store.all()
    const signature = rowsSignature(notes)
    if (signature === this.signature) return
    this.signature = signature

    this.element.querySelectorAll("[data-local-note-row]").forEach((row) => row.remove())
    const { fileList, sidebar, orphans } = placement(notes, this.foldersValue, this.currentFolderIdValue)
    this.renderFileList(fileList)
    this.renderSidebar(sidebar)
    this.renderOrganize(notes, orphans)
  }

  // Server rows' note-sort ordering (pinned, then updated) takes these in too.
  renderFileList(notes) {
    const container = document.getElementById("notes-list")
    if (!container) return

    this.emptyFilesTargets.forEach((empty) => empty.classList.toggle("d-none", notes.length > 0))
    if (notes.length === 0) return

    let list = container.querySelector("[data-note-sort-target='list']")
    if (!list) {
      list = Object.assign(document.createElement("ul"), { className: "list-unstyled mb-0 pe-2" })
      list.dataset.noteSortTarget = "list"
      list.dataset.localNoteRow = ""
      container.append(list)
    }
    notes.forEach((note) => {
      const row = this.row(this.fileRowTemplateTarget, note)
      Object.assign(row.dataset, {
        updatedAt: Math.floor(note.updated_at / 1000),
        createdAt: Math.floor(note.created_at / 1000),
        title: note.title.toLowerCase()
      })
      list.append(row)
    })
  }

  // After the timed notes, newest first; the pane shows while either kind exists.
  renderSidebar(notes) {
    const list = document.getElementById("temporary-notes-list")
    if (!list) return

    notes.forEach((note) => {
      const row = this.row(this.sidebarRowTemplateTarget, note)
      row.querySelector("[data-local-note-link]").title = this.foldersValue[note.folder_id]?.label || t("temporary_notes.local.no_folder")
      list.append(row)
    })
    document.getElementById("temporary-notes-pane")?.classList.toggle("d-none", list.children.length === 0)
  }

  renderOrganize(notes, orphans) {
    this.element.querySelectorAll("[data-organize-target='noteList'][data-folder-id]").forEach((list) => {
      notes.filter((note) => note.folder_id === list.dataset.folderId)
        .forEach((note) => list.append(this.row(this.organizeRowTemplateTarget, note)))
    })

    if (!this.hasOrganizeOrphansTarget) return
    const list = this.organizeOrphansTarget.querySelector("[data-organize-target='localOrphanList']")
    orphans.forEach((note) => list.append(this.row(this.organizeRowTemplateTarget, note)))
    this.organizeOrphansTarget.classList.toggle("d-none", orphans.length === 0)
  }

  row(template, note) {
    const row = template.content.firstElementChild.cloneNode(true)
    row.dataset.localNoteRow = ""
    row.dataset.localNoteId = note.id
    row.querySelector("[data-local-note-title]").textContent = note.title
    const link = row.querySelector("[data-local-note-link]")
    if (link) link.href = localNoteUrl(note, this.foldersValue)
    if (note.id === this.currentIdValue && link) row.classList.add("bg-secondary", "text-white")
    return row
  }

  noteFor(event) {
    return this.store.find(event.currentTarget.closest("[data-local-note-id]")?.dataset.localNoteId)
  }

  export(event) {
    const note = this.noteFor(event)
    if (note) downloadMarkdown(note.title, note.content)
  }

  delete(event) {
    const note = this.noteFor(event)
    if (!note || !window.confirm(event.params.confirm)) return

    if (!this.store.remove(note.id).ok) return
    if (note.id === this.currentIdValue) {
      visitWithToast(this.withoutLocalNote(), t("temporary_notes.local.deleted"))
    } else {
      toast(t("temporary_notes.local.deleted"))
    }
  }

  // Same as the server rows' prompt-form: a blank answer changes nothing.
  rename(event) {
    const note = this.noteFor(event)
    if (!note) return
    const name = window.prompt(event.params.prompt, note.title)
    if (!name || name.trim() === "") return

    const outcome = this.store.update(note.id, { title: name.trim(), title_customized: true }, Date.now())
    toast(outcome.ok ? t("temporary_notes.local.renamed") : t("temporary_notes.local.quota"))
  }

  // Organize's drag-and-drop, for a browser-only row: a reparent in this tab only.
  moved(event) {
    const { id, folderId } = event.detail
    const outcome = this.store.update(id, { folder_id: String(folderId) }, Date.now())
    if (outcome.ok) {
      toast(t("organize.note_moved"))
    } else {
      toast(t("temporary_notes.local.quota"))
      this.signature = null
      this.render()
    }
  }

  // The new-note modal's "Don't keep": nothing reaches the server.
  createLocal(event) {
    const outcome = this.store.create({ folderId: event.detail.folderId, title: defaultLocalTitle() }, Date.now())
    if (!outcome.ok) {
      toast(t("temporary_notes.local.quota"))
      return
    }
    visitWithToast(localNoteUrl(outcome.note, this.foldersValue), t("temporary_notes.local.created"))
  }

  // §6 "Keep until… → Don't keep": the content lands in this tab before
  // the server note is deleted, so a failure on either side loses nothing.
  switchToLocal(event) {
    if (this.switching || !window.confirm(t(switchConfirmKey(event.detail.hasImages)))) {
      event.preventDefault()
      return
    }
    // Held until the page leaves, or until a failure leaves the note where it was.
    this.switching = true
    this.moveServerNoteHere(event.detail).then((moved) => { this.switching = moved }, () => { this.switching = false })
  }

  async moveServerNoteHere({ folderId, noteUrl }) {
    if (!(await settleNoteSaves(noteUrl))) {
      toast(t("autosave.save_failed"))
      return false
    }

    const content = document.querySelector("textarea[name='note[content]']")?.value ?? ""
    const title = document.getElementById("note_title_input")?.value ?? ""
    const titleCustomized = title.trim() !== "" && title !== autoTitle(content, defaultLocalTitle())
    const created = this.store.create({ folderId, title: title.trim() === "" ? autoTitle(content, defaultLocalTitle()) : title, titleCustomized, content }, Date.now())
    if (!created.ok) {
      toast(t("temporary_notes.local.quota"))
      return false
    }

    // The copy stays even then: if the delete did land, it's the only one left.
    if (!(await this.deleteServerNote(noteUrl))) {
      toast(t("temporary_notes.local.switch_failed"))
      return false
    }
    visitWithToast(localNoteUrl(created.note, this.foldersValue), t("temporary_notes.local.switched"))
    return true
  }

  // moved_to_tab gets a bare 204 instead of the usual redirect and toast;
  // a redirect (an expired sign-in) isn't followed and counts as a failure.
  async deleteServerNote(noteUrl) {
    const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content
    const url = new URL(noteUrl, window.location.href)
    url.searchParams.set("moved_to_tab", "1")
    try {
      const response = await fetch(url, {
        method: "DELETE",
        redirect: "manual",
        headers: { Accept: "text/html", ...(csrfToken ? { "X-CSRF-Token": csrfToken } : {}) }
      })
      return serverNoteDeleted(response)
    } catch (_) {
      return false
    }
  }

  withoutLocalNote() {
    const url = new URL(window.location.href)
    url.searchParams.delete("local_note")
    return url.href
  }
}
