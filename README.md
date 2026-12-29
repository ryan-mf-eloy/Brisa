<div align="center">

<img src="Brisa/Resources/Assets.xcassets/AppIcon.appiconset/icon-256.png" width="112" alt="Brisa icon">

# Brisa

**See how your Mac is doing, find what takes up space and clean up calmly.**

[![Validation](https://github.com/ryan-mf-eloy/Brisa/actions/workflows/validation.yml/badge.svg?branch=main)](https://github.com/ryan-mf-eloy/Brisa/actions/workflows/validation.yml)
![macOS 14 or later](https://img.shields.io/badge/macOS-14%2B-18181C?logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6-FD8E78?logo=swift&logoColor=white)
[![MIT license](https://img.shields.io/badge/license-MIT-49CFB2)](LICENSE)

[Screens](#screens) · [Install](#install) · [How to use](#how-to-use) · [Safety](#safety) · [Tests](#tests) · [Documents](#documents)

<img src="docs/images/overview.png" width="860" alt="Brisa overview with free space, a gauge for CPU, memory and disk, processor history, memory in use and cache">

</div>

Brisa is a native macOS app. It follows CPU, memory, temperature, disk and network, shows what takes up space and helps you review what can go. Made with Swift 6, SwiftUI and AppKit.

- **Nothing is deleted by itself.** Nothing starts selected, you check each item, and everything goes to the Trash.
- **You can go back.** The result of a cleanup puts one item, or all of them, back in place.
- **Real data only.** When macOS does not report a value, the screen says so. Estimates are shown as estimates.
- **Private.** No account, telemetry, server or third-party libraries.

> [!NOTE]
> Brisa is distributed as source code, without a signed or notarized installer. The automatic tests run on macOS 15, on virtual Apple Silicon and Intel machines. Start with disposable files and see [what could not be validated](docs/REPORT.md#what-could-not-be-validated).

## Screens

<table>
<tr>
<td width="50%" valign="top">
<img src="docs/images/scan.png" alt="Storage before a scan, with cards for Quick scan and Deep scan">
<br><b>Choose what to scan</b><br><b>Quick scan</b> reads only the folders you pick. <b>Deep scan</b> reads the whole internal disk.
</td>
<td width="50%" valign="top">
<img src="docs/images/scanning.png" alt="A scan in progress, with lines of wind and leaves around a lens">
<br><b>Watch it work</b><br>The wind of the logo carries what it finds. Cancel at any time.
</td>
</tr>
<tr>
<td valign="top">
<img src="docs/images/storage.png" alt="Storage with a folder chart and a list">
<br><b>See what takes up space</b><br>The chart and the list move together, down to the file.
</td>
<td valign="top">
<img src="docs/images/cleanup.png" alt="Cleanup with categories, cache grouped by app and the risk of the selected app">
<br><b>Select what can go</b><br>Cache by app, installers, and empty, old or large items, with size, place and a risk meter.
</td>
</tr>
<tr>
<td valign="top">
<img src="docs/images/confirm.png" alt="Confirmation with the steps ahead and the items that go">
<br><b>Check once more</b><br>Everything that goes, what happens next, and a last chance to keep an item.
</td>
<td valign="top">
<img src="docs/images/result.png" alt="Result of a cleanup, with Undo and a Restore button beside each item">
<br><b>Change your mind</b><br><b>Undo</b> brings everything back. <b>Restore</b> brings back one item.
</td>
</tr>
<tr>
<td valign="top">
<img src="docs/images/temperature.png" alt="Temperature summary with the gauge, the heat level, history and fans">
<br><b>Temperature</b><br>Hottest point, history, fans and the heat level macOS reports.
</td>
<td valign="top">
<img src="docs/images/sensors.png" alt="List of sensors with current, low and high values">
<br><b>Sensors</b><br>Every known sensor with its low and high, in °C or °F.
</td>
</tr>
<tr>
<td valign="top">
<img src="docs/images/processes.png" alt="List of processes by memory, with the details of one of them">
<br><b>Processes</b><br>Who uses more CPU or memory, and a normal request to quit.
</td>
<td valign="top">
<img src="docs/images/network.png" alt="Network route drawn from this Mac to the network">
<br><b>Network</b><br>The way from your Mac to the network, read passively.
</td>
</tr>
</table>

<sub>Screenshots of the app running on macOS 15, on test machines. The readings are from those machines, and the files were made for the test.</sub>

## Requirements

| Item | Version |
|---|---|
| System | macOS 14 Sonoma or later |
| Processor | Apple Silicon or Intel |
| To build | Xcode 16 or later |

## Install

Clone the repository:

```bash
git clone https://github.com/ryan-mf-eloy/Brisa.git
```

Open the project:

```bash
open Brisa/Brisa.xcodeproj
```

In Xcode, choose the **Brisa** scheme and **My Mac**, then press **⌘R**. If Xcode asks for a signing identity, choose **Sign to Run Locally**.

<details>
<summary>Build from the Terminal</summary>

In the project folder, build:

```bash
xcodebuild -project Brisa.xcodeproj -scheme Brisa -configuration Release \
  -destination 'platform=macOS' -derivedDataPath ./DerivedData build
```

Then open the app:

```bash
open ./DerivedData/Build/Products/Release/Brisa.app
```

If `xcodebuild` is not found, choose the full Xcode in **Xcode → Settings → Locations → Command Line Tools**.

</details>

## How to use

1. **Overview** shows the free space and suggests the next step.
2. In **Storage**, choose **Quick scan** or **Deep scan** and press **Start scan**. It only reads, and you can cancel at any time.
3. Open folders in the chart or in the list to see what takes up space. **Review files** takes you to the next step.
4. In **Cleanup**, pick a category, select what you no longer need and press **Review cleanup**.
5. Check the list, clear what you want to keep and press **Move**.
6. Changed your mind? Press **Undo**, or **Restore** beside one item.

The **ⓘ** button beside a number explains what it means and its limits.

For a first test, clear the suggested folders and add a disposable one inside Downloads.

### Shortcuts

| Keys | Action |
|---|---|
| **⌘1** to **⌘6** | Overview, Processes, Temperature, Storage, Cleanup and Network |
| **⌘F** | Find in the current screen |
| **⌘R** | Refresh the readings |
| **⌘[** | Back |
| **↑ ↓**, **space**, **return** | In the Cleanup list: move, select and open an app |

### What the numbers mean

| Reading | How to read it |
|---|---|
| CPU | Needs two readings for the first value. For a process it is per core and can pass 100% |
| Memory | An estimate that can differ from Activity Monitor. The pressure macOS reports is the best sign of a lack of memory |
| Temperature | The hottest sensor. Sensors change with the model and are not documented by Apple. The warning comes only from the heat level of macOS |
| Reclaimable | What macOS can free by itself. The Finder already counts it as available |
| Size of the items | Estimated space on disk. Clones, compression and snapshots can change the total |

### Sounds and motion

Short, soft sounds follow the actions. Turn them off with the speaker at the bottom of the sidebar or with **Go → Interface Sounds**. Brisa also respects **System Settings → Sound → Play user interface sound effects**. Motion stops when **Reduce Motion** is on.

## Safety

- **Protected for real.** System items, credentials, downloads in progress, version-controlled projects, media libraries and files synced with the cloud cannot be selected.
- **Checked twice.** Each item is checked again at the moment it moves. If it changed, it stays.
- **No dangerous shortcuts.** Brisa does not follow links, cross to other volumes, delete permanently or empty the Trash.
- **Apps are separate.** Removing an app has its own confirmation and does not include its files.
- **Read only elsewhere.** Brisa does not control fans, change settings or force an app to quit.

Space is freed only when you empty the Trash. **Undo** works while the result is open. After that, use **Put Back** in the Trash itself.

### Permissions

Brisa does not ask for an administrator password and does not need Full Disk Access. During a scan, macOS may ask about folders such as Downloads or Documents. If you say no, the scan goes on with the others and shows what was skipped. To change your mind, open **System Settings → Privacy & Security → Files and Folders**.

The app uses the Hardened Runtime and runs outside the App Sandbox, because it reads processes and the folders you choose. The list of files lives in a temporary database, discarded when the app closes.

## Tests

Rules for scanning, protection, cleanup and sensors:

```bash
swift test --package-path BrisaCore
```

The whole app, with real metrics, the real Trash and the interface:

```bash
xcodebuild -project Brisa.xcodeproj -scheme Brisa -destination 'platform=macOS' test
```

The tests use only temporary files they create. The interface tests need a graphic session and the permission of macOS to control the Mac. To skip them, add `-only-testing:BrisaTests`.

At each push, the [validation workflow](.github/workflows/validation.yml) builds and tests everything on macOS 15, on Apple Silicon and Intel, and keeps a picture of each screen. The `BrisaCore` package also runs on Linux with Swift 6 and SQLite 3.

## Structure

```text
Brisa/
├── App/            Window, navigation, shortcuts and sounds for events
├── DesignSystem/   Colors, type, wind gauge, motion and controls
├── Features/       One folder per screen
├── Resources/      Icon, fonts and sounds
└── Services/       System readings, sensors, sound and scan state
BrisaCore/          Scanning, protection, Trash and formulas, without interface
BrisaTests/         App and macOS integration
BrisaUITests/       Navigation, a complete cleanup and screenshots
Tools/              Scripts for the interface sounds and the screenshots
docs/               Specification, architecture, tests and report
```

## Documents

| Document | Content |
|---|---|
| [Report](docs/REPORT.md) | What changed, test results and pending items |
| [Audit](docs/AUDIT.md) | Problems found in the original version, with evidence |
| [Specification](docs/SPECIFICATION.md) | Flows, requirements and rules for cleanup candidates |
| [Architecture](docs/ARCHITECTURE.md) | Boundaries of the code, data sources and permissions |
| [Visual language](docs/DESIGN_SYSTEM.md) | Principles, type, colors, motion and sound |
| [Visual review](docs/VISUAL_REVIEW.md) | Screens checked, corrections and contrast |
| [Validation steps](docs/TESTING.md) | How to validate on a physical Mac |

## License

[MIT](LICENSE). The bundled fonts, [Outfit](Brisa/Resources/Fonts/Outfit-OFL.txt) and [Figtree](Brisa/Resources/Fonts/Figtree-OFL.txt), use the SIL Open Font License.
