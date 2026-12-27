// Register every Stimulus controller here (esbuild bundles this file; there
// is no import map, so new controllers must be added by hand). What every
// page or the Month page uses comes with the page; the rest is fetched when
// a page has it (lib/lazy).

import { application } from "./application"
import { registerLazily } from "../lib/lazy"

import AutosubmitController from "./autosubmit_controller"
application.register("autosubmit", AutosubmitController)

import ClipboardController from "./clipboard_controller"
application.register("clipboard", ClipboardController)

import KeepDraftController from "./keep_draft_controller"
application.register("keep-draft", KeepDraftController)

import MenuController from "./menu_controller"
application.register("menu", MenuController)

import TabBarController from "./tab_bar_controller"
application.register("tab-bar", TabBarController)

import ToastController from "./toast_controller"
application.register("toast", ToastController)

import AutoRefreshController from "./auto_refresh_controller"
application.register("auto-refresh", AutoRefreshController)

import ChangelogController from "./changelog_controller"
application.register("changelog", ChangelogController)

import FilingController from "./filing_controller"
application.register("filing", FilingController)

import PushNudgeController from "./push_nudge_controller"
application.register("push-nudge", PushNudgeController)

import PushSyncController from "./push_sync_controller"
application.register("push-sync", PushSyncController)

const register = (name, load) => async (application) => application.register(name, (await load()).default)

// passkey-login, -register, -signup and -hint, from the hearth_auth gem: one
// file for all four, registered together whichever turns up first.
let hearthAuth = null
const passkeys = (application) => (hearthAuth ??= import("hearth_auth")
  .then(({ registerHearthAuth }) => registerHearthAuth(application))
  .catch((error) => { hearthAuth = null; throw error }))

registerLazily(application, {
  "passkey-login": passkeys,
  "passkey-register": passkeys,
  "passkey-signup": passkeys,
  "passkey-hint": passkeys,
  "color-picker": register("color-picker", () => import("./color_picker_controller")),
  "photo-upload": register("photo-upload", () => import("./photo_upload_controller")),
  "plaid-link": register("plaid-link", () => import("./plaid_link_controller")),
  "push": register("push", () => import("./push_controller")),
  "sortable": register("sortable", () => import("./sortable_controller")),
  "splits": register("splits", () => import("./splits_controller")),
  "amount-pick": register("amount-pick", () => import("./amount_pick_controller")),
  "income-form": register("income-form", () => import("./income_form_controller")),
  "left-to-plan": register("left-to-plan", () => import("./left_to_plan_controller"))
})
