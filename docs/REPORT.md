# Report

What changed since `main` at `3981b11`, keeping the architecture, the identity and the careful cleanup. The problems found, with evidence and priority, are in the [audit](AUDIT.md).

## Cleanup and protection

- **Your files, your choice** — anything of the person can be selected, from an open app to a whole folder. Keys, downloads in progress, Git, Mercurial or Subversion projects, libraries and synced items say what may be lost, and are never recommended or selected in bulk. Only what macOS, the account or another user needs stays, and the item says why.
- **Open apps** — Brisa asks them to quit before moving their items. What is still open stays.
- **Nothing unseen** — a folder chosen whole waits for another scan if something inside is newer than the last one.
- **Empty Trash** — offered at the end of a cleanup and before a search, with a confirmation that says it is for good.
- **Search without leaving** — Cleanup finds what can go by itself. Storage remains for exploring the disk and choosing other folders.
- **Advice first** — what was found is split into Recommended, Check first, High risk and Protected, and each group into kinds. Recommended has only cache of closed apps that did not come from Apple. One click selects it.
- **Icons people know** — apps, folders and files show the icon of the Finder. Preview opens a file without leaving Brisa.
- **Cache by app** — files are grouped by the app that owns them, with its name and icon when it is installed. A whole app can be selected, or its files opened.
- **Predictable selection** — nothing starts selected. Select all exists only for cache, empty items and installers. Clearing filters clears nothing else. If a new limit removes items from the selection, Brisa says how many.
- **A confirmation that lets go** — the last screen shows place, size, date and risk, with high risk first, and accepts clearing items. It never accepts adding.
- **Followed to the end** — progress, name of the item and a way to stop. What already went stays in the Trash, and the rest is not touched.
- **Undo** — the result puts back one item or all of them. It checks that the file in the Trash is the same and fails if another one took its place.
- **Clear reasons** — changed, missing, in use, without permission, volume without a Trash and lack of space have their own messages, with a way to the macOS setting when the cause is permission.

## Search and scan

- **Any app, folder or file by its name**, in the field at the top of Cleanup, with or without a scan. Words in any order, endings, places, kind, size, date and order. What is chosen joins the selection of the scan, and everything is checked again when it moves.
- **What an app leaves** is listed on request, by its identifier or its exact name, apart from the app. The screen says which folders did not open.
- The settings and the data of one app of another company, which were protected before, can now be chosen one by one, as High risk. The ones of macOS and of Apple stay.
- Search ignores accents and case. In the explorer it compares only the names of the open level.
- Order by name uses the name, not the path.
- Each category shows its size and its share.
- Folders can be dropped from the Finder and taken off the list. A link chosen as a folder is explained, never followed.

## Processes

- **Quit, stop or force.** Apps are asked to quit, and other programs of the person receive a request to end. Force appears only after four seconds without an answer.
- **Protected.** Programs of macOS, of other users, of the desktop and Brisa itself. The panel says why.
- **The right one.** The number and the start time are compared again right before the request, so that a reused number never ends another program.
- **Honest result.** Brisa says when a program is still open, when it did not stop and when another one opened it again.

## Battery and disks

- **Battery** with the capacity of System Settings, cycles, condition, charge, adapter, temperature and age.
- **Each disk** with its state, the life left, what was written and the errors, when the disk reports them. What it does not report is said.
- A verdict always has its reason and a next step. A record on this Mac, one line a day, shows how each part changes.

## Alerts

- **What cannot wait**: a busy processor and the program behind it, a program that never stops, memory, space, heat, no internet and its return, a connection that keeps dropping, a VPN that went off, a threat, a battery or a disk that needs care and a block that stopped working.
- **Once for each episode**, with a limit to begin and another to end. Nothing in the first minute or right after waking.
- **In the bell, in the menu bar and in the notifications of macOS**, with a click to the place where it is solved. Each subject can be turned off.
- An outage is found in the connections the apps already have, without sending anything. Only then, and only if the person lets it, Apple is asked for the page macOS uses to test a network.

## Network

- Local addresses, router, DNS, speed in real time, total since startup and the Wi-Fi signal.
- A VPN is recognized by its tunnel, with its name when macOS has one, and Brisa says whether it carries all the traffic or only a part.
- The public address is asked to Cloudflare only after a click. The other requests are the speed test and the chat, also after a click, the test of the sites that are blocked and the page of Apple described above.
- **Speed test** measures download, upload and response with the tool of macOS, shows the speed while it runs and says what the connection is good for.
- **Block** closes sites, addresses and ranges in every browser. The first version wrote only `/etc/hosts`, so a browser that was already open went on: YouTube opened in Chrome, Firefox and Safari 90 seconds after it was blocked. Now four layers cover them, also with secure DNS and after a restart, and Brisa tries each entry before it says Blocked. An entry may have an end. Removing it gives back the files and the settings of each network, in every location. What the connection needs is refused.

