# Skerry

A Dynamic Island for the Mac menu bar, named after the small dark islands that
barely rise above the water.

![Skerry showing music, a timer bubble, volume and the next event](docs/preview.png)

It is a floating pill on Macs without a notch, and grows out of the notch on Macs
that have one. Needs Apple silicon and macOS 14.4 or later.

## Download

Get `Skerry.dmg` from the [latest release](https://github.com/batXwayne/Skerry/releases/latest),
open it and drag Skerry to Applications.

The app isn't notarized by Apple, so macOS blocks it the first time. Open it once,
then go to System Settings > Privacy & Security and click Open Anyway. If you'd
rather not, build it yourself:

## Build and run

    ./build.sh
    open build/Skerry.app

Only the Xcode command line tools are needed. `./build.sh --dmg` also makes the
disk image used for releases. Right-click the island (or use the
gear) for style, Open at Login and Quit.

## What it shows

- **Music**: Spotify and Apple Music, with artwork, scrubbing and controls
- **Calendar**: your next event with a countdown, and a Join button for calls
- **Volume and brightness**: replaces the macOS display
- **Timer**: a second activity splits off into its own bubble
- **Alerts**: charging, low battery, headphones or speakers connected, unlocked
- **Dots**: orange while the microphone is in use, green for the camera

It stays between the current app's menus and the status icons, moving or shrinking
when the menu bar is crowded.

## Permissions

All optional; each feature stays off without its own.

- **Automation**: artwork and playback buttons, once per player
- **Calendars**: asked when you click Connect. Google and Outlook calendars appear
  once the account is added in System Settings > Internet Accounts
- **Accessibility**: receiving the volume and brightness keys, and seeing where the
  current app's menus end. The key tap never receives ordinary typing

Builds are signed ad hoc, so macOS treats each rebuild as a new app. If volume and
brightness stop working after one, remove Skerry from System Settings > Privacy &
Security > Accessibility and add it again.

## Layout

- `IslandModel`: state, and how big the island is in each state
- `IslandController`: the window, screen placement, click-through, menu
- `Services/`: one file per source of information
- `Views/`: the shape and what is drawn inside it

## Self-test

    swift build && mkdir -p /tmp/skerry && SKERRY_SELFTEST=/tmp/skerry .build/debug/Skerry

Add `SKERRY_STYLE=pill` or `notch` to run one style; the two can run side by side.

Walks through every state in both styles, clicks the controls and saves pictures.
Takes under a minute and makes no sound. Quit the normal app first.
