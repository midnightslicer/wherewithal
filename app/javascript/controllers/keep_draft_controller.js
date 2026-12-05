import { Controller } from "@hotwired/stimulus"

// On <body> (layouts/application), so it covers every form field. Pages that
// refresh by morphing (every minute, and on every live update) set each
// field back to what the server rendered, wiping anything half typed: Turbo
// deliberately doesn't spare the focused field (hotwired/turbo#1199). A
// field that differs from what it was rendered with, and from what the
// refresh brings, is an unsaved draft, so the refresh leaves it alone.
// Sending its form counts as saving it, so whatever the server renders after
// (a note cleared by a place chip, a box emptied for the next entry) shows.
//
// A refresh that would take away a draft along with its form (someone else
// removed what it edits, or the page around it changed shape) leaves that
// part of the page where it is instead, so the words are never lost: at
// worst it shows twice until it's saved.
//
// A menu (<details>) or dialog someone opened or closed stays that way too;
// sending a form inside one lets the server's copy decide again.
//
// Refreshes also wait while someone is mid-drag or has a sheet or dialog
// open (lib/refresh_guard).
const released = new WeakSet()

export default class extends Controller {
  keep(event) {
    const element = event.target
    const incoming = event.detail.newElement
    if (incoming) {
      if (edited(element) && !matches(element, incoming)) event.preventDefault()
    } else if (holdsDraft(element)) {
      event.preventDefault() // about to be removed with unsaved words in it
    }
  }

  keepOpen(event) {
    const element = event.target
    if (event.detail.attributeName !== "open" || !(element instanceof HTMLDetailsElement || element instanceof HTMLDialogElement)) return
    if (released.delete(element)) return
    event.preventDefault()
  }

  sent(event) {
    for (const field of event.target.elements) settle(field)
    for (let el = event.target.parentElement; el; el = el.parentElement) {
      if (el instanceof HTMLDetailsElement || el instanceof HTMLDialogElement) released.add(el)
    }
  }
}

const FIELDS = "input, textarea, select"
const isField = (el) => el instanceof HTMLInputElement || el instanceof HTMLTextAreaElement || el instanceof HTMLSelectElement
const isToggle = (el) => el instanceof HTMLInputElement && (el.type === "checkbox" || el.type === "radio")

function edited(el) {
  if (!isField(el) || el.type === "hidden" || el.type === "file") return false
  if (isToggle(el)) return el.checked !== el.defaultChecked
  if (el instanceof HTMLSelectElement) return [...el.options].some((o) => o.selected !== o.defaultSelected)
  return el.value !== el.defaultValue
}

// Text typed into it, or into a field inside it. Toggles and menus don't
// count: those are quick to set again, and a removed thing's switches
// shouldn't keep it on the page.
function holdsDraft(el) {
  if (!(el instanceof Element)) return false
  const typed = (field) => edited(field) && !isToggle(field) && !(field instanceof HTMLSelectElement)
  return el.matches(FIELDS) ? typed(el) : [...el.querySelectorAll(FIELDS)].some(typed)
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
