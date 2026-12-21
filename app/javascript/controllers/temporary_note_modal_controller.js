import { Controller } from "@hotwired/stimulus"
import * as bootstrap from "bootstrap"
import { t } from "../lib/translations"
import { hideModal, installModalHideQueue } from "../lib/modal"
import { defaultCustomValue, localInputValue, submitDecision } from "../lib/temporary_note"
import { settleNoteSaves } from "./autosave_controller"
import { claimSubmit, releaseSubmit } from "../lib/submit_once"

// The temporary-note modal: choose the mode and time limit before a note
// exists (create), or change them later (an existing note's noteUrl set, or
// local for a browser-only note, whose form local-temporary-note fills).
export default class extends Controller {
  static targets = [ "form", "mode", "limit", "expiry", "customInput", "expiresAt", "submit" ]
  static values = { folderId: String, noteUrl: String, expiresAt: String, local: Boolean, hasImages: Boolean }

  connect() {
    this.modal = bootstrap.Modal.getOrCreateInstance(this.element)
    this.modalState = installModalHideQueue(this.element, () => this.modal)
    if (this.expiresAtValue) this.customInputTarget.value = localInputValue(new Date(this.expiresAtValue))
    this.sync()
  }

  disconnect() {
    this.stopCatchingEarlyEnter()
  }

  // Focus is still outside the modal while it fades in, so an Enter pressed
  // that early is held here and submitted once the modal is shown. A repeat
  // is the Enter that opened it, still held down, so it submits nothing.
  show() {
    this.earlyEnter = false
    this.stopCatchingEarlyEnter()
    this.catchEarlyEnter = (event) => {
      if (event.key !== "Enter" || event.isComposing) return
      event.preventDefault()
      if (!event.repeat) this.earlyEnter = true
    }
    document.addEventListener("keydown", this.catchEarlyEnter, true)
  }

  // Focus on Create/Save, so Enter with nothing changed takes the default.
  shown() {
    this.stopCatchingEarlyEnter()
    this.submitTarget.focus()
    if (this.earlyEnter) {
      this.earlyEnter = false
      this.formTarget.requestSubmit(this.submitTarget)
    }
  }

  stopCatchingEarlyEnter() {
    if (!this.catchEarlyEnter) return
    document.removeEventListener("keydown", this.catchEarlyEnter, true)
    this.catchEarlyEnter = null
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
    const form = this.formTarget
    if (form.dataset.settled) {
      delete form.dataset.settled
      return
    }

    const decision = submitDecision({ mode: this.mode, expiry: this.expiry, customValue: this.customInputTarget.value, now: new Date() })
    if (decision.action === "local") {
      event.preventDefault()
      if (this.localValue) hideModal(this.modalState, this.modal)
      else this.handOffLocal()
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
    // Held from the click on, so a second Enter while saves settle is dropped (submit-once).
    if (!claimSubmit(form.dataset)) return
    this.submitTarget.disabled = true
    const ok = await settleNoteSaves(this.noteUrlValue)
    this.submitTarget.disabled = false
    if (!ok) {
      releaseSubmit(form.dataset)
      hideModal(this.modalState, this.modal)
      window.dispatchEvent(new CustomEvent("toast:show", { detail: { message: t("autosave.save_failed") } }))
      return
    }
    form.dataset.settled = "true"
    // A submit requested while this one is still dispatching is silently dropped.
    setTimeout(() => this.formTarget.requestSubmit(this.submitTarget))
  }

  // local_temporary_notes_controller.js creates the sessionStorage note
  // (create-local) or moves this server note into one (switch-to-local).
  // A listener that cancels (the switch's confirm declined) keeps the modal open.
  handOffLocal() {
    // Held until the modal is hidden, so a second Enter during the fade makes no second note.
    if (!claimSubmit(this.formTarget.dataset)) return
    const name = this.noteUrlValue ? "switch-to-local" : "create-local"
    const event = this.dispatch(name, { prefix: "temporary-note", cancelable: true, detail: { folderId: this.folderIdValue, noteUrl: this.noteUrlValue || null, hasImages: this.hasImagesValue } })
    if (event.defaultPrevented) {
      releaseSubmit(this.formTarget.dataset)
      return
    }
    this.handedOffLocal = true
    hideModal(this.modalState, this.modal)
  }

  hidden() {
    this.stopCatchingEarlyEnter()
    if (!this.handedOffLocal) return
    this.handedOffLocal = false
    releaseSubmit(this.formTarget.dataset)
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
