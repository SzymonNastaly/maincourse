# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Hauptgang is a Rails 8.1 application using Ruby 3.4.12. It follows Rails conventions and uses modern Rails 8+ features including:

- **Hotwire** (Turbo and Stimulus) for SPA-like interactions
- **SQLite multi-database setup** - Rails 8+ approach using separate SQLite databases for:
  - `primary`: Main application data
  - `cache`: Solid Cache storage (migrations in `db/cache_migrate`)
  - `queue`: Solid Queue storage (migrations in `db/queue_migrate`)
  - `cable`: Solid Cable storage (migrations in `db/cable_migrate`)
- **Solid suite** (Solid Cache, Solid Queue, Solid Cable) for caching, background jobs, and WebSockets
- **Tailwind CSS v4** via `tailwindcss-rails` gem
- **Importmap** for JavaScript (no Node.js/npm required)

## Scale

This app is used by a handful of people. Prefer pragmatic, working, sensible solutions
for that scale — avoid architecture, abstraction, or infrastructure justified only by
large user counts. Prefer established, well-tested, production-proven libraries to
hand-rolled solutions.

## Git workflow

Work and commit directly on `main`. Don't create feature branches or PRs unless
asked; this is a solo project and branches are just overhead.

## Essential Commands

```bash
# Setup & Development
bin/setup                    # Install dependencies, prepare database, start server
bin/dev                      # Start development server

# Quality Checks
bin/ci                       # Run full CI suite (style, security, tests)
bin/rubocop -a               # Auto-fix Ruby style issues
bin/ios-test                 # Run iOS tests (auto-finds simulator, macOS only)
bin/logs                     # Attach lazyjournal to production (host from config/deploy.yml)

# Standard Rails commands for database, testing, etc. work as expected
```

**Running `bin/ci`:** it prints a per-step summary and the failing step's output
scrolls far past a terminal's worth, so capture it and read the file:

```bash
bin/ci > tmp/ci.log 2>&1; echo "exit=$?"   # then grep/tail tmp/ci.log
```

Never pipe `bin/ci` straight into `tail`/`head` — the pipeline reports *that*
command's exit status, so a failed suite looks like it passed. If you do pipe,
`set -o pipefail` first. `bin/ci` also ends with a red "Continuous Integration
failed" line, so grep for it rather than trusting the last few lines.

`bin/ci` sets `CI=true`, which turns the recipe-corpus snapshot tests into a
single skip, so it reports ~200 fewer tests than a bare `bin/rails test`. That
gap is expected, not a regression.

**Recipe Import Corpus:** A regression test suite for recipe extractors using cached HTML snapshots. See `docs/recipe-import-corpus.md` for usage and `recipe_corpus:*` rake tasks.

## On the dev box

I develop on a Linux server and my Mac only builds the iOS app. `uname` tells you which one you are on.
On Linux:

- `bin/ios-build` and `bin/ios-test` copy the working tree to a build account on the Mac and run
  there, so use them as usual. They need the Mac awake. `bin/ci` does not.
- SwiftLint here skips the four rules that need SourceKit. `bin/mac bin/ios-lint` checks all of them.
- Run anything else that needs macOS through the same wrapper, e.g.
  `bin/mac xcrun simctl list devices booted`. It brings back files the command changed under
  `hauptgang-ios/`. The Mac's copy is a mirror that the next run overwrites, so never edit there.
- The iOS debug build finds this server's `bin/dev` at `127.0.0.1:3000` on the Mac.
- When I want to watch or click in the simulator, run the `ios-simulator-browser` skill's `serve-sim`
  commands through `bin/mac` as a background command and give me the URL. I open it in a browser on
  the Mac.
- The server holds no production access: no `config/master.key`, no `cf` login. `bin/logs`,
  `bin/screenshots` and the Cloudflare section below are for the Mac.
- Deploy from here with `gh workflow run deploy.yml --ref main`, only when I ask for it, after pushing
  `main` with a green `bin/ci`. GitHub runs `bin/kamal deploy` with the master key and an SSH key that
  only its `production` environment holds. `gh run watch` follows it.
- `bin/android-test` and `bin/android-build` work here. There is no emulator: the server has no KVM,
  so `bin/android-test --device` needs the Mac or CI.
