# Product specification

A local utility for people who use a Mac and want to understand its use and recover space with control over each removal. In English, for macOS 14 or later, on Intel and Apple Silicon. Opened through Xcode. No account, ads, server, telemetry, login item or privileged service.

## Flow

1. Open the overview without asking for access to personal files. Each reading is valid on its own. The first CPU value needs two samples.
2. Look into a reading, inspect processes, sensors or the network route.
3. In Storage, choose the folders, start the scan and follow the place, count, size, time and denials. Cancelling keeps what was seen, for viewing only.
4. Explore the tree, see what was skipped and open the review. Finding an item and allowing its removal are different decisions.
5. Filter, inspect, select and check each item, including those hidden by a filter. Nothing starts selected. Bulk selection exists only in Cache, Empty and Installers, by an explicit action. The confirmation allows removing items from the list, never adding. Apps are confirmed separately.
6. Check each item again, move it to the Trash with progress and a way to stop, and show an individual report. Update the capacity and discard the used inventory. Offer to put the items back without replacing files, and only if the item in the Trash is the one that was sent.

## Verifiable requirements

| Area | Data and actions | States and risks | Acceptance |
|---|---|---|---|
| Overview | CPU from tick differences, estimated memory, separate pressure, used and free capacity, cache from the scan. Refresh and details | Waiting, available, partial, unavailable, out of date and failed. macOS may count memory in another way | Real samples with their time, no artificial zeros or invented series. CPU and memory every 3 s, five-minute window, volume every 30 s. Nothing is collected with the window hidden |
| Processes | Name, group, PID, CPU per core and resident memory. Sort, filter, open the app or Activity Monitor, ask it to quit | Partial access, process ended, PID reused, sustained use, unsaved documents and refusal | Refresh every 5 s on the screen. Point out the largest. Check identity again and limit the action to the user's own apps, never forcing them |
| Temperature | Sensors by part of the Mac, hottest point, average, low and high of the session, ten minutes of history, fans, heat level and CPU speed limit. °C or °F, search and copy | No sensor, no fan, sensor off, unknown code, impossible value and overheating. Apple does not document the sensors | Refresh every 3 s with the window visible. Never change the fans. Judge only by the level macOS reports. Show the original code beside the name. Never fill gaps between readings |
| Network | Default route, interface, data limits, cost, IPv4, IPv6 and DNS | Waiting, unavailable, needs a connection or available. A route does not prove internet access | React to changes and advise only from what was observed. No external probe or automatic change |
| Quick scan | Personal caches, Downloads, Applications and chosen local folders. Only the selected ones are read | Cancelled, empty, finished, partial or failed. Never download remote content | Honest progress without a made-up total, cancel without enabling cleanup, show read errors and allow another try |
| Deep scan | Recursive inventory of the local data of the startup disk, without crossing to other volumes | Gaps from TCC, cloud files, snapshots, clones and system areas. The difference is not junk | Hard links and overlapping scopes are counted once. Show coverage, totals, chart and list down to single files |
| Review | Categories, search, size, date, folder, risk, order, selection and Finder | Empty, no results, protected, eligible, selected. A missing or wrong date does not prove disuse | Show type, path, reason, date, effect and estimated size. One identity counts once. Limits of 180 days and 500 MB by default, editable |
| Cleanup | A frozen and confirmed summary, one operation per item and a report | Changed, inaccessible, in progress, protected, moved or failed. The Trash does not free space by itself | No permanent deletion, elevation, implicit removal of related files or automatic selection. One failure does not stop the batch |

## Rules for candidates

- Disk cache can be created again only when the app treats it that way. Tell about new downloads. Sensitive caches and those of open apps stay out of the selection.
- An empty file has zero logical length. An empty folder has no entries, not even hidden ones. A failure to list is not the same as having no children.
- Age uses the last change, not the last use. Large files, old files and installers can still matter. Show why each one was suggested, and limit the action to eligible personal places.
- A `.app` is one unit. Only closed third-party apps, in supported folders and with permission, can be removed. Leftovers are not guessed, and preferences or support files are not removed.
- The inventory may show protected items. No action exists for the system, other accounts, sensitive hidden items, backups, media libraries, links, package contents, credentials, downloads in progress, version-controlled projects (Git, Mercurial or Subversion) and data of cloud providers. An error never leads to permanent deletion.

## Limits

Brisa does not promise to free memory, speed up the network, extend the life of the Mac or recover exactly the selected total. Apps may refuse to quit. The inventory is not an atomic picture of the disk. There is no privileged uninstaller, content deduplication or scheduled cleanup.
