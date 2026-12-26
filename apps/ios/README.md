# MirrorSoul iOS — active client

Native SwiftUI, iPhone first, **iOS 26+**. Generated with XcodeGen from `project.yml`.

```bash
xcodegen generate                 # after adding or removing files
open MirrorSoul.xcodeproj
xcodebuild test -scheme MirrorSoul -destination 'platform=iOS Simulator,name=iPhone 17'
```

`xcodebuild test` runs both targets:

| Target | What |
|--------|------|
| `MirrorSoulTests` | Unit tests: theme contrast, backup format and crypto, packs / merge / restore, readable export, passphrase strength, app lock, database, capture, classifier, prompt |
| `MirrorSoulUITests` | Data flows tapped through the real UI: back up, pack, manage (search → select → delete), app lock. Always launched with `-ms-isolated`, so they never touch the app's real data |

To build once and run parts quickly: `xcodebuild build-for-testing …`, then `xcodebuild test-without-building … -only-testing:MirrorSoulUITests/DataFlowTests`.

## Packages

| Package | Licence | Use |
|---------|---------|-----|
| [GRDB](https://github.com/groue/GRDB.swift) | MIT | SQLite |
| [swift-sodium](https://github.com/jedisct1/swift-sodium) | ISC | Backup encryption (Argon2id + XChaCha20-Poly1305 secretstream), app-lock PIN hash |

## Code map

| Folder | |
|--------|---|
| `App/` | Entry point, `AppModel` (services, backup / restore), `AppSettings` (preferences), config, Debug launch options |
| `Theme/` | `Spectrum` (rainbow theme: ink, fill, label colour) · `Warmth` (warm surfaces, category colours, button styles) |
| `Services/` | Database, model client, capture, speech, Keychain, `AppLock` · `Backup/` (content, crypto, service, database export / merge) |
| `Views/` | Talk (`Chat/`), Journal (list + calendar), Capture (Jot), Library, Settings, `Data/` (Backup, Pack, Manage, passphrase), `Lock/` |
| `Resources/` | String Catalog (EN + zh-Hans), provider catalog, persona |

## Debug launch arguments

Debug builds only (`App/DeveloperLaunchOptions.swift`, wrapped in `#if DEBUG`); App Store builds contain none of this.

| Argument | Effect |
|----------|--------|
| `-ms-reset` | Delete all local data first (clean install state) |
| `-ms-skip-intro` | Skip the first run |
| `-ms-sample-data` | Add sample records (today and a few earlier days) when the store is empty |
| `-ms-sample-talk` | Add a conversation that ended 35 minutes ago (shows the check-in card; replies to rate) |
| `-ms-isolated <name>` | Throwaway data: in-memory records, separate preferences, API key, PIN and pre-restore copy. The same name keeps preferences and PIN across relaunches. The real data is never opened |
| `-ms-tab talk\|journal\|library\|settings` | Open on that tab (anything else opens Talk) |
| `-ms-open <screen>` | With `-ms-tab settings`: open `theme`, `model`, `backup`, `pack`, `manage`, `lock` or `deleteAll` |
| `-ms-hue 0…1` · `-ms-brightness light\|dark\|system` | Theme for a screenshot run |

```bash
xcrun simctl launch booted dev.lecode.mirrorsoul.test -ms-isolated demo -ms-skip-intro -ms-sample-data \
  -ms-tab settings -ms-open pack -ms-hue 0.184 -ms-brightness dark -AppleLanguages "(zh-Hans)"
```

Debug builds use the bundle id `dev.lecode.mirrorsoul.test` and show as "MirrorSoul α".