- iOS releases run through `bin/mac`, because the Mac's build account holds the App Store Connect key
  (App Manager role) and the signing identities. Every step below that uploads, submits or releases is
  a deploy, so run it only when I ask for it:
  - `bin/mac bin/ios-release` archives, exports and uploads to TestFlight for internal testers.
    `--external` also submits the build for beta review. It bumps `CURRENT_PROJECT_VERSION` in
    `hauptgang-ios/project.yml` and brings the change back here, so commit it.
  - `bin/mac asc ...` runs the asc CLI with that key, e.g. `bin/mac asc status --app 6758990872`.
  - An App Store release: upload with `bin/ios-release`, then `asc release stage --app 6758990872
    --version X.Y.Z --build-id ID --copy-metadata-from PREVIOUS --dry-run` and again with `--confirm`,
    `asc validate --app 6758990872 --version X.Y.Z`, and `asc review submit --app 6758990872
    --version X.Y.Z --build-id ID --confirm`. `asc versions release` releases a version that Apple
    approved under a manual release.
  - The build account signs the export by hand (`ExportOptionsBuildAccount.plist`), because the key's
    role gets no cloud-managed certificate. Its four App Store profiles (app, share extension,
    timers widget, widgets) expire with the Apple Distribution certificate on 11 February 2027 and
    must be made again then. The widgets extension's App ID has an app group, which the key cannot
    assign, so its Release build signs with its App Store profile even in the archive. A profile
    made again for it includes the group only if the App ID still has it on developer.apple.com.
  - Nothing that holds the key or a certificate comes to this server. The setup is in the devbox
    repository's README.

## Web UI

The app has its own design system — grey canvas, deep green accent, IBM Plex —
with web tokens in `app/assets/tailwind/application.css`. See `docs/web-ui.md` for
how the web app is assembled and the `maincourse-design` skill for the tokens
themselves before touching views or styling. The iOS app shares the same colour
tokens and radii (`hauptgang-ios/Hauptgang/Utilities/MainCourseTheme.swift`) while
keeping native chrome; the skill's iOS section explains the mapping. The old
brown/Lato/Merriweather theme is gone from both platforms. The brand mark is a
deep-green cookbook with a debossed lime `M`, cream pages and a lime bookmark.
Source artwork and the editable Icon Composer document live in `branding/`;
see `docs/brand-icons.md` for generating the native and web assets together.

## Documentation

For automated iPhone/iPad feature captures and marketing artwork, use
`bin/screenshots` and the `maincourse-screenshots` skill. See `docs/screenshots.md`
for showcase recipes/photos, ASC/AXe plans, Koubou templates, and output paths.

The native Android client is in `maincourse-android/`. It is on hold: I am not
developing or updating it for now, so build features and fixes for the web and iOS
apps only, and leave Android out of plans, parity work and follow-up issues unless
I ask for it. Read `maincourse-android/AGENTS.md` before changing it. Use `bin/android-build`,
`bin/android-test`, and `bin/android-test --device` (running emulator/device)
for Android checks; these run separately from the Rails `bin/ci` suite.

`docs/` contains guides and reference documentation about how things work in this codebase. Check there first when working on a feature area.

For the remote MCP server for Claude (`/mcp`, its tools, Settings > Connected apps), see `docs/mcp-server.md`.

## Task tracking

Deferred work lives in GitHub Issues (`SzymonNastaly/maincourse`), not TODO
comments or markdown checklists. Much of it isn't code-anchored — App Store
Connect metadata, infra chores — so an issue is the only place it fits.

- Before starting work in an area, check for related open items:
  `gh issue list --search "<area>"`.
- When you notice something worth doing but out of scope, file it rather than
  only mentioning it in chat:
  `gh issue create --label chore --title "..." --body "..."`.
  Write it so someone can act on it cold: what you observed, where, and why it
  was deferred.
- Use `deferred` for work that is blocked until something else ships, and say
  in the body what unblocks it.
- Close from PRs with `Fixes #N`.

## Second opinions with opencode

Use `opencode` as a read-only subagent for code review, adversarial review, or
critiques of plans. Always use the `plan` agent (it does not edit files) with
`--auto` (no permission prompts):

```bash
git diff | opencode run --agent plan --auto "Adversarially review this diff for bugs and security issues."
opencode run --agent plan --auto -f plan.md "Critique this plan: what is wrong, risky, or missing?"
```

- Input can be piped on stdin or attached with `-f`.
- Add `-c` to ask a follow-up in the same session.
- Its output is advice. Verify each finding before acting on it.
- Run `git status` afterwards. The plan agent should not change anything, but
  `--auto` approves any shell command that is not explicitly denied.

## Cloudflare (R2)

Use the `cf` CLI for Cloudflare, not `wrangler`. `cf` is already logged in on
this machine; `wrangler` is not. Find commands with `cf cli search "<task>"`
rather than walking nested `--help` output.

- Export `CLOUDFLARE_ACCOUNT_ID` first. Get the ID from `cf auth whoami`.
- Both app buckets (`hauptgang-production` for Active Storage and
  `hauptgang-backups` for Litestream) are in the **EU jurisdiction**. Requests
  that don't specify it can't see them, so pass `--cf-r2-jurisdiction eu`, e.g.
  `cf r2 buckets list --cf-r2-jurisdiction eu`.
- `cf` has no GraphQL Analytics command. For per-bucket operation counts
  (`r2OperationsAdaptiveGroups`), POST to
  `https://api.cloudflare.com/client/v4/graphql` using the OAuth token `cf`
  keeps in `~/Library/Preferences/cloudflare/config/default.json`. Run any
  `cf` command first so the token gets refreshed. In the results, EU bucket
  names have an `eu_` prefix.
