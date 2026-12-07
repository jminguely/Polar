# Polar Design System

<!-- impeccable:design-map -->
Map: ios/Polar/Theme/HelvetTheme.swift
Map: app/static/helvet-tokens.css
Full: .impeccable/design-full.md (read a section when you need its detail)

## Colors
- **Chassis:** Adaptive Helvet monochrome (`HelvetTheme.swift` / `helvet-tokens.css`) — Light `#F6F6F8`/`#FFFFFF`, Dark `#0E0E10`/`#19191D`, hairline `#E2E2E7`/`#2A2A32`.
- **Precision Accent (Polar Electric Cyan):** Light text `#0E7490`, Dark/CTA fill `#22D3EE` with `#111114` ink, hover `#06B6D4`/`#67E8F9`.

## Typography
- **Face:** `SF Pro` (Apple) / system sans (Web), `SF Mono` / `ui-monospace` for feed paths, API keys, and logs.
- **Numerals:** `.monospacedDigit()` / `tabular-nums` on all counts, durations, timestamps, and percentages.

## Components
- Monochrome navigation rail (`224px` + `6pt` cyan dot), 4-tier button grammar (max 1 primary cyan CTA per view), micro-dot status pills (`5.5pt`), and adaptive Polar icon mark.
