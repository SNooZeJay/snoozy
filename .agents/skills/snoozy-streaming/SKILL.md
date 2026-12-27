---
name: snoozy-streaming
description: How Snoozy resolves and plays online tracks: the YouTube Music provider, PoToken and SABR download paths, stream cache limits, provider state reporting, and LRCLib lyrics. Use when search returns nothing, playback of a streamed track fails or times out, or you are editing the Streaming module or its cache.
---

# Snoozy Streaming

`Streaming/` has 7 files and no API keys. It talks to YouTube Music's internal `youtubei` endpoints and LRCLib directly from the device.

## Pieces

| File | Role |
| --- | --- |
| `YouTubeMusicProvider.swift` (1798 lines) | Search, artist and album pages, playlist and radio browse, stream resolution. Static enum namespace plus private decoding helpers. |
| `StreamingService.swift` | `@MainActor` orchestrator. Publishes `sections`, `providerStates`, `isSearching`, `lastQuery`, `cacheSizeBytes`. Bumps `searchGeneration` so stale responses are dropped. |
| `StreamingModels.swift` | `OnlineTrack`, `OnlineAlbum`, `OnlineArtistRef`, `MusicStreamingProvider` protocol, `StreamingProviderState`, `StreamingError`, `StreamingHTTP`. |
| `PoTokenEngine.swift` | WKWebView-backed token minting against `youtube.com` and the `GenerateIT` / `att/get` endpoints. |
| `SabrDownloader.swift` | SABR protocol: `SabrProto`, `UMPParser`, format selection, ranged download assembly. |
| `StreamCache.swift` | On-disk cache keyed by track. `defaultMaxBytes` 512 MiB, floor 64 MiB, limit follows the user preference and re-applies on change. |
| `LRCLibLyricsProvider.swift` | Fetches synced lyrics from `https://lrclib.net/<path>`. |

## Endpoints and headers

Requests go to `https://music.youtube.com/youtubei/v1/...` with `Origin: https://music.youtube.com` and a matching `Referer`. Stream resolution uses `https://www.youtube.com/youtubei/v1/player` with the video watch page as referer. Changing a client version, API key, or header set is how this module breaks. Treat those values as fragile, and change them only with a failing reproduction.

## Failure behavior

- Every provider reports `StreamingProviderState`: `idle`, `loading`, `ready(count:)`, `unavailable(reason:)`, `failed(message:)`. The search screen shows the reason instead of silently returning nothing. Keep that contract: never swallow a provider error.
- `StreamingError` covers `httpStatus`, `decodingFailed`, `emptyResponse`, `notConfigured`, `noAudioStream`, `streamResolutionTimedOut`, `provider(String)`, plus cache cases. Add a case rather than reusing a misleading one.
- `StreamResolutionTimeout` in `PlaybackController` bounds resolution. A timeout must surface to the UI and leave the queue intact.

## Rules

- Do not log or persist visitor data, PO tokens, cookies, or signed stream URLs. They are short lived and personal to the device.
- The cache is disposable. Never make library state depend on a cache entry existing; verify the file before showing a download as available.
- `PRODUCT.md` still describes Snoozy as having no streaming backend. When a change touches online features, say so plainly in the PR: the app is local-first, but online playback exists and is opt-in.
- Online features rely on undocumented endpoints and on catalog availability in the user's region. A failing provider is an expected state, not an exception. Degrade to local playback and report the reason.
- Tests for this module must not hit the network. Guard pure helpers (`UMPParser`, format selection, cache keying, decoding fixtures) in `SabrDownloaderTests`, `YouTubeMusicProviderTests`, `StreamCacheDuplicateTests`, `LRCLibLyricsProviderTests`.
