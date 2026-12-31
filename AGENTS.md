# AGENTS.md

Guide for AI assistants and humans working in this repo.

## What this is

**Wherewithal**: a budgeting app for Mercury bank accounts, and other banks
through Plaid, on Rails 8.1 + SQLite. Each person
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
jsbundling (`npm run build`), Turbo + Stimulus, the
[Hearth Auth](https://github.com/midnightslicer/hearth-auth) gem for
sign-in (Devise, passkeys, TOTP, setup, invitations), hand-rolled Web Push
in `lib/`, Solid Queue/Cache/Cable, Puma behind
Thruster, Docker + Kamal. Ruby and Node versions are pinned in
`.ruby-version` and `.node-version` (mise).

## How it works

- **Budgets.** A budget is the shared thing (a family, a couple, a
  business). Admins start as many as they like (in Admin, from the
  menu, or by inviting someone to start their own, named while setting up
  their account). Someone an admin invited may start
  `User::BUDGET_ALLOWANCE` (5, the one they set up with included; leaving
  one doesn't give it back); the people *they* invite can't start any, so
  budgets can't multiply without an admin. Anyone on a budget can
  invite people onto it, up to `Budget::MAX_PEOPLE` (21: whoever started
  it and 20 more), open invitations included. The limit isn't shown anywhere; people
  only hear of it if they reach it. Someone left on no budget
  sees who to ask (`budgets#none`). Everyone on a budget can do
  everything on it.
- **Banks: Mercury, and the rest through Plaid.** Each budget has any number of Mercury
  connections (`MercuryConnection`, one read-only API token each, encrypted)
  and through them any number of accounts (`BankAccount`; untick "In the
  budget" to leave one out). Personal and business Mercury use the same
  API; `/organization`'s `kind` says which.
  Any other bank is a `PlaidConnection` (one login at one bank, its access
  token encrypted), offered only once the server has Plaid keys (Admin >
  Settings, or `PLAID_CLIENT_ID`, `PLAID_SECRET`, `PLAID_ENV`). What the two
  share is the `BankConnection` concern; `Budget#bank_connections` is both.
  Their accounts and transactions are the same `BankAccount` and
  `BankTransaction` rows, and `mercury_id` and `mercury_category` hold
  whichever bank's id and category (as cash's do): renaming them would
  rebuild `bank_transactions` for nothing.
- **Cash.** Each budget can have one `BankAccount` with `account_type`
  "cash" and no connection; people type its transactions in
  (`CashEntry`, `CashTransactionsController`), filed at once. ATM
  withdrawals are filed as Transfer, so cash counts once, when spent.
- **Refreshing.** `BankRefresh`: every budget is read every two hours
  (`BankRefreshJob`, checked every 5 minutes by `config/recurring.yml`),
  and each round allows **one** early refresh ("Refresh now"), which starts
  the two hours again. The next automatic refresh gives the early one back.
  Plaid is polled on the same clock, with no webhooks: a server on a home
  network can't receive them, it's one less public door, and Plaid itself
  only checks most banks one to four times a day. Just after connecting,
  `PlaidCatchUpJob` reads again until Plaid has the whole history.
- **The plan.** `IncomeSource` is one check and how often it comes
  (weekly … yearly), turned into a monthly figure. Income that varies
  (contract work: frequency `varies`) plans on a month they can count on,
  or on what came in the month before (`plans_on`). Any one month's income
  can be set by hand (`MonthIncome`, the Month page's "Change"). Each source
  is a box to drop income on, and there's one for other income (a gift):
  `income_source_id` / `other_income` on the transaction and the rule,
  read by `IncomeReceived`. A source at $0, or one that brings more than the
  month counted on, makes that month's income bigger, and so does other
  income (`IncomeSource#brings_cents_in`); that's worked out, never stored.
  `MonthPlan` keeps the two apart: planned income is what can be counted on,
  unplanned is what only this month has. The category form shows what's left
  of each, since a category from this month on has to fit the planned part.
  Income with neither (from before the boxes) is part of the usual pay. `Category`
  is a fixed monthly amount, a percent of income, or a bill every few
  months (plan_type `bill`: the bill, every 2–12 months, a due month that
  anchors the rest); must-pays (`essential`) are planned first. A bill
  saves a share each month (what's still needed over the months left,
  whole dollars) and is paid from what's set aside; a set amount or
  percent can carry over what's left (`carry_over`, from the month it was
  ticked). `CarriedBalances` works out what carries into a month from
  `carries_from` on, each month as it was planned (one grouped spending query);
  spending counts toward the nearest due month, so a bill paid a month
  early or late is still that bill. Lines carry it (`carried_cents`):
  left = carried + planned − spent; left to plan counts this month's
  shares only. `MonthPlan` does the arithmetic for a month: when
  income varies or the month was set by hand, a lean month fills from the
  top and trims the rest (never must-pays, never below what's spent); a
  steady budget isn't trimmed, so over-planning shows as a shortfall.
- **Keep it simple.** The everyday path is sort the tray, glance at the
  month, change a number. A new option has to earn a place on it: prefer a
  good default, then something folded away or on the budget's page, over
  another control. Content never animates in.
- **The plan by month.** A category's or income's row is only its name and
  place in the list. What it's planned at is dated `PlanChange`s (the
  `Planned` concern makes them read like columns for `plan_month`): from a
  month on, or that month alone (`only_month`); `off` is out of the plan.
  Months are worked out from them (`PlanHistory`, `PlanTimeline`), **never
  copied**, so a month planned ahead still gets what's added to the plan
  before it. Nothing changes an earlier month: a month that's over can only
  be changed by itself. Names are unique in a budget, in the plan or not;
  adding one by an old name brings it back. Money filed under something
  that isn't in the month's plan is a line planned at nothing. A new
  setting is one more `plans` line and its default; no migration. The
  pages offer one checkbox ("Just for April"); keep it to that.
- **Sorting.** New transactions land in the tray on the Month page and are
  dragged onto a category, an income box or Transfer (`FilingsController`,
  `filing_controller.js`). Clicking a card opens the
  places to tap: a panel beside the card on a wide screen, a bottom sheet
  on a phone. "Remember for next time" makes a `FilingRule` (on the
  payee's `match_key`), which files the rest of the tray and every later
  match on arrival. The switch lives only in that sheet/panel (and on
  the transaction's own page) and starts off for every card: it is
  never carried from one filing to the next, so a straight drag never
  makes a rule.
- **Splits.** A bank charge can be cut into signed `TransactionSlice`s
  (category, amount, note and optional receipt items); they are the only
  source of category spending and must add up to the parent exactly.
  Splitting marks the payee `MixedPayee` ("sells everything") and removes
  its filing rule. Cash keeps one slice and cannot be split. Unfiling, or
  the bank changing a charge's amount, keeps a split's slices as a draft for
  the editor. Refunds can point at the original charge with `refund_of_id`,
  which `split!` keeps unless told otherwise.
  The splits API is how a person's agent files receipt detail; the app
  itself runs no AI and reads no email.
- **Paybacks.** A charge waiting in the tray (or filed under one
  category) can carry `Payback`s: people paying you back for their share
  (four movie tickets on your card, then cash and Zelle coming back, some
  of it next month). A payback is owed/paid/method plus, when linked, the
  actual money-in transaction (`payment_transaction`, `PaybacksController`);
  a payment linked while the charge is unsorted waits in the tray with it,
  and filing the charge under one category files the linked payments with
  it (`BankTransaction#file!`/`split!`/`unfile!`), so the month counts
  only your share, never income, and a cash payment is added as a cash
  entry the same way. Unpaid rows move no money: they are the "who still
  owes" list on the charge's page. Total owed can't exceed the charge,
  one payment belongs to one payback, and unlinking/removing puts the
  payment back in the tray. A split charge has no one category to offset
  into, so its payments stay in the tray to file by hand.
- **Spreadsheet** (Activity > Spreadsheet, `SpreadsheetsController`,
  `TransactionsCsv`). Anyone on the budget downloads its transactions as
  a CSV between two dates (one account or all; cancelled and failed left
  out) for tax software, printing or editing, and imports one back. An
  import is checked and summarised first (the file waits in `tmp/imports`
  for an hour, tied to the session and budget), then applied in one
  database transaction. A split is one row per slice: Amount is the
  part, Bank total the whole charge (older downloads, with the total in
  Amount and the part in Slice amount, still import). Rows match on
  Transaction ID: filing changes for anything, everything for cash, bank
  details never (they're the bank's); unknown Mercury IDs are added to
  their account by Account ID (moving servers); no ID adds cash; missing
  rows are never removed; unknown categories are made at $0. Text cells
  that would run as spreadsheet formulas are written with a leading
  apostrophe.
- **Agents** (bring your own; the app runs no AI). Anyone on a budget
  makes a key on the Agents page for their agent (`ApiKey`: one budget,
  for the person who made it, read-only or able to change things; stored
  as a SHA-256 digest, shown once). **The key's name is the agent's name**
  ("Hermes"), unique on the budget: what it does says so ("Filed under
  Groceries by Hermes", "Hermes added Haircuts to the plan"), kept as text
  (`filed_by_agent`, `entered_by_agent`, `created_by_agent`) so it still
  reads after the key is turned off. The page hands over a message to
  paste to the agent (the key, the API's address, and where the skill
  is), so an agent given only that sets itself up.
- **The API** is JSON under `/api/v1` (`Api::V1::*`, `Authorization:
  Bearer ww_…`): the month, transactions, filing one or a batch, cash,
  categories, income, a month's income, rules, accounts, the early
  refresh, and the skill itself. It goes through the same models and
  validations as the pages, never banks' tokens, members, invitations or
  accounts. A key stops working when its person leaves the budget.
- **MCP** (`Mcp`, `Mcp::Tools::*`, `McpController` at `/mcp`): the same
  `ww_…` keys as an MCP server (Streamable HTTP, `mcp` gem, built per
  request), for clients that speak MCP (Gemini, Claude, Cursor…). Tools
  reuse the models directly (via `Mcp::Context`, mirroring
  `Api::V1::BaseController`), and the skill is also a resource
  (`skill://wherewithal/SKILL.md`). Stateless, so no session to keep.
- **The skill** (`AgentSkill`, `app/views/agents/skill/*.text.erb`):
  SKILL.md and an API reference with this server's API address in them
  and no key, downloaded as a zip from the Agents page or fetched with a
  key (`GET /api/v1/skill`). Its version is a digest of the templates, sent
  on every API answer (`X-Skill-Version`, and `skill.version` from
  `GET /api/v1`); the skill tells agents to compare it with their copy's
  and replace themselves when it differs, so editing a template is a new
  version. **When you add or change an API route, update `api.text.erb`
  (and `skill.text.erb` if it changes how an agent should work) in the same
  change**: that's what reaches people's agents.
- **Notifications** (`BudgetAlerts` → `Notifier`): new transactions to
  sort, a category over its plan (once per category per month), a bank
  connection that stopped working (at most daily), and changes by others.
- **Live pages** (`shared/_live`: Month, Plan, Activity, Banks, Budget)
  morph in place when anyone changes the budget (`Budget#broadcast_refresh`;
  plan models include `RefreshesBudget`, so any save reaches everyone),
  and, as a safety net, when the page is a minute old on coming back to the
  tab, or on a timer: every minute while the websocket is down, every five
  while it's up, when nothing can have been missed
  (`auto_refresh_controller`). A hidden tab skips
  live updates and refreshes once when it's looked at again. Two people changing one thing: the last save
  wins. **A refresh never loses what someone is doing**: refreshes wait
  while a tray card is lifted or picked, the sheet is open or a dialog is
  open (`lib/refresh_guard.js`), and `keep_draft_controller` keeps
  half-typed fields, a form about to be removed with words in it, and
  menus or dialogs someone opened or closed. New interactive state a morph
  would undo goes in `refresh_guard`'s `busy()`.

## Mercury facts we rely on

Only documented endpoints, read-only, on `https://api.mercury.com/api/v1`
(sandbox: `api-sandbox.mercury.com`), `Authorization: Bearer
secret-token:…`: `GET /organization`, `GET /accounts`, `GET /credit` (a
personal token may be refused there; that just means no credit accounts),
and `GET /transactions?start=…&order=asc` in pages of 500 via
`page.nextPage` / `start_after`. Amounts are dollars as JSON numbers (we
store cents). Mercury doesn't publish rate limits for these, hence the
two-hour schedule and one early refresh; a 429 is reported and retried at
the next round. Never add an endpoint without finding it in Mercury's API
reference first.

Seen in real data: account names can already end in the last four
("Mercury Checking ••1234"; `BankAccount#label` doesn't add them twice);
card charges carry the credit account's id from `/credit`; a card's
autopay arrives as two `kind: "other"` transactions, out of checking
("Mercury Credit") and into the card ("Mercury Checking ••1234"), which
`TransferMatch` files as a transfer; IO cashback arrives as small
deposits from "Mercury IO Cashback".

## Plaid facts we rely on

Only documented endpoints (https://plaid.com/docs/api), listed at the top of
`plaid/client.rb`; the host comes from `PLAID_ENV` (production or sandbox).

- `/transactions/sync` gives what was added, modified and removed since a
  cursor. The cursor is saved in the same database transaction as what it
  brought. If Plaid's data changes between pages
  (`TRANSACTIONS_SYNC_MUTATION_DURING_PAGINATION`), start again from the
  cursor the read began with.
- Amounts are positive for money *out*, and a card's balance is positive
  when it's owed; both are turned round on the way in. JSON decimals are
  parsed as `BigDecimal`, never floats.
- A posted charge is a *new* transaction whose `pending_transaction_id` names
  the pending one, which is removed. `PlaidImport` keeps one row for both, so
  its filing, parts and notes stay. Removed ones are kept as `cancelled`.
- A bank that wants signing in again (`ITEM_LOGIN_REQUIRED` and friends)
  sets `needs_sign_in`; Link's update mode mends it with the same access
  token. An Item Plaid has forgotten can't be mended: `relink!` connects a
  new one in its place, and since every id is then new, accounts pair up by
  type and last four, transactions by account, amount, date and payee.
- Plaid charges for each Item every month until `/item/remove`, so every way
  a connection goes (disconnecting, deleting a budget, one that couldn't be
  saved) leaves it to `PlaidForgetJob`, which retries.
- How far back an Item reads (`days_requested`) is fixed when it's connected.
- `TransferMatch` pairs transfers between banks, and card payments, with
  Plaid's categories and a wider window than Mercury's.
- Link's script has to come from cdn.plaid.com, unversioned, so it can't
  have an integrity hash. **Only `plaid_connections/new` may run it**: that
  page has its own content security policy, isn't live (a morph would take
  Link's window away), and is entered and left by whole page loads
  (`data-turbo="false"`, `plaid_link_controller.js`), since a policy
  belongs to the document. Some banks send people away and back to
  `/banks/plaid/return`, which must be on the dashboard's list.

## The one rule

**One budget's money is only ever seen in the app by the people on it.**
No page, email, push, admin page or log line shows amounts, payees or
notes to anyone else; admins see who is on each budget, never its money,
in the app; an agent's key only reaches its own budget. Other budgets'
things are 404s. `test/integration/budget_scoping_test.rb` checks it (as
an admin who isn't on the other budget).

The admin is trusted as the server's operator, not walled off from it:
the whole-server backup (Admin > Backup) holds every budget's data, and
an admin can invite themselves onto any budget, just as whoever runs the
server can read its database. If you don't trust the admin, run your own
copy of the app.

## What may be cached, and where

It's all private money, so what's kept is what says nothing about anyone:

- **For good, by browsers and a CDN**: files under `/assets/` with a digest
  in their name (`lib/middleware/asset_cache_headers.rb`); one that isn't
  there is `no-store`, so a CDN can't hold on to a 404 from the middle of a
  deploy. The rest of `public/` keeps its names, so an hour.
- **By the service worker**: `/offline.html` and those same digested scripts
  and styles, in a cache named by a version that changes with them
  (`PwaController#worker_version`). Nothing else, ever.
- **By one person's browser**: people's photos (`PhotosController`, linked by
  `photo_tag`), `private` and for good; a new photo has a new address.
  Signing out sends `Clear-Site-Data: "cache"`
  (`config/initializers/hearth_auth.rb`).
- **Never**: pages, Turbo Streams, the API's answers, downloads. They're
  `private` or `no-store`, there are no fragments of them in the server's
  cache, and no 304s: a page carries a fresh CSRF token, "Updated 10 minutes
  ago" and today's date. Make a slow page cheaper instead.
  `test/integration/caching_test.rb` checks it.

Behind Cloudflare (or not), rate limits need the visitor's address:
`TRUSTED_PROXIES` in `config/deploy.yml` lists Cloudflare's ranges, and
`forward_headers` lets kamal-proxy pass on what it says.

## Hearth rules (don't break these)

- **Tokens only.** Every colour comes from a custom property on `:root`;
  light and dark differ only in token values inside
  `@media (prefers-color-scheme: dark)`. Never hard-code a hex elsewhere.
  Per-person colour is `--user-color` / `--user-fg` and `ColorTheme`.
- **Reuse the class vocabulary** in `hearth.css`, from the `hearth_ui` gem
  (shell, `form-card`, `btn-*`, `person-card`, `item-*`, `status-chip`,
  `empty-state`, …; listed in HEARTH.md §5). Don't invent near-duplicates.
  Name list classes after your thing, as Wishlists does with `wish-*`.
- **Icons**: `icon(:name)` / `icon_label(:name, "Text")`; add Lucide paths
  to `IconsHelper::ICONS`.
- **Motion**: `--ease-spring`, `--ease-out`, `--fast`, `--medium`;
  entrances use fill-mode `backwards`, never `both`; hover movement only
  inside `(hover: hover)`. Everything that moves has a reduced-motion version (a
  fade, or still), at the end of `application.css`; `ReducedMotionTest` finds
  what's missing.
- **Voice**: say what will happen ("Add to the budget"), say what happened
  by name ("Added Groceries: $412."), "Never mind" not Cancel, errors say
  what didn't change. No jargon. HEARTH.md §2 has the phrasebook.
- **Money is integer cents** (`*_cents` columns), shown with `money()` in
  `tabular-nums`. Form input like "$1,249.50" is parsed; unreadable input
  is an error, never $0 (as Wishlists' `Wish#price`).
- **Accounts by invitation only** (Devise `:registerable` off). First run is
  `/setup` behind a setup code. Sign in with a passkey, an emailed link or
  a password; optional TOTP with recovery codes. Never sign anyone in
  before the two-step check: a new `before_action` that calls
  `current_user` goes in `config.skip_before_password_sign_in`.
- **Sign-in lives in Hearth Auth.** Change it there, not here. This app
  keeps `SetupController` and `InvitationsController` (subclasses of the
  gem's: making the first budget, joining one, restoring a backup), its
  parts of the gem's pages in `app/views/hearth_auth/`, and
  `config/initializers/hearth_auth.rb` and
  `config/locales/hearth_auth.en.yml`.
- **Scope everything** to the current budget; other budgets' things are
  404s, never 403s. Never interpolate user text into HTML strings.
- **Private**: `noindex`, `robots.txt` disallows all,
  `referrer same-origin`, outbound links `rel=noreferrer`. Email only for
  invitations, sign-in links, resets, notifications someone chose, and
  tests. Sign-in links and resets only go to addresses with an account.
- **Phone first**: 44px tap targets, tab bar under 720px, safe-area insets,
  inputs at least 1rem on phones.
- No CSS framework, web fonts, icon fonts or third-party scripts. No
  third-party data service without the owner's say-so. Plaid is the one
  exception to both, asked for by the owner: its script on the page that
  connects a bank and nowhere else, and never needed for Mercury.

## Where things live

- `app/models/mercury/client.rb` (HTTP, `transport` for tests),
  `mercury_import.rb` (one connection); `plaid/client.rb` and
  `plaid_import.rb`, the same for Plaid; `bank_refresh.rb` (the schedule),
  `budget_alerts.rb` (what people hear afterwards).
- `month_plan.rb`, `plan_change.rb`, `plan_timeline.rb`, `category.rb`, `income_source.rb`, `money.rb` (parsing
  and formatting cents), `transaction_slice.rb`, `mixed_payee.rb`,
  `bank_transaction.rb` (`file!`, `split!`, `match_key`), `filing_rule.rb`.
- `app/controllers/api/v1/`: the API. `BaseController` has the key check,
  errors, money and month parsing, and every JSON shape; the skill's
  reference (`app/views/agents/skill/api.text.erb`) documents each route.
  `app/models/agent_skill.rb` renders, zips and versions the skill.
- Pages: `home/show` (Month: tray, totals, envelopes, phone sheet),
  `plans/show`, `bank_transactions/*` (Activity), `filing_rules/index`,
  `mercury_connections/index` (Banks), `plaid_connections/new` (opens Plaid
  Link), `budgets/show`, `agents/show`.
- `app/assets/stylesheets/application.css`: only Wherewithal's own styles,
  loaded after `hearth.css` (the `hearth_ui` gem). A change every Hearth
  app should have goes in the gem. No build step; Propshaft fingerprints it at serve time.
- `app/javascript/`: `application.js`; Stimulus controllers registered by
  hand in `controllers/index.js` (esbuild, no import map). A controller only
  some pages use is listed there with an `import()` and fetched when a page
  has it (`lib/lazy.js`); esbuild splits those, and Turbo and Stimulus, into
  files of their own (`app/assets/builds/*-HASH.digested.js`), and
  `module_preload_tags` in the layout names the ones every page needs.
  Source maps are made by `bin/dev` only. `filing` is the
  tray's drag, tap and keyboard filing; `sortable` (from Wishlists) orders
  categories on the Plan page.
- `app/helpers/`: `IconsHelper`, `ThemeHelper`, `ApplicationHelper`,
  `BudgetHelper` (refresh wording, plan text, filing choices).
- `lib/`: dependency-free Web Push code, tested in `test/lib`. There are no
  push gems, and no auth gems beyond Hearth Auth (and its Devise); keep it
  that way.
- `lib/tasks/demo.rake`: `bin/rails demo:load` fills a development
  database with a demo budget (no Mercury needed).

## Running locally

```sh
bin/setup                   # gems, npm, database, then bin/dev
bin/dev                     # esbuild --watch + rails server on :3300
bin/rails demo:load         # a demo budget: demo@example.com / demo-password-123
bin/rails profile           # time, queries, N+1s and page weight of every page
```

**The dev server always runs on http://localhost:3300** (`bin/dev`'s
default; don't pass another `PORT`). The development database's
`app_url` setting (Admin > Settings) is `http://localhost:3300` to match,
since push and links are built from it; if it drifts, set it back with
`bin/rails runner 'Setting.set("app_url", "http://localhost:3300")'`.

`bin/rails profile` (`lib/tasks/profile.rake`) builds a big throwaway
budget (a year of history, a full tray), requests each page in-process,
and removes it again. `VIEWS=1` adds time per template, `QUERIES=1` every
query, `DUMP=dir` saves the HTML. Run it after changing a busy page: the
Month page is re-rendered for everyone on every change and every few
minutes, so what's in it is paid for over and over. Keep per-row markup small (no
form per tray card or rule; repeated icons use `icon(..., shared: true)`), and
format money with `money()` (`Money.format`), not `number_to_currency`, and
days in a list with `short_date`. `test/integration/query_count_test.rb`
holds each page and API list to its number of queries, and to the same
number however much is on it.

`DEV_HOSTS` (comma separated) lets a phone on your network or tailnet reach
the dev server; passkeys and push need https or localhost.

## Testing

```sh
bin/rails test
bin/ci                      # rubocop, bundler-audit, npm audit, brakeman, tests, seeds
docker compose up --build   # smoke test of the production image
```

Tests never reach the network: `FakeMercury` (`Mercury::Client.transport`)
and `FakePlaid` (`Plaid::Client.transport`) in `test/support` answer instead, like `FakePushService` for pushes.
`test/integration/api_test.rb` covers the API; `agents_test.rb` the keys
and the skill.

To try Plaid for real, use its **sandbox** only: put the sandbox keys in
`.env.plaid` (ignored by git), then `set -a; . ./.env.plaid; set +a; bin/dev`.
`http://localhost:3300/banks/plaid/return` has to be on the dashboard's list
of allowed redirect URIs. Sign in to a test bank with `user_good` /
`pass_good`.

Before calling a page done, check it in light and dark, on a phone at
390px, with reduced motion, keyboard only, and on plain-http LAN
(passwords only).

## Gotchas

- SQLite + one container: run a single app instance.
- `SECRET_KEY_BASE` (or `storage/.secret_key_base`) must persist: it signs
  sessions and derives the encryption keys. A backup restored under another
  one keeps every account and transaction, but Mercury tokens need adding and
  Plaid banks connecting again.
- A spreadsheet moves Mercury and cash history to another server, but not
  Plaid's: its ids change with each connection, so rows would come in twice.
  Use a backup.
- `db/migrate` was edited in place before the first release; a fresh
  `db:migrate` loads `db/schema.rb` if it exists, so after changing a
  migration delete `schema.rb` (or run `db:migrate:reset`) to regenerate it.
- On SQLite, removing or changing a column (or a foreign key) rebuilds the
  table: Rails copies it, drops the original and renames the copy. Inside
  a migration's transaction the foreign keys stay on, so the drop fires
  `ON DELETE CASCADE` on every table pointing at it: rebuilding
  `bank_transactions` deletes every `transaction_slice`. Take the
  cascading foreign key off first and put it back afterwards (see
  `CreateTransactionSlices`, and its test, which runs it on real rows).
- In YAML fixtures, quote text with `#` in it ("Kroger #512"), or the rest
  is a comment.
- Use the Ruby from `.ruby-version` (`mise exec -- bin/rails …`); the
  system Ruby is older.
