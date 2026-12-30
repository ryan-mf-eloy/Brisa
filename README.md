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

Brisa is a native macOS app. It follows CPU, memory, temperature, battery, disks and network, tells you when something needs care, shows what takes up space and helps you review what can go. It also protects against malware, tests the internet, blocks sites and answers questions about your Mac. Made with Swift 6, SwiftUI and AppKit.

- **Nothing is deleted by itself.** Nothing starts selected, you check each item, and everything goes to the Trash.
- **You can go back.** The result of a cleanup puts one item, or all of them, back in place.
- **Real data only.** When macOS does not report a value, the screen says so. Estimates are shown as estimates.
- **Private.** No account, telemetry, server or third-party libraries. Brisa uses the internet only when you ask for it: your public address, the speed test and the chat. On its own it does two things more: it tries the sites that you blocked, to know that they stay closed, and, when your apps stop getting answers, it asks Apple for the small page that macOS uses to test a network, before it says that the internet is gone. The second one can be turned off.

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
<br><b>What may hurt</b><br><b>Check first</b> and <b>High risk</b> stay apart, by kind, with the icons you know, and each item says why. Only what your Mac needs is <b>Protected</b>.
</td>
</tr>
<tr>
<td valign="top">
<img src="docs/images/search.png" alt="Results of a search in Cleanup, with icons, sizes and how careful to be with each one">
<br><b>Find anything by its name</b><br>Any app, folder or file of your Mac, with or without a scan. Each result says how careful to be.
</td>
<td valign="top">
<img src="docs/images/leftovers.png" alt="An app found by its name, with the caches, data and settings it keeps in the Library">
<br><b>See what an app leaves</b><br>Its caches, data and settings, apart from the app and never chosen by themselves.
</td>
</tr>
<tr>
<td valign="top">
<img src="docs/images/confirm.png" alt="Confirmation with the steps ahead and the items that go, by group">
<br><b>Check once more</b><br>Everything that goes, what happens next, and a last chance to keep an item.
</td>
<td valign="top">
<img src="docs/images/result.png" alt="Result of a cleanup, with Undo and a Restore button beside each item">
<br><b>Change your mind</b><br><b>Undo</b> brings everything back. <b>Empty Trash</b> frees the space for good, after you confirm.
</td>
</tr>
<tr>
<td valign="top">
<img src="docs/images/storage.png" alt="Storage with a folder chart and a list">
<br><b>See what takes up space</b><br>The chart and the list move together, down to the file. Select any folder or file from here.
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
<img src="docs/images/health.png" alt="Health with the capacity, cycles and condition of the battery and the life left in the disk">
<br><b>Battery and disks</b><br>How much the battery still holds, its cycles, and the life left in each disk.
</td>
<td valign="top">
<img src="docs/images/alerts.png" alt="An alert that has just arrived beside the bell, over the overview">
<br><b>Know what cannot wait</b><br>A program that never stops, heat, little space, no internet or a threat. Once, with the way to solve it.
</td>
</tr>
<tr>
<td valign="top">
<img src="docs/images/network.png" alt="Network with the way out, speed, addresses and VPN">
<br><b>Network and VPN</b><br>Speed, addresses, Wi-Fi signal and whether a VPN carries your traffic.
</td>
<td valign="top">
<img src="docs/images/speed.png" alt="Result of the speed test with download, upload, response and what they are good for">
<br><b>Speed test</b><br>Download, upload and response, and what the connection is good for.
</td>
</tr>
<tr>
<td valign="top">
<img src="docs/images/block.png" alt="Blocked sites and addresses, one of them with a time to open again, and the result of the test">
<br><b>Block sites and addresses</b><br>In every browser, for as long as you want. Brisa tries to open each one and shows what happened.
</td>
<td valign="top">
<img src="docs/images/security.png" alt="A threat that arrived in Downloads, with what it is, what it could do and a button to put it in quarantine">
<br><b>Protection from malware</b><br>What arrives is checked at once. A threat is explained and waits for you, with a quarantine that can be undone.
</td>
</tr>
<tr>
<td valign="top">
<img src="docs/images/chat.png" alt="Chat about this Mac, with the conversations beside it and buttons for the next steps">
<br><b>Ask inside Brisa</b><br>With your ChatGPT plan or a key of yours. Past conversations stay beside it, only on your Mac.
</td>
<td valign="top">
<img src="docs/images/connect.png" alt="One list with the plans, keys and apps of Claude, ChatGPT and Gemini, and what each one gives">
<br><b>One list of connections</b><br>Plans, keys and apps of Claude, ChatGPT and Gemini: who answers here, and who may read your Mac.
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

