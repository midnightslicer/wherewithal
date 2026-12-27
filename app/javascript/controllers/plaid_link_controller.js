import { Controller } from "@hotwired/stimulus"

// Plaid Link, the window where someone picks their bank and signs in
// (plaid_connections/new). The script has to come from Plaid's own address,
// which only that page's content security policy allows. What Link hands back
// goes to the server in the page's form.
//
// Some banks send people away and back to /banks/plaid/return: then
// `receivedRedirectUri` is set and Link carries on by itself.
const SCRIPT = "https://cdn.plaid.com/link/v2/stable/link-initialize.js"

export default class extends Controller {
  static targets = ["button", "error", "form", "publicToken", "status"]
  static values = { token: String, receivedRedirectUri: String }

  connect() {
    // Leaving by Turbo would keep this document, Plaid's script and the
    // looser policy with it, on pages full of money.
    this.leave = (event) => {
      event.preventDefault()
      window.location.href = event.detail.url
    }
    document.addEventListener("turbo:before-visit", this.leave)
    this.prepare()
  }

  disconnect() {
    document.removeEventListener("turbo:before-visit", this.leave)
    this.link?.destroy()
    this.link = null
  }

  async prepare() {
    try {
      await loadScript()
      if (!this.element.isConnected) return
      this.link = window.Plaid.create({
        token: this.tokenValue,
        ...(this.receivedRedirectUriValue && { receivedRedirectUri: this.receivedRedirectUriValue }),
        onSuccess: (publicToken) => this.finish(publicToken),
        onExit: (error) => this.exited(error)
      })
      this.buttonTarget.disabled = false
      if (this.receivedRedirectUriValue) this.open()
    } catch {
      this.fail("Plaid's window couldn't be loaded. Check your connection, or anything that blocks scripts, and reload the page.")
    }
  }

  open() {
    this.errorTarget.hidden = true
    this.link.open()
  }

  finish(publicToken) {
    this.publicTokenTarget.value = publicToken || ""
    this.buttonTarget.disabled = true
    this.statusTarget.textContent = "Reading your accounts. This can take a moment…"
    this.formTarget.requestSubmit()
  }

  // Closed without finishing: nothing to say unless something went wrong.
  exited(error) {
    if (!error) return
    if (error.error_code === "INVALID_LINK_TOKEN") {
      this.fail("This page has been open too long. Reload it and try again. Nothing changed.")
    } else {
      this.fail(error.display_message || "That didn't work, so nothing changed. Try again in a minute.")
    }
  }

  fail(message) {
    this.errorTarget.textContent = message
    this.errorTarget.hidden = false
  }
}

function loadScript() {
  if (window.Plaid) return Promise.resolve()
  return new Promise((resolve, reject) => {
    const script = document.createElement("script")
    script.src = SCRIPT
    script.onload = resolve
    script.onerror = () => { script.remove(); reject(new Error("Plaid Link didn't load")) }
    document.head.append(script)
  })
}
