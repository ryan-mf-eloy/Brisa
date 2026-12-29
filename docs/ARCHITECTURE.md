# Architecture and privacy

## Decisions

Brisa is a Swift 6 app for macOS 14 or later, built with Xcode 16 or later. SwiftUI and Observation keep the state of the interface on the main actor. AppKit connects the Finder, the folder picker, sounds and the life of the window. Gauges, history and the folder chart use SwiftUI shapes, because Canvas and Swift Charts end the app where Metal does not accept the GPU, as on a virtual Intel Mac. Foundation, Darwin, IOKit and Network provide the data without helper processes. There are no servers and no third-party runtime libraries.

The local package BrisaCore separates calculations, classification, scanning, index and safety decisions from the interface. The SQLite that ships with macOS keeps metadata in one temporary database per session, which limits memory and allows paged results. The content of documents is never indexed. History and paths are never written to logs. The index is discarded with the session.

## Boundaries

- **SystemMetricsProviding** reads Mach counters, memory and the volume. CPU is the busy share of the ticks between two valid readings. Memory is an estimate: anonymous pages without the purgeable ones, plus wired and compressed, limited to the physical total. Pressure comes from macOS and is not the same as the share of memory in use.
- **ProcessProviding** samples libproc and identifies apps with NSWorkspace. CPU per core compares accumulated time with a monotonic interval, for the same PID and creation time.
- **HeatProviding** reads temperature and fans. HeatProbe uses two IOKit sources, without privileges: the system controller (`AppleSMC`), on Intel and Apple Silicon, and the temperature events of Apple Silicon. Apple documents neither. The four event functions that are not in the public headers are looked up while running, and their absence only turns that source off. The code has no write command for the controller. SensorCatalog, in BrisaCore, names the codes from the FreeBSD and Linux drivers, the Asahi Linux notes, Chromium and open tools that map the M3 family. A code without a description is counted and left out. When both sources describe the same part, the controller wins. The heat level comes from `ProcessInfo`, a public API, and is the only judgment on the screen.
- **NetworkMonitoring** observes NWPathMonitor passively. The interface turns what it reports into short local advice.
- **Scanner and FileIndex** walk folders at utility priority: one scan at a time, cooperative cancellation and aggregated progress. The index keeps sizes, hierarchy, dates, identities and eligibility. Reading is paged, with a summary by category and cache grouped by the first folder below Caches. Search and order use a form of the name without accents or case. Sizes are allocated bytes when available, and estimates are labeled.
- **CleanupPolicy** separates what can be seen from what can be removed. **TrashService** checks each operation again and uses the Trash. Restoring compares the device and inode of the item and uses an exclusive rename, which fails if the destination exists. The list of open apps is read again for each application, and at most once per second for cache. A confirmation is valid only for the selection on screen. Old results are discarded when a new scan starts.
- **Soundboard** plays the interface sounds. One listener in the main view turns events into sounds, so that the same event is never heard twice. It respects the switch of the app and the one of macOS for interface sound effects.

## Permissions

Brisa runs outside the App Sandbox, for a broad inventory and to read processes. This requires strict internal barriers and does not bypass TCC, SIP or Unix permissions. There is no privileged helper, sudo or accessibility access. Personal folders are read only when a scan starts. More folders come from NSOpenPanel. Denials are shown, with the way to System Settings › Privacy & Security › Files and Folders. Full Disk Access is optional and may require reopening Brisa. It never widens the cleanup policy.

Links are not followed. The path components, volume, identity, type, size, dates, eligibility and permissions are checked at the moment of the action. In doubt, the item stays. Any move by URL has a small window in which something else can change the disk, so the last check stays next to the call to the Trash. Permanent deletion is never an alternative. Try Brisa with a disposable account before using it with personal data.
