import FileProbe
import Foundation

/// The disks that a scan and a search may enter: the one that starts the Mac and the one with the personal folder. Others
/// may appear inside the personal folder too, as the files of a virtual machine or of a server.
public struct Disks: Sendable {
    /// Numbers of the disks that are open to Brisa.
    let devices: Set<Int64>
    /// Where the others appear.
    let away: Set<String>
    /// The ones of the network among them. A server that is gone never answers, so nothing in them is touched, not even
    /// to ask what it is.
    let remote: Set<String>

    init(devices: Set<Int64>, away: Set<String> = [], remote: Set<String> = []) {
        self.devices = devices
        self.away = away.union(remote)
        self.remote = remote
    }

    public init(home: String) {
        var devices = Set<Int64>()
        for path in ["/", home] {
            let handle = br_root(path)
            guard handle >= 0 else { continue }
            defer { close(handle) }
            var meta = BrisaStat()
            if br_info(handle, nil, &meta) == 0 { devices.insert(meta.device) }
        }
        var away = Set<String>()
        var remote = Set<String>()
        for (path, far) in Self.mounts() where !Scope.inside(home, path) {
            away.insert(path)
            if far { remote.insert(path) }
        }
        self.init(devices: devices, away: away, remote: remote)
    }

    private static func mounts() -> [(String, Bool)] {
        guard let list = br_mounts() else { return [] }
        defer { free(list) }
        var result = [(String, Bool)]()
        var next = list
        while next.pointee != 0 {
            let far = next.pointee == CChar(UInt8(ascii: "r"))
            let size = strlen(next)
            if let path = String(validatingCString: next + 1) { result.append((Inspector.plain(path), far)) }
            next += size + 1
        }
        return result
    }

    /// Whether the place is on the network, without touching it.
    public func isRemote(_ path: String) -> Bool {
        !remote.isEmpty && remote.contains { Scope.inside(path, $0) }
    }

    /// Whether a walk may go into this folder. The list of disks comes first, because the folder of a server that is gone
    /// does not even say what it is. The number comes after, for a disk that arrived in between.
    func opens(_ path: String) -> Bool {
        guard !away.contains(path), !isRemote(path) else { return false }
        var meta = BrisaStat()
        return br_info(AT_FDCWD, path, &meta) == 0 && devices.contains(meta.device)
    }
}
