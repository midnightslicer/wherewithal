import { Controller } from "@hotwired/stimulus"
import { refreshWhenFree } from "../lib/refresh_guard"

// Keeps a long-open page current (shared/_live). Live updates arrive over
// Action Cable; this also refreshes when the tab comes back into view
// (catching anything missed while the device slept) and, if given, every
// `interval` seconds as a safety net if the websocket quietly drops.
//
// Every refresh is a morph that waits while someone is mid-drag or has a
// sheet or dialog open (lib/refresh_guard) and leaves half-typed fields,
// and the forms around them, alone (keep_draft_controller).
export default class extends Controller {
  static values = { interval: Number }

  connect() {
    this.onVisible = () => {
      if (document.visibilityState === "visible") refreshWhenFree()
    }
    document.addEventListener("visibilitychange", this.onVisible)
    if (this.intervalValue > 0) {
      this.timer = setInterval(() => {
        if (document.visibilityState === "visible") refreshWhenFree()
      }, this.intervalValue * 1000)
    }
  }

  disconnect() {
    document.removeEventListener("visibilitychange", this.onVisible)
    clearInterval(this.timer)
  }
}
