import { Controller } from "@hotwired/stimulus"

// The income form says different things for steady and varying income:
// "One check" and how often, or "It varies" and what to plan on. Shows the
// parts that fit the choice in "How often" (they start right from the
// server, so without JavaScript the form still works).
export default class extends Controller {
  static targets = ["frequency", "steady", "varies"]

  connect() { this.toggle() }

  toggle() {
    const varies = this.frequencyTarget.value === "varies"
    this.steadyTargets.forEach((el) => { el.hidden = varies })
    this.variesTargets.forEach((el) => { el.hidden = !varies })
  }
}
