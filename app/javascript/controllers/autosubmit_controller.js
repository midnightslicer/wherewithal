import { Controller } from "@hotwired/stimulus"

// Submits its form when a control changes (a menu that should apply as soon as it changes).
export default class extends Controller {
  submit() {
    this.element.requestSubmit()
  }
}
