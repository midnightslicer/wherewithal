// Cards rise in when a page opens (`.item-list > *` in the CSS). Lists
// whose cards get picked up and put back must not rise in again: turning
// the animation off while dragging and back on afterwards restarts it on
// every card, which reads as a flicker. So once the entrance has played,
// a class on <html> (which a morph refresh leaves alone) keeps it off
// until the controller goes away with its page.
const ENTRANCE_MS = 800 // the longest staggered rise-in

export function markEntered(controller, name) {
  controller.enteredTimer = setTimeout(() => document.documentElement.classList.add(name), ENTRANCE_MS)
}

export function clearEntered(controller, name) {
  clearTimeout(controller.enteredTimer)
  document.documentElement.classList.remove(name)
}
