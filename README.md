# Legion Control

A native macOS app for the **Lenovo Legion 34W-2c** monitor. Lenovo's own Mac app doesn't recognise this model, so this one talks to the monitor directly.

![The About page, with brightness, contrast, gaming tools and colour modes](docs/about.png)

> Independent project. Not made, supported or endorsed by Lenovo.

This is an unofficial app. It isn't made, supported or approved by Lenovo.

## Features

**Picture**
- Brightness, contrast, gamma and RGB gains
- Colour modes: Neutral, Warm, Cool, sRGB, DCI-P3 and Custom
- Game modes, response time and dynamic contrast
- macOS HDR switch and the monitor's HDR picture modes
- Input: DisplayPort, HDMI 1 and HDMI 2

**Display**
- Resolution and refresh rate, with an automatic undo if you don't confirm the change
- Follows PbP: uses 1720 x 1440 when you turn PbP on from the monitor's menu

**Tools**
- Turns PbP off with one click and goes back to 3440 x 1440
- Desktop Partition: send a window to a zone of the screen, or put two windows side by side
- Profiles you can save, import, export and schedule
- Aim point, timer, and CPU and memory overlays
- Keyboard shortcuts, break reminder and open at login
- Runs from the menu bar, with no Dock icon

<details>
<summary>More screenshots</summary>

![Basic Settings](docs/basic.png)
![Advanced Settings](docs/advanced.png)

</details>

## Requirements

- Lenovo Legion 34W-2c. Other monitors are ignored.
- An Apple silicon Mac
- macOS 15 or later

It has only been tested on one setup: an M4 Pro MacBook Pro with macOS 27.3, connected over DisplayPort.

## Install

1. Download the zip from the [latest release](https://github.com/Tharaka8999/legion-control/releases/latest) and open it.
2. Move **Legion Control** to your Applications folder and open it. macOS will block it, because the app isn't signed with a paid Apple developer account.
3. Go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway** next to Legion Control. You only need to do this once for each version.

The app then runs from the menu bar.

### Build it yourself

This needs the Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/Tharaka8999/legion-control.git
cd legion-control
./build.sh
ditto "Legion Control.app" "/Applications/Legion Control.app"
open "/Applications/Legion Control.app"
```

## Good to know

**Some controls are locked in HDR.** With HDR on, the monitor ignores brightness, contrast, RGB gains, game mode and dynamic contrast. Turn HDR off to change them.

**Turn PiP/PbP on from the monitor, not from the Mac.** The monitor only offers the half-screen size, 1720 x 1440, when PbP is turned on in its own menu. Turning it on by command shows the same picture twice, so the app has no button for it. It does have one for turning it off. The monitor then still describes itself as half width, so the app gives macOS the full-size description instead, through the private `IOAVServiceSetVirtualEDIDMode`. Nothing is written to the monitor, and a restart undoes it.

**PbP needs a second video source.** To split one Mac's screen, leave PbP off and use Desktop Partition or macOS window tiling.

**Desktop Partition needs a broad permission.** macOS 27.3 calls it *System & App Protection Override*, and earlier versions call it *Accessibility* or *Device Control and Data Access*. It would let an app control your Mac and read what you type. Legion Control uses it only to move windows, and everything else works without it. macOS may ask again after each update or rebuild.

## Known issues

- After turning PbP off, the monitor may not offer 3440 x 1440 by itself. Legion Control corrects that while it is running.
- After that correction, macOS offers HDR only at 165 Hz or lower. Turning PbP on and off in the monitor's own menu may bring back HDR at 240 Hz.
- The monitor can refuse Aspect changes when PbP is off.
- True Split isn't supported, because its command isn't known.
- Not tested on real hardware yet: input switching, HDR picture modes, factory reset, sending a window to a single zone, overlays, shortcuts, the scheduler, the reminder, profile import and export, and open at login.

## Command line

The app's executable also works from a terminal. Quit the app first, because the monitor handles one conversation at a time.

```bash
APP="/Applications/Legion Control.app/Contents/MacOS/LegionControl"
"$APP" --status                 # print the current settings
"$APP" --set brightness 60      # change one setting
"$APP" --hdr on                 # or off
"$APP" --snapshot some-folder   # save each page as an image
"$APP" --selftest               # change settings on the real monitor, check them and put them back
```

## How it works

The app uses **DDC/CI**, the standard way for a computer to control a monitor over its video cable. macOS has no public API for this on Apple silicon, so it uses Apple's private `IOAVService` functions. The HDR switch uses the private MonitorPanel framework. A macOS update could break either one.

These are the codes this monitor uses. Values are hexadecimal unless noted.

| Code | Setting | Values |
| --- | --- | --- |
| `10` | Brightness | 0–100 (decimal) |
| `12` | Contrast | 0–100 (decimal) |
| `14` | Colour mode | `1` sRGB, `5` Warm, `6` Neutral, `8` Cool, `B` Custom, `F` DCI-P3 |
| `16` `18` `1A` | Red, green, blue | 0–100 (decimal), in Custom mode |
| `60` | Input | `F` DisplayPort, `11` HDMI 1, `12` HDMI 2 |
| `72` | Gamma | `5000` 1.8, `6400` 2.0, `7800` 2.2, `8C00` 2.4, `A000` 2.6 |
| `86` | Aspect | `2` Full screen, `5` Original |
| `A5` | PiP/PbP | `0` Off, `100` PiP, `200` PbP |
| `E0` | Response time | `0` Off, `3`–`6` Levels 1–4 |
| `EA` | Dynamic contrast | `0` Off, `1` On |
| `EF` | HDR picture | `0` Off, `1` Auto, `6` HDR400, `7` Game, `8` Movie, `9` Photo |
| `F9` | Game mode | `A` Standard, `1` FPS 1, `2` FPS 2, `3` Racing, `4` RTS, `5` Game 1, `6` Game 2 |

The monitor often ignores a command sent within 55 ms of the previous one, so the app waits 100 ms after each change.

| File | Contents |
| --- | --- |
| [`Sources/CDDC/ddc.c`](Sources/CDDC/ddc.c) | Reading and writing over DDC/CI |
| [`Features.swift`](Sources/LegionControl/Features.swift) | Codes and their values |
| [`MonitorModel.swift`](Sources/LegionControl/MonitorModel.swift) | Monitor state, and checking that changes were applied |
| [`Tools.swift`](Sources/LegionControl/Tools.swift) | Resolution, window zones, profiles, shortcuts and overlays |

## Contributing

Reports from other Legion 34W-2c owners are welcome, especially about PbP, True Split and the untested features. Please include your Mac model, macOS version, cable type and the output of `--status`.

## Licence

[MIT](LICENSE)
