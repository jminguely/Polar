# Product

<!-- impeccable:product-schema 1 -->

## Platform

- **Web App:** Python 3.11 + FastAPI + Jinja2 + semantic CSS (Helvet tokens + utility layout), self-hosted via Docker or local Uvicorn.
- **Apple Native Companion:** iOS 17+ and macOS 14+ (Mac Catalyst) native SwiftUI + SwiftData app (`ios/Polar`).

## Users

Self-hosters and dedicated podcast listeners who run **Audiobookshelf (ABS)** or listen via the native Polar companion app, managing dozens of active feeds, backlogs, custom playlists, and listening history across daily 1–15 minute triage/playback sessions.

## Product Purpose

Polar solves podcast subscription management, backlog pacing, and cross-device listening history without a cloud podcast platform. It tracks finished and skipped episodes in a local SQLite database, exposes filtered proxy RSS feeds so Audiobookshelf only downloads unplayed episodes, and pairs with a native iOS/macOS player for offline-first listening, playlists, chapters, and listening journals.

## Positioning

Local-first Helvet studio utility. User owns their data in open, portable formats (`SQLite` on the self-hosted server, `SwiftData` local cache on Apple devices, standard RSS/OPML feeds).

## Capabilities and Constraints

- **Subscription & backlog pacing:** Subscribe/unsubscribe synced with Audiobookshelf, configurable sync order (`oldest_first` / `newest_first`), episode limits, and start-after cursors.
- **Filtered proxy RSS feeds:** Automatically strips listened and skipped episodes from upstream RSS XML.
- **Native playback & journaling:** Offline caching, custom playlists, chapter bookmarks, transcripts, sleep timer, and listening statistics.
- **Discovery & diagnostics:** PodcastIndex search, live system logs, and background sync history.
- **Constraints:** Local-first storage, keyboard-first ergonomics (`/` search, `⌘P`/`⌘[`/`⌘]` playback shortcuts), adaptive Light & Dark mode, zero telemetry, zero forced third-party cloud accounts.

## Product Principles (Helvet)

- **Local-first & user-owned data:** Works with user-hosted infrastructure and local storage; no proprietary cloud lock-in.
- **Calm, focused utility:** Show what is needed for the task at hand; keep rare settings one step away.
- **Correct numbers & precision:** Tabular numerals on all episode counts, durations, dates, timestamps, and percentages.
- **Native craft:** Respect platform conventions and keyboard shortcuts over novelty.
