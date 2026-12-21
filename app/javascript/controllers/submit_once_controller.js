import { Controller } from "@hotwired/stimulus"
import { blocksSubmit, claimSubmit, finishSubmit } from "../lib/submit_once"

// Drops a second submit of a form that creates or moves a note while the
// first is in flight. Its guard runs in the capture phase, before any other
// submit action on the form.
export default class extends Controller {
  guard(event) {
    if (!blocksSubmit(this.element.dataset)) return
    event.preventDefault()
    event.stopImmediatePropagation()
  }

  started() {
    claimSubmit(this.element.dataset)
  }

  // Turbo re-enables the submitter before this; it stays off while the next page loads.
  ended(event) {
    const { formSubmission, success } = event.detail
    if (finishSubmit(this.element.dataset, success) && formSubmission?.submitter) formSubmission.submitter.disabled = true
  }
}
