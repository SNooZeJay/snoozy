---
name: snoozy-ci-verify
description: Verify Snoozy changes on GitHub Actions when no Mac is available. Use when you must prove a Swift change compiles or passes tests from a Linux workspace, when dispatching the ios-tests, ios-ui-screenshots, or ios-sideloadly-ipa workflows, or when reading xcodebuild failures out of run logs.
---

# Snoozy CI Verification

The workflows under `.github/workflows/` are the build source of truth. On Linux you cannot run `xcodebuild`, so CI is the only compiler.

## Before you push

Two cheap local checks exist, and both run without a Mac:

1. `python3 scripts/check-swift-syntax.py` parses every Swift file with tree-sitter. It catches broken braces, unclosed strings, and malformed declarations before CI spends twenty minutes finding them. It needs `pip install tree-sitter tree-sitter-swift`.
2. Pure-logic types can actually be executed on Linux. Copy the type and its test into a scratch SwiftPM package, swap `@testable import Snoozy` for the scratch module, and run `swift test`. This has been done for `StreamRetryPolicy` and `StreamCachePrune`, which is why their rules are testable at all.

Neither replaces CI. Type checking against UIKit, SwiftUI, and AVFoundation only happens on the macOS runner.

## Workflows

- `ios-tests.yml` runs on every push to any branch and on pull requests. Dispatches are allowed with `workflow_dispatch`.
- `ios-ui-screenshots.yml` runs on pushes to `maintenance/**` that touch `ios-native/**`. Uploads `ios-ui-screenshots` artifacts and runs the `SnoozyUITests` scheme.
- `ios-sideloadly-ipa.yml` runs on pushes to `main`, `master`, `release/**`, and `maintenance/**`, and on dispatch with a `publish_release` boolean input.

All three run on `macos-15` and select `Xcode_26.*` explicitly because the Liquid Glass symbols need the iOS 26 SDK. All three select an `iPhone 17` simulator and fail with `::error::No iPhone 17 simulator found` when the runner image changes.

## Dispatch and watch

```bash
gh workflow run ios-tests.yml --repo SNooZeJay/snoozy --ref <branch>

gh run list --repo SNooZeJay/snoozy --branch <branch> --limit 5
gh run watch <run-id> --repo SNooZeJay/snoozy --exit-status
```

## Read failures

Failures are annotated. The test steps re-emit the first lines matching `error:|fatal error:|Testing failed:` as `::error::` annotations, so start with the annotation list rather than the full log:

```bash
gh run view <run-id> --repo SNooZeJay/snoozy --log-failed | head -60
```

Then pull the full log for context:

```bash
gh run view <run-id> --repo SNooZeJay/snoozy --log | grep -nE "error:|fatal error:|Testing failed:" | head -40
```

## Rules

- Do not bypass a red test by deleting the assertion or the test. Fix the code or raise the failure to the user.
- A cancelled run is not a pass. Re-dispatch it before claiming a change is verified.
- Pushing to `maintenance/**` triggers the IPA build, which publishes to the `v3.4.1` release when it succeeds. Verify on a scratch branch when the change is not meant to ship.
