# MainCourse

Save recipes from a link, a video or a photo. Find them again on iPhone, iPad and the web, adjust servings and make a shopping list.

[What’s new](CHANGELOG.md) · [Website](https://getmaincourse.com) · [Open the app](https://app.getmaincourse.com)

<p align="center">
  <img src="docs/images/hero-devices.webp" alt="MainCourse on iPad and iPhone" width="600" />
</p>

## What it does

### Capture recipes from anywhere

- **Rescue from Instagram, TikTok, and YouTube.** Share a reel or video to MainCourse and the server transcribes the audio, reads on-screen text, and turns it into a structured recipe you can actually cook from.
- **Save from any website.** Paste a link from any recipe site and MainCourse pulls in the ingredients, steps, and photo automatically — using JSON-LD when available, or an LLM as a fallback.
- **Snap a photo of a cookbook page.** Point your camera at a handwritten card or an open cookbook. MainCourse uses on-device OCR to turn the photo into an editable recipe in seconds.

<p align="center">
  <img src="docs/images/socialimport.webp" alt="Importing a recipe from a social media video" width="300" />
  <img src="docs/images/internetexport.webp" alt="Importing a recipe from a website via the iOS share sheet" width="215" />
  <img src="docs/images/takephoto.webp" alt="Capturing a handwritten recipe with the iPhone camera" width="175" />
</p>

### Shopping lists

Choose the ingredients you need. If the list still contains groceries from an earlier recipe, you can remove them together. Items someone adds while you’re deciding stay on the shared list.

## Architecture

MainCourse has a shared Rails backend and three client surfaces:

- **Rails 8.1 backend and web app** (`app/`, `config/`, `db/`) — Ruby 3.4.13, SQLite multi-database (primary + Solid Cache / Queue / Cable), Hotwire for the web UI. Handles recipe extraction (URL, social, photo), user accounts, sharing, and sync.
- **SwiftUI iOS app** (`hauptgang-ios/`) — Offline-first iPhone and iPad client. Generated with XcodeGen, uses RevenueCat for subscriptions.
- **Kotlin/Jetpack Compose Android app** (`maincourse-android/`) — Android 10+
  native client. Development guidance is in
  [`maincourse-android/AGENTS.md`](maincourse-android/AGENTS.md).

The app was originally called Hauptgang, so `hauptgang` still appears throughout the codebase — directory names, Swift module and target names, and the Rails app module. Only the user-facing branding changed.

See the [original proposal](written_proposal.md) and [feature guides](docs/).


## Development

Requires Ruby 3.4.13 and SQLite.

```bash
bin/setup                  # install deps, prepare DB, start server
bin/setup --skip-server    # same, without starting the server
bin/dev                    # start the Rails dev server
```

The iOS project file is generated — run `xcodegen` inside `hauptgang-ios/` after changing `project.yml`.

Open `maincourse-android/` in Android Studio for Android development. See
[`maincourse-android/AGENTS.md`](maincourse-android/AGENTS.md) for build and
design guidance. Android builds and automated tests do not require Rails or
provider credentials; live email/recipe integration uses a local or public Rails
API. Android closed-test releases use the guarded workflow in
[`docs/android-release.md`](docs/android-release.md).

### Quality checks

```bash
bin/ci             # full CI suite: style, security, tests
bin/rubocop -a     # auto-fix Ruby style
bin/rails test     # Rails tests
bin/ios-test       # iOS tests (uses the Mac from Linux)
bin/android-build  # Android debug APK
bin/android-test   # Android JVM tests and lint
bin/android-test --device  # Also run Compose tests on a running emulator/device
```

See [config/ci.rb](config/ci.rb) for the checks run by `bin/ci`. Run iOS tests separately with `bin/ios-test`.
Android has a separate GitHub Actions workflow for builds, lint, and emulator tests.

## Deployment

Deployed with Kamal to a Hetzner VPS. SQLite databases and uploads persist in a Docker volume; backups go to S3 via Litestream (see [`docs/sqlite-backups-litestream.md`](docs/sqlite-backups-litestream.md)).

```bash
gh workflow run deploy.yml --ref main   # deploy main from GitHub Actions (no local keys needed)
kamal deploy       # full deploy from a machine with config/master.key
kamal app logs     # tail logs
bin/logs           # attach lazyjournal to production
```
