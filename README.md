# Timber time tracker — gamified macOS menu bar time tracker (v0.2)

Every focus session grows a pixel-art tree. Stop the timer, the tree is planted
in your weekly forest. Stardew Valley charm, not corporate productivity.

## Run it

```bash
cd ~/Developer/Timber
./build.sh          # compiles + runs the selftest + assembles Timber.app
open Timber.app     # or double-click Timber.app
```

A small pixel tree appears in the menu bar. Click it → panel with the label
field, Start/Stop, the live-growing tree, this week's forest, and the history
rundown.

No Xcode, no SPM — plain `swiftc` (Command Line Tools), bundle assembled
by hand in `build.sh`.

## What's in it

1. **Menu bar app** — `NSStatusItem` + transient `NSPopover` hosting a SwiftUI
   panel (`Sources/AppDelegate.swift`, `Sources/DropdownView.swift`).
2. **Tree growth** — 4 species (oak / birch / cherry / palm), 5 stages each
   (Sprout → Sapling 15 min → Young 30 → Mature 45 → Big 60+), drawn from
   string-grid pixel sprites at integer scale, no asset files
   (`Sources/Species.swift`, `Sources/PixelSprite.swift`). Gentle 2-frame
   sway; the tree droops while paused.
3. **Animated menu bar icon** — the icon *is* the current growth stage, so a
   glance at the menu bar tells you how big your tree got. Re-rasterised only
   when the `(stage, sway)` key changes and cached, so an idle app costs
   nothing; the 1 Hz ticker only drives frames while a session is live.
   Rendered as a template image at 18 pt so it adapts to light/dark menu bars.
4. **History rundown** — every recorded session grouped by day (date header,
   then label, start–end, duration), with a per-day total and a weekly +
   all-time totals bar pinned on top. `LazyVStack` in a `ScrollView`, and the
   day grouping is memoised on the session count, so months of data stay fast
   (`Sources/HistoryView.swift`).
5. **Always on** — a per-user LaunchAgent starts it at login and keeps it
   running: `~/Library/LaunchAgents/com.theolocke.timber.plist`
   (`RunAtLoad` + `KeepAlive`, `ThrottleInterval` 10). There is deliberately
   **no Quit button** in the panel — quitting is a developer action:
   **Cmd+Q**, or right-click the icon → Quit. To stop it for good:
   `launchctl bootout gui/$(id -u) ~/Library/LaunchAgents/com.theolocke.timber.plist`.
6. **Session persistence** — stopped sessions saved to
   `~/Library/Application Support/Timber/sessions.json` (label, species,
   start, end, duration, stage). No network, no telemetry, no account.
   (`Sources/SessionStore.swift`)
7. **One theme, three apps** — `Sources/Theme.swift` is byte-identical to the
   copies in `~/Developer/SymbolMenuBar` and `~/Developer/DailyTasks`, so the
   three menu bar apps share one palette, corner radii, spacing and font
   treatment.

Label → species mapping is keyword-based for now ("uni/study/eee" → oak,
"work/office" → birch, "sail/kids/outdoor" → palm, "project/hobby" → cherry,
everything else → oak). Custom mapping comes with the settings screen.

## First launch

The forest is seeded with a few demo sessions so the weekly view isn't empty.
Delete `~/Library/Application Support/Timber/sessions.json` to start clean, or
run the selftest with `TIMBER_NO_DEMO=1` to leave your real data alone.

## Selftest

```bash
./build.sh
```

Builds the app **and** a headless test binary covering: growth-curve
boundaries, label mapping, persistence round-trip, weekly bucketing, day
grouping, sprite rendering, and menu-icon shape. It ends by printing
`SELFTEST PASS` — grep for that marker rather than trusting the exit code of a
piped build. It also writes `previews/*.png` sprite sheets you can inspect.

## Layout

```
Sources/
  main.swift         @main entry, .accessory activation policy
  AppDelegate.swift  status item + popover + animated icon + hidden Quit
  DropdownView.swift the SwiftUI panel (timer, forest, footer)
  HistoryView.swift  day-grouped rundown with pinned totals
  SessionStore.swift sessions, persistence, pause/droop, day grouping
  Species.swift      pixel grids + palettes + auto label→species
  PixelSprite.swift  grid → NSImage renderer (sway, droop, scale)
  Theme.swift        shared design tokens (identical in all three apps)
  SelfTest.swift     headless checks + preview sheets
build.sh             swiftc build + bundle assembly
previews/            generated sprite sheets
```

## Deliberately deferred

Seasons (snow/festive), streaks & badges, custom label→species settings,
export, pause/resume history.