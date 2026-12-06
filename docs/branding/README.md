<p align="left">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../../app/static/brand/polar-logo-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="../../app/static/brand/polar-logo-light.svg">
    <img alt="Polar" src="../../app/static/brand/polar-logo-dark.svg" height="52">
  </picture>
</p>

# Polar — Brand Guidelines

Documentation officielle de l'identité visuelle de **Polar** (Web, iOS & assets de présentation), basée sur la signature graphique *glyphe vectoriel blanc cassé sur tuile graphite + point de couleur identifiant*.

![Polar Brand Identity Sheet](./assets/polar-brand-sheet.png)

---

## 1. Philosophie & Signature

Le système d'icônes suit une signature minimaliste et cohérente entre applications :

1. **Un écrin sombre sculptural** — Tuile squircle graphite (`#36383E → #222428 → #121316`) éclairée par un léger halo zénithal, un fin biseau intérieur lumineux et une ombre portée douce orientée vers le bas.
2. **Un glyphe vectoriel géométrique en blanc cassé** — Traits épais aux bouts très arrondis en *Warm Alabaster* (`#F8F7F4`), avec beaucoup de respiration (*espace négatif*) autour du symbole et une ombre portée douce sous le vecteur.
3. **Un seul point de couleur identifiant** — Chaque application de la gamme se distingue par un unique élément focal coloré : **Polar Cyan (`#06B6D4`)** au cœur de l'émetteur podcast.

---

## 2. Anatomie & Géométrie de l'icône

Toutes les mesures ci-dessous sont exprimées dans le repère maître **`1024×1024 px`** (format présentation / macOS / marketing).

### Écrin (Tuile Squircle)
| Paramètre | Valeur |
|---|---|
| Canvas | `1024 × 1024 px` (RGBA transparent) |
| Boîte englobante de la tuile | `x = 100`, `y = 100`, `width = 824`, `height = 824` (marge uniforme `100 px`) |
| Rayon de coin | `184 px` (`~22.3%` de la tuile) |
| Dégradé linéaire de base | Vertical : `0% #36383E` → `50% #222428` → `100% #121316` |
| Halo radial zénithal | Centre `(512, 110)`, rayon `520 px` : `#60646C` (`28%`) → `#484C54` (`10%`) → transparent |
| Biseau lumineux intérieur | Inset `1.25 px`, épaisseur `1.9 px`, dégradé blanc vertical `14% → 8% → 10%` |
| Ombre portée externe (tuile) | Principale : `dx=0, dy=+16, blur=30, rgba(0,0,0,0.38)` · Contact : `dx=0, dy=+5, blur=10, rgba(0,0,0,0.22)` |

### Glyphe central — *Variation A (Équilibre Classique)*
| Élément | Géométrie (`1024 px`) | Couleur |
|---|---|---|
| Centre optique de l'émetteur | `(512, 498)` | — |
| **Point focal** | Cercle, rayon `44 px` (diamètre `88 px`) | `#06B6D4` |
| **Arc intérieur** | Rayon `118 px`, trait `44 px`, `linecap: round`, ouverture basse `114°` | `#F8F7F4` |
| **Arc extérieur** | Rayon `194 px`, trait `44 px`, `linecap: round`, ouverture basse `104°` | `#F8F7F4` |
| **Pied en pilule** | `60 × 152 px` (`rx = 30 px`), `y = 576..728` (espace `34 px` sous le point) | `#F8F7F4` |
| **Ombre portée du glyphe** | `dx=0, dy=+12, blur=18, rgba(0,0,0,0.50)` | `#000000` |

> **Format plein cadre iOS (`AppIcon`)** : la tuile occupe tout le canvas `1024×1024` (opaque RGB, sans marge externe ni ombre externe, car iOS applique son propre masque squircle). Le glyphe est mis à l'échelle par un facteur `1024 / 824 ≈ 1.2427×` autour du centre `(512, 512)` pour conserver exactement le même rapport d'espace négatif.

