# KnockOpen: context for Claude

A macOS menu-bar app. It reads the hidden accelerometer in Apple silicon MacBooks and opens an app, presses keys or runs an Apple Shortcut on 2, 3 or 4 knocks. README.md covers what each file does and how to install.

## Status

- Version 1.0, December 2026. The owner reports it works on a MacBook Pro M5.
- Version 1.1 adds keyboard shortcuts and Apple Shortcuts.
- Reading the sensor needed no admin rights there. Other open-source tools say theirs do.

## Build and check

Run on a Mac; it can't be built on Windows.

```bash
bash install.sh
```

This compiles every `.swift` file in the folder, runs the checks, and replaces `~/Applications/KnockOpen.app`. There is no Xcode project or package file, so a new `.swift` file is picked up automatically.

The installed app also takes two flags:

```bash
~/Applications/KnockOpen.app/Contents/MacOS/KnockOpen --selftest   # detection, settings and shortcuts
~/Applications/KnockOpen.app/Contents/MacOS/KnockOpen --probe      # reads the real sensor for 5 seconds
```

Run `--selftest` after any change to `KnockDetector.swift`, the settings or the knock actions, and add a case to `Checks.swift` for new behavior.

## Things that break easily

- **A new setting must be added to `AppSettings.init(from:)`.** It's written by hand so that missing or unreadable values keep their defaults; a field left out there silently never loads. It also converts version 1.0's `appPaths`.
- **Renaming a `KnockAction` case or its values loses saved actions.** They are stored under those names.
- **Build with the command line tools only.** The owner may not have Xcode. The views use `ObservableObject` and `@ObservedObject`, and avoid macros such as `#Preview` and `@Entry`, which can need full Xcode.
- **Swift 5 language mode is deliberate** (`-swift-version 5`). Sensor callbacks run on a background thread and hop to the main thread with `DispatchQueue.main.async`.
- **`MotionSensor` must never be freed.** The C callback holds an unretained pointer to it.
- **The app is ad-hoc signed**, so macOS may treat each rebuild as a new app and forget permissions or the login setting. The Accessibility permission for pressing keys can look on but not work; removing KnockOpen from the list and adding it again fixes it.
- **Always pair `PushSymbolicHotKeyMode` with the pop in `KeyRecorder.stop()`.** Otherwise system shortcuts such as ⌘Space stay off.
- **Keep `.sh` and `.swift` files on LF line endings.** CRLF breaks `install.sh`.

## Sensor facts

Undocumented by Apple, gathered from other open-source projects.

- Device: IOKit class `AppleSPUHIDDevice`, usage page `0xFF00`, usage `3`.
- It sleeps until its `AppleSPUHIDDriver` is given `SensorPropertyReportingState = 1`, `SensorPropertyPowerState = 1` and `ReportInterval = 1000` (microseconds).
- Reports are 22 bytes: little-endian Int32 x, y, z at bytes 6, 10 and 14. Divide by 65536 for g. About 800 per second.

## How detection works

1. Two 15 Hz high-pass stages per axis remove gravity and slow movement.
2. A reading above the threshold (default 0.15 g) starts a knock. It ends after at least 90 ms, once the level falls below half the threshold.
3. A group ends when no knock arrives for `maxGap` (default 0.45 s). The app only acts then, which is why there's a short delay.
4. Vibration lasting over 0.4 s spoils the group, so carrying the laptop does nothing.
5. After a group of two or more, knocks are ignored for 1 second.
6. Groups near a key press or click are dropped when "Ignore knocks while typing or clicking" is on.

Calibration sets the threshold to half the median of five knocks.
