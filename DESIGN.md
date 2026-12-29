# Polar Design System (Helvet 2.0)

<!-- impeccable:design-map -->
Map: ios/Polar/Theme/HelvetTheme.swift
Map: app/static/helvet-tokens.css
Full: .impeccable/design-full.md (read a section when you need its detail)

## Colors
- **Chassis (Helvet 2.0):** Pure white Light (`#FFFFFF`) / deep obsidian Dark (`#0B0B0C`) canvas, whisper-quiet warm stone rail (`#FAF9F7` / `#111113`), borderless warm stone tonal surfaces (`#F5F4F1` / `#19191B`, `20pt` radius), warm charcoal ink (`#161614` / `#F5F4F1`), ultra-quiet inset hairlines (`#EEECE8` / `#242428`, never card outlines).
- **Unified Precision Accent:** Defaults to **Alpine Cobalt** (`#1F56B8` Light & CTA fill / `#5B92F5` Dark, `#FFFFFF` on-fill ink, ≥6.8:1 contrast). Per the Helvet media-app dynamic artwork harmonization rule (`docs/ACCENTS.md`), when an episode with chromatic podcast artwork is loaded in `AudioManager`, `PolarAccentStore` harmonizes the entire app's single accent dynamically using a WCAG AA-calibrated Light/Dark `PolarAccent` derived from the podcast artwork (falling back cleanly to Alpine Cobalt when artwork is monochrome or absent).

## Typography
- **Face:** `SF Pro Rounded` (`.fontDesign(.rounded)`) on headings, titles, buttons, stat tiles, and custom pill switchers; `SF Pro` / system sans for long-form prose; `SF Mono` / `ui-monospace` for feed URLs, API keys, and logs. Never place uppercase eyebrows/kickers above headings.
- **Numerals:** `.monospacedDigit()` / `tabular-nums` mandatory on all counts, durations, timestamps, and percentages.

## Components
- **Single-Row iOS Root Headers (`HelvetRootHeader`):** Bold rounded `32pt` title left + `40×40` circular warm-stone icon buttons right (`.toolbar(.hidden, for: .navigationBar)` on root tabs, native `.toolbar(.visible, for: .navigationBar)` back navigation on pushed detail views).
- **macOS Catalyst Monochrome Rail (`224pt`):** Solid warm-stone rail + `1px` right hairline, `PolarBrandMark`, filled SF Symbols, `6pt` unified accent indicator dot, empty categories hidden automatically.
- **Borderless Controls & Artwork:** Full-pill `Capsule()` primary/secondary buttons with `@Environment(\.isEnabled)` dimming, rounded-square (`16pt`) action tile grids for clean edge alignment, custom `HelvetPillSwitcher` replacing `UISegmentedControl`, compact `HelvetStatTile` (`maxWidth: 112pt`), **always rounded-square podcast artwork** (never circular), and an adaptive warm-stone `MiniPlayerBar` with full-height flush-left artwork inheriting the bar's `20pt` left corners and a crisp straight vertical right edge.
