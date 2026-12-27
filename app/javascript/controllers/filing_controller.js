import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"

// The Month page: pick a transaction up from the tray and drop it on a
// category (or an income box, or Transfer) to file it. With a mouse or pen, press
// and move to drag it (near the top or bottom edge the page scrolls). On
// touch there's no dragging at all, since it fights with scrolling: a tap
// opens the sheet of places (below) and a second tap files it.
//
// Instead of a gap in the list, the place under the pointer lights up.
// Let go over one and the card files there straight away (it leaves the
// tray at once; the server's answer refreshes the page). Let go anywhere
// else, or press Escape, and it settles back.
//
// No dragging needed: tap a card (or focus its grip and press Enter) to
// pick it up, then tap a place, or use arrow keys to choose and Enter to
// drop. Each card also links to its own page ("File") for when there's no JavaScript.
//
// Picking a card up that way brings its places up to tap: on a phone, where
// they're a long scroll below the tray, a sheet along the bottom of the
// screen; on a wider screen, a panel beside the card.
//
// "Remember for next time" lives only in a card's sheet/panel and starts
// off for every card: turning it on applies to that filing alone and is
// never carried to the next card, so a straight drag never makes a rule.
const MOVE_THRESHOLD = 4
const SETTLE_MS = 180
const reducedMotion = () => window.matchMedia("(prefers-reduced-motion: reduce)").matches
const SCROLL_EDGE = 70
const SCROLL_SPEED = 14
const LIFT_ABOVE = 56 // px the shrunken card floats above a finger on a phone

export default class extends Controller {
  static targets = ["item", "zone", "remember", "count", "sheet", "sheetTitle", "sheetAmount", "backdrop", "rememberHint", "splitEditor"]
  static values = { status: String }

  connect() {
    this.onContextMenu = (e) => { if (this.drag || this.pending) e.preventDefault() }
    this.element.addEventListener("contextmenu", this.onContextMenu)
    // On <html>, which a morph refresh leaves alone: the CSS hides the no-JavaScript menus.
    document.documentElement.classList.add("has-filing")
  }

  disconnect() {
    this.element.removeEventListener("contextmenu", this.onContextMenu)
    this.cancelPress()
    if (this.drag) this.finish(null)
    this.drop()
  }

  // ----- Dragging -----

