# iOS localization

The iOS app uses Apple's String Catalogs with English (`en`) as the development
language. Language selection belongs to iOS: follow the system preference and
the built-in per-app language setting. There is no in-app language override.
The app ships English (source and fallback), German (`de`) and Polish (`pl`),
matching Android and web. Both languages are in all seven catalogs.

Terminology and tone (informal, direct) follow the glossary in
`android-localization.md`; reuse Android/web wording for strings that overlap.
Polish count strings need `one`, `few`, `many` and `other`; German needs `one`
and `other`. Prefer colon constructions over declining interpolated names.

## Catalogs and bundles

- `hauptgang-ios/Hauptgang/Resources/Localizable.xcstrings`: app UI and app-owned errors.
- `hauptgang-ios/ImportRecipeExtension/Localizable.xcstrings`: share extension UI
  and its app-owned errors, including shared Swift sources such as `APIError`.
- `hauptgang-ios/CookingTimersWidget/Localizable.xcstrings`: the cooking-timer
  Live Activity and its buttons, including the shared `CookingTimerAlarm.swift`.
- `hauptgang-ios/MainCourseWidgets/Localizable.xcstrings`: the Home Screen widgets,
  their gallery names and descriptions, the Control Center control, and the shared
  sources the extension compiles, such as the shopping aisle names.
- `hauptgang-ios/Hauptgang/Resources/AppShortcuts.xcstrings`: the Siri phrases in
  `MainCourseShortcuts.swift`. Each English phrase list is one entry whose translations
  are lists too, and every phrase must keep `${applicationName}`. The build compiles
  them into each language's `nlu.appintents`, not into a strings table. Siri does not
  speak Polish, so the `pl` phrases only reach Shortcuts and Spotlight. The intents'
  titles, parameter names and dialogs live in the app's `Localizable.xcstrings`.
- `InfoPlist.xcstrings` in the app and share extension directories: camera and
  alarm permission text and bundle display names. MainCourse stays
  untranslated as a brand name.

Each extension is a separate bundle. Its default string lookup cannot use the
main app's catalog, so add every supported language to every target together.
Shared source strings appear in every catalog that compiles them; keep their translations consistent.
`project.yml` owns the development language and compiler extraction setting.
XcodeGen discovers the catalog resources automatically.

## Writing localizable text

Use literal English as the key for ordinary interface text:

```swift
Text("Ingredients")
Button("Save") { save() }
Text("Invited by \(name)")
```

Reusable SwiftUI components accept `LocalizedStringKey` when their text is
app-owned. Use `LocalizedStringResource` when passing a deferred translation
across boundaries, and `String(localized: "...")` for view-model errors,
UIKit strings, and fallback text combined with server data. Localize at the
literal declaration rather than wrapping an arbitrary runtime `String` in a key.
Localize each branch of conditional strings explicitly, or give the property
a `LocalizedStringKey` type. Plain `String` properties otherwise bypass lookup.

Keep complete sentences in one entry. Use Swift interpolation (including
interpolated styled `Text`) so translators can reorder placeholders. Multiline
Swift literals with line continuations keep long sentences readable in code
without splitting their catalog entry. Add `comment:` for ambiguous wording.
Use catalog plural variations for counts, as in `RecipeDisplayFormatter.recipeCount`;
each translated language supplies its own categories. Never implement English-only
singular/plural branches in Swift.

Recipe names, ingredient text, URLs, cookbook names, and backend messages are
data: render them as strings, not localization keys. Use `Text(verbatim:)` for
fixed brand/sample content that deliberately stays literal. Protocol values,
analytics keys, accessibility identifiers, logs, and persisted data are not UI keys.
API errors use stable codes and client-owned messages; see `api-localization.md`.
Import failures use cached codes rather than English-message comparisons.

## Formatting

Use Foundation locale-aware format styles for display numbers, dates, and
durations. Recipe durations stay in minutes through `RecipeDisplayFormatter`.
`IngredientFormatter` localizes decimal separators while retaining cooking
fraction glyphs and the recipe's original units. This does not convert units.

Machine-readable API dates and decimal serialization stay locale-independent.
Shopping-list details are shared persisted plain text, so their numeric formatting
explicitly uses POSIX locale rather than changing with the creating user's language.

