#!/bin/bash
# Build Timber — plain swiftc, no Xcode, no SPM.
# Assembles Timber.app (LSUIElement menu bar app) and runs the headless selftest.
set -euo pipefail
cd "$(dirname "$0")"

APP_SOURCES=(
  Sources/main.swift
  Sources/SessionStore.swift
  Sources/Folders.swift
  Sources/Species.swift
  Sources/TreeLadder.swift
  Sources/TreeDetail.swift
  Sources/Motion.swift
  Sources/PixelSprite.swift
  Sources/Theme.swift
  Sources/AppDelegate.swift
  Sources/DropdownView.swift
  Sources/HistoryView.swift
  Sources/FolderViews.swift
  Sources/FolderBrowser.swift
  Sources/ContextMenu.swift
  Sources/SessionEditView.swift
  Sources/ReportsView.swift
  Sources/StartPicker.swift
  Sources/IdleWatcher.swift
  Sources/SettingsView.swift
  Sources/AppControl.swift
  Sources/ForestScene.swift
  # §3c: the weekly summary notification and the milestone book. The
  # scheduler only runs from the app; the text builder is pinned headless.
  Sources/WeeklySummary.swift
  Sources/Achievements.swift
  # §2: the export picker — range maths, section totals, and the window.
  # Pure plan maths, so it rides in the test list too.
  Sources/ExportPicker.swift
)
TEST_SOURCES=(
  Sources/SessionStore.swift
  Sources/Folders.swift
  Sources/Species.swift
  Sources/TreeLadder.swift
  Sources/TreeDetail.swift
  Sources/Motion.swift
  Sources/PixelSprite.swift
  # Theme + the menu's row builders: §3's menus are a user-facing contract
  # (which rows a folder and a section offer), so the selftest asserts on the
  # real builders rather than a copy of them. Both are pure enough to compile
  # headless — they draw nothing until something asks them to.
  Sources/Theme.swift
  Sources/ContextMenu.swift
  # §3: the scene builder is pure — grids in, NSImage out — so the weekly
  # forest can be asserted headlessly rather than eyeballed.
  Sources/ForestScene.swift
  # §3c: the milestone book is pure derivation and the summary's text
  # builder is pinned by the selftest — both compile headless.
  Sources/Achievements.swift
  Sources/WeeklySummary.swift
  Sources/AppControl.swift
  # §1–§5: the ask's wording and the picker's plan maths — pure and
  # pinned; IdleWatcher's SettingsStore rides along, self-contained.
  Sources/IdleWatcher.swift
  Sources/ExportPicker.swift
  Sources/SelfTest.swift
)
FW=(-framework AppKit -framework SwiftUI -framework UserNotifications)

APP="Timber.app"
echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> Compiling app"
swiftc -O -parse-as-library "${APP_SOURCES[@]}" "${FW[@]}" \
  -o "$APP/Contents/MacOS/Timber"

# Pixelify Sans (SIL OFL 1.1) — bundled and registered via
# ATSApplicationFontsPath below, same as the sibling apps. If the files are
# missing, Font.custom falls back to the system font; nothing breaks.
mkdir -p "$APP/Contents/Resources/PixelFont"
cp Fonts/PixelifySans-400.ttf Fonts/PixelifySans-700.ttf Fonts/OFL.txt \
   "$APP/Contents/Resources/PixelFont/" 2>/dev/null || true

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Timber</string>
    <key>CFBundleDisplayName</key><string>Timber</string>
    <key>CFBundleIdentifier</key><string>com.theolocke.timber</string>
    <key>CFBundleExecutable</key><string>Timber</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleVersion</key><string>2</string>
    <key>CFBundleShortVersionString</key><string>0.2</string>
    <key>LSUIElement</key><true/>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>ATSApplicationFontsPath</key><string>PixelFont</string>
    <key>NSHumanReadableCopyright</key><string>Local-only. No telemetry, no network.</string>
</dict>
</plist>
PLIST
plutil -lint "$APP/Contents/Info.plist"

echo "==> Compiling selftest"
swiftc -parse-as-library "${TEST_SOURCES[@]}" "${FW[@]}" -o .timber-selftest

echo "==> Running selftest"
TIMBER_NO_DEMO=1 ./.timber-selftest

echo ""
echo "Done. Launch with:  open Timber.app"
echo "Data lives in:      ~/Library/Application Support/Timber/sessions.json"