import { Controller } from "@hotwired/stimulus"
import * as bootstrap from "bootstrap"

// A single, app-wide toast (e.g. "Copied.") triggered from anywhere via
// window.dispatchEvent(new CustomEvent("toast:show", { detail: { message } })),
// rather than every feature needing to build its own confirmation UI.
export default class extends Controller {
  static targets = ["toast", "body"]

  connect() {
    this.delay = 2000
    this.bsToast = bootstrap.Toast.getOrCreateInstance(this.toastTarget, { delay: this.delay })
  }

  // detail.link ({ url, label }) optionally adds one link after the message.
  show(event) {
    const { message, link } = event.detail
    this.bodyTarget.textContent = message
    if (link?.url) {
      const anchor = document.createElement("a")
      anchor.href = link.url
      anchor.textContent = link.label
      anchor.className = "link-light ms-2"
      this.bodyTarget.append(anchor)
    }
    this.setDelay(link?.url ? 6000 : 2000) // long enough to reach the link
    this.bsToast.show()
  }

  setDelay(delay) {
    if (delay === this.delay) return
    this.bsToast.dispose()
    this.bsToast = new bootstrap.Toast(this.toastTarget, { delay })
    this.delay = delay
  }
}