---

## 3. Palette de couleurs

Les tokens structurés sont également disponibles au format JSON dans [`tokens.json`](./tokens.json).

| Rôle | Nom | Hex | RGB | Usage principal |
|---|---|---|---|---|
| **Accent signature** | Polar Cyan | `#06B6D4` | `6, 182, 212` | Point focal icône, `BrandTheme.cyan` (iOS), `AccentColor`, états actifs Web (`cyan-500`) |
| **Glyphe & Wordmark** | Warm Alabaster | `#F8F7F4` | `248, 247, 244` | Vecteur de l'icône, wordmark `Polar` sur sombre, `BrandTheme.alabaster` |
| **Tuile (haut)** | Graphite Top | `#36383E` | `54, 56, 62` | Début du dégradé graphite (`graphite-top`) |
| **Tuile (milieu)** | Graphite Mid | `#222428` | `34, 36, 40` | Milieu de surface tuile (`graphite-mid`) |
| **Tuile (bas)** | Graphite Base | `#121316` | `18, 19, 22` | Bas de tuile, `meta[name="theme-color"]`, `BrandTheme.bgSecondary` |
| **Fond OLED** | Pure Obsidian | `#000000` | `0, 0, 0` | `BrandTheme.bgPrimary` iOS, `LaunchBackground` |
| **iOS Dark Mode** | Deep Obsidian | `#26282E → #0B0C0F` | — | Surface assombrie pour `AppIcon-Dark-1024.png` |
| **Sémantique** | Emerald / Amber / Rose | `#10B981` / `#F59E0B` / `#F43F5E` | — | Feedback fonctionnel uniquement (succès, alerte, suppression) |

---

## 4. Typographie & Wordmark

- **Orthographe & casse** : toujours écrire **`Polar`** en *Title Case* dans l'interface et les supports de marque (ne pas utiliser `POLAR` en majuscules).
- **Police principale** : `Inter` sur le Web (`SemiBold 600` / `Bold 700`), `SF Pro Display` en natif iOS.
- **Approche (tracking)** : serrée (`-0.025em` / Tailwind `tracking-tight`).
- **Couleur du wordmark** :
  - Sur fond sombre : `#F8F7F4` (*Warm Alabaster*)
  - Sur fond clair : `#121316` (*Graphite Base*)
- **Zone d'exclusion** : conserver au minimum la largeur d'une demi-tuile autour du lockup horizontal.

---

## 5. Déclinaisons iOS

| Mode | Asset | Comportement |
|---|---|---|
| **Default** | [`AppIcon-1024.png`](../../ios/Polar/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png) | Surface graphite `#36383E → #121316`, glyphe `#F8F7F4`, point `#06B6D4` (RGB opaque) |
| **Dark Mode** | [`AppIcon-Dark-1024.png`](../../ios/Polar/Assets.xcassets/AppIcon.appiconset/AppIcon-Dark-1024.png) | Surface obsidian plus profonde `#26282E → #0B0C0F`, même glyphe + point cyan |
| **Tinted** | [`AppIcon-Tinted-1024.png`](../../ios/Polar/Assets.xcassets/AppIcon.appiconset/AppIcon-Tinted-1024.png) | Niveaux de gris : fond `#1A1A1A → #000000`, arcs & pilule `#DADADA`, point focal `#FFFFFF` |
| **Launch Screen** | [`LaunchIcon@3x.png`](../../ios/Polar/Assets.xcassets/LaunchIcon.imageset/LaunchIcon@3x.png) | Glyphe RGBA transparent (`#F8F7F4` + point `#06B6D4`) sur `LaunchBackground` OLED `#000000` |

---

## 6. Inventaire complet des fichiers

