# Report

What changed since `main` at `3981b11`, keeping the architecture, the identity and the careful cleanup. The problems found, with evidence and priority, are in the [audit](AUDIT.md).

## Cleanup and protection

- **More is protected** — credentials (`.ovpn`, `.gpg` and others), downloads in progress, files of Git, Mercurial or Subversion projects and items synced with iCloud can no longer be selected.
- **Search without leaving** — Cleanup finds what can go by itself. Storage remains for exploring the disk and choosing other folders.
- **Advice first** — what was found is split into Recommended, Check first, High risk and Protected, and each group into kinds. Recommended has only cache of closed apps. One click selects it, and the rules that protect files are the same as before.
- **Icons people know** — apps, folders and files show the icon of the Finder. Preview opens a file without leaving Brisa.
- **Cache by app** — files are grouped by the app that owns them, with its name and icon when it is installed. A whole app can be selected, or its files opened.
- **Predictable selection** — nothing starts selected. Select all exists only for cache, empty items and installers. Clearing filters clears nothing else. If a new limit removes items from the selection, Brisa says how many.
- **A confirmation that lets go** — the last screen shows place, size, date and risk, with high risk first, and accepts clearing items. It never accepts adding.
- **Followed to the end** — progress, name of the item and a way to stop. What already went stays in the Trash, and the rest is not touched.
- **Undo** — the result puts back one item or all of them. It checks that the file in the Trash is the same and fails if another one took its place.
- **Clear reasons** — changed, missing, in use, without permission, volume without a Trash and lack of space have their own messages, with a way to the macOS setting when the cause is permission.

## Search and scan

- Search ignores accents and case. In the explorer it compares only the names of the open level.
- Order by name uses the name, not the path.
- Each category shows its size and its share.
- Folders can be dropped from the Finder and taken off the list. A link chosen as a folder is explained, never followed.

## Processes

- **Quit, stop or force.** Apps are asked to quit, and other programs of the person receive a request to end. Force appears only after four seconds without an answer.
- **Protected.** Programs of macOS, of other users, of the desktop and Brisa itself. The panel says why.
- **The right one.** The number and the start time are compared again right before the request, so that a reused number never ends another program.
- **Honest result.** Brisa says when a program is still open, when it did not stop and when another one opened it again.

## Network

- Local addresses, router, DNS, speed in real time, total since startup and the Wi-Fi signal.
- A VPN is recognized by its tunnel, with its name when macOS has one, and Brisa says whether it carries all the traffic or only a part.
- The public address is asked to Cloudflare only after a click. It is the only request the app makes.

## Assistant

- **Ask AI** prepares a question with the chosen readings, shows the whole text and opens Claude, ChatGPT or Gemini with the account the person already has.
- **Live readings** let the assistant ask Brisa through MCP, with four tools that only read.
- Answers do not appear inside Brisa. Google forbids and Anthropic restricts other apps from using the plan of a person, as explained in the [architecture](ARCHITECTURE.md#assistants-and-accounts).

## Menu bar

- With the window closed, Brisa leaves the Dock and stays in the menu bar with readings, the busiest programs, network and cleanup.
- A number beside the icon and opening at login are optional.

## Readings

- **Overview** with the free space, the next step and the gauge of CPU, memory and disk.
- **Temperature** with the average and the hottest point, ten minutes of history, fans, the heat level of macOS and every known sensor by part, on a scale of dots with its low and high. It only reads.
- Refreshing twice or getting repeated counters from macOS no longer erases the chart. The CPU of processes appears in about one second.
- The volume shows apart what macOS can reclaim by itself, which explains the difference from the Finder.
- The app no longer quits when drawing charts on a virtual Intel Mac.

## Interface

The rules are in the [visual language](DESIGN_SYSTEM.md).

- **The logo is the gauge.** Lines of wind curl with the use of the Mac, show work in progress and rest on empty screens.
- **New type.** Outfit for titles and figures and Figtree for reading, with one job for each size.
- **Less text.** Choices are cards, advice and heat are meters, the confirmation shows the steps ahead and the network is drawn as a way from the Mac. Explanations wait in the information button.
- **Motion with meaning.** Screens arrive in order, figures run to their value, checks are drawn, the folder chart unrolls and items leave as small leaves on the way to the Trash. Reduce Motion turns it off.
- **Ten soft sounds**, made for Brisa by a script in the repository, follow the actions. They can be turned off in the app or in macOS.
- **English everywhere**: app, numbers and dates, documents, tests and workflow.

## Validation

| Check | Where | Result |
|---|---|---|
| Debug and Release builds of the app | macOS 15.8, Xcode 16.4 | Approved. The original version did not build |
| Release app open for 20 seconds | macOS 15.8 | Stays open |
| App, real Trash, metrics and network against the system, stopping programs, sensors, assistant tools, fonts, sounds and gauge geometry | macOS 15.8 | 52 tests, 0 failures |
| Interface with motion on: screens, temperature, cleanup, undo, keyboard, assistant, menu bar without the window, cancellation and error | macOS 15.8 | 7 tests, 0 failures |
| Release app opened as an assistant tool | macOS 15.8 | Answers the messages of the protocol |
| Core in Debug and Release | macOS 15.8 | 47 tests in each, 0 failures |
| Core in Debug | Ubuntu 24.04, Swift 6 | 47 tests, 0 failures |
| Scan of 302 thousand synthetic items | Ubuntu 24.04 | 13 s to read. Each query in up to 0.35 s |

The macOS lines come from a virtual Intel machine: run [52572199211](https://github.com/ryan-mf-eloy/Brisa/actions/runs/52572199211), at commit `c8a698a`. On Apple Silicon, in run [52575318332](https://github.com/ryan-mf-eloy/Brisa/actions/runs/52575318332), everything passed but one interface test: on its smaller display, the button that closes a long list of sensors was below the visible part. The button is now beside the title.

The screens are in the [visual review](VISUAL_REVIEW.md). Every cleanup test uses files created by the test in temporary folders. The items sent to the Trash came back by restoring. No personal file was scanned or removed.

## Known limits

- Undo works while the result is open. After another scan, or after closing Brisa, use Put Back in the Trash.
- Bulk selection goes up to 50 thousand items at a time. Brisa says when it reaches the limit.
- Keyboard navigation in the folder chart depends on the keyboard access of macOS. The list has the same information.
- The app is not signed for distribution or notarized. Build it with Xcode.
- There is a small interval between the last check and the move. Avoid changing the same folder during a cleanup.

## What could not be validated

- How the sounds feel. Their length, level and spectrum were measured, and they load and play on macOS, but nobody has listened to them on a Mac yet.
- How smooth the motion is. It was seen in sequences of pictures, not on a screen.
- The sensors of Apple Silicon against another monitor. On a MacBook with two fans they answered and followed the load, in a picture sent by the owner. The names of the codes are not documented by Apple.
- A VPN turned on, Wi-Fi, and the public address. The test machines use a virtual cable and the tests never ask outside.
- The answers of the assistants, and the commands of Live readings inside each one. The bridge was tested with the messages of the protocol.
- Opening at login, and energy use after hours in the menu bar.
- macOS permission requests for personal folders, both allowed and denied.
- Reading and restoring from the Trash without Full Disk Access.
- iCloud Drive items, above all those available only in the cloud.
- macOS 14.
- The reference image, which is not in the repository.
- Removing an installed app, including the App Management request.
- A deep scan of a disk in use.
- VoiceOver with a person who uses it, and energy use in Instruments.

The [validation steps](TESTING.md) say how to check each point on a Mac.
