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
- **Support Paneshift…**: opens the website's donation section.

Quitting the app always restores the native Cmd+Tab, and so does a crash or Force Quit: a watchdog copy
of the executable (`--cmdtab-watchdog <pid>`) waits for the app to exit and re-enables it.

## Free, with donations
Paneshift is free. Donations go through Ko-fi; the link lives only on the website (`KOFI_URL` in
`public/docs/index.html`), so it can change without an app update. See `RELEASING.md`.

## Privacy
Window previews are captured only while the switcher is open, kept in memory, and never saved or sent
anywhere. The app makes no network requests.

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

## License
MIT, see [LICENSE](LICENSE). Downloads, website and release notes: https://github.com/lmai5/paneshift (https://lmai5.github.io/paneshift/).
