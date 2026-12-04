// The app's own confirm dialog (layouts/_confirm), used by Turbo for every
// data-turbo-confirm instead of the browser's confirm box, which can't be
// styled, says the server's address as its title, and labels its buttons
// "OK" and "Cancel".
//
// "Leave Our budget? You'll lose access to it." becomes the title "Leave
// Our budget?" with "You'll lose access to it." under it, and the confirm
// button takes the name of the button that asked ("Leave"). "Never mind"
// has the focus, so Enter on a stray tap doesn't do the drastic thing.
// Escape and a tap outside both mean no.

const ASK = /^(.*?\?)\s+(.+)$/s

export function confirmWithDialog(message, element, submitter) {
  const dialog = document.getElementById("confirm-dialog")
  if (!dialog?.showModal) return Promise.resolve(window.confirm(message))
  if (dialog.open) dialog.close("cancel")

  const [, question, detail] = message.match(ASK) || [null, message, ""]
  dialog.querySelector("[data-confirm-title]").textContent = question
  const detailEl = dialog.querySelector("[data-confirm-detail]")
  detailEl.textContent = detail
  detailEl.hidden = !detail
  dialog.querySelector("[data-confirm-ok]").textContent = labelFor(submitter || element)

  return new Promise((resolve) => {
    const onClick = (event) => { if (event.target === dialog) dialog.close("cancel") } // the backdrop
    dialog.addEventListener("click", onClick)
    dialog.addEventListener("close", () => {
      dialog.removeEventListener("click", onClick)
      resolve(dialog.returnValue === "confirm")
    }, { once: true })
    dialog.returnValue = ""
    dialog.showModal()
    dialog.querySelector("[data-confirm-cancel]").focus()
  })
}

// The words on the button that asked, or on the form's own submit button.
function labelFor(source) {
  const button = source?.matches?.("button, input[type=submit]") ? source : source?.querySelector?.("button, input[type=submit]")
  const text = (button?.value && button.tagName === "INPUT" ? button.value : button?.textContent || "").trim().replace(/\s+/g, " ")
  return text && text.length <= 40 ? text : "Yes"
}
