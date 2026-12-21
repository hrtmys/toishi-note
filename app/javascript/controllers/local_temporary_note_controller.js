import { Controller } from "@hotwired/stimulus"
import { t } from "../lib/translations"
import { autoTitle } from "../lib/local_temporary_notes"
import { defaultLocalTitle, downloadMarkdown, openLocalNoteStore, toast, visitWithToast } from "./local_temporary_notes_controller"

function knownFolders() {
  try {
    return JSON.parse(document.querySelector("[data-local-temporary-notes-folders-value]")?.dataset.localTemporaryNotesFoldersValue || "{}")
  } catch (_) {
    return {}
  }
}

// An open browser-only temporary note (docs/product/temporary-note.md §3):
// fills the server's empty shell from this tab's sessionStorage and saves
// every edit back there. Its content reaches the server only through handOff.
export default class extends Controller {
  static targets = [ "title", "content", "missingBanner", "sends" ]
  static values = { id: String }

  connect() {
    this.store = openLocalNoteStore()
    this.note = this.store.find(this.idValue)
    this.syncOnlineBound = () => this.syncOnline()
    window.addEventListener("online", this.syncOnlineBound)
    window.addEventListener("offline", this.syncOnlineBound)

    if (this.note) {
      this.titleTarget.value = this.note.title
      this.contentTarget.value = this.note.content
      this.refreshPreview()
    } else {
      this.missing()
    }
    this.syncOnline()
  }

  disconnect() {
    window.removeEventListener("online", this.syncOnlineBound)
    window.removeEventListener("offline", this.syncOnlineBound)
  }

  // Another tab, a closed session, or a sign-out: there's nothing here to edit.
  missing() {
    this.missingBannerTarget.classList.remove("d-none")
    this.titleTarget.readOnly = true
    this.contentTarget.readOnly = true
  }

  // The editor controller renders on its own connect; this covers it having connected first.
  refreshPreview() {
    const editor = this.contentTarget.closest("[data-controller~='editor']")
    this.application.getControllerForElementAndIdentifier(editor, "editor")?.renderPreviewNow()
  }

  // Only the actions that send something need the network (§3).
  syncOnline() {
    this.sendsTargets.forEach((element) => { element.disabled = !this.note || !navigator.onLine })
  }

  contentInput() {
    if (!this.note) return
    const content = this.contentTarget.value
    const changes = { content }
    if (!this.note.title_customized) {
      changes.title = autoTitle(content, defaultLocalTitle())
      if (document.activeElement !== this.titleTarget) this.titleTarget.value = changes.title
    }
    this.write(changes)
  }

  // A cleared title hands control back to the first line, as on the server.
  titleInput() {
    if (!this.note) return
    const value = this.titleTarget.value
    this.write(value.trim() === ""
      ? { title: autoTitle(this.contentTarget.value, defaultLocalTitle()), title_customized: false }
      : { title: value, title_customized: true })
  }

  titleBlur() {
    if (this.note && this.titleTarget.value.trim() === "") this.titleTarget.value = this.note.title
  }

  // A refused write keeps the text in the editor and says so, once per run of failures.
  write(changes) {
    const outcome = this.store.update(this.idValue, changes, Date.now())
    if (outcome.ok) {
      this.note = outcome.note
      this.warned = false
    } else if (outcome.error !== "missing" && !this.warned) {
      this.warned = true
      toast(t("temporary_notes.local.quota"))
    }
  }

  export() {
    if (this.note) downloadMarkdown(this.titleTarget.value.trim() || this.note.title, this.contentTarget.value)
  }

  delete(event) {
    if (!this.note || !window.confirm(event.params.confirm)) return

    if (!this.store.remove(this.idValue).ok) return
    const url = new URL(window.location.href)
    url.searchParams.delete("local_note")
    visitWithToast(url.href, t("temporary_notes.local.deleted"))
  }

  // Send to Scrap, Save as Markdown, or a time limit (§5, §6): fills the
  // form's empty fields from the editor at the moment of the click. The copy
  // in this tab is removed only once the server has taken it.
  handOff(event) {
    const form = event.target
    // The modal's own submit action runs first and may have kept it (an invalid time, "Don't keep").
    if (event.defaultPrevented || form.querySelector("input[name='mode']:checked")?.value === "local") return

    const block = (message) => {
      event.preventDefault()
      if (message) toast(message)
    }
    if (!this.note) return block()
    if (!navigator.onLine) return block(t("temporary_notes.local.offline"))
    // A new server note needs the folder; Send to Scrap doesn't.
    if (form.querySelector("input[name='note_type']") && !knownFolders()[this.note.folder_id]) {
      return block(t("temporary_notes.local.needs_folder"))
    }

    const values = {
      folder_id: this.note.folder_id ?? "",
      title: this.note.title_customized ? this.titleTarget.value : "",
      content: this.contentTarget.value,
      local_note_id: this.idValue
    }
    form.querySelectorAll("[data-local-note-field]").forEach((field) => { field.value = values[field.dataset.localNoteField] })
  }
}
