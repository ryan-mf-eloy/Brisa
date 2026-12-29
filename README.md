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

Brisa is a native macOS app. It follows CPU, memory, temperature, disk and network, stops what weighs on the Mac, shows what takes up space and helps you review what can go. Made with Swift 6, SwiftUI and AppKit.

- **Nothing is deleted by itself.** Nothing starts selected, you check each item, and everything goes to the Trash.
- **You can go back.** The result of a cleanup puts one item, or all of them, back in place.
- **Real data only.** When macOS does not report a value, the screen says so. Estimates are shown as estimates.
- **Private.** No account, telemetry, server or third-party libraries. Brisa makes one request, for your public address, and only when you click for it.

> [!NOTE]
> Brisa is distributed as source code, without a signed or notarized installer. The automatic tests run on macOS 15, on virtual Apple Silicon and Intel machines. Start with disposable files and see [what could not be validated](docs/REPORT.md#what-could-not-be-validated).

## Screens

<table>
<tr>
<td width="50%" valign="top">
<img src="docs/images/cleanup.png" alt="Cleanup with the recommended group open, the apps that keep the most cache and their icons">
<br><b>What can go</b><br><b>Recommended</b> has only files that apps create again. One click selects them, and nothing comes selected.
</td>
<td width="50%" valign="top">
<img src="docs/images/high-risk.png" alt="Cleanup with the high risk group open, showing old files of the person">
<br><b>What may hurt</b><br><b>Check first</b> and <b>High risk</b> stay apart, by kind, with the icons you know. <b>Protected</b> items cannot be selected.
</td>
</tr>
<tr>
<td valign="top">
<img src="docs/images/confirm.png" alt="Confirmation with the steps ahead and the items that go, by group">
<br><b>Check once more</b><br>Everything that goes, what happens next, and a last chance to keep an item.
</td>
<td valign="top">
<img src="docs/images/result.png" alt="Result of a cleanup, with Undo and a Restore button beside each item">
<br><b>Change your mind</b><br><b>Undo</b> brings everything back. <b>Restore</b> brings back one item.
</td>
</tr>
<tr>
<td valign="top">
<img src="docs/images/storage.png" alt="Storage with a folder chart and a list">
<br><b>See what takes up space</b><br>The chart and the list move together, down to the file.
</td>
<td valign="top">
<img src="docs/images/scanning.png" alt="A scan in progress, with lines of wind and leaves around a lens">
<br><b>Watch it work</b><br>The wind of the logo carries what it finds. Cancel at any time.
</td>
</tr>
<tr>
<td valign="top">
<img src="docs/images/processes.png" alt="List of processes by memory, with the details of one of them and a button to stop it">
<br><b>Stop what weighs</b><br>Quit an app or stop a program. <b>Force</b> appears only if it does not answer. The system is protected.
</td>
<td valign="top">
<img src="docs/images/temperature.png" alt="Temperature summary with the gauge, the heat level, history and fans">
<br><b>Temperature</b><br>Average and hottest point, history, fans and the heat level macOS reports.
</td>
</tr>
<tr>
<td valign="top">
<img src="docs/images/network.png" alt="Network with the way out, speed, addresses and VPN">
<br><b>Network and VPN</b><br>Speed, addresses, Wi-Fi signal and whether a VPN carries your traffic.
</td>
<td valign="top">
<img src="docs/images/assistant.png" alt="Ask AI with a question, the readings that go along and the assistants">
<br><b>Ask your own AI</b><br>Claude, ChatGPT or Gemini, with your account. You see all the text before it goes.
</td>
</tr>
<tr>
<td valign="top">
<img src="docs/images/menu-bar.png" alt="Panel of the menu bar with readings, the busiest programs and cleanup">
<br><b>In the menu bar</b><br>Readings and quick actions, also with the window closed.
</td>
<td valign="top">
<img src="docs/images/sensors.png" alt="Sensors by part of the Mac, each with a scale of dots, its low and its high">
<br><b>Sensors</b><br>Each dot is 5 °C: filled for now, faint for the highest value. By part, in °C or °F.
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

### Clean up

1. In **Cleanup**, press **Find**. It only reads, and you can cancel at any time.
2. Press **Select recommended**, or open **Check first** and **High risk** and choose item by item. **Preview** opens a file without leaving Brisa.
3. Press **Review cleanup**, clear what you want to keep and press **Move**.
4. Changed your mind? Press **Undo**, or **Restore** beside one item.

| Group | What is there | Why |
|---|---|---|
| **Recommended** | Cache of closed apps | The app creates it again when it needs it |
| **Check first** | Installers and empty items | Usually leftovers, but you may still want them |
| **High risk** | Apps, large files and old files | They are yours, and nothing brings them back after the Trash is emptied |
| **Protected** | Everything else | Brisa never touches it |

To choose other folders or the whole disk, open **Storage** and pick **Quick scan** or **Deep scan**. The chart there shows what takes up space.

### Stop a process

In **Processes**, press the **×** beside a program, or open it and press **Quit** or **Stop**. Apps are asked to quit, as in their own menu, and can save first. If a program does not answer in four seconds, Brisa offers **Force**. Processes of macOS, of other users and the ones that draw the desktop are protected.

### Ask your own AI

**Ask AI** writes a question with the readings you choose, shows it in full and opens Claude, ChatGPT or Gemini with the text copied. You paste it with **⌘V**, and the answer uses the plan you already have. Brisa never signs in and never sees your account.

For answers with live readings, let the assistant ask Brisa. Run the command shown in **Live readings** once in Terminal. It adds Brisa as a local, read-only [MCP](https://modelcontextprotocol.io) tool:

| Tool | What it reads |
|---|---|
| `mac_overview` | Model, CPU, memory, pressure, heat and free space |
| `top_processes` | The processes that use the most CPU or memory |
| `temperature` | Each part, the fans and the heat level |
| `network` | Connection, Wi-Fi signal and VPN, without addresses |

### Keep it in the menu bar

Brisa stays in the menu bar when you close the window. The panel shows the readings, the busiest programs, the network and the cleanup. In **Settings** (**⌘,**) you can show CPU, memory or temperature beside the icon, open Brisa at login or turn the menu bar off.

The **ⓘ** button beside a number explains what it means and its limits.

For a first test, clear the suggested folders and add a disposable one inside Downloads.

### Shortcuts

| Keys | Action |
|---|---|
| **⌘1** to **⌘7** | Overview, Processes, Temperature, Storage, Cleanup, Network and Ask AI |
| **⌘F** | Find in the current screen |
| **⌘R** | Refresh the readings |
| **⌘[** | Back |
| **⌘,** | Settings |
| **↑ ↓**, **space**, **return** | In the Cleanup list: move, select and open an app |

### What the numbers mean

| Reading | How to read it |
|---|---|
| CPU | Needs two readings for the first value. For a process it is per core and can pass 100% |
| Memory | An estimate that can differ from Activity Monitor. The pressure macOS reports is the best sign of a lack of memory |
| Temperature | The average of the sensors of each part, with the hottest point beside it. That point is one spot of the chip and jumps in heavy work. Apple does not document the sensors, so other apps may show a few degrees more or less. The warning comes only from the heat level of macOS |
| VPN | A tunnel with an address of its own. iCloud Private Relay and proxies inside a browser do not show |
| Reclaimable | What macOS can free by itself. The Finder already counts it as available |
| Size of the items | Estimated space on disk. Clones, compression and snapshots can change the total |

### Sounds and motion

Short, soft sounds follow the actions. Turn them off in **Settings** or with **Go → Interface Sounds**. Brisa also respects **System Settings → Sound → Play user interface sound effects**. Motion stops when **Reduce Motion** is on.

## Safety

- **Protected for real.** System items, credentials, downloads in progress, version-controlled projects, media libraries and files synced with the cloud cannot be selected.
- **Checked twice.** Each item is checked again at the moment it moves. If it changed, it stays.
- **No dangerous shortcuts.** Brisa does not follow links, cross to other volumes, delete permanently or empty the Trash.
- **Apps are separate.** Removing an app has its own confirmation and does not include its files.
- **You decide about processes.** Each stop is confirmed, and force comes only after a request without an answer.
- **Assistants only read.** No assistant can stop a process, move a file or change a setting through Brisa.
- **Read only elsewhere.** Brisa does not control fans or change the network.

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
