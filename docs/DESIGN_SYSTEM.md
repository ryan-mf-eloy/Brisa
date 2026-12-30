# Brisa · visual language

The main reference is still the image given at the start of the project: dark theme, sidebar with line icons, a breeze as the mark, three metrics side by side and the colors below. Server names, addresses, numbers and brands of the picture are not copied. The only marks of others are those of the assistants, to show which service is which. The logo guides the drawing.

## Principles

1. **One focus per screen.** The free space in the overview, the folder chart in Storage, the advice and its list in Cleanup, the counter during a scan.
2. **The logo is the gauge.** The lines of wind that curl into a circle show real data or work in progress. Without a reading they rest, with no color.
3. **Show before telling.** A symbol, a figure or a meter first, then a few words. A sentence only when a decision depends on it.
4. **Say it once.** The title of a screen is the name in the sidebar and does not repeat in paths, tabs or cards.
5. **Explain on request.** The limits of a reading wait in the information button. Risk, protection and the Trash are always visible.
6. **Separate with space and tone.** No outlines, no lines between items and no card inside a card.

## Type

Two open families, bundled with the app and registered only for its process.

| Role | Family | Size |
|---|---|---|
| Main figure | Outfit SemiBold | 50–66, with the unit at half the size and lighter |
| Panel figure | Outfit SemiBold | 30–36 |
| Screen title | Outfit SemiBold | 27 |
| Section or item title | Outfit SemiBold | 16–21 |
| Name in a list, value | Figtree SemiBold | 13–14 |
| Text | Figtree Regular or Medium | 13–15 |
| Support | Figtree Regular, secondary color | 11–12 |

Outfit is round like the logo, and only appears where the eye should land first. Figtree is for reading and has figures of fixed width, used in columns and counters. In each block the order is the same: figure, title, details.

## Colors

| Role | sRGB |
|---|---|
| Background · panel · empty track · raised | #18181C · #212226 · #2A2B31 · #3B3E46 |
| Main text · secondary | #F8F8FA · #B4B6C0 |
| Brand, main action and selection | #FA6195 |
| CPU · memory · disk | #FD8E78 · #A596FF · #49CFB2 |
| Graphics (GPU) and folder chart | #69ABFA |
| Recommended · check first · high risk and error · protected | #49CFB2 · #E3BF77 · #FD8E78 · #B4B6C0 |

- Color follows the subject: CPU is coral, memory is violet and disk is mint on every screen.
- The value keeps the color of the text. A dot beside it names the series.
- In the folder chart the order is violet, mint, coral, blue, pink and gold. In this order neighbors stay distinct also for people with color blindness.

## Measures

| Element | Measure |
|---|---|
| First and smallest window | 1200 × 800 and 980 × 640 pt, without a visible title bar |
| Sidebar | 112 pt, without a divider. The nine tabs share its height, from 46 to 76 pt each, and never scroll. The symbol grows from 16 to 22 pt and the name from 11 to 13 pt |
| Margin of the content | 32 pt |
| Panel | Radius 20, filled, without an outline |
| Buttons, search and menus | Capsule of 34 pt |
| List rows | 34–54 pt, radius 10 when pointed at or selected |

## Shared components

| Component | Use |
|---|---|
| `WindGauge` | Up to three readings in parallel lines. Only the curl carries the value, from 0 to 270° |
| `WindProgress` | The logo in motion, with leaves carried to the symbol in the center: a lens while scanning, the Trash while cleaning |
| `WindRest` | The gauge at rest, for empty, waiting and error screens |
| `RollingFigure` | A figure that runs to its value. The unit does not change on the way |
| `DoneMark` | The end of a job: the ring closes and the check is drawn |
| `ChoiceCard` | A choice that explains itself: symbol, name and a few words |
| `Chip` | A fact in two or three words, with a symbol |
| `Meter` | A level in blocks, for risk and heat, always with its name |
| `DotScale` | A value on a scale of dots, for sensors and fans. The filled dots are now, and the faint ones go up to the highest value of the session |
| `Steps` | What happens now and next, as in the confirmation |
| `Fact`, `Stat` and `Figure` | A value in a line, with a label or alone |
| `Segmented`, `PillMenu` and `SearchField` | Views, menus and search. Search appears only where there is a list |
| `Mark` and `MarkToggle` | Selection of an item, a group or a setting, with a mixed state |
| `TierCard` and `TierBadge` | The advice about what was found: Recommended in mint, Check first in gold, High risk in coral and Protected in gray, always with symbol and word |
| `SearchField` in Cleanup | The whole line, with ⌘F at its end, where the search is the main thing |
| `KindChip` and `ExampleCard` | A kind of file, with symbol and word · a search ready to try |
| `AlertBell`, `AlertList` and `AlertToast` | The bell with its count above the settings, the list under it, and a card of 340 pt beside it for nine seconds |
| `CaseRow` | One finding of the protection, closed or with its explanation and what can be done |
| `AnswerPicker` | Who answers in the chat and with which model, in one control inside the field. The four companies are always there: a pink check on the one that answers, a plus on the ones to connect. Choosing a model closes it |
| `KeyForm` | What a key means, where to get it and its field. The same in the picker and in Connections |
| `AppIcon` and `ItemIcon` | The icon the Finder shows for an app, a folder or a kind of file. Symbols stay for actions and for what has no icon |
| `AssistantLogo` | The mark of Claude, OpenAI or Gemini in its own color, on a quiet tile. Only where the person chooses or reads one of them |
| `CheckButton` | The way from an item to the malware scan |
| `LinkStyle` | An action written as a word, inside lists and panels |
| `AskButton` | The way from a screen to a question about it |
| `InfoTip` | An explanation on request, also read by VoiceOver |
| `Note` | A problem or advice that needs attention now |

