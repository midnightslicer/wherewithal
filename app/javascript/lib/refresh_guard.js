import { Turbo } from "@hotwired/turbo-rails"

// Live pages refresh by morphing (on every live update, every minute, and on
// coming back to the tab). A morph puts the page back to the server's copy,
// so it must never land while someone is in the middle of something it
// would undo: a card lifted or picked in the tray, the phone's sheet of
// places, an open dialog (cropping a photo, a confirm). Those refreshes are
// held, and one refresh runs once the person is done. Text being typed is
// looked after during the morph itself (keep_draft_controller), so a field
// left half typed doesn't hold refreshes back for ever.

const CHECK_MS = 500
let waiting = false
let timer = null

// Something on the page that a morph would undo.
export function busy() {
  return Boolean(document.querySelector(
    ".is-filing, .is-lifted, .is-picked, [data-filing-target~='sheet']:not([hidden]), dialog[open]"
  ))
}

// Refreshes now if the person is free, else as soon as they are. Any number
// of calls while they're busy make one refresh.
export function refreshWhenFree() {
  if (!busy()) return refreshNow()
  waiting = true
  timer ??= setInterval(() => {
    if (busy()) return
    clearInterval(timer)
    timer = null
    if (waiting) refreshNow()
  }, CHECK_MS)
}

// Turbo.session.refresh skips if a visit is under way (a form being sent,
// a link being followed), so a refresh never cuts one short; what that visit
// renders is fresh anyway.
function refreshNow() {
  waiting = false
  if (document.visibilityState === "hidden") return // coming back will refresh
  Turbo.session.refresh(document.baseURI)
}

// A live update (<turbo-stream action="refresh">) waits too.
document.addEventListener("turbo:before-stream-render", (event) => {
  if (event.target.getAttribute("action") !== "refresh" || !busy()) return
  const render = event.detail.render
  event.detail.render = (stream) => {
    if (busy()) refreshWhenFree()
    else render(stream)
  }
})
