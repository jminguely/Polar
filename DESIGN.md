# Polar Design System

<!-- impeccable:design-schema 1 -->

## Visual World

**Helvet Chassis + Glacier Emerald** — adaptive Swiss monochrome precision (cool alabaster Light Mode `#F6F6F8`, deep obsidian Dark Mode `#0E0E10`, `0.5–1pt` hairlines, tabular numerals, custom quiet monochrome chrome) with **Glacier Emerald** (`#157A4B` / `#34C77B`) strictly reserved as a fine precision touch (app icon highlight, active rail dot, single primary CTA per view).

> Inherited from **Helvet** (`~/Dev/helvet/docs/DESIGN.md` & `tokens/tokens.json`).

## Mode & Platform

- **Mode:** Operate
- **Platforms:** Web (FastAPI + Jinja2 + semantic CSS) and Apple (iOS 17+ / macOS 14+ Mac Catalyst SwiftUI)
- **Appearance:** Adaptive Light and Dark Mode — both first-class citizens.
- **UI Language:** Crisp English across controls and labels.

## Color Tokens

All monochrome chassis and semantic tokens inherit directly from `HelvetTheme.swift` and `helvet-tokens.css` (`~/Dev/helvet/tokens/tokens.json`).

- **App Precision Accent:** `emerald` (**Glacier Emerald**)
  - Light: `#157A4B`
  - Dark: `#34C77B`
  - CTA Fill: `#157A4B` (white text, ≥4.6:1 AA)
  - Hover: `#11653E` (Light) / `#1B8F59` (Dark)

## Typography

- **Face:** System `SF Pro` (Apple) / `-apple-system, BlinkMacSystemFont, "Inter", "Helvetica Neue", sans-serif` (Web), plus `ui-monospace, "SF Mono", Menlo, monospace` for feed paths, API keys, and log payloads.
- **Numerals:** `.monospacedDigit()` (SwiftUI) / `font-variant-numeric: tabular-nums` (CSS) on every episode count, duration, playback timestamp, date, percentage, and ID.

## Signature Components

- **Monochrome Navigation Rail / Sidebar**: `224px` `rail` background separated by a `1px` `hairline`, `selection` active pill + `6pt` Glacier Emerald dot, zero system blue.
- **4-Tier Button Grammar**: Primary (`accentFill`, max 1 per view), Secondary (`surface` + `hairline`), Ghost (`inkSecondary`), Link (`inkPrimary` → Glacier Emerald on hover).
- **Micro-Dot Status Pills**: `surfaceSubtle` + `hairline` + `5.5pt` semantic dot (`positive`, `warning`, `critical`, `info`). Only `critical` states tint the pill background lightly.
- **App Icon & Brand Mark**: Anodized obsidian casing, Swiss Ivory Polar geometric glyph, single Glacier Emerald precision detail.