<sub>Screenshots of the app running on macOS 15, on test machines. The readings are from those machines. The files, the threat (a [harmless test file](https://www.eicar.org/download-anti-malware-testfile/)) and the answer in the chat were made for the test.</sub>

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

### Keep the permissions between builds

macOS ties each permission to the signature of the app. Built this way, Brisa has a new signature each time, so the permission given to the build before does not count for the next one, although System Settings goes on showing it turned on. Run this once on your Mac, in the project folder:

```bash
Tools/keep_permissions.sh
```

It makes a certificate only for this Mac, in your login keychain, and every build is signed with it from then on. Build again and give the permissions one last time. If macOS asks whether `codesign` may use the key, type your password and choose **Always Allow**. To take it back:

```bash
Tools/keep_permissions.sh --undo
```

## How to use

### Clean up

1. In **Cleanup**, press **Start scan**. It only reads, and you can cancel at any time.
2. Press **Select recommended**, or open **Check first** and **High risk** and choose item by item. **Preview** opens a file without leaving Brisa.
3. Press **Review cleanup**, clear what you want to keep and press **Move**.
4. Changed your mind? Press **Undo**, or **Restore** beside one item. To free the space, press **Empty Trash…**. That is for good, and it includes what was in the Trash before.

| Group | What is there | Why |
|---|---|---|
| **Recommended** | Cache of closed apps | The app creates it again when it needs it |
| **Check first** | Cache of Apple and of open apps, installers, empty items and unfinished downloads | Usually safe, but look first |
| **High risk** | Apps, large and old files, keys, projects, synced and hidden items | They are yours. Each one says what you could lose |
| **Protected** | What macOS, your account or another user needs | Your Mac or your apps could stop working |

Is an app open? Brisa asks it to quit first. If it stays open, its files stay too.

To choose other folders or the whole disk, open **Storage** and pick **Quick scan** or **Deep scan**. In the list there, **⋯ → Select for cleanup** takes any file or whole folder, even one that no rule suggests.

### Find a file, a folder or an app

Write a name in the field at the top of **Cleanup**, or press **⌘F** there. It works before, during and after a scan, and what you choose joins the same selection.

- Words in any order, without accents or capitals. `.dmg` looks for an ending, `~/Movies` for a place and `caches/spotify` for a part of a path.
- **Kind**, **Size** and **Date** also work without a word: every app, everything over 1 GB, what was not used in a year.
- For an app, **Find what it leaves** lists the caches, data and settings that carry its identifier or its exact name.
- What your Mac needs also appears, with a lock and the reason.

Brisa asks the index of macOS and also reads the names in your folder, for what the index does not have. Other disks and files that are only in the cloud are found, but cannot be chosen.

### Stop a process

In **Processes**, press the **×** beside a program, or open it and press **Quit** or **Stop**. Apps are asked to quit, as in their own menu, and can save first. If a program does not answer in four seconds, Brisa offers **Force**. Processes of macOS, of other users and the ones that draw the desktop are protected.

### Know when something needs care

Brisa tells you what cannot wait: a program that never stops, little memory or space, heat, internet that went away or keeps dropping, a VPN that dropped, a threat, a battery or a disk that needs care. Each alert comes once, says what is behind it and opens the place where you solve it.

They stay in the **bell**, above the settings. To see them with the window closed too, press **Allow** there. In **Settings → Alerts → Choose** you say which subjects matter. Alerts work while Brisa is open, also only in the menu bar, and follow the Focus of macOS.

### Battery and disks

**Health** shows how much the battery still holds against a new one, its cycles, condition, temperature and age. For each disk, it shows the state that macOS reports and how much of its planned life is left. The percentage of the battery is the one of System Settings. What a disk does not report is said, never guessed. A USB disk usually hides its health.

### Protect against malware

**Live protection** checks what arrives in Applications and in the folders of programs that open by themselves. Press **Watch them too** to add Downloads and the Desktop: macOS asks once. A threat raises an alert and waits at the top of **Security**. Nothing moves without your click.

To look for what is already there, choose **Quick scan**, **Full scan** or **Choose…**, or drop an app, a folder or a file on the screen. **Check for malware** does the same from the details of an item in Cleanup and from **⋯** in Storage. **Scan by itself** repeats it every day, week or month, and starts turned off.

| What it checks | How |
|---|---|
| Known malware | Every rule of XProtect, which Apple keeps up to date on every Mac, its older list, and the makers and programs that Apple stopped trusting |
| New malware | Habits that honest programs do not have together: false windows that ask for your password, commands hidden in code, downloads that run at once, hidden miners |
| Apps | Whether they are signed, and whether they changed after that |
| Archives, installers and disk images | Up to four inside each other. Each one opens in a folder of its own, is read and goes away. Nothing inside runs. A disk image that arrives waits for **Look inside** |
| Items you choose | Also [ClamAV](https://www.clamav.net), if you have it installed |

Each finding says what it is, how sure Brisa is, what it could do and what to do now:

- **Quarantine** takes away its permissions and keeps it closed. Known malware is ended at once, and any other app is asked to quit first. **Put back** returns it as it was.
- **Move to Trash** sends it there. Brisa never erases it.
- **I trust it** is for that file as it is now. If it changes, Brisa tells you again.

**Opens by itself** lists what starts with your Mac and the settings that malware likes to change, with what is odd first. The first page also shows whether Gatekeeper, System Integrity Protection, FileVault and the Firewall are on.

Nothing leaves the Mac. The result says how many files were read and how many were not:

- A quick or full scan leaves out pictures, video and documents above 20 MB, which never run. Choose one by hand to read it too.
- Without Full Disk Access, a full scan leaves out Mail, Messages, Photos and data of other apps.
- Archives with a password stay closed.

The live protection checks files when they arrive. It does not stop a program before it opens, which macOS does with its own rules. No scan proves that a Mac is safe. A clean result means that nothing known was found.

### Test the internet

In **Network → Speed test**, press **Start**. It uses the test that comes with macOS, against servers of Apple, for up to about 40 seconds. A fast connection can move more than 1 GB, so avoid it on a metered network.

### Block a site or an address

1. In **Network → Block**, write a site (`example.com`), an address (`203.0.113.7`) or a range (`203.0.113.0/24`). Several at once work too, separated by spaces.
2. Choose for how long and press **Block**. macOS asks for your password, and Brisa never sees it.
3. Brisa tries to open each one and says what happened. If a browser still has the site from before, a button reopens it.
4. To open it again, press **Unblock**.

It covers the site and everything below it, in Chrome, Edge, Firefox, Safari and the apps of the Mac, also with secure DNS and after a restart. Popular sites bring their other domains, as `youtu.be` for YouTube. The browser says that the site cannot be reached, or that there is no internet: that is only for what is blocked. YouTube may still show a page that the browser saved, without videos.

A VPN or Tor inside a browser may go around it. If your network has a proxy of its own, Brisa keeps it and says which browsers are not covered. Your router, your DNS and this Mac cannot be blocked by mistake.

While something is blocked, one item of the system stays, to close it again after a restart and to open it when its time is over. It goes away with the last entry. If you delete Brisa before that, the first lines of `/Library/PrivilegedHelperTools/org.brisa.blocker/list` say how to take the block out.

### Ask an AI

**Ask AI** has two places, and every question starts with you:

| | What it does | What it uses |
|---|---|---|
| **Chat** | Answers inside Brisa, with the readings of the moment and buttons for the next step | Your ChatGPT plan, through [Codex](https://openai.com/codex/), or a key of Claude, OpenAI or Gemini |
| **Ask elsewhere**, in the chat | Writes the question with the readings, copies it and opens Claude, ChatGPT or Gemini | The plan you already have |
| **Connections** | One list with everything: who answers in the chat, and which assistants may ask Brisa by themselves | The plan you already have, or your key |

- **Provider and model.** The control in the field of the chat says who answers and with which model. Change both at any time, also in the middle of a conversation. Each answer keeps who gave it.
- **History.** Your conversations stay beside the chat, only on this Mac. Search, continue, rename or delete them, or turn the history off. The readings and the keys are never kept in it.
- **What goes** shows everything that leaves with a question.

With Codex installed, **Sign in** opens the browser once and the chat uses your ChatGPT plan. Anthropic and Google do not let other apps use their plans, so in the chat they need a key. Keys stay in the Keychain of macOS.

| To answer in the chat | What it needs | Cost |
|---|---|---|
| **ChatGPT plan** | [Codex](https://openai.com/codex/), signed in once | Your plan |
| **Claude** | A [key](https://platform.claude.com/settings/keys) | By use. Max, Ultra and Team plans include [monthly credits](https://support.claude.com/en/articles/17154008-monthly-api-credits-for-max-ultra-and-team-plans) for keys |
| **OpenAI** | A [key](https://platform.openai.com/settings/organization/api-keys) | By use |
| **Gemini** | A [key](https://aistudio.google.com/apikey) of AI Studio | Free to start. Without billing, Google may use what you send to improve its products |

The four are in the field of the chat, under the name of who answers. One that is not connected yet is connected right there, and the conversation goes on with it. The Claude app, Claude Code and the other apps of the list are something else: you ask there, with your plan, and they read this Mac through Brisa. **Check all**, in Connections, tests everything that is connected without sending a question.

Letting an assistant read this Mac is one click for the Claude app, Claude Code, ChatGPT and Codex, Antigravity and Gemini CLI. Brisa enters their settings as a local, read-only [MCP](https://modelcontextprotocol.io) tool, keeps a copy of the old file and leaves with **Disconnect**:

| Tool | What it reads |
|---|---|
| `mac_overview` | Model, CPU, memory, pressure, heat and free space |
| `top_processes` | The processes that use the most CPU or memory |
| `temperature` | Each part, the fans and the heat level |
| `health` | Capacity, cycles and condition of the battery, and the life left in each disk |
| `network` | Connection, Wi-Fi signal and VPN, without addresses |
| `security` | The protections of macOS and the result of the last malware scan |
| `recent_alerts` | The kind, the title and how long ago, without names |

### Keep it in the menu bar

Brisa stays in the menu bar when you close the window. The panel shows the readings, the busiest programs, the network and the cleanup. In **Settings** (**⌘,**) you can show CPU, memory or temperature beside the icon, open Brisa at login or turn the menu bar off.

The **ⓘ** button beside a number explains what it means and its limits.

For a first test, clear the suggested folders and add a disposable one inside Downloads.

### Shortcuts

| Keys | Action |
|---|---|
| **⌘1** to **⌘9** | Overview, Processes, Temperature, Health, Storage, Cleanup, Security, Network and Ask AI |
| **⌘F** | Find in the current screen. In Cleanup, anywhere on the Mac |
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
| Battery | The capacity is the number of System Settings. Under 80% it counts as worn, which is the mark Apple uses |
| Life of a disk | What the disk itself reports about its wear. It does not foresee every failure, so keep a backup |
| VPN | A tunnel with an address of its own. iCloud Private Relay and proxies inside a browser do not show |
| Reclaimable | What macOS can free by itself. The Finder already counts it as available |
| Size of the items | Estimated space on disk. Clones, compression and snapshots can change the total |

### Sounds and motion

Short, soft sounds follow the actions. Turn them off in **Settings** or with **Go → Interface Sounds**. Brisa also respects **System Settings → Sound → Play user interface sound effects**. Motion stops when **Reduce Motion** is on.

## Safety

- **Your files, your choice.** You can select anything of yours. What deserves care, as keys, projects or synced files, says so and is never recommended.
- **Protected for real.** What macOS, your account or another user needs cannot be selected: system folders, the Keychain, mail, messages, settings of macOS and the standard folders of your account.
- **Threats wait for you.** Nothing found by the protection moves by itself. The quarantine can be undone, and never erases.
- **Checked twice.** Each item is checked again at the moment it moves. If it changed, or if a folder has something new inside, it stays.
- **No dangerous shortcuts.** Brisa does not follow links or cross to other volumes. It deletes for good in one case only: when you press **Empty Trash…** and confirm.
- **Apps are separate.** Removing an app has its own confirmation. What it leaves is shown apart, and goes only if you choose it.
- **You decide about processes.** Each stop is confirmed, and force comes only after a request without an answer.
- **Assistants only read.** No assistant can stop a process, move a file or change a setting. In the chat they suggest, and a button takes you to the place where you decide.
- **Nothing hidden in the system.** Blocking is the only change Brisa makes to the files and the network settings of macOS, with your password. After you remove the last entry, everything is as it was before.

Space is freed only when you empty the Trash. **Undo** works while the result is open. After that, use **Put Back** in the Trash itself.

### Permissions

Brisa asks once, the first time it opens, and works without them. To see them again, open **Settings → Review**.

| Permission | What it is for |
|---|---|
| Full Disk Access | Measures every folder and lets the malware scan read all of them |
| Downloads, Documents and Desktop | The scans and the live protection, when full access is off |
| Notifications | Shows the alerts outside Brisa |
| Finder | Empties the Trash and removes apps that need your password |
| App Management | macOS asks the first time an app goes to the Trash |

For Full Disk Access and App Management, Brisa goes with you into System Settings:

<div align="center">
<img src="docs/images/guide.gif" width="640" alt="Guide beside System Settings: Brisa leaves its card, goes to the list of apps and its switch turns on">
</div>

1. Press **Open Settings**. A card with Brisa stays beside the window and shows the way.
2. Drag Brisa from the card into the list. macOS asks for your password.
3. Press **Quit & Reopen**. Brisa comes back and shows what is allowed.

Your password is asked by macOS itself, only for these lists, to block a site or to remove an app of the administrator. The screen says when a permission counts only after Brisa opens again, and when it belongs to a build before this one. In that case the guide takes the old entry out of the list first. To give them only once, [keep the permissions between builds](#keep-the-permissions-between-builds).

The app uses the Hardened Runtime and runs outside the App Sandbox, because it reads processes and the folders you choose. The list of files lives in a temporary database, discarded when the app closes.

## Tests

Rules for scanning, search, protection, cleanup, malware, alerts, health, blocking, chat and sensors:

```bash
swift test --package-path BrisaCore
```

The whole app, with real metrics, the real Trash, real archives and the interface:

```bash
xcodebuild -project Brisa.xcodeproj -scheme Brisa -destination 'platform=macOS' test
```

The tests use only temporary files they create, and none of them empties the Trash. The interface tests need a graphic session and the permission of macOS to control the Mac. To skip them, add `-only-testing:BrisaTests`.

At each push, the [validation workflow](.github/workflows/validation.yml) builds and tests everything on macOS 15, on Apple Silicon and Intel, and keeps a picture of each screen. The `BrisaCore` package also runs on Linux with Swift 6 and SQLite 3.

## Structure

```text
Brisa/
├── App/            Window, navigation, shortcuts and sounds for events
├── DesignSystem/   Colors, type, wind gauge, motion and controls
├── Features/       One folder per screen
├── Resources/      Icon, fonts and sounds
└── Services/       System readings, scans, blocking, chat and permissions
BrisaCore/          Scanning, search, protection, malware rules, alerts, blocking and formulas, without interface
BrisaTests/         App and macOS integration
BrisaUITests/       Every screen, a complete cleanup and screenshots
Tools/              Scripts for the sounds, the screenshots and the comparison of the malware engine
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

[MIT](LICENSE). The marks of Claude, OpenAI and Gemini belong to their owners and only show which service is which. Their drawings come from [Simple Icons](https://simpleicons.org). The bundled fonts, [Outfit](Brisa/Resources/Fonts/Outfit-OFL.txt) and [Figtree](Brisa/Resources/Fonts/Figtree-OFL.txt), use the SIL Open Font License.
