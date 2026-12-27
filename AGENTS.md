This is a native iOS application (SwiftUI, iOS 17+). The Android apps (Expo/React Native and the Kotlin android-native project) have been removed; keep this repository iOS-only unless the user explicitly asks to add Android support again.

## Project layout

- App sources live in ios-native/Snoozy/; unit tests in ios-native/SnoozyTests/; UI tests in ios-native/SnoozyUITests/.
- The Xcode project is generated from ios-native/project.yml (XcodeGen). App version (MARKETING_VERSION) and build number (CURRENT_PROJECT_VERSION) live there; do not bump them unless the user asks.
- GitHub Actions workflows under .github/workflows/ are the build source of truth: ios-tests.yml (unit tests), ios-ui-screenshots.yml (simulator screenshots), and ios-sideloadly-ipa.yml (tests plus unsigned arm64 IPA published to the v3.4.1 GitHub release for Sideloadly).
- docs/IOS_SIDELOADLY.md and docs/IOS_PHYSICAL_IPHONE_CHECKLIST.md describe install and device verification.

## Commands

- There is no package.json, npm build, Expo CLI, Gradle, or Android SDK setup in this repo anymore. Do not run `npm`, `npx expo`, or Gradle commands.
- On macOS with Xcode, generate the project from ios-native/project.yml and build/test the Snoozy scheme; in CI, dispatch the workflows above instead.
- The helper scripts that remain are scripts/build-ios-ipa.ps1 (local IPA build on a Mac) and scripts/verify-streaming-fixes.js (live resolver checks; needs Node but is not part of the app build).

## Skills

- Build and ship: snoozy-ios-build, snoozy-ci-verify, snoozy-release-ipa.
- Core systems: snoozy-architecture, snoozy-persistence, snoozy-playback, snoozy-streaming.
- Interface: snoozy-design-system.
- Practice: snoozy-testing-tdd, snoozy-swift-style.
- Vendored: swiftui-pro (MIT, Paul Hudson), taste-ios-ui (adapted from Taste Skill 2.6, MIT).

Full catalog, licensing, and maintenance rules: `.agents/skills/README.md`.

## Goals and plan

- `docs/GOALS.md` is the definition of done. Read it before proposing work.
- `docs/FINISH_PLAN.md` is the ordered backlog. One item per branch, one branch per pull request.
- `python3 automation/snoozy-finish/main.py --check` validates goals, plan, and skills. `--print-prompt` prints the brief for one automated run. See `automation/README.md`.

The generated Sauron block below still lists npm and tsc commands from the removed Expo stack. Ignore those; the skills above and this file are the source of truth.

<!-- sauron:start (managed by Sauron; edit outside this block) -->
<!--
  AGENTS.md: shared agent instructions standard (https://agents.md).
  Read by Codex, Cursor, GitHub Copilot, Windsurf, Cline, OpenCode, Kiro, Zed, CodeBuddy, Pi, and omp.
-->

# AGENTS.md

> Governed by Sauron v1.0.0. Shared instructions for every AGENTS.md-aware coding agent.

## Project Overview

Production codebase governed by Sauron Universal Agent Harness.

## Essential Commands

- Build: `npm run build`
- Test All: `npm test`
- Typecheck: `npx tsc --noEmit`

## Engineering Rules

- Present tense, active voice, English language exclusively.
- Zero emojis across all code files, comments, and commit messages.
- Prohibit Latin abbreviations: use 'for example', 'that is', 'and so forth'.
- Prohibit em dashes: use colons, parentheses, or separate sentences.
- Strict Red-Green-Refactor TDD required before touching production code.
- Zero untyped boundary parameters: enforce runtime validation (Zod, Pydantic).
- Zero hardcoded secrets, connection strings, or unredacted logging output.
- Token Conservation & Caveman Mode: off by default. Enable with '/caveman lite', '/caveman full', or '/caveman ultra'.

## Token Optimization & Caveman Mode

- Default: OFF. Reply in normal style until the user enables it.
- Never compress code blocks, diffs, commands, file paths, URLs, error messages, or quoted text. Copy them verbatim.
- Never drop negations (`not`, `never`, `no`). Compression must not flip meaning.
- Use normal prose for security warnings and confirmations of irreversible actions.
- Switch tiers on request: `/caveman lite`, `/caveman full`, `/caveman ultra`. Disable with `/caveman off`.

## Fellowship Sub-Agents

- **Elessar** (`/aragorn`): Principal System Architect
- **Shield of Gondor** (`/boromir`): Security Auditor and Shield
- **Ringbearer** (`/frodo`): Core Task Executor
- **Mithrandir** (`/gandalf`): Master Planner and Strategy Guide
- **Lockbearer** (`/gimli`): Refactorer and AST Dead Code Slasher
- **Greenleaf** (`/legolas`): Precision Linter and Syntax Bug Hunter
- **Brandir** (`/merry`): QA and TDD Specialist
- **Took** (`/pippin`): Edge Case and Chaos Prober
- **The Brave** (`/samwise`): Git Commits and State Keeper

## Anti-Pattern Guardrails

- AP-1 (Vague task verb) : Always decompose requests into concrete atomic tasks.
- AP-6 (Monolithic prompt) : Never combine architecture, code, and test in one step.
- AP-14 (Leaking secrets) : Zero credentials in version control.
- AP-17 (Skipping tests) : Code without a prior failing test is unverified code.
- AP-18 (Non-atomic commit) : One logical concern per commit.
- AP-52 (Fake fix) : Masking errors with type casts or empty catch blocks is prohibited.
- Full catalog: see `.agents/anti-patterns.md` before planning non-trivial work.

## Skills

- Shared Agent Skills live in `.agents/skills/<name>/SKILL.md`. See `.agents/skills/README.md`.
<!-- sauron:end -->
