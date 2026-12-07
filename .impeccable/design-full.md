# Polar Design System

<!-- impeccable:design-schema 1 -->

## Visual World

**Helvet Chassis + Polar Electric Cyan** — adaptive Swiss monochrome precision (cool alabaster Light Mode `#F6F6F8`, deep obsidian Dark Mode `#0E0E10`, `0.5–1pt` hairlines, tabular numerals, custom quiet monochrome chrome) with **Polar Electric Cyan** (`rgb(34, 211, 238)` / `#22D3EE` Dark & CTA fill, `#0E7490` Light text) strictly reserved as a fine precision touch (app icon highlight, active rail dot, single primary CTA per view).

> Inherited from **Helvet** via `ios/Polar/Theme/HelvetTheme.swift` and `app/static/helvet-tokens.css`.

## Mode & Platform

- **Mode:** Operate
- **Platforms:** Web (FastAPI + Jinja2 + semantic CSS) and Apple (iOS 17+ / macOS 14+ Mac Catalyst SwiftUI)
- **Appearance:** Adaptive Light and Dark Mode — both first-class citizens.
- **UI Language:** Crisp English across controls and labels.

## Colors

All monochrome chassis and semantic tokens inherit directly from `ios/Polar/Theme/HelvetTheme.swift` and `app/static/helvet-tokens.css`.

- **App Precision Accent:** `cyan` (**Polar Electric Cyan**)
  - Light Text / Links: `#0E7490` (≥5.3:1 AA on `#FFFFFF` / `#F6F6F8`)
  - Dark Text / Links / Rail Dot: `#22D3EE` (`rgb(34, 211, 238)`)
  - CTA Fill: `#22D3EE` (`rgb(34, 211, 238)`) with `#111114` obsidian ink label (10.5:1 AAA)
  - Hover: `#06B6D4` (Light) / `#67E8F9` (Dark)

## Typography

- **Face:** System `SF Pro` (Apple) / `-apple-system, BlinkMacSystemFont, "Inter", "Helvetica Neue", sans-serif` (Web), plus `ui-monospace, "SF Mono", Menlo, monospace` for feed paths, API keys, and log payloads.
- **Numerals:** `.monospacedDigit()` (SwiftUI) / `font-variant-numeric: tabular-nums` (CSS) on every episode count, duration, playback timestamp, date, percentage, and ID.

## Signature Components

- **Monochrome Navigation Rail / Sidebar**: `224px` `rail` background separated by a `1px` `hairline`, `selection` active pill + `6pt` Polar Electric Cyan dot (`#22D3EE`), zero system blue.
- **4-Tier Button Grammar**: Primary (`accentFill` + `#111114` ink, max 1 per view), Secondary (`surface` + `hairline`), Ghost (`inkSecondary`), Link (`inkPrimary` → Polar Cyan on hover).
- **Micro-Dot Status Pills**: `surfaceSubtle` + `hairline` + `5.5pt` semantic dot (`positive`, `warning`, `critical`, `info`). Only `critical` states tint the pill background lightly.
- **App Icon & Splash Mark**: Adaptive Light (`#111114` arcs on `#F6F6F8`) and Dark (`#F8F7F4` arcs on `#0E0E10`) Polar mark with `#22D3EE` Electric Cyan center dot.
