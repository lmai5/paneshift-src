# Paneshift

A tiny menu-bar app that makes Cmd+Tab work like Alt+Tab on Windows: it switches between
individual windows (including minimized ones), with live previews.

## Use
- Hold **Cmd**, press **Tab** to move forward, **Shift+Tab** (or arrow keys) to move back.
- Release **Cmd** to switch, **Esc** to cancel, or click a tile.
- A quick Cmd+Tab flips straight to the previous window.

Menu-bar icon:
- **Windows-style Cmd+Tab**: turn off to get the native macOS switcher back instantly.
- **Show Window Previews**: needs Screen Recording; turn off to show app icons only.
- **Launch at Login**
- **License…**: trial status, buy, or enter a license key.

Quitting the app always restores the native Cmd+Tab.

## Licensing
14-day free trial, then a one-time license (sold through Lemon Squeezy). When the trial ends, Cmd+Tab
goes back to the macOS default until a key is entered. Keys are checked online once when entered and
re-checked about weekly; being offline never locks a paying user out. See `RELEASING.md`.

## Privacy
Window previews are captured only while the switcher is open, kept in memory, and never saved or sent
anywhere. The only network requests are to Lemon Squeezy's license API, when a key is entered and for
the weekly re-check.

## Build
```bash
./build.sh            # builds build/Paneshift.app
./build.sh install    # also copies it to /Applications
swift Scripts/make-icon.swift   # regenerate Resources/AppIcon.icns
Scripts/monitor.sh 5            # print CPU / memory every 5 s
Scripts/uninstall.sh            # remove the app, its settings, trial and permissions
Scripts/release.sh              # signed + notarized release zip (see RELEASING.md)
```
Requires macOS 14+. Grant **Accessibility** (required) and **Screen Recording** (previews only)
in System Settings → Privacy & Security.
On first launch a setup window walks through both; reopen it any time from the menu-bar icon → **Set Up Permissions…**

`build.sh` signs with your Apple Development certificate when one is installed, so permissions survive
rebuilds. Without one it signs ad-hoc, and macOS drops the grants on every rebuild.

## Design notes
- AppKit only (no SwiftUI) to keep idle memory around 10 MB.
- The window list and overlay exist only while the switcher is open. Recent thumbnails are cached
  (capped at 16 MB) so the overlay opens with previews instead of icons popping in.
- With many windows, tiles shrink to 60% and then the grid scrolls; only visible tiles are captured,
  in batches of 12 starting from the selection.
- Cmd+Tab is captured with a `CGEventTap`; the native switcher is disabled via the private
  `CGSSetSymbolicHotKeyEnabled` while the feature is on.