### Assets maîtres & Web (`app/static/brand/`)
| Fichier | Format | Usage |
|---|---|---|
| [`polar-icon.png`](../../app/static/brand/polar-icon.png) | PNG `1024×1024` RGBA | Icône maître présentation (squircle, marge 100px, biseau, ombres) |
| [`polar-icon.svg`](../../app/static/brand/polar-icon.svg) | SVG vectoriel | Source vectorielle de l'icône présentation |
| [`polar-icon-tile.svg`](../../app/static/brand/polar-icon-tile.svg) | SVG plein cadre | Tuile UI utilisée dans la sidebar, le header mobile et `/login` |
| [`polar-mark.svg`](../../app/static/brand/polar-mark.svg) | SVG | Glyphe nu clair (`#F8F7F4` + `#06B6D4`) pour fonds sombres |
| [`polar-mark-dark.svg`](../../app/static/brand/polar-mark-dark.svg) | SVG | Glyphe nu foncé (`#181A1F` + `#06B6D4`) pour fonds clairs |
| [`polar-logo-dark.svg`](../../app/static/brand/polar-logo-dark.svg) | SVG | Lockup horizontal pour fonds sombres |
| [`polar-logo-light.svg`](../../app/static/brand/polar-logo-light.svg) | SVG | Lockup horizontal pour fonds clairs |
| [`favicon.svg`](../../app/static/brand/favicon.svg) | SVG | Favicon moderne (compensation optique des traits à `16–32 px`) |
| [`favicon.ico`](../../app/static/brand/favicon.ico) | ICO (`16/32/48 px`) | Favicon legacy (aussi servi sur `/favicon.ico`) |
| [`apple-touch-icon.png`](../../app/static/brand/apple-touch-icon.png) | PNG `180×180` RGB | Raccourci écran d'accueil iOS Safari |
| [`icon-192.png`](../../app/static/brand/icon-192.png) / [`icon-512.png`](../../app/static/brand/icon-512.png) | PNG RGBA | Icônes PWA référencées par `site.webmanifest` |
| [`site.webmanifest`](../../app/static/brand/site.webmanifest) | JSON | Manifeste Web App (`theme_color: #121316`) |

### Points d'intégration dans le code
- **Web** : [`app/templates/layout.html`](../../app/templates/layout.html), [`app/templates/login.html`](../../app/templates/login.html), [`app/main.py`](../../app/main.py) (`/favicon.ico`), [`tailwind.config.js`](../../tailwind.config.js)
- **iOS** : [`ios/Polar/Assets.xcassets/AppIcon.appiconset/`](../../ios/Polar/Assets.xcassets/AppIcon.appiconset/Contents.json), [`ios/Polar/Assets.xcassets/LaunchIcon.imageset/`](../../ios/Polar/Assets.xcassets/LaunchIcon.imageset/Contents.json), [`ios/Polar/Assets.xcassets/AccentColor.colorset/`](../../ios/Polar/Assets.xcassets/AccentColor.colorset/Contents.json), [`ios/Polar/Theme/BrandTheme.swift`](../../ios/Polar/Theme/BrandTheme.swift)
- **Docs** : [`README.md`](../../README.md), [`docs/branding/tokens.json`](./tokens.json)

---

## 7. Règles d'usage (Do / Don't)

- **À faire**
  - Conserver le blanc cassé `#F8F7F4` plutôt qu'un `#FFFFFF` pur sur la tuile graphite.
  - Utiliser `#06B6D4` avec parcimonie comme point focal (icône, onglet actif, barre de progression, état sélectionné).
  - Utiliser `polar-icon-tile.svg` dans l'UI Web (et `polar-icon.png` uniquement pour les présentations, docs ou marketing).
- **À éviter**
  - Ne pas ajouter d'ombre externe ou de coins arrondis pré-découpés dans `AppIcon.appiconset` (iOS applique son propre masque).
  - Ne pas recolorer les arcs ou la pilule en cyan : le cyan reste exclusivement sur le point central de l'icône.
  - Ne pas écraser l'espace négatif autour du glyphe en agrandissant le vecteur au-delà des proportions spécifiées.