## Search

`RecipeSearchQuery.searchableText` folds case and accents, ß to “ss” and ł to “l”.
The FTS index stores text in that form and queries use it too, so “bulka” finds
“bułka” and “weisskohl” finds “Weißkohl”. Bump `RecipeSearchIndex.schemaVersion`
whenever the folding changes, which rebuilds existing indexes. Synonyms cover
English, German/Austrian/Swiss and Polish regional names (Erdapfel/Kartoffel,
Topfen/Quark, ziemniak/kartofel); a group lists names every member should find.
Inflected forms up to three letters longer than a known name of five or more
letters (“Tomaten”, “ziemniaków”) find its synonyms too.

## Refreshing catalogs

Xcode can synchronize catalogs during development. The command-line build emits
compiler `.stringsdata` files but does not itself update the checked-in catalogs.
For command-line work:

```sh
bin/ios-build
bin/ios-localize --derived-data /path/to/the/builds/DerivedData/Hauptgang-...
```

Use the `-derivedDataPath` printed in the underlying Xcode build log linked by
`bin/ios-build`. XcodeBuildMCP uses its own DerivedData directory, which can differ
from Xcode's default. The sync command reads each target's compiler file list,
checks that extraction output exists, and invokes Apple's `xcstringstool sync`.
It also reads the App Intents extraction (`ExtractedAppShortcutsMetadata.stringsdata`),
which holds the Siri phrases and the parameter summaries the compiler does not extract. Always
build after source changes before syncing; Xcode preserves timestamps for unchanged
extraction output, so timestamps cannot reliably prove freshness. Compiler
output is important: lightweight source parsing cannot reliably infer interpolation
types or discover keys passed to custom SwiftUI components.

The sync command also fills missing English source values from the English keys.
This creates explicit English resources in both bundles for fallback and
pseudolocalization, while preserving existing plural variations and translations.

Review the catalog diff and commit it with the code. Sync preserves translations
and plural variations, removes unused untranslated keys, and marks translated
unused keys stale. Update manually maintained `InfoPlist.xcstrings` alongside the
corresponding `Info.plist` values. Build again after catalog edits to compile them
into the bundles.

## Adding and verifying a language

New UI text must get `de` and `pl` entries in the catalog(s) it appears in
(`LocalizationTests` checks that both languages are bundled in the app and the
extension). Add translations in Xcode's String Catalog editor, including both
InfoPlist catalogs. Use Xcode's Export/Import Localizations workflow for translator handoff.
English remains the source and fallback. Translate all plural forms and preserve
format specifiers and Markdown placeholders.

Run `bin/ios-test`, `bin/ios-lint`, and `bin/ios-format --lint`. Localization tests
exercise compiled English plurals, bundle membership, decimal formatting, duration
units, API error rendering, and the boundary between codes and compatibility prose.
Use Xcode's scheme Run > Options > App Language / App Region for simulator checks;
Double-Length Pseudolanguage reveals clipping before translations exist. Check
onboarding, login, recipe detail, shopping-list review, settings, alerts, and the
share extension on iPhone/iPad, with accessibility text sizes. For real language
rollouts, also verify switching through iOS Settings and any applicable RTL layout.

Push text is rendered by Rails in the language the app sends with its APNs
registration (`push-notifications.md`); email follows the account's email language.
The personal cookbook's generated name arrives with `default_name: true`, and
`Cookbook.displayName` shows the "My Recipes" string from `Localizable.xcstrings`
instead of the stored English name. Show cookbooks through `displayName`; any other
name is user content. The field is optional so cookbooks cached in UserDefaults
before it existed still decode. `DemoRecipe.load()` picks the starter version for
the app's language (`Bundle.main.preferredLocalizations`), and Keep saves that
version's key, so the preview and the saved copy match. Store listings,
subscription names and the paywall are localized outside the app; see
`store-localization.md`.

The backend error contract and language-ownership decisions are documented in
`api-localization.md` ([#125](https://github.com/SzymonNastaly/maincourse/issues/125)).
The translation rollout and web/Android foundations are tracked in
[#126](https://github.com/SzymonNastaly/maincourse/issues/126).
