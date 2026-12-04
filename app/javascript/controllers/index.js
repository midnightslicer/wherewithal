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
