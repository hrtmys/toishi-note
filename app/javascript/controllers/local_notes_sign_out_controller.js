import { Controller } from "@hotwired/stimulus"
import { clearAllLocalNotes } from "../lib/local_temporary_notes"

// On every sign-out form (settings, admin): clears this tab's browser-only
// temporary notes before the request leaves, for every account.
export default class extends Controller {
  clear() {
    try {
      clearAllLocalNotes(window.sessionStorage)
    } catch (_) {
      // Storage disabled: there is nothing to clear.
    }
  }
}
