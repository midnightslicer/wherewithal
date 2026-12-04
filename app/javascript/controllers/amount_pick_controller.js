import { Controller } from "@hotwired/stimulus"

// Buttons that put a figure into an amount field ("Lowest: $2,900"), on
// the income forms (shared/_income_history).
export default class extends Controller {
  static targets = ["field"]

  pick({ params: { amount } }) {
    if (!this.hasFieldTarget) return
    this.fieldTarget.value = amount
    this.fieldTarget.focus()
    this.fieldTarget.select()
  }
}
