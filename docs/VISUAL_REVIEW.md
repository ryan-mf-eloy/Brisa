# Visual review

**Result: approved on the screens captured, with the pending items below**

The pictures come from the app itself, running on macOS 15.8 and driven by the interface tests. Each run of the [Validation](../.github/workflows/validation.yml) workflow keeps all of them. The readings are from the test machine. The files are temporary and created by the tests. The rules are in the [visual language](DESIGN_SYSTEM.md).

## Conditions

- Dark theme, scale 1×.
- Default window of 1200 × 800 pt on Intel. On Apple Silicon the display of the machine limits it to 1024 × 681 pt.
- The smallest window was captured at 980 × 668 pt, with the title bar.
- Motion on, except in one test that keeps Reduce Motion as the test machine has it.

## Measures checked in the pictures

| Element | Expected | Measured |
|---|---|---|
| Start of the content, after the sidebar and the margin | 112 + 32 pt | 144 pt |
| Buttons, search and menus | 34 pt high | 34 pt |
| Gauge of the overview | Reaches the right margin without touching the panels | Yes, in the three window sizes |
| Overview | No scrolling from the smallest window | Yes |

## Screens and states seen

| Screen | States |
|---|---|
| Overview | Before and after a search, smallest window and high heat |
| Processes | List with real data, details of a program that can stop, protected ones and smallest window |
| Temperature | With real data: summary and sensors on Intel, and a machine without sensors on Apple Silicon. With test data, marked on the screen: search, smallest window in °F and high heat |
| Health | A battery and a disk with test data, marked on the screen: good, first day, worn and without a battery. The real machine, which has neither. Smallest window |
| Alerts | The card beside the bell, the list, the empty list, the settings by subject, the dot in the menu bar, the panel with the newest one and a real notification of macOS |
| Storage | Quick scan, deep scan before starting, scan running, cancelled, failed, explorer, a folder opening and a folder selected |
| Cleanup | Before a search, each of the four groups, filters, one click on the recommended ones, files of an app, installers, smallest window, cancelled scan and error |
| Search | The first ideas, results by kind, filters, something chosen, protected results, nothing found, what an app leaves, folders that did not open and smallest window |
| Confirmation, move and result | Item cleared in the confirmation, a whole folder, items moving, items in the Trash, the question before emptying it and items restored |
| Security | The live protection on, off and without Downloads, something that arrived, a threat found, what opens by itself, the quarantine there and back, the history and smallest window |
| Network | Connected, without a VPN, in the default and smallest windows. Speed test before, during and after. Block empty, with entries closed, with a time to end, with a browser to reopen, still open and with the proxy of a company. Speed test and Block in the smallest window |
| Ask AI | Chat empty and with an answer written for the test, who answers and with which model, what goes along, the history with search, the one list of connections, a question ready for other apps, and all of them in the smallest window |
| Permissions | With full access, as the test machines have |
| Guide in System Settings | On the real App Management of macOS 15 and 26: the card below and inside the window, the way to the list, the password window left free, the app added and Brisa open again |
| Menu bar | Panel with the window closed, before and after a search, and the settings |

## Corrected during this review

- Two lists of connections said different things about the same assistant. There is one now, with the same columns for all.
- “Blocked” appeared as soon as the list was written. It is now the result of a test.
- The next step of the overview ignored what was chosen without a scan.
- Groups without items showed a dash, as if the number was missing. They now say None.
- Only one of the three assistants had its mark, and the others had a globe.
- The confirmation named a high risk item without saying what could be lost. The reason is now in its row.
- The text inside the empty field of the chat was darker than the rest of the secondary text.

- Cleanup opened with one button to another screen. It now searches by itself and explains what the search separates.
- With a whole disk read, the list mixed hundreds of thousands of items and marked danger only with a small sign. The groups come first, and each kind shows its largest items.
- Apps had a dashed square in place of their icon.
- The temperature showed the hottest point of the chip as if it were the processor. The average is now the main figure.
- The columns of the processes moved in the rows without a button.
- The sensors were one long table with bars across the whole window. They are now grouped by part, with dots that show the value, the highest of the session and the scale at once.

- Long texts repeated in each row of the confirmation. The row keeps name, place, size, date and risk, and the rest is in its help.
- The two scan types looked like tabs. They are now cards that explain themselves.
- The network used the gauge for yes-or-no answers. It is now drawn as a way.
- Identifiers of apps broke in the middle of a word. They now break after a dot.
- Small labels on a panel had the same color as the panel.
- With high heat in the smallest window, the button touched the names of the lines.
- The motion had never been exercised by the tests, because test machines come with Reduce Motion on. With it on purpose, the app quit on the virtual Intel Mac when the selection bar changed the size of its text during an animation. Text and symbols are no longer interpolated.
- With a small cleanup, the percentage could stop at 60% while the line below said 5 of 5. A figure that runs now always ends in the value it was given.

## Corrected before

- The proportion bar behind each row cut the names. It is now a line under the text.
- Text beside icons started at different positions, because each symbol has its own width.
- The filters used system menus with a white background.
- After an undo, the result still pointed to “0 bytes in the Trash”.
- The cache card and the empty Cleanup had no icon, because the symbol does not exist on macOS. The validation now checks the names.
- Risk, folder and limits were below the categories, out of sight in smaller windows.
- A folder without size left the chart blank. It now shows an empty ring.

## Contrast

Calculated from the palette, without measuring the display. The recommended minimum for common text is 4.5.

| Pair | Contrast |
|---|---|
| Main text on background, panel and raised | 16.7 · 15.0 · 10.1 |
| Secondary text on background, panel and labels | 8.8 · 7.9 · 7.0 |
| Text of the pink button | 6.1 |
| Pink on background, in text actions | 6.1 |
| Coral and gold on panel, in warnings | 7.1 · 9.1 |

The lines of the gauge have from 6.1 to 9.1 of contrast with the background. The empty track is quiet on purpose, at 1.3, and the value always appears as text.

## Pending

- Compare side by side with the reference image given at the start, which is not in the repository.
- Retina display.
- Network with a VPN on and with Wi-Fi, because the test machines have neither.
- A long list of apps with their own icons, as on a Mac in use.
- VoiceOver, larger text and Reduce Motion with a person.
- Smoothness of the motion and the sounds, seen and heard on a Mac.

The window, the local commands, the breeze logo and the system terms are deliberate adaptations of the reference.
