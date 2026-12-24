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
// While the page's live stream (shared/_live) has been connected since
// before the page was last fresh, nothing can have been missed, so the timer
// waits `connectedInterval` instead, only to keep "Updated 25 minutes ago"
// and the date true.
//
// Every refresh is a morph that waits while someone is mid-drag or has a
// sheet or dialog open (lib/refresh_guard) and leaves half-typed fields,
// and the forms around them, alone (keep_draft_controller).
const SETTLED = 5000

export default class extends Controller {
  static values = { interval: Number, connectedInterval: Number, stream: String }

  connect() {
    this.watchStream()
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
    this.observer?.disconnect()
    clearTimeout(this.timer)
  }

  // Turbo marks the stream's element `connected` while its subscription is
  // up. Since when is what matters: an update sent before then was missed.
  watchStream() {
    const stream = document.getElementById(this.streamValue)
    const note = () => { this.connectedAt = stream?.hasAttribute("connected") ? (this.connectedAt ?? Date.now()) : null }
    note()
    if (!stream) return
    this.observer = new MutationObserver(note)
    this.observer.observe(stream, { attributes: true, attributeFilter: ["connected"] })
  }

  // The last refresh came well after the stream connected (SETTLED covers a
  // page the server rendered just before it did).
  covered() {
    return this.connectedAt != null && this.freshAt - this.connectedAt > SETTLED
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
    const due = !this.covered() || Date.now() - this.freshAt >= this.connectedIntervalValue * 1000 - SETTLED
    if (due && document.visibilityState === "visible") refreshWhenFree()
    this.wait()
  }

  stale() {
    return this.intervalValue > 0 && Date.now() - this.freshAt >= this.intervalValue * 1000
  }
}
