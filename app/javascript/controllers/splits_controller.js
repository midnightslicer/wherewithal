import { Controller } from "@hotwired/stimulus"

// Split a transaction into its parts. Only exact totals can be filed: the
// button and live remainder follow every edit, including pasted "$1,249.50".
export default class extends Controller {
  static targets = ["rows", "row", "amount", "sum", "remainder", "submit", "refund", "template"]
  static values = { total: Number }

  connect() {
    this.recalculate()
  }

  addRow(event) {
    event.preventDefault()
    if (this.rowTargets.length >= 30) return
    const index = this.rowTargets.length
    const row = this.templateTarget.content.firstElementChild.cloneNode(true)
    this.renumber(row, index)
    this.rowsTarget.append(row)
    this.recalculate()
    row.querySelector("select")?.focus()
  }

  removeRow(event) {
    event.preventDefault()
    const row = event.currentTarget.closest("[data-splits-target~=row]")
    if (!row || this.rowTargets.length <= 1) return
    row.remove()
    this.renumberRows()
    this.recalculate()
    const focus = this.rowTargets[this.rowTargets.length - 1].querySelector("select")
    if (focus) this.element.querySelector(".form-actions .btn-primary")?.focus()
  }

  // Receipt items arrive from the API, not from this form. The refund
  // picker carries them over as read-only chips with their original values.
  addReceiptItems(row, items, rowIndex) {
    if (!items?.length) return
    const list = document.createElement("ul")
    list.className = "split-items-readonly"
    list.setAttribute("aria-label", "Receipt items")
    items.forEach((item, itemIndex) => {
      const chip = document.createElement("li")
      chip.className = "status-chip status-undone"
      chip.dataset.splitsTarget = "item"
      const name = document.createElement("span")
      name.textContent = item.name || ""
      const amount = document.createElement("span")
      amount.className = "tabular-nums"
      if (item.amount_cents !== null && item.amount_cents !== undefined) amount.textContent = this.money(item.amount_cents)
      chip.append(name, amount)
      ;[ [ "name", item.name || "" ], [ "amount_cents", item.amount_cents ?? "" ] ].forEach(([field, value]) => {
        const input = document.createElement("input")
        input.type = "hidden"
        input.name = `slices[${rowIndex}][items][${itemIndex}][${field}]`
        input.value = value
        chip.append(input)
      })
      list.append(chip)
    })
    row.append(list)
  }

  renumberRows() {
    this.rowTargets.forEach((row, rowIndex) => {
      this.renumber(row, rowIndex)
      row.querySelectorAll("[data-splits-target~=item]").forEach((item, itemIndex) => {
        item.querySelectorAll("input").forEach((input, fieldIndex) => {
          const field = fieldIndex === 0 ? "name" : "amount_cents"
          input.name = `slices[${rowIndex}][items][${itemIndex}][${field}]`
        })
      })
    })
  }

  renumber(row, index) {
    const legend = row.querySelector("legend")
    if (legend) legend.textContent = `Part ${index + 1}`
    row.querySelectorAll("[name]").forEach((field) => {
      field.name = field.name.replace(/^slices\[(?:\d+|INDEX)\]/, `slices[${index}]`)
    })
    const items = row.querySelectorAll("[data-splits-target~=item]")
    items.forEach((item, itemIndex) => {
      item.querySelectorAll("input").forEach((input, fieldIndex) => {
        input.name = `slices[${index}][items][${itemIndex}][${fieldIndex === 0 ? "name" : "amount_cents"}]`
      })
    })
  }

  // A refund copies the original charge's parts. Server-side fallback does
  // the same when no JavaScript is running.
  copyRefund() {
    const option = this.refundTarget.selectedOptions[0]
    if (!option || !option.dataset.slices) return
    this.rowsTarget.replaceChildren()
    JSON.parse(option.dataset.slices).forEach((slice, index) => {
      this.addRow({ preventDefault() {} })
      const row = this.rowTargets[index]
      row.querySelector("select").value = String(slice.category_id)
      row.querySelector("[data-splits-target~=amount]").value = this.plain(Math.abs(slice.amount_cents))
      row.querySelector("input[name$='[note]']").value = slice.note || ""
      this.addReceiptItems(row, slice.items, index)
    })
    this.recalculate()
  }

  recalculate() {
    let total = 0
    let valid = this.rowTargets.length > 0 && this.rowTargets.length <= 30
    this.rowTargets.forEach((row) => {
      const parsed = this.parse(row.querySelector("[data-splits-target~=amount]")?.value)
      const amount = parsed === null ? null : Math.abs(parsed) * (this.totalValue < 0 ? -1 : 1)
      const category = row.querySelector("select")?.value
      if (amount === null || amount === 0 || !category) valid = false
      total += amount || 0
    })
    // Parts take the charge's sign, so compare sizes: what's still to place
    // is positive for money out and money in alike.
    const left = Math.abs(this.totalValue) - Math.abs(total)
    if (left !== 0) valid = false
    this.sumTarget.textContent = this.money(total)
    this.remainderTarget.textContent = left === 0 ? "Adds up exactly." : `${this.money(Math.abs(left))} ${left > 0 ? "left to divide" : "too much"}.`
    this.submitTarget.disabled = !valid
  }

  parse(text) {
    const cleaned = String(text).trim().replace(/[$, ]/g, "")
    if (!/^-?(?:\d+(?:\.\d{0,2})?|\.\d{1,2})$/.test(cleaned)) return null
    return Math.round(Number(cleaned) * 100)
  }

  money(cents) {
    // Parts are shown unsigned: the charge's direction is already clear
    // from its own amount, and a minus on every part just confuses.
    const dollars = Math.abs(cents) / 100
    return `$${dollars.toLocaleString("en-US", { minimumFractionDigits: Math.abs(cents) % 100 === 0 ? 0 : 2, maximumFractionDigits: 2 })}`
  }

  plain(cents) {
    return (cents / 100).toFixed(2).replace(/\.00$/, "")
  }
}
