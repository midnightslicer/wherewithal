import { Controller } from "@hotwired/stimulus"
import { refreshWhenFree } from "../lib/refresh_guard"

// Keeps a long-open page current (shared/_live). Live updates arrive over
// Action Cable; this is the safety net for when the websocket quietly
// drops or the device slept: a page that hasn't been fresh for `interval`
// seconds refreshes, and so does one that's that old when its tab comes
// back into view. A page fresh from a live update or a visit waits a whole
// interval again, so the safety net never repeats what just happened, and
// a quick look at another tab doesn't fetch the page again.
//
// Every refresh is a morph that waits while someone is mid-drag or has a
// sheet or dialog open (lib/refresh_guard) and leaves half-typed fields,
// and the forms around them, alone (keep_draft_controller).
export default class extends Controller {
  static values = { interval: Number }

  connect() {
    this.onVisible = () => {
      if (document.visibilityState === "visible" && this.stale()) refreshWhenFree()
    }
    this.onFresh = () => this.schedule()
    document.addEventListener("visibilitychange", this.onVisible)
    document.addEventListener("turbo:load", this.onFresh)
    document.addEventListener("turbo:morph", this.onFresh)
    this.schedule()
  }

  disconnect() {
    document.removeEventListener("visibilitychange", this.onVisible)
    document.removeEventListener("turbo:load", this.onFresh)
    document.removeEventListener("turbo:morph", this.onFresh)
    clearTimeout(this.timer)
  }

  // The page is fresh: the next check is a whole interval from now.
  schedule() {
    this.freshAt = Date.now()
    this.wait()
  }

  wait() {
    clearTimeout(this.timer)
    if (this.intervalValue > 0) this.timer = setTimeout(() => this.tick(), this.intervalValue * 1000)
  }

  // Hidden: coming back will find it stale. Otherwise the refresh's morph
  // schedules the next check; if it was skipped (a visit under way) or is
  // held (someone mid-drag), this checks again an interval on.
  tick() {
    if (document.visibilityState === "visible") refreshWhenFree()
    this.wait()
  }

  stale() {
    return this.intervalValue > 0 && Date.now() - this.freshAt >= this.intervalValue * 1000
  }
}
