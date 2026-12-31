# Wherewithal

A small, private budgeting app for Mercury bank accounts (personal or
business), and other banks through Plaid, run on your own server. Everyone gets an account
(invite-only, no open signup); several people can share a budget, and
anyone can start their own. It installs on a phone from the browser and
sends notifications.

- Connect any number of Mercury accounts with read-only API tokens. They
  refresh every two hours, with one early refresh per round.
- Other banks and cards too, if you give the server its own
  [Plaid](https://plaid.com) keys. Without them it's Mercury only.
- Plan the month from your income (one check and how often it comes):
  must-pays first, then percentages, then everything else. File a paycheck
  onto its income box (or a gift as other income) and what comes in beyond
  what the month counted on grows the month, percentages included.
  Changes go forward from a month on, or for one month alone; earlier
  months stay as they were.
- Contract or commission income? Choose "It varies" and plan on a month
  you can count on, or on what came in the month before. Lean months trim
  the plan from the bottom, extra income is one tap to plan on, and any
  month can be set by hand.
- Cash too: type in what was spent (or received) in cash, and file the
  ATM withdrawal as a transfer so it counts once.
- Paybacks: a charge can carry who is paying you back for their share
  (cash, Zelle, or a bank payment). Link the payment and filing the
  charge files the payment with it, so the month counts only your share.
- New transactions wait in a tray; drag each onto where it goes (or tap it
  on a phone). Tick "Remember" and later ones from the same place file
  themselves.
- Bring your own AI agent: make a key on the Agents page and download a
  skill that teaches any agent (Claude, Claude Code, or anything that can
  make HTTP requests) the budget's JSON API. It can answer questions, sort
  the tray, record cash and change the plan. The app itself runs no AI.

It is the third app in the **Hearth** family, after
[Whereabouts](https://github.com/midnightslicer/whereabouts) (a family
status board) and [Wishlists](https://github.com/midnightslicer/wishlists)
(family wishlists that keep the surprise), and looks, talks and ships the
same way. The design system is
[Hearth](https://github.com/midnightslicer/hearth).

Built with Rails 8.1 and SQLite. Styling is plain CSS. Ships as one Docker
container; deploy it with Docker Compose or Kamal.

## Develop

Needs the Ruby in `.ruby-version` and the Node in `.node-version`.

```sh
bin/setup                 # gems, npm packages, database, then bin/dev
bin/dev                   # JS watcher + rails server on http://localhost:3300
bin/rails demo:load       # a demo budget: demo@example.com / demo-password-123
bin/rails test
bin/ci                    # rubocop, audits, brakeman, tests, seeds
```

## Run it on a server

```sh
docker compose up -d --build
```

Or with Kamal: copy `.env.kamal.example` to `.env.kamal`, fill it in,
`source .env.kamal`, then `bin/kamal setup` once and `bin/kamal deploy`
after. No secrets are needed: `SECRET_KEY_BASE` is generated on first boot
and kept on the storage volume with the database.

For banks other than Mercury, get Plaid keys with the Transactions product
and enter them in Admin > Settings (or set `PLAID_CLIENT_ID`, `PLAID_SECRET`
and `PLAID_ENV`). Add the redirect URI shown there to Plaid's dashboard; it
has to be https. Plaid charges by the month for each connected bank and sees
the accounts people choose to share.

Behind a proxy or CDN on a public address, set `TRUSTED_PROXIES` to its IP
ranges, comma separated, so rate limits count each visitor and not the
proxy. `config/deploy.yml` already lists Cloudflare's; a proxy on Docker or
your own network needs nothing.

## Licence

MIT (see `LICENSE`). Icons: [Lucide](https://lucide.dev), ISC licence.
