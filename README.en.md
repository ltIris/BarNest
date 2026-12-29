# BarNest

<p align="center">
  <img src="docs/assets/barnest-icon.png" width="96" alt="BarNest icon">
</p>

**A free, open source menu bar organizer for macOS 27. Hide third-party app icons while keeping native Live Activities and Now Playing visible.**

[Download 2.0.1 DMG](https://github.com/ltIris/BarNest/releases/download/v2.0.1/BarNest-2.0.1-arm64.dmg) · [简体中文](README.md) · [Release notes](https://github.com/ltIris/BarNest/releases/tag/v2.0.1) · [Report an issue](https://github.com/ltIris/BarNest/issues/new/choose)

![BarNest workbench on macOS 27 with native Live Activities and Now Playing retained in the menu bar](docs/assets/workbench-macos27.jpg)

The screenshot shows third-party icons collected in the workbench, with the native Live Activity capsule and playback icon still in the system menu bar. System items appear according to macOS settings and current activity. BarNest does not supply a replacement player.

## Features

- Choose which third-party apps to hide from the menu bar and collect in the workbench.
- Keep native Live Activities and Now Playing managed by macOS.
- Reorder workbench apps with drag and drop.
- Click an app to try opening its original menu bar menu, with application activation as a fallback.
- Open, hide or quit apps and apply window position presets from the context menu.
- View CPU, memory, network and disk information.
- Use Option–Command–N to toggle the workbench and Option–Command–R to restore icons.

Music apps remain ordinary third-party entries: you can choose whether to collect their icons and access their app actions independently of the native Now Playing item.

### Workbench actions

![Workbench context menu with open, hide, quit, window position and preferences actions](docs/assets/workbench-actions.jpg)

Right-click an app icon to access Open / Activate, Hide, Quit, Window Position and Preferences. Hide hides the app's windows; collection is controlled separately in Preferences. Window presets include halves, corners, thirds, two thirds, maximize, nearly maximize, maximum height, shrink, enlarge, center and restore. Window actions require Accessibility permission and an app with an accessible window.

Drag icons to change their workbench order. Option–Command–N opens or closes the workbench; Option–Command–R restores collected menu bar icons.

### Collection preferences

![Preferences with app search, collection switches and a sortable selected-app list](docs/assets/preferences.jpg)

Search for an app on the right and turn on its switch to collect its menu bar icon. Turn the switch off to restore it. Drag entries in the selected list to reorder them; inactive apps are marked so their order can be kept. The list refreshes every two seconds while Preferences is visible and can also be refreshed manually. System items are excluded from collection.

## Requirements and installation

**Apple Silicon and macOS 27.0 or later are required. Versions 1.0.0, 2.0.0 and 2.0.1 do not support macOS 26 or earlier.** Version 2.0.1 includes compatibility fixes for macOS 27.3 and later.

1. [Download BarNest-2.0.1-arm64.dmg](https://github.com/ltIris/BarNest/releases/download/v2.0.1/BarNest-2.0.1-arm64.dmg).
2. Open the DMG and drag BarNest into Applications. Xcode is not required to install the app.
3. In System Settings → Privacy & Security, grant Accessibility and Full Disk Access, then reopen BarNest if needed.
4. Right-click the BarNest menu bar button, open Preferences and select the apps to collect.

Accessibility is used to scan menu bar items, open original menus and manage windows. Full Disk Access is used to update the macOS per-app menu bar visibility settings.

The release uses a local signing certificate and has not been notarized by Apple. If macOS blocks the first launch, try opening it once, then find BarNest in System Settings → Privacy & Security and choose Open Anyway.

## Implementation and limitations

BarNest uses Swift and AppKit. It scans third-party menu bar items through Accessibility and updates per-app visibility records in macOS 27 Control Center preferences. It also handles host app settings for helper processes and attempts to restore the original settings on normal exit.

Apple system items are excluded from collection. BarNest does not poll playback status or change the native Now Playing module. The preference format and Accessibility hierarchy are internal macOS implementation details and may change with system updates. Menu and window actions may vary by app.

GPU and temperature values are not real measurements and should not be used for monitoring if present in the interface.

## Build from source

Install Xcode with an SDK that supports the macOS 27 deployment target, then run:

```bash
./build.sh
./package-dmg.sh
```

The app is created at `.build/BarNest.app`; the DMG is created in `dist/`. The build script targets `arm64-apple-macosx27.0` and prefers the local signing identity `NotchTool Local Signing`, with ad hoc signing as a fallback.

## Feedback and contributing

[Report a bug or request a feature](https://github.com/ltIris/BarNest/issues/new/choose). Include your macOS version, chip, affected app and version, permissions and reproduction steps. Remove personal information from screenshots before sharing. Pull requests are welcome.

If BarNest is useful to you, consider starring the repository or sharing it with other Mac users.

## License

Free and open source under the [Apache License 2.0](LICENSE).
