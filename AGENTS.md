# AGENTS.md

Guide for AI assistants and humans working in this repo.

## What this is

**Wherewithal**: a family budgeting app on Rails 8.1 + SQLite. Each person
has their own account; accounts join **only via invitation** (no open
signup). Like Whereabouts, it installs on a phone from the browser (PWA)
and sends notifications (in-page toasts, Web Push, optional email).
Built in the **Hearth** style: private, invite-only, small, plain CSS,
friendly language.

The design system lives in `../hearth` (github.com/midnightslicer/hearth):
read `HEARTH.md` there before building any page, and open
`specimen/index.html` to see every component. The two older Hearth apps
are the working references: `../whereabouts` (PWA, Web Push,
notification settings, reminders, live updates) and `../wishlists` (money
in cents, the simplest sign-in and setup). Port from them rather than
reinventing, and rename their nouns to fit.

Stack: Rails 8.1, SQLite, propshaft (raw CSS, no framework), esbuild via
jsbundling (`npm run build`), Turbo + Stimulus, Devise + hand-rolled
WebAuthn/TOTP/Web Push in `lib/`, Solid Queue/Cache/Cable, Puma behind
Thruster, Docker + Kamal. Ruby and Node versions are pinned in
`.ruby-version` and `.node-version` (mise).

## Status: set up, not built

What's here:

- The Rails skeleton, with Whereabouts' production setup: `Dockerfile`,
  `entrypoint.sh` (generates `storage/.secret_key_base` on first boot),
  `compose.yml`, `config/deploy.yml` + `deploy.test.yml` (every server value
  from env, `.env.kamal.example`), `config/application.rb` (encryption keys
  derived from `SECRET_KEY_BASE`), `FORCE_SSL` / `APP_URL` / `APP_HOSTS` in
  production, CSP, Solid Queue/Cache/Cable schemas, `bin/ci`.
- Hearth's front end: `app/assets/stylesheets/application.css` is
  `hearth.css`; `IconsHelper` (Whereabouts' set plus `wallet`, `link`,
  `grip`), `ThemeHelper` + `ColorTheme`, `ApplicationHelper` (`app_name`,
  `contrast_color`, `initials`, `money`, `possessive`, `nav_pages`), the
  layout with nav, toasts and tab bar, and the generic Stimulus controllers
  (`menu`, `toast`, `tab_bar`, `clipboard`, `color_picker`, `keep_draft`,
  `autosubmit`, `celebrate`) plus `lib/oklch.js`, `lib/push.js`,
  `lib/webauthn.js`.
- `lib/`: `Totp`, `QrCode`, `WebAuthn::*` and `WebPush::*`, copied from
  Whereabouts with their tests in `test/lib` and the software passkey in
  `test/support/fake_authenticator.rb`.
- The app icon (`public/icon.svg`, the Lucide wallet glyph on the default
  accent) and its PNGs; Whereabouts' error pages; `robots.txt` disallows all.
- A placeholder home page (`HomeController#show`) so the shell can be seen.

## Build order

Port each piece from the sibling named, rename its nouns, and keep its
tests. Update this file as each lands (move it into "Where things live").

1. **Accounts and sign-in** (Hearth `rails/`, Wishlists): `User` with
   Devise (`:registerable` off), `color`, `admin`, TOTP fields,
   `webauthn_id`, `session_token`; `Passkey`; `users/*` and `account/*`
   controllers and views; `concerns/account_signup.rb`; the account menu
   in `layouts/_nav`; rate limits; `config/initializers/active_storage.rb`
   if photos come along.
2. **Settings, setup and invitations** (Whereabouts): `Setting`,
   `AppSettings` (then `app_name` comes from it), `/setup` behind the setup
   code (`config/initializers/setup_code.rb`, `lib/tasks/setup.rake`),
   `Invitation`, mail (`config/initializers/mailer.rb`, `AppMailDelivery`;
   then turn `:app_smtp` back on in `config/environments/production.rb`),
   Admin, and `Backup` with restore.
