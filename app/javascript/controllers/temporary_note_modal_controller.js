import { Controller } from "@hotwired/stimulus"
import * as bootstrap from "bootstrap"
import { t } from "../lib/translations"
import { hideModal, installModalHideQueue } from "../lib/modal"
import { defaultCustomValue, localInputValue, submitDecision } from "../lib/temporary_note"
import { settleNoteSaves } from "./autosave_controller"

// The temporary-note modal: choose the mode and time limit before a note
// exists (create), or change them later (an existing note's noteUrl set).
export default class extends Controller {
  static targets = [ "form", "mode", "limit", "expiry", "customInput", "expiresAt", "submit" ]
  static values = { folderId: String, noteUrl: String, expiresAt: String }

  connect() {
    this.modal = bootstrap.Modal.getOrCreateInstance(this.element)
    this.modalState = installModalHideQueue(this.element, () => this.modal)
    if (this.expiresAtValue) this.customInputTarget.value = localInputValue(new Date(this.expiresAtValue))
    this.sync()
  }

  // Focus on Create/Save, so Enter with nothing changed takes the default.
  shown() {
    this.submitTarget.focus()
  }

  modeChanged() {
    this.sync()
  }

  expiryChanged() {
    this.sync()
    if (this.expiry !== "custom") return
    if (!this.customInputTarget.value) this.customInputTarget.value = defaultCustomValue(new Date())
    this.customInputTarget.focus()
  }

  customChanged() {
    this.customInputTarget.classList.remove("is-invalid")
  }

  // Radios don't submit on Enter by themselves; buttons handle their own.
  enter(event) {
    if (event.isComposing || event.target.tagName === "BUTTON") return
    event.preventDefault()
    this.formTarget.requestSubmit(this.submitTarget)
  }

  async submit(event) {
    if (this.settled) {
      this.settled = false
      return
    }

    const decision = submitDecision({ mode: this.mode, expiry: this.expiry, customValue: this.customInputTarget.value, now: new Date() })
    if (decision.action === "local") {
      event.preventDefault()
      this.handOffLocal()
      return
    }
    if (decision.action === "invalid") {
      event.preventDefault()
      this.customInputTarget.classList.add("is-invalid")
      this.customInputTarget.focus()
      return
    }

    this.expiresAtTarget.value = decision.expiresAt
    if (!this.noteUrlValue) return

    // Changing an existing note's limit bumps its version, so typed text must land first.
    event.preventDefault()
    this.submitTarget.disabled = true
    const ok = await settleNoteSaves(this.noteUrlValue)
    this.submitTarget.disabled = false
    if (!ok) {
      hideModal(this.modalState, this.modal)
      window.dispatchEvent(new CustomEvent("toast:show", { detail: { message: t("autosave.save_failed") } }))
      return
    }
    this.settled = true
    // A submit requested while this one is still dispatching is silently dropped.
    setTimeout(() => this.formTarget.requestSubmit(this.submitTarget))
  }

  // TODO(phase 2): browser-only notes. Listeners create the sessionStorage
  // note (create-local) or move this server note into one (switch-to-local).
  handOffLocal() {
    const name = this.noteUrlValue ? "switch-to-local" : "create-local"
    this.dispatch(name, { prefix: "temporary-note", detail: { folderId: this.folderIdValue, noteUrl: this.noteUrlValue || null } })
    hideModal(this.modalState, this.modal)
  }

  sync() {
    this.limitTarget.classList.toggle("d-none", this.mode === "local")
    const custom = this.expiry === "custom"
    this.customInputTarget.disabled = !custom
    this.customInputTarget.classList.toggle("d-none", !custom)
  }

  get mode() {
    return this.modeTargets.find((input) => input.checked)?.value
  }

  get expiry() {
    return this.expiryTargets.find((input) => input.checked)?.value
  }
}
