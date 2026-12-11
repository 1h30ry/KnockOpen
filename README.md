# KnockOpen

Knock on your MacBook to open an app, press a keyboard shortcut or run a shortcut from Apple's Shortcuts app. KnockOpen is a macOS menu-bar app that reads the accelerometer built into Apple silicon MacBooks and does what you chose for 2, 3 or 4 knocks.

## Requirements

- An Apple silicon MacBook with a motion sensor (tested on a MacBook Pro M5). Desktop Macs don't have one.
- macOS 14 or later
- Apple's command line developer tools. The installer offers them if they're missing.

## Install

Download this repository (**Code > Download ZIP**), unzip it, open Terminal in the folder and run:

```bash
bash install.sh
```

The script builds the app on your Mac, checks the knock detection and the sensor, and installs KnockOpen in `~/Applications`.

## Set up

1. Click **Choose** next to 2, 3 or 4 knocks and pick what it should do:
   - **Open an App**
   - **Press Keys**: record a keyboard shortcut, or pick a common one such as a screenshot. The keys go to whichever app is in front.
   - **Run a Shortcut**: run one you made in Apple's Shortcuts app.
2. Click **Calibrate** and knock five times.

Pressing keys needs your permission: click **Allow** in KnockOpen's settings, then turn on KnockOpen under **Accessibility**. If it stops working after you reinstall, remove KnockOpen from that list and add it again.

You can also set the sensitivity, the time between knocks, a sound, and whether KnockOpen opens at login. By default it ignores knocks while you're typing or clicking. Settings, Pause and Quit are under the hand icon in the menu bar.

## How it works

| File | What it does |
| --- | --- |
| `MotionSensor.swift` | Wakes the accelerometer and reads it through IOKit HID |
| `KnockDetector.swift` | Filters out gravity and slow movement, then counts knocks |
| `KnockEngine.swift` | Passes sensor readings to the detector |
| `AppModel.swift` | Saves settings, acts on knocks and runs calibration |
| `KnockAction.swift` | What a group of knocks can do |
| `Keyboard.swift` | Records and presses keyboard shortcuts |
| `AppleShortcuts.swift` | Lists and runs shortcuts from the Shortcuts app |
| `SettingsView.swift` | The settings window |
| `KnockOpenApp.swift` | App startup and the menu-bar icon |
| `Checks.swift` | The installer's tests and sensor check |

Apple doesn't document this sensor, so a macOS update could stop KnockOpen from working.

## Uninstall

Turn off **Open KnockOpen at login**, quit the app, then delete `~/Applications/KnockOpen.app`.

*claude make me an app, no mistakes pls*
