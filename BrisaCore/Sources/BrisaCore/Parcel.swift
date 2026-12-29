import Foundation

/// A file with others inside. Malware usually arrives in one of these, so the scan opens it in a folder of its own.
public enum Parcel: Sendable, Equatable {
    case archive, installer, image

    /// Larger ones are left closed.
    public static let largest: Int64 = 2_000_000_000
    public static let mostFiles = 200_000
    public static let mostBytes: Int64 = 8_000_000_000

    public init?(_ path: String) {
        switch (path as NSString).pathExtension.lowercased() {
        case "zip", "tar", "tgz", "tbz", "tbz2", "txz", "7z", "rar", "xar", "cpio": self = .archive
        case "gz", "bz2", "xz":
            // Without a tar inside there is one file, which the rules of Apple do not look for.
            guard ((path as NSString).deletingPathExtension as NSString).pathExtension.lowercased() == "tar" else { return nil }
            self = .archive
        case "pkg", "mpkg": self = .installer
        case "dmg", "iso", "cdr": self = .image
        default: return nil
        }
    }

    /// Where an image is open now, from the list of the tool of macOS.
    public static func mounted(_ path: String, _ list: Data) -> String? {
        let object = (try? PropertyListSerialization.propertyList(from: list, format: nil)) as? [String: Any]
        let image = (object?["images"] as? [[String: Any]])?.first { $0["image-path"] as? String == path }
        return (image?["system-entities"] as? [[String: Any]])?.compactMap { $0["mount-point"] as? String }.first
    }

    /// Asks for the list with owners as numbers: a name with a space would move the columns.
    public static let listing = ["--numeric-owner", "-tvf"]

    /// How much is inside, from the list of the tool, before anything is written. A small file can hold a huge one.
    public static func fits(_ list: String, room: Int64) -> Bool {
        var files = 0
        var bytes: Int64 = 0
        for line in list.split(whereSeparator: \.isNewline) {
            // Mode, links, number of the owner, number of the group, size. Anything else is not a list to trust.
            let parts = line.split(separator: " ", maxSplits: 5, omittingEmptySubsequences: true)
            guard parts.count > 5, Int64(parts[2]) != nil, Int64(parts[3]) != nil, let size = Int64(parts[4]), size >= 0 else { return false }
            files += 1
            let sum = bytes.addingReportingOverflow(size)
            bytes = sum.partialValue
            if sum.overflow || files > mostFiles || bytes > min(mostBytes, room / 2) { return false }
        }
        return files > 0
    }
}

/// The protections that come with macOS, read from its own tools.
public enum Shield: String, CaseIterable, Sendable, Identifiable {
    case gatekeeper = "Gatekeeper"
    case integrity = "System Integrity Protection"
    case vault = "FileVault"
    case firewall = "Firewall"
    public var id: Self { self }

    public var command: [String] {
        switch self {
        case .gatekeeper: ["/usr/sbin/spctl", "--status"]
        case .integrity: ["/usr/bin/csrutil", "status"]
        case .vault: ["/usr/bin/fdesetup", "status"]
        case .firewall: ["/usr/libexec/ApplicationFirewall/socketfilterfw", "--getglobalstate"]
        }
    }
    /// `nil` when the tool says something else, as in a custom configuration.
    public func state(_ answer: String) -> Bool? {
        let text = answer.lowercased()
        switch self {
        case .gatekeeper: return text.contains("assessments enabled") ? true : text.contains("assessments disabled") ? false : nil
        case .integrity: return text.contains("status: enabled") ? true : text.contains("status: disabled") ? false : nil
        case .vault: return text.contains("filevault is on") ? true : text.contains("filevault is off") ? false : nil
        case .firewall:
            if text.contains("state = 0") || text.contains("is disabled") { return false }
            return text.contains("state = 1") || text.contains("state = 2") || text.contains("is enabled") ? true : nil
        }
    }
}