## Security

- **Live protection** checks what arrives, and raises an alert for a threat 3 to 4 seconds later. Downloads and the Desktop join after a click, because macOS asks for them.
- **Quick, full or chosen scan** of apps, folders and files, also by itself every day, week or month, and then only what changed. ClamAV joins in for chosen items when it is installed.
- **More knowledge.** The reader of rules lost about a hundred of the rules of Apple without saying it. All of them work now, with the older list of Apple, the makers and programs without trust, and the habits of malware: false windows for the password, hidden commands, downloads that run at once and miners.
- **Opens by itself** is an audit of what starts with the Mac and of the settings that malware changes, with the evidence and what to do.
- **Quarantine** takes away the permissions of an item and gives it back as it was. Known malware is ended at once, and any other app is asked to quit first. Nothing is erased. A program with the right to run as another user comes back without it.
- **Archives, installers and disk images** are opened, read and closed again, up to four inside each other, without running anything.
- **Protections of macOS** — Gatekeeper, System Integrity Protection, FileVault and the Firewall show whether they are on.
- **Honest results.** The screen says how many rules were used, what was not read and that a clean result is not a proof.
- Nothing leaves the Mac, and nothing moves without a confirmation.

## Assistant

- **Chat** answers inside Brisa, with the readings of the moment. It uses the ChatGPT plan, through Codex, or a key of Claude, OpenAI or Gemini, kept in the Keychain. Suggestions become buttons that open the right place, and only the person acts.
- **Provider and model** change in the field of the chat, also in the middle of a conversation. The list of models comes from the account of the person. The four providers are always there. Before, only the ones already connected were, and with the ChatGPT plan alone there was nobody to change to and no word about why. Now one that is missing says what it needs and is connected in the same place.
- **When who answered is gone**, as after Codex signs out, the chat asks the person to choose another one that is connected. Before, it hid the choice.
- **Check all**, in Connections, opens Brisa as the assistants do, asks Codex for its sign-in and each company for its models, and says what works.
- **History** keeps the conversations on this Mac, with search, rename and delete. It can be turned off, and never has the readings or the keys.
- **Ask elsewhere** prepares a question with the chosen readings, shows the whole text and opens Claude, ChatGPT or Gemini with the account the person already has.
- **Connections** is one list, with the plans, the keys and the apps of Claude, ChatGPT and Gemini. One click adds Brisa to the Claude app, Claude Code, ChatGPT and Codex, Antigravity or Gemini CLI, as an MCP tool that only reads, and takes it out the same way.
- Questions through the ChatGPT plan no longer carry the plug-ins and the connected apps of Codex.
- The plans of Claude and Gemini cannot be used by the chat. Their companies do not allow it, as explained in the [architecture](ARCHITECTURE.md#assistants-and-accounts).

## Permissions

- The first time it opens, Brisa explains what each permission is for, with a button for each. It works without them, and reminds in the overview until the person says otherwise.
- For Full Disk Access and App Management, a card stays beside System Settings with Brisa ready to be dragged into the list. A drawing shows the way, waits longer each time and stops with Reduce Motion.
- After Brisa is built again, macOS keeps the old entry with its switch on, and it does nothing. Before the guide opens, Brisa takes that entry of its own out with `tccutil`, and nothing of other apps.
- **A permission that was given is recognized.** Brisa asks macOS itself. Before, App Management, which macOS confirms only to apps with full access to the disk, looked refused without it, the three folders were forgotten each time Brisa opened, and a permission that waits for Brisa to open again looked like a refusal. The screen says each of these now, with a button to open again.
- **One signature for all the builds** of a Mac, with `Tools/keep_permissions.sh`, keeps the permissions from one build to the next. Without it, the screen says when a permission belongs to the build before.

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
- **A larger sidebar.** The tabs share the height of the window, all of them in sight and without scrolling. The background stretches from one to the other, the screen arrives from the same side, and ⌥⌘↓ and ⌥⌘↑ go to the next one.
- **Less text.** Choices are cards, advice and heat are meters, the confirmation shows the steps ahead and the network is drawn as a way from the Mac. Explanations wait in the information button.
- **Motion with meaning.** Screens arrive in order, figures run to their value, checks are drawn, the folder chart unrolls and items leave as small leaves on the way to the Trash. Reduce Motion turns it off.
- **Ten soft sounds**, made for Brisa by a script in the repository, follow the actions. They can be turned off in the app or in macOS.
- **English everywhere**: app, numbers and dates, documents, tests and workflow.

## Validation

| Check | Where | Result |
|---|---|---|
| Debug and Release builds of the app | macOS 15.8, Xcode 16.4 | Approved. The original version did not build |
| Release app open for 20 seconds, and opened as an assistant tool | macOS 15.8 | Stays open, and answers the messages of the protocol |
| Core in Debug and Release | macOS 15.8 | 235 tests in each, 6 skipped, 0 failures |
| Core in Debug | Ubuntu 24.04, Swift 6 | 235 tests, 5 skipped, 0 failures |
| App on macOS: real Trash, asking an open app to quit, metrics and network against the system, stopping programs, sensors, battery and disks, alerts, search with Spotlight, malware rules of the machine, live protection, quarantine, what opens by itself, archives, installers and disk images, signatures, Keychain, connections, conversations, blocking, fonts, sounds and gauge geometry | macOS 15.8 | 153 tests, 6 skipped, 0 failures |
| Interface with motion on: screens, temperature, health, alerts, cleanup, search, undo, keyboard, assistants and their history, choosing a folder, malware scan, quarantine, blocking, speed test, permissions, guide in System Settings, menu bar without the window, cancellation, error and the smallest window | macOS 15.8 | 38 tests, 2 skipped, 0 failures |
| Brisa dragged into App Management, the password, both ways to reopen and the permission shown as allowed, also after another build | macOS 15.8 on both, 26.7 on Apple Silicon | Approved |
| A permission given to one build, in the next one: lost without an identity, and kept with the one of `Tools/keep_permissions.sh`, which Xcode takes and which leaves nothing when it is undone | macOS 15.8 on Intel and 26.7 on Apple Silicon | Approved |
| Brisa opened with the pointer already over a tab | macOS 15.8 | Opens. The first version of the larger sidebar ended there on a virtual Intel Mac |
| Codex 0.180 with each of the 12 models of its list and the levels, in a conversation begun by another provider, against a local stand-in for the server | Ubuntu 24.04 | Each question arrives with the chosen model and level and with what was said before |
| YouTube blocked with the script of the app: Safari, Chrome, Edge and Firefox, open before and opened after, six addresses of the site, after the list is loaded again as in a restart, and undone | macOS 15.8 and 26.7 on Apple Silicon. Safari and Firefox on Intel | YouTube closed and another site open in all of them. The system ends as it was |
| The block with two locations, a new network, a network with its own proxy, and macOS refusing the change | macOS 15.8 | Each network gets its own settings back |
| Rules of XProtect 5287 | macOS 15.8 | 330 rules used, none left out. A program of 1.3 MB in 10 to 23 ms |
| Malware engine against YARA 4.5.4, with the rules of Apple on 1,758 files made of pieces of them | macOS 15.8 | The same answer in every file, with 1,217 matches |
| Malware engine against YARA 4.5.4, with 2,546 random rules on 2,100 random files | Ubuntu 24.04 | The same answer in every file |
| False alarms in programs and scripts of macOS, Homebrew, Node, Python, Java, Xcode and browsers | macOS 15.8 on Intel, 26.7 on Apple Silicon | None in 327 thousand files (17.7 GB) and in 204 thousand (13.3 GB) |
| The Finder moves a file with the script of the app and gives it back | macOS 15.8 | Approved |
| Assistants open the Release app | macOS 15.8 | Claude Code 2.1 and Gemini CLI 0.74 say that Brisa is connected. Codex 0.180 lists it |
| Scan of 302 thousand synthetic items | Ubuntu 24.04 | 13 s to read. Each query in up to 0.35 s |

Where the machine is not named, the line is valid for Apple Silicon and Intel, both virtual, up to version `0cad812`, in the complete run [52757194707](https://github.com/ryan-mf-eloy/Brisa/actions/runs/52757194707). What came after it, the choice of provider, the larger sidebar and the permissions, has a complete run on Intel, [52801344024](https://github.com/ryan-mf-eloy/Brisa/actions/runs/52801344024), at version `c1d230b`, and the numbers of tests are from there. On Apple Silicon GitHub had no machine free for that run, which it therefore marks as failed. There, with macOS 26.7, the sidebar, the chat, the connections and the screen of permissions were tested apart. The lines about random rules, false alarms, the two assistants and macOS 26 were measured apart, while each part was made, and some of them before the last corrections.

The tests that were skipped need something the test machines do not have, or run only when asked: notifications turned on, permission to control the Finder, Spotlight turned off, an installed Codex, the account of the administrator, and the long measures against YARA and of false alarms. The ones of blocking run in steps of their own, which passed.

Two independent reviews, by agents that did not write the code, found 11 serious mistakes and 20 others. All of them were corrected before the complete run.

The screens are in the [visual review](VISUAL_REVIEW.md). Every cleanup test uses files created by the test in temporary folders. The items sent to the Trash came back by restoring. No personal file was scanned or removed.

## Known limits

- Undo works while the result is open. After another scan, or after closing Brisa, use Put Back in the Trash.
- Bulk selection goes up to 50 thousand items at a time. Brisa says when it reaches the limit.
- Keyboard navigation in the folder chart depends on the keyboard access of macOS. The list has the same information.
- The app is not signed for distribution or notarized. Build it with Xcode.
- A VPN or Tor inside a browser goes around the block. A network with its own proxy keeps it, and then only Safari and the apps of the Mac are covered, which the screen says. Safari may have to be opened again. A list of more than about 65 domains reaches the networks of another location only when the Mac goes there.
- While something is blocked, one item of the system stays. If Brisa is deleted before the list, the site stays blocked. The list itself says how to take it out.
- The live protection checks files when they arrive. It does not stop a program before it opens. A disk image that arrives waits for a click. The scan leaves out pictures, video and documents above 20 MB, programs above 600 MB, archives above 2 GB and the ones with a password.
- Alerts exist only while Brisa is open, also in the menu bar.
- A USB disk usually hides its health, and SATA disks show only the state that macOS gives.
- Other disks and files that are only in the cloud are found by the search, and cannot be chosen there.
- There is a small interval between the last check and the move. Avoid changing the same folder during a cleanup.

## What could not be validated

- How the sounds feel. Their length, level and spectrum were measured, and they load and play on macOS, but nobody has listened to them on a Mac yet.
- How smooth the motion is. It was seen in sequences of pictures, not on a screen.
- The sensors of Apple Silicon against another monitor. On a MacBook with two fans they answered and followed the load, in a picture sent by the owner. The names of the codes are not documented by Apple.
- A real VPN, Wi-Fi with a weak signal or with the sign-in of a hotel, iCloud Private Relay, and the public address. The test machines use a virtual cable. The VPN of the tests is a tunnel made for them.
- A real battery and the wear of a real disk. The test machines have neither, so the rules were tested with samples put together from what owners of MacBooks published.
- Alerts after a night of sleep, with a Focus on, and with a real lack of memory. On macOS 26 the simulated lack of memory did not raise the alert, because the system itself did not report it.
- The questions of macOS for Downloads, the Desktop and the private folders of the Library. The test machines have the system protections off and never ask, so the rule that nothing asks out of nowhere was tested without seeing the question.
- The chat with real accounts and keys, and the change of model with them. The three companies were asked with a wrong key, to read their real refusals, and Codex 0.180 answered a question against a local stand-in for its server.
- The connection inside the Claude app, ChatGPT and Antigravity, which have a window. The ones for Terminal were tested, as in the table above.
- The password window of macOS, for blocking and for the quarantine of an item of the administrator. The same scripts were tested with `sudo` on the real files, and the list was loaded as after a restart, without restarting. Brave, Arc, Opera and Vivaldi were not opened. They use the engine of Chrome.
- Emptying the Trash and removing an app of the administrator through the Finder. The Finder moved a test file with the same script and gave it back. Emptying was never run, because no test erases the Trash.
- Real malware. The rules were tested with samples written for the test and the EICAR file, and with programs of macOS, which gave no false alarm. ClamAV 1.5 was tried on Linux, with a signature made for the test.
- Opening at login, and energy use after hours in the menu bar.
- macOS permission requests for folders and the Finder, both allowed and denied. The guide was followed to the end in App Management. Full Disk Access uses the same list and took the dragged app, but the test machines read everything already, so the effect of the permission was not seen. If Brisa is built again without a developer identity, macOS may treat it as another app and ask once more.
- Reading and restoring from the Trash without Full Disk Access.
- iCloud Drive items, above all those available only in the cloud.
- macOS 14.
- The reference image, which is not in the repository.
- Removing an installed app, including the App Management request.
- A deep scan of a disk in use.
- VoiceOver with a person who uses it, and energy use in Instruments.

The [validation steps](TESTING.md) say how to check each point on a Mac.
