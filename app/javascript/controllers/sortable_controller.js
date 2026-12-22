import { Controller } from "@hotwired/stimulus"
import { markEntered, clearEntered } from "../lib/entered"

// The Plan page: pick a category up and drag it where you want it in its
// group (ported from Wishlists).
//
// - Mouse or pen: press anywhere on the card (not its buttons or link) and
//   move. Touch: the grip picks it up at once; anywhere else, press and hold
//   for a moment so an ordinary swipe still scrolls the page.
// - The card lifts and follows the pointer; a gap shows where it will land
//   and the other cards slide out of its way. Let go and it settles into
//   the gap. Near the top or bottom of the screen the page scrolls.
// - Keyboard: focus the grip and use the arrow keys (Home/End for the ends).
// - A tray item can't be a sort item: it's filing_controller.js's.
//
// The new order is saved straight away. If saving fails the page reloads to
// show the order that was actually kept.
const MOVE_THRESHOLD = 4 // px a mouse moves before a press becomes a drag
const HOLD_DELAY = 280 // ms a finger holds still before the card lifts
const HOLD_SLOP = 8 // px a finger can wander while holding
const SLIDE_MS = 180
const reducedMotion = () => window.matchMedia("(prefers-reduced-motion: reduce)").matches
const SCROLL_EDGE = 70
const SCROLL_SPEED = 14

export default class extends Controller {
  static targets = ["item"]
  // status: the id of a role="status" element (outside the list, which may
  // only hold items) that tells screen readers where a category moved to.
  static values = { url: String, status: String }

  // Stopping the page scrolling under a lifted card needs a touchmove
  // listener that can cancel. Chrome decides whether a touch's moves can be
  // cancelled when the touch starts, so one added at lift time (after a
  // press-and-hold) came too late on Android: the page scrolled, the browser
  // cancelled the pointer, and the card dropped. This one is there from the
  // start and only blocks while a card is up. Long-press menus (the iOS
  // callout, Android's context menu) are held off the same way.
  connect() {
    this.onTouchMove = (e) => { if (this.drag) e.preventDefault() }
    this.onContextMenu = (e) => { if (this.drag || this.pending) e.preventDefault() }
    this.element.addEventListener("touchmove", this.onTouchMove, { passive: false })
    this.element.addEventListener("contextmenu", this.onContextMenu)
    markEntered(this, "sortables-entered")
  }

  disconnect() {
    this.element.removeEventListener("touchmove", this.onTouchMove)
    this.element.removeEventListener("contextmenu", this.onContextMenu)
    clearEntered(this, "sortables-entered")
    this.cancelPress()
    if (this.drag) this.finish(false)
  }

  // pointerdown on a card.
  press(event) {
    if (this.drag || this.pending || event.button !== 0) return
    const item = event.currentTarget
    const onGrip = event.target.closest(".sort-handle")
    if (!onGrip && event.target.closest("a, button, input, select, textarea, form, summary")) return

    const start = { x: event.clientX, y: event.clientY }
    const touch = event.pointerType === "touch"
    if (!touch) event.preventDefault() // no text selection while dragging

    if (touch && onGrip) {
      this.lift(item, event)
      return
    }

    const pointerId = event.pointerId
    const move = (e) => {
      if (e.pointerId !== pointerId) return
      const distance = Math.hypot(e.clientX - start.x, e.clientY - start.y)
      if (touch) {
        if (distance > HOLD_SLOP) this.cancelPress() // it's a scroll
      } else if (distance > MOVE_THRESHOLD) {
        this.cancelPress()
        this.lift(item, e, start)
      }
    }
    const up = (e) => { if (e.pointerId === pointerId) this.cancelPress() }
    const timer = touch ? setTimeout(() => { this.cancelPress(); this.lift(item, event, start) }, HOLD_DELAY) : null
    this.pending = { move, up, timer }
    window.addEventListener("pointermove", move)
    window.addEventListener("pointerup", up)
    window.addEventListener("pointercancel", up)
  }

  cancelPress() {
    if (!this.pending) return
    const { move, up, timer } = this.pending
    clearTimeout(timer)
    window.removeEventListener("pointermove", move)
    window.removeEventListener("pointerup", up)
    window.removeEventListener("pointercancel", up)
    this.pending = null
  }

  // Take the card out of the flow, leave a gap the same size, and follow the pointer.
  lift(item, event, start = { x: event.clientX, y: event.clientY }) {
    const box = item.getBoundingClientRect()
    const gap = document.createElement("li")
    gap.className = "sort-gap"
    gap.style.height = `${box.height}px`
    gap.setAttribute("aria-hidden", "true")
    item.before(gap)

    Object.assign(item.style, {
      position: "fixed",
      left: `${box.left}px`,
      top: `${box.top}px`,
      width: `${box.width}px`,
      height: `${box.height}px`,
      margin: "0"
    })
    this.element.classList.add("is-sorting")
    item.classList.add("is-lifted")
    navigator.vibrate?.(10)

    const pointerId = event.pointerId
    this.drag = {
      item,
      gap,
      pointerId,
      origin: { x: box.left, y: box.top },
      grab: { x: start.x - box.left, y: start.y - box.top },
      pointer: { x: event.clientX, y: event.clientY },
      before: this.order()
    }
    this.drag.onMove = (e) => {
      if (e.pointerId !== pointerId) return
      this.drag.pointer = { x: e.clientX, y: e.clientY }
      this.follow()
    }
    this.drag.onUp = (e) => { if (e.pointerId === pointerId) this.finish(true) }
    this.drag.onKey = (e) => { if (e.key === "Escape") this.finish(false) }

    window.addEventListener("pointermove", this.drag.onMove)
    window.addEventListener("pointerup", this.drag.onUp)
    window.addEventListener("pointercancel", this.drag.onUp)
    window.addEventListener("keydown", this.drag.onKey)
    this.follow()
    this.scrollLoop()
  }