## Menu bar

The panel is 330 pt wide and repeats the colors, figures and words of the window. It answers three questions in order: how the Mac is, what weighs on it and what can go. A question takes the place of the list, because an alert would close the panel. The symbol of the bar is `wind`, in the color of the system, with a dot while an alert is unread. The newest one is then on top of the panel.

## Motion

Movement has a meaning, is short and stops with Reduce Motion.

| What happens | How it moves |
|---|---|
| A screen opens | Its parts arrive in reading order, 35 ms apart |
| A figure changes | It runs to the new value |
| Something is selected | The box bounces and the check is drawn |
| A button is pressed | It gives in a little and comes back |
| A folder opens | The chart unrolls from the top, like the wind |
| A scan runs | Gusts run along the lines and leaves go to the lens |
| Items are moved | The lines fill and the leaves end in the Trash. The screen stays for at least a second, so that a small batch can be seen |
| A cleanup ends | The ring closes, the check is drawn and the rows arrive |
| Readings are refreshed | One gust runs along the gauge |
| Another tab is chosen | Its background stretches on the way and closes when it arrives. The screen comes from the side of the new tab: from below going down, from above going up |
| An alert arrives | The bell moves twice and the card slides in beside it |
| Something is checked as it arrives | A gust runs around the shield |
| There is a network route | The wind runs from the Mac to the network |
| A permission needs the list of macOS | Brisa leaves the card along a curve, becomes a row and its switch turns on. It repeats after 1, 2, 4 and then 8 seconds, and stops when the person takes the app |

Everything uses SwiftUI shapes at up to 30 frames per second in continuous movement. Canvas, Swift Charts, symbol effects, shaders and the interpolation of text or symbols are out, because they need Metal and end the app on a virtual Intel Mac. Text that changes its face changes at once (`steady()`), and what is around it moves.

## Sound

Ten sounds made by [`Tools/make_sounds.py`](../Tools/make_sounds.py), in two families: air for what moves and light bells for what is selected or done. The bells share one scale, so that two of them agree when they overlap. All are short, without hiss and with peaks between −28 and −14 dBFS.

| Sound | When |
|---|---|
| `mark` · `unmark` | An item is selected or cleared, with a light tap on trackpads that have one |
| `glide` | The screen changes. The quietest of all |
| `scan-start` · `scan-done` | The wind rises · two bells |
| `clean-start` · `clean-done` | The wind falls and something light lands · three bells |
| `restore` | The wind comes back, with two notes going up |
| `stop` | A scan is cancelled: two notes going down |
| `notice` | A failure or an alert with Brisa in front: two low notes. Outside, macOS plays its own |

The switch is in Settings and in the Go menu. Brisa also respects the macOS setting for interface sound effects.

## Data on screen

- **Processor.** Coral line over a light area, up to five minutes. The panel shows the average and the peak, because the current value is in the gauge.
- **Storage.** Rings with angles in proportion to size and the same information in a list. [DaisyDisk](https://daisydiskapp.com/img/home/intro-ss2.png) guides only the rings and the navigation. Pointing at a ring lights the row, and the other way around.
- **Lists.** The line under each row is its share: of the folder, of the largest process or of everything found.
- **Temperature.** The gauge goes from 0 to 110 °C. The history uses one scale for all parts, with its limits beside it, and starts again after a pause. A number is never judged by color. Only the heat level of macOS is. In the list, each sensor has 22 dots of 5 °C, and a legend says how to read them. Parts with three sensors or more have a panel with the part as a whole, and the others share one.
- **Health.** Gold is the battery and mint is the disk, as in Temperature. The dots of a disk are the life left, and the faint ones were still there when the record began. A verdict always has symbol and word.
- **Alerts.** Gold is a warning, coral is urgent, mint is good news and gray is over.
- **Network.** Download in mint and upload in violet, in one scale, for two minutes. The way out gains a violet shield when a VPN carries it, and a blue one when it carries only a part.
- **Speed test.** One figure while it runs, mint for download and violet for upload, with its line below. At the end, three figures of the same size and what the connection is good for, with a check or a cross besides the color.
- **Block.** Coral is blocked and gold is not entirely, always with the word. One line at the bottom has the result of the test and at most one action.
- **Security.** Coral is only for malware. Gold means worth a look and blue is good to know. The wind around the shield is mint while Brisa watches. The figure counts files, because there is no honest percentage before the end.
- **Chat.** Words of the person on a panel at the right, answers without a panel at the left with the mark of who wrote them. The conversations stay at the left, grouped by day. Suggestions are ordinary buttons.
- **Connections.** Every line has the same columns: what it is and its state, what it gives and what can be done. A pink check answers in the chat, and a mint one reads this Mac. An app that reads says that it answers in its own app. After a check, the state says what was seen and when.
- **Cleanup.** The four groups share one bar, so that their size can be compared. Each kind shows its five largest items before the full list. [MacPaw](https://macpaw.com/support/cleanmymac/knowledgebase/large-and-old) guides categories, filters, selection, details and the fixed summary.

No sample series when a value is missing: the line loses its color and the text says it. Time and scope are shown instead of ratings without a basis.
