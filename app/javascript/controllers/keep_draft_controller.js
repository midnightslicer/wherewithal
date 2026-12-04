import { Controller } from "@hotwired/stimulus"

// On <body> (layouts/application), so it covers every form field. Pages that
// refresh by morphing (every minute, and on every live update) set each
// field back to what the server rendered, wiping anything half typed: Turbo
// deliberately doesn't spare the focused field (hotwired/turbo#1199). A
// field that differs from what it was rendered with, and from what the
// refresh brings, is an unsaved draft, so the refresh leaves it alone.
// Sending its form counts as saving it, so whatever the server renders after
// (a note cleared by a place chip, a box emptied for the next entry) shows.
export default class extends Controller {
  keep(event) {
    const field = event.target
    const incoming = event.detail.newElement
    // No incoming element: the field is gone from the page, so let it go.
    if (incoming && edited(field) && !matches(field, incoming)) event.preventDefault()
  }

  sent(event) {
    for (const field of event.target.elements) settle(field)
  }
}

const isField = (el) => el instanceof HTMLInputElement || el instanceof HTMLTextAreaElement || el instanceof HTMLSelectElement
const isToggle = (el) => el instanceof HTMLInputElement && (el.type === "checkbox" || el.type === "radio")

function edited(el) {
  if (!isField(el) || el.type === "hidden" || el.type === "file") return false
  if (isToggle(el)) return el.checked !== el.defaultChecked
  if (el instanceof HTMLSelectElement) return [...el.options].some((o) => o.selected !== o.defaultSelected)
  return el.value !== el.defaultValue
}

// The refresh would put the field where the person already has it.
function matches(el, incoming) {
  if (incoming.tagName !== el.tagName) return false
  if (isToggle(el)) return el.checked === incoming.hasAttribute("checked")
  return el.value === incoming.value
}

function settle(el) {
  if (!isField(el) || el.type === "file") return
  if (isToggle(el)) el.defaultChecked = el.checked
  else if (el instanceof HTMLSelectElement) for (const o of el.options) o.defaultSelected = o.selected
  else el.defaultValue = el.value
}
