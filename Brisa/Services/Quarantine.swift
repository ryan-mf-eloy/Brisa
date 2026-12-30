import BrisaCore
import Darwin
import Foundation

/// The steps around the quarantine that only the app can do: end what is open, and ask for the password of the
/// administrator when the item is not of the person.
enum Quarantine {
    /// Ends what the item keeps open, so that it is harmless now and not only after a restart.
    static func quiet(_ path: String) {
        if path.hasSuffix(".plist"), path.contains("/LaunchAgents/") {
            _ = Command.wait("/bin/launchctl", ["bootout", "gui/\(getuid())", path])
        }
        for (pid, start) in open(path) { _ = br_process_stop(pid, start, 1) }
    }

    /// Programs of the person that run from this file, or from inside this folder.
    static func open(_ path: String) -> [(Int32, Int64)] {
        var pids = [Int32](repeating: 0, count: 8192)
        let count = Int(br_pids(&pids, Int32(pids.count)))
        var name = [CChar](repeating: 0, count: 4096)
        var found = [(Int32, Int64)]()
        for pid in pids.prefix(max(0, min(count, pids.count))) where pid > 1 && pid != getpid() {
            guard br_process_path(pid, &name, 4096) != 0 else { continue }
            let program = String(cString: name)
            guard program == path || program.hasPrefix(path + "/") else { continue }
            var sample = ProcessSample()
            guard br_process(pid, &sample, nil, 0) != 0, sample.uid == getuid() else { continue }
            found.append((pid, sample.start))
        }
        return found
    }

    static func take(_ path: String, _ finding: Finding, _ locker: Locker) async throws -> Kept {
        do {
            let kept = try await Task.detached(priority: .userInitiated) {
                let kept = try locker.prepare(path, finding, origin: Origin.read(path))
                quiet(path)
                if !kept.elevated { try locker.take(kept) } else { try locker.admit(kept) }
                return kept
            }.value
            guard kept.elevated else { return kept }
            let failure = await Administrator.run(locker.script(takes: kept), reason: "Brisa puts “\(kept.name)” in quarantine.")
            guard failure == nil, locker.list().contains(where: { $0.id == kept.id }) else {
                locker.forget(kept)
                throw failure ?? Problem("macOS did not move it.")
            }
            return kept
        } catch let error as LockerError { throw Problem(error.text) }
    }

    static func restore(_ kept: Kept, _ locker: Locker) async throws {
        guard kept.elevated else {
            do { try await Task.detached(priority: .userInitiated) { try locker.restore(kept) }.value } catch let error as LockerError { throw Problem(error.text) }
            return
        }
        if let failure = await Administrator.run(locker.script(restores: kept), reason: "Brisa gives “\(kept.name)” back.") { throw failure }
        locker.forget(kept)
    }

    static func discard(_ kept: Kept, _ locker: Locker) async throws {
        try await Task.detached(priority: .userInitiated) {
            guard let path = locker.unwrap(kept) else { throw Problem("macOS did not allow it.") }
            do { _ = try Mover.move(URL(fileURLWithPath: path), elevated: true) } catch {
                locker.wrap(kept)
                throw Problem(error.localizedDescription)
            }
            locker.forget(kept)
        }.value
    }
}
