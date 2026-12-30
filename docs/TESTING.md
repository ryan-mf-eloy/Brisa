# Validation steps

Use Xcode 16 or later on macOS 14 or later. Begin with a test account and disposable files. Do not grant Full Disk Access in the first test. Never use personal documents or installed apps to test removal.

## Automation

Run `swift test --package-path BrisaCore` and `xcodebuild -project Brisa.xcodeproj -scheme Brisa -destination 'platform=macOS' test`. The first covers the core. The second needs a graphic session and permission for XCUITest to control the Mac. Check the Release build too.

The [Validation](../.github/workflows/validation.yml) workflow does the same on macOS 15, on Apple Silicon and Intel, at each push. The screenshots are in the artifacts `screenshots-macos-15` and `screenshots-macos-15-intel`.

| Set | What it covers | Files it uses |
|---|---|---|
| `InventoryTests`, `CleanupTests`, `MetricsTests`, `SensorTests`, `AdviceTests`, `MalwareTests`, `ReachTests` | Scan, protection, advice, search, grouping, selection, stop, restore, failure reasons, formulas, sensor decoding, rules for processes, VPN, text for the assistant, MCP, malware rules, blocking, connection of assistants, chat and speed | Its own temporary folder and a simulated Trash |
| `LibraryFlowTests`, `MacIntegrationTests`, `ServiceTests` | The whole flow of the app, denied permissions, cancellation, real Trash, metrics against the system, network against `route` and `ifconfig`, sensors of the machine, stopping programs opened by the test, assistant tools without personal data, gauge geometry, fonts, sounds, the rules of XProtect of the machine, signatures and the services of the newer screens | Its own temporary folder. What goes to the Trash comes back by restoring. Nothing in the Trash is deleted |
| `NavigationTests`, `CleanupFlowTests` | Screens, selection, confirmation, move, undo, keyboard, cancelled scan, error, temperature, assistant, malware, blocking, connection, chat, speed test, permissions, menu bar without the window and screenshots in the default and smallest windows | A disposable folder given by `BRISA_TEST_HOME`, accepted only in Debug |

If a Trash test is interrupted, a test file with a random name or `Editor 1.dmg` may stay there. It can be deleted.

To refresh the pictures of the README after a change in the interface, download the artifact of the Intel machine and run `python3 Tools/update_screenshots.py` with its folder.

The virtual Intel machine reports the sensors of the Mac that hosts it, and the Apple Silicon one reports none. Pictures `08` and `09` show what each one reported. Pictures `30` to `35` use values made up by the test, through `BRISA_TEST_SENSORS`, accepted only in Debug, and the screen shows Test data. The answer in picture `74` was written for the test, through `BRISA_TEST_CHAT`, with the same label. The threat in picture `61` is the EICAR file, harmless and made to check scanners.

The workflow also runs the script of Block on the real files of a disposable machine, checks that the site and the address stop answering, loads the list as a restart would, takes it out and compares the files. In another step the Finder moves a file of the test with the script of the app, and the file comes back. No test empties the Trash, removes an installed app or sends a question to a provider.

## By hand, on a Mac

