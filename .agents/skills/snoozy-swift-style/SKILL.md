---
name: snoozy-swift-style
description: Snoozy code style and commit conventions: Swift 5.10 settings, actor and Sendable discipline, access control, comment voice, and the conventional commit format used in this repo. Use when writing or reviewing Swift here, naming a symbol, or writing a commit message.
---

# Snoozy Swift Style

Swift 5.10 language mode, Xcode 16 toolchain, iOS 17 deployment target, built with the iOS 26 SDK. No third-party dependencies, so anything you need is either in the SDK or written here.

## Shape of the code

- Types that exist for the app are `public` with `public init` where the tests or other modules need them; helpers inside a file stay `private`. This is a single module, so `public` is a documentation signal, not a boundary.
- Pure logic sits in `public enum` namespaces (`PlaybackQueueOps`, `AutomixLogic`, `EqualizerLogic`, `LyricsEngine`) with `static` members and value types in and out.
- Value types are `Sendable`. Observables are `@MainActor` classes conforming to `ObservableObject` with `@Published private(set)` state and explicit methods to mutate it.
- `#if` blocks are avoided; capability gates use `if #available(iOS 26.0, *)` with a real fallback branch.
- Sections are marked with `// MARK: - Name`, matching the existing files.

## Concurrency

- UI-visible state mutates on the main actor only. Callbacks from AVFoundation, URLSession, or WKWebView hop with `Task { @MainActor [weak self] in ... }` and guard the weak self before mutating.
- Do not add `@unchecked Sendable` unless you also add and document the lock or serialization that makes it true. The existing four cases (`SnoozyStore`, `StreamCache`, `AudioMeterStore`, `StreamEQProcessor`) each pair with `NSLock`.
- Never block the main actor on file IO, network, or a semaphore. Long work goes through a `Task` and reports back.

## Prose rules from AGENTS.md

- Present tense, active voice, English only.
- Zero emoji in code, comments, commits, and documentation.
- No Latin abbreviations: write "for example", "that is", "and so forth".
- No em dashes: use colons, parentheses, or separate sentences.
- Comments explain why, not what. Delete a comment that restates the next line.

## Commits

Conventional commits with an `ios` scope, matching the existing history:

```
fix(ios): keep download cache state and artwork placeholders honest
feat(ios): apply EQ to streams via audio tap and crossfade streamed automix
chore(ios): remove Android apps, APK builds, and Android docs; keep iOS only
test(ios): supply playlists in artist page fixture
```

- One logical concern per commit (`AP-18`).
- Version bumps are `chore(ios)` and only when asked.
- Never commit a generated `Snoozy.xcodeproj`, `build/`, or `screenshots/` output.
- No secrets. The app has no API keys today; keep it that way (`AP-14`).

## Guardrails

`.agents/anti-patterns.md` is the enforced catalog. The ones that bite here: vague task verbs (`AP-1`), monolithic prompts (`AP-6`), skipping tests (`AP-17`), fake fixes that cast away errors or swallow them in empty catches (`AP-52`), and non-atomic commits (`AP-18`).