3. **Installable app** (Whereabouts): `PwaController` (manifest built from
   `AppSettings`, `theme_color` following the person's theme), the service
   worker, `public/offline.html`, `icon-maskable-512.png` and `badge-96.png`,
   and the manifest / apple-mobile-web-app metas in the layout.
4. **Notifications** (Whereabouts): `Notifier.notify` as the only way to
   tell someone something; `PushSubscription`, `PushKeys`, `SendPushJob`,
   `PushSubscriptionsController` (including `/push_subscriptions/renew`);
   `NotificationPreference` (per-category push/email), quiet hours and
   pause; `NotificationMailer` with one-click unsubscribe; the
   `/account/notifications` page and the `push`, `push-sync`, `push-nudge`
   controllers; `lib/tasks/push.rake`; `FakePushService` in the test
   helper; Action Cable stream authorisation for the toast stream.
   Scheduled reminders (bills due, say) follow `ReminderJob` and
   `ReminderSent.claim`.
5. **The budget itself.** Not designed yet: agree the nouns and the first
   pages with the owner before building.

## Decisions to make before step 5

- What a family is called here (Whereabouts: household; Wishlists:
  space). Keep one word per idea.
- The budget model: envelopes, categories with monthly limits, accounts
  and transactions, shared vs personal money, how entries get in (typed,
  CSV import like Wishlists' `WishImport`).
- What deserves a notification (and which are urgent enough to break
  quiet hours).
- The one rule (below), confirmed.

## The one rule

Proposed, to confirm: **one family's money is only ever seen by that
family.** No page, email, push, export, backup listing or log line may
show amounts, payees or notes to anyone outside it; the admin sees who is
in each family, never their money. Add an integration test that signs in
as an admin of another family and checks every page for it, and name it
here.

## Hearth rules (don't break these)

- **Tokens only.** Every colour comes from a custom property on `:root`;
  light and dark differ only in token values inside
  `@media (prefers-color-scheme: dark)`. Never hard-code a hex elsewhere.
  Per-person colour is `--user-color` / `--user-fg` and `ColorTheme`.
- **Reuse the class vocabulary** in `app/assets/stylesheets/application.css`
  (shell, `form-card`, `btn-*`, `person-card`, `item-*`, `status-chip`,
  `empty-state`, …; listed in HEARTH.md §5). Don't invent near-duplicates.
  Name list classes after your thing, as Wishlists does with `wish-*`.
- **Icons**: `icon(:name)` / `icon_label(:name, "Text")`; add Lucide paths
  to `IconsHelper::ICONS`.
- **Motion**: `--ease-spring`, `--ease-out`, `--fast`, `--medium`;
  entrances use fill-mode `backwards`, never `both`; hover movement only
  inside `(hover: hover)`; reduced motion respected.
- **Voice**: say what will happen ("Add to the budget"), say what happened
  by name ("Added Groceries: $412."), "Never mind" not Cancel, errors say
  what didn't change. No jargon. HEARTH.md §2 has the phrasebook.
- **Money is integer cents** (`*_cents` columns), shown with `money()` in
  `tabular-nums`. Form input like "$1,249.50" is parsed; unreadable input
  is an error, never $0 (as Wishlists' `Wish#price`).
- **Accounts by invitation only** (Devise `:registerable` off). First run is
  `/setup` behind a setup code. Passkeys first, passwords, optional TOTP
  with recovery codes. Never sign anyone in before the two-step check.
- **Scope everything** to the current family; other families' things are
  404s, never 403s. Never interpolate user text into HTML strings.
- **Private**: `noindex`, `robots.txt` disallows all,
  `referrer same-origin`, outbound links `rel=noreferrer`. Email only for
  invitations, resets, notifications someone chose, and tests.
- **Phone first**: 44px tap targets, tab bar under 720px, safe-area insets,
  inputs at least 1rem on phones.
- No CSS framework, web fonts, icon fonts or third-party scripts. No bank
  aggregator or other third-party data service without the owner's say-so.

## Where things live

- `app/assets/stylesheets/application.css`: all styling (Hearth). No build
  step; Propshaft fingerprints it at serve time.
- `app/javascript/`: `application.js` (Turbo morph-into-preview, `tz` and
  `scheme` cookies, service worker registration on pages that link a
  manifest); Stimulus controllers registered by hand in
  `controllers/index.js` (esbuild, no import map).
- `app/helpers/`: `IconsHelper` (`icon`, `icon_label`, `flash_message`),
  `ThemeHelper` (`theme_tokens_tag`, `theme_surface`), `ApplicationHelper`.
- `app/models/color_theme.rb`: personal colour theming in OKLCH.
- `lib/`: dependency-free security and push code, tested in `test/lib`.
  There are no auth or push gems beyond Devise; keep it that way.

## Running locally

```sh
bin/setup                   # gems, npm, database, then bin/dev
bin/dev                     # esbuild --watch + rails server on :3000
```

`DEV_HOSTS` (comma separated) lets a phone on your network or tailnet reach
the dev server; passkeys and push need https or localhost.

## Testing

```sh
bin/rails test
bin/ci                      # rubocop, bundler-audit, npm audit, brakeman, tests, seeds
docker compose up --build   # smoke test of the production image
```

Before calling a page done, check it in light and dark, on a phone at
390px, with reduced motion, keyboard only, and on plain-http LAN
(passwords only).

## Gotchas

- SQLite + one container: run a single app instance.
- `SECRET_KEY_BASE` (or `storage/.secret_key_base`) must persist: it signs
  sessions and derives the encryption keys.
- `config/environments/production.rb` has mail delivery commented out until
  `AppMailDelivery` is ported (Build order, step 2).
- Use the Ruby from `.ruby-version` (`mise exec -- bin/rails …`); the
  system Ruby is older.