1. Open Brisa and compare CPU, memory, pressure and disk with Activity Monitor and the Finder, at rest and with an app in use. Check that a process on several cores can pass 100%. Minimize for a minute, restore and check that the chart starts again without a false interval.
2. Open an editor with a disposable unsaved document. Ask it to quit from Brisa, cancel in the editor and check that the document stays and that Brisa now offers Force. Do not use it on that document. In Terminal, run `yes > /dev/null` and stop it from Brisa. Confirm that Finder, Dock and processes of macOS do not offer these actions.
3. With the test account, deny Downloads in the first scan. Check the skipped list, the advice and that the other folders were read. Repeat with permission. A deep scan may ask for more. Check that protection does not change when access grows.
4. In Downloads, create a BrisaTest folder with an empty file, a text file, a test file changed 200 days ago, an empty folder, a folder with a hidden file, a link to another disposable folder and two hard links. Scan only that folder. Check counts, totals, categories, list and chart. No link may be followed. Cancel a large scan, check that the partial result changes nothing on disk and start another.
5. Select disposable candidates, hide them with a filter, review them all and cancel. Confirm that nothing changed. In another round, replace a file before the confirmation and check that it is ignored. Move a single disposable file, find it in the Trash, use Undo in Brisa and check its content. Repeat with Put Back in the Finder. Do both with and without Full Disk Access. Stop a move of many test files and check what went and what stayed. Test a folder that is no longer empty. Force a permission error in one item and check its report. Last, with only test files in the Trash, press Empty Trash…, read the question, confirm and check that Undo is gone.
6. Use only a test `.app` made for this in ~/Applications. Leave it open, confirm its removal and check that Brisa asks it to quit first. Then open a document in it without saving, cancel the request to quit and check that the app stays. Check that its data stays. Restore it from the Trash.
7. With an account that uses iCloud Drive, create in Documents a test folder with a synced file and another available only in the cloud. Check that both say that they are synced and that nothing is downloaded. Create a test project with `git init` and an empty file inside. Check that it is in High risk and says why.
8. Compare the addresses, the router and DNS with System Settings › Network, and the speed with Activity Monitor during a download. Turn the connection off and on. Turn on a VPN and check its name, that the shield appears and whether it carries all the traffic. Click Show public address and compare it with a site that shows it, with and without the VPN.
9. In Temperature, compare the average, the hottest point and the fans with another monitor, at rest and during a build or a video export. Check that the value follows the load, that the names make sense for the model and that no sensor is stuck at an unlikely value. Use Copy readings and keep the result with the model of the Mac. Check °C and °F, the pause with the window hidden and a MacBook without fans.
10. Listen to the sounds at a normal volume: select and clear items, start, cancel and finish a scan, move, undo and force an error. Turn them off in the sidebar, and also in System Settings › Sound › Play user interface sound effects.
11. Check the movement on a Retina display: open a folder in the chart, watch a scan and a move of many files, and change screens quickly. Turn on Reduce Motion and check that everything still works without movement.
12. Test the keyboard (arrows, space and return in the Cleanup list), VoiceOver, 960 × 640 and 1200 × 800. Use Instruments to check the processor at rest and memory during a deep scan. Record version, model, results, failures and screenshots without personal paths.

13. In Ask AI › Other apps, read the whole text and check that it has no name, address or file. Send it to each assistant and paste it. In Connect, press Connect beside each assistant, open it again and ask how the Mac is. Check that it reads, that it cannot stop or remove anything and that Disconnect takes it out. In Chat, use the ChatGPT plan and then a key of each provider, try a wrong key, and press the buttons of an answer.
14. Close the window and use the menu bar: readings, stopping a program, search and opening the window. Show a number beside the icon. Turn on Open at login, start the session again and check that only the icon appears. In Activity Monitor, check the use of Brisa with the window closed.
15. In Security, run a quick and a full scan with and without Full Disk Access and compare what was not read. Download the EICAR file to a disposable folder and check that it is found, that nothing moves by itself and that it goes to the Trash after the confirmation. Install ClamAV and repeat with Choose….
16. In Network › Speed test, compare with another test, with and without a VPN. In Block, block a site and an address, check them in two browsers, restart the Mac, check again and unblock. Compare `/etc/hosts` with the copy that ends in `before-brisa`.
17. Reset the permissions with `tccutil reset All org.brisa.Brisa`, open Brisa and follow the first screen. Allow each one and check that the screen notices. In Full Disk Access and App Management, check that the guide stays beside System Settings when its window moves, that nothing covers the password window, and that Brisa enters the list when dragged from the card. Drop it outside the list once, refuse the password once, and repeat with Reduce Motion on.

Do not publish or distribute a build without validating the real system operations and the handling of errors.
