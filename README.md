<p align="center"><img src="assets/icon.svg" width="112" height="112" alt=""></p>
<h1 align="center">Blackout</h1>
<p align="center"><strong>One key for both MacBook backlights.</strong><br>
Press F3 to dim the built-in display and keyboard to zero. Press it again to bring each back to its previous brightness.</p>

<p align="center">
  <a href="https://github.com/mark-wittman/blackout/releases/latest"><strong>Download for Mac</strong></a>
  &nbsp; · &nbsp;
  <a href="#build-from-source">Build from source</a>
  &nbsp; · &nbsp;
  <a href="#controls">Controls</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/settings-dark.png">
    <img src="assets/settings-light.png" alt="Blackout settings with example brightness readings and keyboard shortcuts" width="452">
  </picture>
</p>

Blackout lives in the menu bar. You can keep listening to music or working on an external monitor with your MacBook open. If the keyboard was already dark, it stays dark when you restore the display.

**Blackout only changes brightness.** Your Mac follows its normal sleep settings. Your session stays unlocked, and external displays, screenshots and screen sharing remain visible.

## Install

1. Download the app ZIP from the [latest release](https://github.com/mark-wittman/blackout/releases/latest). The universal build targets MacBooks running macOS 13 or later, on Apple silicon or Intel.
2. Quit any running copy of Blackout, unzip the download and move **Blackout.app** to **Applications**.
3. Open Blackout. Click the half-filled circle in the menu bar to check your shortcut, test the lights or turn on **Open at Login**.

The download is ad hoc signed and has no Apple notarization. macOS may block it. You can [build locally](#build-from-source) with Apple's Command Line Tools. See [Apple's guide to opening downloaded apps](https://support.apple.com/en-us/102445) for more about these checks.

## Controls

| Action | Shortcut |
| --- | --- |
| Black out or restore both lights | **F3** or **Fn + F3**, as shown in Settings |
| Restore without toggling | **Control + Option + Command + L** when available |
| Raise the display brightness manually | **Brightness Up** (usually F2 or Fn + F2) |
| Open Mission Control | **Control + ↑** with the default macOS shortcuts |

The menu bar icon changes to a moon during a blackout. If both shortcuts are unavailable, use **Retry Shortcuts** in Settings before starting a blackout.

**Test Blackout** in Settings briefly dims both lights and restores them automatically. If the display is at zero and no usable saved brightness exists, Blackout uses 75% for recovery.

To uninstall, turn off **Open at Login**, choose **Quit Blackout**, then move the app to the Trash. Quitting attempts to restore any pending levels and releases the shortcut.

## How it works

Blackout stores brightness levels locally before each blackout. It uses the private macOS frameworks DisplayServices and CoreBrightness, so support can vary by model and macOS version. If it can't read the keyboard brightness, it leaves the keyboard alone. Automatic brightness settings stay unchanged.

When the top row controls macOS features, Blackout temporarily maps the built-in Mission Control key to F19 and registers F19 as a global shortcut. A physical F19 key on an external keyboard can also trigger Blackout. With standard function keys enabled, it registers F3 directly. It checks for conflicting mappings and offers Fn + F3 when available. The app has no network service, analytics or general keystroke monitoring.

## Build from source

On a Mac with Xcode or the Command Line Tools installed, run the following in Terminal.

```sh
git clone https://github.com/mark-wittman/blackout.git
cd blackout
./Source/build.sh
open build
```

Move the resulting **Blackout.app** to **Applications**. There are no third-party dependencies.

Run `./Source/test.sh` for the hardware-free tests. They cover brightness precision, recovery after partial failures and shortcut conflicts using simulated devices. Run `./Source/build.sh --release` to test, build and create a ZIP with a SHA-256 checksum in `build/`.
