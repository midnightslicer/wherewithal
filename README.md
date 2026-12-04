# Wherewithal

A small, private budgeting app for a family, run on your own server.
Everyone gets an account (invite-only, no open signup), it installs on a
phone from the browser, and it can send notifications.

It is the third app in the **Hearth** family, after
[Whereabouts](https://github.com/midnightslicer/whereabouts) (a family
status board) and [Wishlists](https://github.com/midnightslicer/wishlists)
(family wishlists that keep the surprise), and looks, talks and ships the
same way. The design system is
[Hearth](https://github.com/midnightslicer/hearth).

> **Status: just set up.** The Rails app, the Hearth look, the deploy
> setup and the dependency-free security and push libraries are in place.
> Sign-in, setup, invitations, the installable app, notifications and the
> budget itself are still to be built; `AGENTS.md` has the order.

Built with Rails 8.1 and SQLite. Styling is plain CSS. Ships as one Docker
container; deploy it with Docker Compose or Kamal.

## Develop

Needs the Ruby in `.ruby-version` and the Node in `.node-version`.

```sh
bin/setup                 # gems, npm packages, database, then bin/dev
bin/dev                   # JS watcher + rails server on http://localhost:3000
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

## Licence

MIT (see `LICENSE`). Icons: [Lucide](https://lucide.dev), ISC licence.
