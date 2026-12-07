// Register every Stimulus controller here (esbuild bundles this file; there
// is no import map, so new controllers must be added by hand).

import { application } from "./application"

import AutosubmitController from "./autosubmit_controller"
application.register("autosubmit", AutosubmitController)

import CelebrateController from "./celebrate_controller"
application.register("celebrate", CelebrateController)

import ClipboardController from "./clipboard_controller"
application.register("clipboard", ClipboardController)

import ColorPickerController from "./color_picker_controller"
application.register("color-picker", ColorPickerController)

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

import PasskeyLoginController from "./passkey_login_controller"
application.register("passkey-login", PasskeyLoginController)

import PasskeyRegisterController from "./passkey_register_controller"
application.register("passkey-register", PasskeyRegisterController)

import PasskeySignupController from "./passkey_signup_controller"
application.register("passkey-signup", PasskeySignupController)

import PhotoUploadController from "./photo_upload_controller"
application.register("photo-upload", PhotoUploadController)

import PushController from "./push_controller"
application.register("push", PushController)

import PushNudgeController from "./push_nudge_controller"
application.register("push-nudge", PushNudgeController)

import PushSyncController from "./push_sync_controller"
application.register("push-sync", PushSyncController)

import SortableController from "./sortable_controller"
application.register("sortable", SortableController)

import AmountPickController from "./amount_pick_controller"
application.register("amount-pick", AmountPickController)

import IncomeFormController from "./income_form_controller"
import LeftToPlanController from "./left_to_plan_controller"
application.register("income-form", IncomeFormController)
application.register("left-to-plan", LeftToPlanController)
