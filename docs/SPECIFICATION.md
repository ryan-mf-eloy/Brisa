# Product specification

A local utility for people who use a Mac and want to understand its use and recover space with control over each removal. In English, for macOS 14 or later, on Intel and Apple Silicon. Opened through Xcode. No account, ads, server, telemetry or privileged service. Opening at login is a choice of the person.

## Flow

1. Open the overview without asking for access to personal files. Each reading is valid on its own. The first CPU value needs two samples.
2. Look into a reading, inspect processes, sensors or the network route.
3. In Cleanup, start the search and follow the place, count, size, time and denials. In Storage, choose other folders or the whole disk. Cancelling keeps what was seen, for viewing only.
4. Explore the tree, see what was skipped and open the review. Finding an item and allowing its removal are different decisions.
5. See what was found by advice: recommended, check first, high risk and protected, each one by kind. Filter, inspect, preview, select and check each item, including those hidden by a filter. Nothing starts selected. Bulk selection exists only for cache, empty items and installers, by an explicit action. The confirmation allows removing items from the list, never adding. Apps are confirmed separately.
6. Check each item again, move it to the Trash with progress and a way to stop, and show an individual report. Update the capacity and discard the used inventory. Offer to put the items back without replacing files, and only if the item in the Trash is the one that was sent.

## Verifiable requirements

| Area | Data and actions | States and risks | Acceptance |
|---|---|---|---|
| Overview | CPU from tick differences, estimated memory, separate pressure, used and free capacity, cache from the scan. Refresh and details | Waiting, available, partial, unavailable, out of date and failed. macOS may count memory in another way | Real samples with their time, no artificial zeros or invented series. CPU and memory every 3 s, five-minute window, volume every 30 s. Nothing is collected with the window hidden |
| Processes | Name, icon, group, PID, app it works for, CPU per core and resident memory. Sort, filter, open the app or Activity Monitor, quit, stop or force | Partial access, process ended, PID reused, sustained use, unsaved documents, refusal and a program that comes back | Refresh every 5 s on the screen. Point out the largest. Check number and start time again right before the action. Only programs of the person, outside the system. Confirm each one. Force only after four seconds without an answer |
| Temperature | Sensors by part of the Mac, average and hottest point, low and high of the session, ten minutes of history, fans, heat level and CPU speed limit. °C or °F, search and copy | No sensor, no fan, sensor off, unknown code, impossible value and overheating. Apple does not document the sensors | Refresh every 3 s with the window visible. Never change the fans. Judge only by the level macOS reports. Show the original code beside the name. Never fill gaps between readings |
| Network | Default route, interface, addresses, router, DNS, speed, total since startup, Wi-Fi signal, VPN, data limits and cost. Public address on request | Waiting, unavailable, needs a connection or available. A route does not prove internet access. A tunnel without an address is not a VPN | Refresh every 2 s on the screen. React to changes and advise only from what was observed. No external request without a click and no automatic change |
| Speed test | Download, upload, response and what they are good for, with the last results | No internet, stopped, metered network | Starts only with a click. Says how much data it may use. Shows only measured values |
| Block | Sites, addresses and ranges, prepared first and applied once | Password not given, file edited by hand, address the connection needs | Nothing changes before Apply. The rest of the files stays as it was. Removing everything leaves no trace but a copy of the first file |
| Security | Quick, full or chosen scan with the rules of Apple, signatures, archives, items that open by themselves and ClamAV when installed. Protections of macOS | Rules not readable, stopped, files not read | Only reads. Says how many rules were used and what was not read. Nothing moves without a confirmation. Never says that a Mac is safe |
| Ask AI | Chat with the readings, a question ready for another app, and one-click connection for local read-only MCP tools | No provider, key refused, no credit, settings not understood | What goes is visible. No file names, addresses or names of people in the readings. Suggestions become buttons and never act |
| Permissions | What macOS allows, why each one helps and a button for it | Allowed, refused, not asked, given to an older build | Asks by itself only the first time. Brisa works without any of them |
| Guide | A card beside System Settings with Brisa to drag into the list, and a drawing of the way | Showing, dragging, added, done | Opens only from a button. macOS decides, and asks for the password in its own window, which stays free. The permission counts after Brisa opens again |
| Menu bar | Readings, network, busiest programs with a way to stop them and cleanup. A number beside the icon, opening at login | Window closed, panel closed, login item refused | Full pace only while something is visible, every 10 s for the number and nothing otherwise |
| Quick scan | Personal caches, Downloads, Applications and chosen local folders. Only the selected ones are read | Cancelled, empty, finished, partial or failed. Never download remote content | Honest progress without a made-up total, cancel without enabling cleanup, show read errors and allow another try |
| Deep scan | Recursive inventory of the local data of the startup disk, without crossing to other volumes | Gaps from TCC, cloud files, snapshots, clones and system areas. The difference is not junk | Hard links and overlapping scopes are counted once. Show coverage, totals, chart and list down to single files |
| Review | Advice, kind, real icons, search, size, date, folder, order, selection, preview and Finder | Empty, no results, protected, eligible, selected. A missing or wrong date does not prove disuse | Show type, path, reason, date, effect and estimated size. One identity counts once. Limits of 180 days and 500 MB by default, editable |
| Cleanup | A frozen and confirmed summary, one operation per item and a report | Changed, inaccessible, in progress, protected, moved or failed. The Trash does not free space by itself | No implicit removal of related files and no automatic selection. Permanent deletion only by emptying the Trash, with its own confirmation. One failure does not stop the batch |

## Rules for candidates

- Disk cache can be created again only when the app treats it that way. Tell about new downloads. Caches of Apple, of open apps and of unknown origin are never a recommendation. Open apps are asked to quit first.
- An empty file has zero logical length. An empty folder has no entries, not even hidden ones. A failure to list is not the same as having no children.
- Age uses the last change, not the last use. Large files, old files and installers can still matter. Show why each one was suggested, and limit the action to eligible personal places.
- A `.app` is one unit. Any app outside the system can be removed, after it quits. Leftovers are not guessed, and preferences or support files are not removed with it.
- The person may choose anything that is theirs. Keys, projects, libraries, backups, synced, hidden and shared items come with a warning and are never a recommendation or part of a bulk selection.
- No action exists for the system, other accounts, links, the content of packages, the standard folders of the account, and the parts of the personal Library that hold passwords, mail, messages, settings or data of macOS. A folder with one of these inside cannot go whole. An error never leads to permanent deletion.

## Limits

Brisa does not promise to free memory, speed up the network, extend the life of the Mac or recover exactly the selected total. Apps may refuse to quit. The inventory is not an atomic picture of the disk. There is no content deduplication or scheduled cleanup. The malware scan does not watch the Mac all the time, which macOS already does. An assistant may be wrong: Brisa gives it readings and does not follow its advice by itself.
