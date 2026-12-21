import { Controller } from "@hotwired/stimulus"
import { t } from "../lib/translations"
import { settleNoteSaves } from "./autosave_controller"
import { claimSubmit, releaseSubmit } from "../lib/submit_once"

function toast(message) {
  window.dispatchEvent(new CustomEvent("toast:show", { detail: { message } }))
}

// An open server temporary note: Copy, the forms that act on it
// server-side (Send to Scrap, Save as Markdown), and its expiry.
export default class extends Controller {
  static targets = [ "fixedExpiry", "action", "expiredBanner" ]
  static values = { noteUrl: String }

  connect() {
    this.expiredBound = this.expired.bind(this)
    this.element.addEventListener("note:expired", this.expiredBound)
    this.syncOnlineBound = () => this.syncActions()
    window.addEventListener("online", this.syncOnlineBound)
    window.addEventListener("offline", this.syncOnlineBound)
    this.syncActions()
  }

  disconnect() {
    this.element.removeEventListener("note:expired", this.expiredBound)
    window.removeEventListener("online", this.syncOnlineBound)
    window.removeEventListener("offline", this.syncOnlineBound)
  }

  // Send to Scrap and Save as Markdown need the server (§5); Copy never does.
  syncActions() {
    this.actionTargets.forEach((button) => { button.disabled = this.isExpired || !navigator.onLine })
  }

  // A fixed time's tooltip shows it in the browser's own zone.
  fixedExpiryTargetConnected(element) {
    const time = new Date(element.dataset.expiresAt).toLocaleString()
    element.title = t("temporary_notes.expires_at", { time })
  }

  // Copies what's in the editor, saved or not, and deletes nothing.
  async copy() {
    try {
      await navigator.clipboard.writeText(this.textarea?.value ?? "")
      toast(t("copied"))
    } catch (error) {
      console.error("Failed to copy the temporary note", error)
    }
  }

  // Server-side actions read the saved content and bump the note's
  // version, so typed text has to land before the form goes out.
  async settleThenSubmit(event) {
    const form = event.target
    if (form.dataset.settled) {
      delete form.dataset.settled
      return
    }

    event.preventDefault()
    // Held from the click on, so a second click while saves settle is dropped (submit-once).
    if (!claimSubmit(form.dataset)) return
    const submitter = event.submitter
    if (submitter) submitter.disabled = true
    const settled = await settleNoteSaves(this.noteUrlValue)
    if (submitter) submitter.disabled = false
    if (!settled) {
      releaseSubmit(form.dataset)
      toast(t("autosave.save_failed"))
      return
    }
    form.dataset.settled = "true"
    // A submit requested while this one is still dispatching is silently dropped.
    setTimeout(() => form.requestSubmit(submitter))
  }

  expired() {
    this.isExpired = true
    this.expiredBannerTarget.classList.remove("d-none")
    this.element.querySelectorAll("[data-controller~='autosave']").forEach((field) => { field.readOnly = true })
    this.syncActions()
  }

  get textarea() {
    return this.element.querySelector("textarea[name='note[content]']")
  }
}