  // Move the lifted card under the pointer and the gap to where it would land.
  follow() {
    const { item, gap, origin, grab, pointer } = this.drag
    const x = pointer.x - grab.x - origin.x
    const y = pointer.y - grab.y - origin.y
    item.style.transform = `translate(${x}px, ${y}px)`

    const others = this.itemTargets.filter((other) => other !== item)
    const next = others.find((other) => {
      const box = other.getBoundingClientRect()
      return pointer.y < box.top + box.height / 2
    })
    if (next ? gap.nextElementSibling === next : this.element.lastElementChild === gap) return
    this.slide(others, () => (next ? next.before(gap) : this.element.append(gap)))
  }

  // FLIP: let the other cards glide to their new places rather than jump
  // (with reduced motion, they do jump).
  slide(cards, change) {
    if (reducedMotion()) return change()
    const before = new Map(cards.map((card) => [card, card.getBoundingClientRect().top]))
    change()
    cards.forEach((card) => {
      const delta = before.get(card) - card.getBoundingClientRect().top
      if (!delta) return
      card.style.transition = "none"
      card.style.transform = `translateY(${delta}px)`
      card.getBoundingClientRect() // apply that before animating back
      card.style.transition = `transform ${SLIDE_MS}ms cubic-bezier(0.2, 0, 0, 1)`
      card.style.transform = ""
      clearTimeout(card.slideTimer)
      card.slideTimer = setTimeout(() => (card.style.transition = ""), SLIDE_MS)
    })
  }

  // Scroll while the pointer is near the top or bottom of the screen.
  scrollLoop() {
    if (!this.drag) return
    const { y } = this.drag.pointer
    let speed = 0
    if (y < SCROLL_EDGE) speed = -SCROLL_SPEED * (1 - y / SCROLL_EDGE)
    else if (y > window.innerHeight - SCROLL_EDGE) speed = SCROLL_SPEED * (1 - (window.innerHeight - y) / SCROLL_EDGE)
    if (speed) {
      window.scrollBy(0, speed)
      this.follow()
    }
    this.drag.frame = requestAnimationFrame(() => this.scrollLoop())
  }

  // Let go: the card settles into the gap (or back where it was, on Escape).
  finish(keep) {
    const drag = this.drag
    if (!drag) return
    this.drag = null
    cancelAnimationFrame(drag.frame)
    window.removeEventListener("pointermove", drag.onMove)
    window.removeEventListener("pointerup", drag.onUp)
    window.removeEventListener("pointercancel", drag.onUp)
    window.removeEventListener("keydown", drag.onKey)

    const { item, gap, origin } = drag
    if (!keep) {
      const others = this.itemTargets.filter((other) => other !== item)
      const home = others[drag.before.indexOf(item.dataset.id)]
      this.slide(others, () => (home ? home.before(gap) : this.element.append(gap)))
    }

    const target = gap.getBoundingClientRect()
    item.classList.add("is-settling")
    item.style.transform = `translate(${target.left - origin.x}px, ${target.top - origin.y}px)`
    const settle = () => {
      clearTimeout(timer)
      item.removeEventListener("transitionend", settle)
      gap.replaceWith(item)
      item.removeAttribute("style")
      item.classList.remove("is-lifted", "is-settling")
      if (keep) this.save(item, drag.before)
    }
    const timer = setTimeout(settle, reducedMotion() ? 0 : SLIDE_MS + 60)
    item.addEventListener("transitionend", settle)
  }

  // keydown on the grip.
  nudge(event) {
    const moves = { ArrowUp: -1, ArrowDown: 1, Home: -Infinity, End: Infinity }
    const step = moves[event.key]
    if (step === undefined || this.drag) return
    event.preventDefault()
    const item = event.currentTarget.closest("[data-sortable-target=item]")
    const before = this.order()
    const items = this.itemTargets
    const from = items.indexOf(item)
    const to = Math.max(0, Math.min(items.length - 1, from + step))
    if (to === from) return
    this.element.classList.add("is-sorting")
    this.slide(items, () => (to < from ? items[to].before(item) : items[to].after(item)))
    event.currentTarget.focus()
    this.save(item, before)
  }

  order() {
    return this.itemTargets.map((item) => item.dataset.id)
  }

  async save(item, before) {
    const ids = this.order()
    if (ids.join() === before.join()) return

    const name = item.querySelector(".item-name")?.textContent.trim()
    this.announce(`${name} moved to number ${ids.indexOf(item.dataset.id) + 1} of ${ids.length}.`)

    const body = new FormData()
    ids.forEach((id) => body.append("ids[]", id))
    try {
      const response = await fetch(this.urlValue, {
        method: "PATCH",
        body,
        headers: { "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content },
        credentials: "same-origin"
      })
      if (!response.ok) throw new Error(response.status)
    } catch {
      this.announce("Couldn't save that order. Reloading…")
      window.location.reload()
    }
  }

  announce(text) {
    const status = document.getElementById(this.statusValue)
    if (status) status.textContent = text
  }
}
