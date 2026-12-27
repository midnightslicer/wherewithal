import { Controller } from "@hotwired/stimulus"

// The category form's "Left to plan": what the month has left once this
// category takes its share, worked out again as the amount, percent or bill
// is typed. The server renders the starting figure, so without JavaScript
// it still says where things stand.
//
// Planned income (what can be counted on) and unplanned (what only this month
// has) are kept apart. A category from this month on has to fit the planned
// part; one just for this month may use the unplanned part too.
//
// Values: base (cents left of the planned income if this category took
// nothing this month), income (the planned income), extraBase and
// extraIncome (the same for the unplanned income), saved (a saved bill's money
// set aside so far), month (e.g. "December"), start (the same, as "2026-12").
export default class extends Controller {
  static targets = ["amount", "percent", "roundUp", "due", "setAside", "summary", "output", "note", "extra"]
  static values = { base: Number, income: Number, extraBase: Number, extraIncome: Number, saved: Number, month: String, start: String }

  connect() { this.update() }

  update() {
    const share = this.share(this.incomeValue)
    let left = this.baseValue - share
    if (this.hasExtraTarget) {
      let extra = this.extraBaseValue - (this.share(this.incomeValue + this.extraIncomeValue) - share)
      if (this.justThisMonth()) {
        const fromExtra = Math.max(Math.min(-left, extra), 0)
        left += fromExtra
        extra -= fromExtra
      }
      this.extraTarget.textContent = this.format(extra)
    }
    this.outputTarget.textContent = this.format(Math.abs(left))
    this.summaryTarget.classList.toggle("is-short", left < 0)
    this.noteTarget.textContent = left < 0
      ? (this.hasExtraTarget && !this.justThisMonth() ? "more than your planned income" : `more than comes in, in ${this.monthValue}`)
      : (this.hasExtraTarget ? "left of your planned income" : `left to plan in ${this.monthValue}`)
  }

  // "Just for December" is ticked, or the month is over (there's no box then).
  justThisMonth() {
    const box = this.element.querySelector("input[type='checkbox'][name='applies']")
    return !box || box.checked
  }

  // This month's share with `income` coming in, as MonthPlan would want it (before a lean month trims).
  share(income) {
    const type = this.element.querySelector("input[name='category[plan_type]']:checked")?.value
    if (type === "percent") {
      const share = Math.round(income * this.number(this.percentTarget.value) / 100)
      return this.roundUpTarget.checked ? Math.ceil(share / 500) * 500 : share
    }
    const amount = Math.round(this.number(this.amountTarget.value) * 100)
    if (type !== "bill") return amount

    const monthsLeft = this.monthsUntilDue()
    if (!monthsLeft) return 0
    const saved = this.hasSetAsideTarget ? Math.round(this.number(this.setAsideTarget.value) * 100) : this.savedValue
    const needed = Math.max(amount - saved, 0)
    return Math.min(Math.ceil(needed / monthsLeft / 100) * 100, needed)
  }

  // "2027-03" chosen in Next due: months from this plan's to then, both included.
  monthsUntilDue() {
    const [year, month] = (this.dueTarget.value || "").split("-").map(Number)
    if (!year) return 0
    const [fromYear, fromMonth] = this.startValue.split("-").map(Number)
    return (year - fromYear) * 12 + (month - fromMonth) + 1
  }

  number(text) {
    const value = parseFloat(String(text).replace(/[^0-9.]/g, ""))
    return Number.isFinite(value) ? value : 0
  }

  format(cents) {
    const whole = cents % 100 === 0
    return (cents / 100).toLocaleString("en-US", { style: "currency", currency: "USD", minimumFractionDigits: whole ? 0 : 2, maximumFractionDigits: whole ? 0 : 2 })
  }
}
