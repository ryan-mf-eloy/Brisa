import AppKit
import BrisaCore
import Darwin
import Foundation

/// The steps around the quarantine that only the app can do: end what is open, and ask for the password of the
/// administrator when the item is not of the person.
enum Quarantine {
    struct Open: Sendable, Equatable {
        let pid: Int32
        /// Zero when macOS does not say it, as for a program of the administrator.
        let start: Int64
        let mine: Bool
    }

    // MARK: What is open

    private static let readers: Set<String> = ["bash", "sh", "zsh", "ksh", "osascript", "perl", "ruby", "node", "php"]

    /// Everything that runs from this file or from inside this folder, whoever opened it. A script runs inside another
    /// program, and is known by what that program was asked to read.
    static func open(_ path: String) -> [Open] {
        var pids = [Int32](repeating: 0, count: 8192)
        let count = Int(br_pids(&pids, Int32(pids.count)))
        var name = [CChar](repeating: 0, count: 4096)
        var found = [Open]()
        func isInside(_ item: String) -> Bool { item == path || item.hasPrefix(path + "/") }
        for pid in pids.prefix(max(0, min(count, pids.count))) where pid > 1 && pid != getpid() {
            guard br_process_path(pid, &name, 4096) != 0 else { continue }
            let program = String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            var sample = ProcessSample()
            let known = br_process(pid, &sample, nil, 0) != 0
            let mine = known && sample.uid == getuid()
            var here = isInside(program)
            let tool = (program as NSString).lastPathComponent
            if !here, mine, readers.contains(tool) || tool.lowercased().hasPrefix("python") {
                here = Startup.arguments(pid).dropFirst().first { !$0.hasPrefix("-") }.map(isInside) ?? false
            }
            if here { found.append(Open(pid: pid, start: known ? sample.start : 0, mine: mine)) }
        }
        return found
    }

    private static func isAlive(_ item: Open) -> Bool {
        var sample = ProcessSample()
        return br_process(item.pid, &sample, nil, 0) != 0 && sample.start == item.start
    }

    /// Apps with a window or an icon that run from there.
    @MainActor static func apps(_ path: String) -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { app in
            guard !app.isTerminated, app.processIdentifier != getpid(), let place = app.bundleURL?.path ?? app.executableURL?.path else { return false }
            return place == path || place.hasPrefix(path + "/")
        }
    }

    /// Asks each app to quit, as with ⌘Q, so that it can save what is open.
    /// - Returns: the names of the ones that did not.
    @MainActor static func ask(_ paths: [String], seconds: Double = 12) async -> [String] {
        let open = paths.flatMap(apps)
        guard !open.isEmpty else { return [] }
        open.forEach { $0.terminate() }
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, open.contains(where: { !$0.isTerminated }) { try? await Task.sleep(for: .milliseconds(200)) }
        return open.filter { !$0.isTerminated }.map { $0.localizedName ?? "The app" }
    }

    /// Ends what was open there, after it was moved.
    /// - Parameters:
    ///   - before: what was open before the move, because the path changes with it.
    ///   - now: at once, for known malware. The others are asked first.
    /// - Returns: false when something is still open.
    static func end(_ before: [Open], _ places: [String], services: [Locker.Service], now: Bool) async -> Bool {
        for service in services where service.target.hasPrefix("gui/") { unload(service) }
        let mine = before.filter(\.mine)
        for item in mine { _ = br_process_stop(item.pid, item.start, now ? 1 : 0) }
        for _ in 0..<20 {
            if !mine.contains(where: isAlive), places.allSatisfy({ open($0).isEmpty }) { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return false
    }

    /// Only when launchd really has it from that file: a false item may use the name of a good one.
    private static func unload(_ service: Locker.Service) {
        let answer = Command.wait("/bin/launchctl", ["print", service.target])
        guard answer.status == 0, answer.out.split(separator: "\n").contains(where: { $0 == "\tpath = " + service.file }) else { return }
        _ = Command.wait("/bin/launchctl", ["bootout", service.target])
    }

    // MARK: In and out

    static func take(_ path: String, _ finding: Finding, _ locker: Locker, services: [Locker.Service], now: Bool) async throws -> Kept {
        do {
            let kept = try await Task.detached(priority: .userInitiated) {
                let kept = try locker.prepare(path, finding, origin: Origin.read(path))
                if !kept.elevated { try locker.take(kept) }
                return kept
            }.value
            guard kept.elevated else { return kept }
            // Nothing is ended before the password: without it, everything stays as it was.
            let script = try locker.script(takes: kept, services: services, force: now)
            if let failure = await Administrator.run(script, reason: "Brisa puts “\(kept.name)” in quarantine.") { throw failure }
            guard locker.list().contains(where: { $0.id == kept.id }) else { throw Problem("macOS did not move it.") }
            return kept
        } catch let error as LockerError { throw Problem(error.text) }
    }

    static func restore(_ kept: Kept, _ locker: Locker) async throws {
        do {
            guard kept.elevated else {
                try await Task.detached(priority: .userInitiated) { try locker.restore(kept) }.value
                return
            }
            let script = try locker.script(restores: kept)
            if let failure = await Administrator.run(script, reason: "Brisa gives “\(kept.name)” back.") { throw failure }
        } catch let error as LockerError { throw Problem(error.text) }
    }

    static func discard(_ kept: Kept, _ locker: Locker) async throws {
        do {
            if kept.elevated, !locker.isLeaving(kept) {
                let script = try locker.script(releases: kept, to: getuid())
                if let failure = await Administrator.run(script, reason: "Brisa sends “\(kept.name)” to the Trash.") { throw failure }
            }
        } catch let error as LockerError { throw Problem(error.text) }
        try await Task.detached(priority: .userInitiated) {
            guard let path = locker.unwrap(kept) else { throw Problem("macOS did not allow it.") }
            do { _ = try Mover.move(URL(fileURLWithPath: path)) } catch {
                locker.wrap(kept)
                throw Problem(error.localizedDescription)
            }
            locker.forget(kept)
        }.value
    }
}
