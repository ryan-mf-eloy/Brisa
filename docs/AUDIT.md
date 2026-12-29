# Audit of the original version

State found in the review of `main` at `3981b11`, before the corrections. What was done about it is in the [report](REPORT.md).

**How to read** — *Reproduced* means that a test or a build showed the problem. *In the code* means that reading the code shows the behavior, without running the original version, which did not build. A *hypothesis* is not confirmed.

## Conclusion

The base is good: the core separates scanning, policy and removal, checks the identity of each file by descriptor before moving it and never deletes permanently. The app, however, **did not build with Xcode 16.4**, and cleanup was hard to use with real data: thousands of loose cache files, 100 per page, with no undo.

## Priority 0 · prevents use

| Problem | Evidence | Risk |
|---|---|---|
| The app does not build with Xcode 16.4. `Category` is ambiguous between BrisaCore and the SDK | Reproduced on macOS 15 · `CleanupView.swift:242: 'Category' is ambiguous for type lookup` | No screen could open |
| The app quits seconds after opening on a virtual Intel Mac. The chart and the gauge use Canvas and Swift Charts, and Metal refuses the GPU of the virtual machine | Reproduced during the review, with five equal crash reports · `Target device architecture is nil`. The original version uses the same resources | No use on a virtual Intel Mac. Not tested on a physical one |
| The core tests fail on macOS. The temporary folder goes through `/var`, which is a link, and Brisa refuses links | Reproduced on macOS 15 · 0 items found and a stop by invalid index | No check of the cleanup was valid on the real system |

## Priority 1 · cleanup and data protection

| Problem | Evidence | Risk |
|---|---|---|
| Downloads in progress (`.crdownload`, `.part`) and key files (`.ovpn`, `.gpg`) could be selected | Reproduced | Loss of credentials or of a download |
| Files of Git projects appeared as candidates in Empty and Old | Reproduced · an `__init__.py` inside a project was selectable | A broken project |
| Items synced with iCloud were not checked, although the specification forbids them | In the code | Removal from the other devices too |
| Cache folders whose name ends in `.app`, such as `com.example.editor.app`, were treated as apps | Reproduced | Cache out of the count and a false app in the list |
| No way back: after the move, the person had to look for the item in the Trash | In the code | A mistake hard to undo |
| No progress or way to stop during the move | In the code | A large batch looked frozen |
| The last confirmation did not allow removing items | In the code | Going back, searching and clearing at each doubt |
| “Clear filters” reset the limits and cleared items without telling | In the code | A selection different from the one the person made |
| “Review cleanup” did not react when the selection was refused | In the code | A button that looked broken |
| System failures appeared with a single text | In the code | No way to know if permission, space or the file was missing |

## Priority 2 · finding and reviewing

| Problem | Evidence |
|---|---|
| A search without accents did not find names with accents. Names stored in decomposed form also failed | Reproduced |
| “Search this level” compared the whole path and returned every item of the folder | Reproduced |
| Order by name used the full path | Reproduced |
| Reasons for skipped items came as raw system messages | Reproduced |
| Categories without count or size. Cache listed file by file, with meaningless names | In the code |
| Each cache file asked for the open apps on the interface thread | In the code |

## Priority 3 · monitoring and interface

| Problem | Evidence |
|---|---|
| Refreshing right after a reading could zero the CPU and erase the chart | In the code |
| macOS can repeat the CPU counters for a moment. The CPU lost its value and the chart was erased | In the code. One empty reading happened in a test on macOS 15 |
| Free space different from the Finder, which adds what macOS can reclaim | In the code |
| Empty CPU column in Processes for the first 5 seconds | In the code |
| Numbers and dates in the language of the Mac, mixed with the interface | In the code |
| Return with an empty search led to Processes | In the code |
| In the smallest window, the third metric card fell to another line | In the code |
| The tabs of the overview left Cleanup out, and no screen said what to do next | In the code |
| Empty states with different looks and sometimes without an action | In the code |
| `~/Applications` was suggested even when missing and became a “skipped place” | In the code |
| The icon of the cache card and of the empty Cleanup did not appear: the symbol does not exist on macOS | Reproduced in a screenshot on macOS 15 |

## Open hypotheses

- **Trash without Full Disk Access** — macOS may prevent reading `~/.Trash`. Restoring tries to move the item without listing the folder and, if denied, points to Put Back.
- **`faccessat` with `AT_SYMLINK_NOFOLLOW`** — older versions of macOS may refuse the option. The effect would be to protect too much, never too little. Not tested on macOS 14.
- **iCloud items** — the check uses what the system reports. It still has to be confirmed with an account that uses iCloud Drive.

## Risks that remain by nature

- Between the last check and the move there is a small interval in which another program can change the file.
- The moved size is not the recovered space. Clones, snapshots and the Trash itself hold blocks.
- An app may need the removed cache. It creates it again, sometimes with a new download.