  // pointerdown on a tray card. Mouse and pen only: a touch is left to
  // scroll the page, or to become a tap (tap, below).
  press(event) {
    if (this.drag || this.pending || event.button !== 0 || event.pointerType === "touch") return
    const item = event.currentTarget
    if (!event.target.closest(".sort-handle") && event.target.closest("a, button, input, select, textarea, form, summary, details")) return

    const start = { x: event.clientX, y: event.clientY }
    event.preventDefault()
    const pointerId = event.pointerId
    const move = (e) => {
      if (e.pointerId !== pointerId) return
      if (Math.hypot(e.clientX - start.x, e.clientY - start.y) > MOVE_THRESHOLD) {
        this.cancelPress()
        this.suppressClick = true
        this.lift(item, e, start)
      }
    }
    const up = (e) => { if (e.pointerId === pointerId) this.cancelPress() }
    this.pending = { move, up, timer: null }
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

  lift(item, event, start = { x: event.clientX, y: event.clientY }) {
    this.drop() // a tap-picked card goes back first
    this.resetRemember() // a drag files this one only, however the last card was filed
    const box = item.getBoundingClientRect()
    const gap = document.createElement("li")
    gap.className = "sort-gap"
    gap.style.height = `${box.height}px`
    gap.setAttribute("aria-hidden", "true")
    item.before(gap)
    if (this.narrow()) this.openSheet(item) // a wide screen drags onto the categories themselves

    Object.assign(item.style, {
      position: "fixed", left: `${box.left}px`, top: `${box.top}px`,
      width: `${box.width}px`, height: `${box.height}px`, margin: "0"
    })
    this.element.classList.add("is-filing")
    item.classList.add("is-lifted")
    navigator.vibrate?.(10)

    const pointerId = event.pointerId
    this.drag = {
      item, gap, pointerId,
      origin: { x: box.left, y: box.top },
      grab: { x: start.x - box.left, y: start.y - box.top },
      pointer: { x: event.clientX, y: event.clientY },
      size: { width: box.width, height: box.height },
      zone: null
    }
    if (this.sheetOpen) item.classList.add("is-compact")
    this.drag.onMove = (e) => {
      if (e.pointerId !== pointerId) return
      this.drag.pointer = { x: e.clientX, y: e.clientY }
      this.follow()
    }
    this.drag.onUp = (e) => { if (e.pointerId === pointerId) this.finish(this.drag.zone) }
    this.drag.onKey = (e) => { if (e.key === "Escape") this.finish(null) }
    window.addEventListener("pointermove", this.drag.onMove)
    window.addEventListener("pointerup", this.drag.onUp)
    window.addEventListener("pointercancel", this.drag.onUp)
    window.addEventListener("keydown", this.drag.onKey)
    this.follow()
    this.scrollLoop()
  }

  // The card follows the pointer; the place under it lights up.
  follow() {
    const { item, origin, grab, pointer } = this.drag
    if (this.sheetOpen) {
      // Small, and just above the finger, so the place under it shows.
      const { width, height } = this.drag.size
      item.style.transform = `translate(${pointer.x - origin.x - width / 2}px, ${pointer.y - origin.y - height / 2 - LIFT_ABOVE}px)`
    } else {
      item.style.transform = `translate(${pointer.x - grab.x - origin.x}px, ${pointer.y - grab.y - origin.y}px)`
    }
    const under = document.elementFromPoint(pointer.x, pointer.y)?.closest("[data-filing-target~=zone]")
    const zone = under && this.zoneTargets.includes(under) ? under : null
    if (zone === this.drag.zone) return
    this.drag.zone?.classList.remove("is-over")
    zone?.classList.add("is-over")
    this.drag.zone = zone
  }

  scrollLoop() {
    if (!this.drag) return
    if (this.sheetOpen) { // the places are in the sheet: no need to scroll to them
      this.drag.frame = requestAnimationFrame(() => this.scrollLoop())
      return
    }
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

  // Let go: over a place, file it there; anywhere else, settle back.
  finish(zone) {
    const drag = this.drag
    if (!drag) return
    this.drag = null
    cancelAnimationFrame(drag.frame)
    window.removeEventListener("pointermove", drag.onMove)
    window.removeEventListener("pointerup", drag.onUp)
    window.removeEventListener("pointercancel", drag.onUp)
    window.removeEventListener("keydown", drag.onKey)
    zone?.classList.remove("is-over")
    this.element.classList.remove("is-filing")
    this.closeSheet()
    setTimeout(() => (this.suppressClick = false)) // after the click a drag's pointerup makes

    const { item, gap, origin } = drag
    if (zone) {
      gap.remove()
      this.file(item, zone)
      return
    }
    const target = gap.getBoundingClientRect()
    item.classList.add("is-settling")
    item.style.transform = `translate(${target.left - origin.x}px, ${target.top - origin.y}px)`
    const settle = () => {
      clearTimeout(timer)
      item.removeEventListener("transitionend", settle)
      gap.replaceWith(item)
      item.removeAttribute("style")
      item.classList.remove("is-lifted", "is-settling", "is-compact")
    }
    const timer = setTimeout(settle, reducedMotion() ? 0 : SETTLE_MS + 60)
    item.addEventListener("transitionend", settle)
  }

  // ----- Tap or keyboard: pick up, then choose a place -----

  // click on the grip.
  pick(event) {
    event.stopPropagation()
    if (this.suppressClick) { this.suppressClick = false; return }
    this.pickItem(event.currentTarget.closest("[data-filing-target~=item]"))
  }

  // click anywhere else on a card (not its link or menu).
  tap(event) {
    if (this.suppressClick) { this.suppressClick = false; return }
    if (event.target.closest("a, button, input, select, textarea, form, summary, details")) return
    this.pickItem(event.currentTarget)
  }

  pickItem(item) {
    if (this.picked === item) return this.drop()
    this.drop()
    this.picked = item
    item.classList.add("is-picked")
    this.element.classList.add("is-filing")
    this.zoneTargets.forEach((zone) => {
      zone.tabIndex = 0
      zone.setAttribute("role", "button")
      zone.addEventListener("click", this.onZoneClick ||= (e) => this.place(e.currentTarget))
      zone.addEventListener("keydown", this.onZoneKey ||= (e) => this.zoneKey(e))
    })
    this.openSheet(item)
    this.announce(`Picked up ${this.payee(item)}. Choose where it goes, or press Escape.`)
    this.activeZones()[0]?.focus({ preventScroll: this.sheetOpen })
  }

  // keydown on the grip.
  key(event) {
    if (event.key === "Escape") this.drop()
  }

  zoneKey(event) {
    const zones = this.activeZones()
    const at = zones.indexOf(event.currentTarget)
    if (event.key === "Enter" || event.key === " ") {
      event.preventDefault()
      this.place(event.currentTarget)
    } else if (event.key === "Escape") {
      const grip = this.picked?.querySelector(".sort-handle")
      this.drop()
      grip?.focus()
    } else if (["ArrowDown", "ArrowRight"].includes(event.key)) {
      event.preventDefault()
      zones[Math.min(zones.length - 1, at + 1)].focus()
    } else if (["ArrowUp", "ArrowLeft"].includes(event.key)) {
      event.preventDefault()
      zones[Math.max(0, at - 1)].focus()
    }
  }

  place(zone) {
    const item = this.picked
    if (!item) return
    this.drop()
    this.file(item, zone)
  }

  // The editor arrives only when asked for: every tray card would otherwise
  // carry a whole form. Without JavaScript its File link opens the same form.
  editSplit(event) {
    if (!this.picked || !this.hasSplitEditorTarget) return
    const frame = this.splitEditorTarget
    const button = event.currentTarget
    const showEditor = () => {
      this.onSplitLoaded = null
      this.sheetTarget.classList.remove("is-loading-split")
      this.sheetTarget.classList.add("is-editing-split")
      if (button) {
        button.hidden = true
        button.disabled = false
        button.removeAttribute("aria-busy")
        const label = button.querySelector("[data-split-label]")
        if (label) label.textContent = "Split across categories"
      }
      frame.querySelector("select, input:not([type=hidden]), textarea, button")?.focus({ preventScroll: true })
    }
    if (frame.getAttribute("src") === this.picked.dataset.splitUrl && frame.hasAttribute("loaded")) {
      showEditor()
      return
    }

    // Leave the choices in place until the editor arrives. Hiding them first
    // makes the sheet collapse and then jump open on a slow connection.
    this.sheetTarget.classList.remove("is-editing-split")
    this.sheetTarget.classList.add("is-loading-split")
    frame.hidden = false
    frame.removeAttribute("loaded")
    if (button) {
      button.hidden = false
      button.disabled = true
      button.setAttribute("aria-busy", "true")
      const label = button.querySelector("[data-split-label]")
      if (label) label.textContent = "Opening…"
    }
    this.onSplitLoaded = showEditor
    frame.addEventListener("turbo:frame-load", showEditor, { once: true })
    frame.src = this.picked.dataset.splitUrl
  }

  closeSplitEditor() {
    if (!this.hasSplitEditorTarget) return
    const frame = this.splitEditorTarget
    if (this.onSplitLoaded) frame.removeEventListener("turbo:frame-load", this.onSplitLoaded)
    this.onSplitLoaded = null
    this.sheetTarget.classList.remove("is-loading-split")
    frame.hidden = true
    frame.removeAttribute("src")
    this.sheetTarget.classList.remove("is-editing-split")
    const button = this.sheetTarget.querySelector(".tray-split")
    if (button) {
      button.hidden = false
      button.disabled = false
      button.removeAttribute("aria-busy")
      const label = button.querySelector("[data-split-label]")
      if (label) label.textContent = "Split across categories"
    }
  }

  // A split filed from the sheet: put the card down so the refresh the
  // answer asked for (held while the sheet is open) can run.
  splitSaved(event) {
    if (event.detail.success) this.drop()
  }

  drop() {
    this.closeSplitEditor()
    this.closeSheet()
    if (!this.picked) return
    this.picked.classList.remove("is-picked")
    this.picked = null
    this.element.classList.remove("is-filing")
    this.zoneTargets.forEach((zone) => {
      zone.removeAttribute("tabindex")
      zone.removeAttribute("role")
      zone.removeEventListener("click", this.onZoneClick)
      zone.removeEventListener("keydown", this.onZoneKey)
    })
  }

  // Every card starts with "Remember for next time" off, whatever the
  // last card was filed with. Called as each card is picked up to drag
  // (a wide screen drags without opening the sheet) and as the sheet
  // opens; it runs before the filing itself reads the switch, so turning
  // it on in the sheet still counts for that filing.
  resetRemember() {
    this.rememberTargets.forEach((box) => { box.checked = false })
  }

  // Under the sheet's switch: what it'll do for this payee.
  sayRemember() {
    if (!this.hasRememberHintTarget) return
    const on = this.hasRememberTarget && this.rememberTarget.checked
    const payee = this.sheetPayee || "the same place"
    this.rememberHintTarget.textContent = on
      ? `Later ones from ${payee} will go to the same place by themselves.`
      : `Just this one. Later ones from ${payee} will wait here to be sorted.`
  }

  // ----- The sheet of places (a panel beside the card on a wide screen) -----

  narrow() {
    return window.matchMedia("(max-width: 719px)").matches
  }

  openSheet(item) {
    if (!this.hasSheetTarget) return
    this.sheetTitleTarget.textContent = `File ${this.payee(item)}`
    this.sheetPayee = this.payee(item)
    this.closeSplitEditor()
    const split = this.sheetTarget.querySelector(".tray-split")
    if (split) split.hidden = !item.dataset.splitUrl // cash can't be split
    const mixed = item.dataset.mixedPayee === "true"
    this.rememberTargets.forEach((box) => { box.disabled = mixed })
    this.resetRemember()
    this.sayRemember()
    if (mixed) this.rememberHintTarget.textContent = `${this.payee(item)} sells everything, so it won't be filed automatically.`
    if (this.hasSheetAmountTarget) this.sheetAmountTarget.textContent = item.querySelector(".amount")?.textContent.trim() || ""
    const beside = !this.narrow()
    this.sheetTarget.classList.toggle("is-beside", beside)
    if (this.hasBackdropTarget) this.backdropTarget.classList.toggle("is-beside", beside)
    this.sheetTarget.hidden = false
    if (this.hasBackdropTarget) this.backdropTarget.hidden = false
    this.sheetOpen = true
    document.documentElement.classList.add("has-sheet")
    if (beside) {
      this.sheetItem = item
      this.placeBeside()
      this.onReflow ||= () => this.placeBeside()
      this.onResize ||= () => this.drop()
      window.addEventListener("scroll", this.onReflow, { capture: true, passive: true })
      window.addEventListener("resize", this.onResize)
      this.sheetSize ||= new ResizeObserver(() => { if (this.sheetItem) this.placeBeside() }) // the split editor is taller
      this.sheetSize.observe(this.sheetTarget)
    } else {
      this.keepClear(item)
    }
  }

  // On a wide screen: beside the card (right of it, or left if there's no
  // room), level with it, and on the screen.
  placeBeside() {
    const sheet = this.sheetTarget
    const card = this.sheetItem.getBoundingClientRect()
    // Not getBoundingClientRect: it's smaller while the sheet grows in.
    const { offsetWidth: width, offsetHeight: height } = sheet
    const margin = 24 // as in .file-sheet.is-beside's max-height
    let left = card.right + 12
    if (left + width > window.innerWidth - margin) left = Math.max(margin, card.left - width - 12)
    const top = Math.min(Math.max(margin, card.top - 8), window.innerHeight - height - margin)
    sheet.style.left = `${left}px`
    sheet.style.top = `${Math.max(margin, top)}px`
  }

  // A card low on the screen would end up under the sheet: scroll it up to
  // sit just above it, so you can see what you're filing.
  keepClear(item) {
    const sheetTop = window.innerHeight - this.sheetTarget.getBoundingClientRect().height
    const overlap = item.getBoundingClientRect().bottom + 12 - sheetTop
    if (overlap > 0) window.scrollBy({ top: overlap, behavior: reducedMotion() ? "auto" : "smooth" })
  }

  closeSheet() {
    if (!this.sheetOpen) return
    this.sheetOpen = false
    window.removeEventListener("scroll", this.onReflow, { capture: true })
    window.removeEventListener("resize", this.onResize)
    this.sheetSize?.disconnect()
    this.sheetItem = null
    this.sheetTarget.hidden = true
    if (this.hasBackdropTarget) this.backdropTarget.hidden = true
    document.documentElement.classList.remove("has-sheet")
  }

  // The places you can reach right now: the sheet's on a phone, the cards otherwise.
  activeZones() {
    const sheet = this.hasSheetTarget ? this.sheetTarget : null
    return this.zoneTargets.filter((zone) => !!this.sheetOpen === !!sheet?.contains(zone))
  }

  // ----- Saving -----

  async file(item, zone) {
    const body = new FormData()
    body.append("as", zone.dataset.as)
    if (zone.dataset.categoryId) body.append("category_id", zone.dataset.categoryId)
    if (zone.dataset.incomeFrom) body.append("income_from", zone.dataset.incomeFrom)
    body.append("remember", this.hasRememberTarget && this.rememberTarget.checked ? "1" : "0")

    // Out of the tray at once (on a phone it folds away, so what's below
    // slides up instead of jumping); the server's answer refreshes the rest.
    const gone = this.narrow() ? this.collapse(item) : (item.remove(), Promise.resolve())
    zone.classList.add("is-landed")
    setTimeout(() => zone.classList.remove("is-landed"), 600)
    if (this.hasCountTarget) this.countTarget.textContent = Math.max(0, Number(this.countTarget.textContent) - 1)
    this.announce(`Filed ${this.payee(item)} under ${zone.dataset.label}.`)

    try {
      // Turbo's fetch tags the request, so the budget's live refresh that
      // this filing sets off is skipped here: the answer's refresh is enough.
      const response = await Turbo.fetch(item.dataset.url, {
        method: "POST",
        body,
        headers: {
          Accept: "text/vnd.turbo-stream.html",
          "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content
        },
        credentials: "same-origin"
      })
      if (!response.ok) throw new Error(response.status)
      const stream = await response.text()
      await gone
      Turbo.renderStreamMessage(stream)
    } catch {
      this.announce("Couldn't file that. Reloading…")
      window.location.reload()
    }
  }

  // Folds a filed card away: height, padding and the list's gap shrink to
  // nothing, then it's removed. With reduced motion it fades where it is.
  // Resolves when it's gone.
  collapse(item) {
    const gap = parseFloat(getComputedStyle(item.parentElement).rowGap) || 0
    const height = item.getBoundingClientRect().height
    item.style.overflow = "hidden"
    item.style.pointerEvents = "none"
    const animation = item.animate(reducedMotion() ? [ { opacity: 1 }, { opacity: 0 } ] : [
      { height: `${height}px`, opacity: 1, marginBottom: "0px" },
      { height: "0px", opacity: 0, paddingTop: "0px", paddingBottom: "0px", borderTopWidth: "0px", borderBottomWidth: "0px", marginBottom: `${-gap}px` }
    ], { duration: 220, easing: "cubic-bezier(0.2, 0, 0, 1)", fill: "forwards" })
    return animation.finished.catch(() => {}).then(() => item.remove())
  }

  payee(item) {
    return item.querySelector(".item-name")?.textContent.trim() || "it"
  }

  announce(text) {
    const status = document.getElementById(this.statusValue)
    if (status) status.textContent = text
  }
}
