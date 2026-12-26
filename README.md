# MirrorSoul

A friend you can turn to when you don't know whom to tell. Open-source (GPL-3.0), local-first: talk it through, jot your days, keep them yours.

**Your data is stored only on your device.** No cloud sync, no MirrorSoul servers, no web version. Talking to the mirror works through the model provider you configure (BYOK); encrypted backups and packs are created only when you make them, and you choose where they go. Native iPhone app first (SwiftUI); a native Android client later.

*People come in many kinds; light comes in many colors. Everyone can find their spectrum.*

App id hint: `dev.lecode.mirrorsoul`

## License

Copyright (C) 2026 Feng

MirrorSoul is free software: you can redistribute it and/or modify it under the terms of the [GNU General Public License v3.0](LICENSE) (GPL-3.0-only). Any modified version you distribute must also be released under GPL-3.0 with its full source code — it can never become a closed-source app.

### Contributing

Contributions are accepted under a contributor agreement that keeps the copyright holder able to publish official builds on app stores (Apple's store terms conflict with third-party GPL distribution). Details before the first external contribution.

This repository is published from the maintainer's working repository: accepted pull requests are applied there and come back here with the next sync. The app built from this repository is complete; it talks to the model provider you configure with your own API key.

## Repository layout

| Path | Description |
|------|-------------|
| [`apps/ios/`](apps/ios/) | Native SwiftUI app — iPhone first, iOS 26+ (see its README for tests and launch arguments) |

## Prerequisites

- Xcode 26+, iOS 26 SDK
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

## Build & verify

```bash
cd apps/ios
xcodegen generate                 # regenerate MirrorSoul.xcodeproj from project.yml
open MirrorSoul.xcodeproj         # run on your iPhone from Xcode

# headless gate: unit tests + UI tests (UI tests run on isolated throwaway data)
xcodebuild test -scheme MirrorSoul -destination 'platform=iOS Simulator,name=iPhone 17'
```

Debug launch arguments (sample data, isolated data, open a given screen or theme) are listed in [`apps/ios/README.md`](apps/ios/README.md).

### LLM providers

- Editable catalog: `apps/ios/MirrorSoul/Resources/providers.json`
- **Default**: Google Gemini (OpenAI-compatible endpoint) → **gemini-3.8-flash**; also DashScope (Qwen), OpenAI, OpenRouter, Custom
- The app asks before the user's words first go to a provider
- Community references (not auto-imported): [freellm-apis](https://github.com/khushaljethava/freellm-apis), [free-llm-models](https://github.com/open-free-llm-api/free-llm-models)

### Status

Built: first run, Talk with three mirror faces, Journal list and calendar, Jot voice capture with auto-classification, Library and category views, theme and brightness, encrypted backup and restore, packs, data management and app lock. Next: mirror memory, and images and voice in Talk.
