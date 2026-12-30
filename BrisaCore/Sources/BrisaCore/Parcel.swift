import Foundation

/// A file with others inside. Malware usually arrives in one of these, so the scan opens it in a folder of its own.
public enum Parcel: Sendable, Equatable {
    case archive, installer, image

    /// Larger ones are left closed.
    public static let largest: Int64 = 2_000_000_000
    public static let mostFiles = 200_000
    public static let mostBytes: Int64 = 8_000_000_000
    /// One inside the other: an image, an installer in it, an archive in the installer. More than this is a trick.
    public static let deepest = 4
    /// Everything that one file may bring inside it.
    public static let mostInside = 60

    /// Closed files that no tool of macOS opens for reading. They are told as not read.
    public static func isSealed(_ path: String) -> Bool { ["xip", "sit", "sitx", "aar", "aea", "zipx", "hqx"].contains((path as NSString).pathExtension.lowercased()) }

    /// By the first bytes too: malware lies about its name. Documents that are archives inside, as the ones of Office, are not
    /// opened, because the rules read them whole.
    public init?(_ path: String, head: [UInt8]) {
        if let known = Parcel(path) {
            self = known
            return
        }
        let kind = (path as NSString).pathExtension.lowercased()
        guard kind.isEmpty || kind.count > 5 || ["dat", "bin", "file", "msi", "exe", "txt", "tmp"].contains(kind) else { return nil }
        // zip, 7z, rar, gzip, xz and bzip2.
        let archives: [[UInt8]] = [[0x50, 0x4B, 3, 4], [0x37, 0x7A, 0xBC, 0xAF], [0x52, 0x61, 0x72, 0x21], [0x1F, 0x8B], [0xFD, 0x37, 0x7A, 0x58], [0x42, 0x5A, 0x68]]
        if archives.contains(where: head.starts) {
            self = .archive
        } else if head.starts(with: [0x78, 0x61, 0x72, 0x21]) {
            self = .installer
        } else {
            return nil
        }
    }

    public init?(_ path: String) {
        switch (path as NSString).pathExtension.lowercased() {
        case "zip", "tar", "tgz", "tbz", "tbz2", "txz", "tzst", "7z", "rar", "xar", "cpio", "jar", "war", "ipa", "xpi", "vsix": self = .archive
        case "gz", "bz2", "xz", "zst":
            // Without a tar inside there is one file, which the rules of Apple do not look for.
            guard ((path as NSString).deletingPathExtension as NSString).pathExtension.lowercased() == "tar" else { return nil }
            self = .archive
        case "pkg", "mpkg": self = .installer
        case "dmg", "iso", "cdr", "sparseimage": self = .image
        default: return nil
        }
    }

    /// Where an image is open now, from the list of the tool of macOS.
    public static func mounted(_ path: String, _ list: Data) -> String? {
        let object = (try? PropertyListSerialization.propertyList(from: list, format: nil)) as? [String: Any]
        let image = (object?["images"] as? [[String: Any]])?.first { $0["image-path"] as? String == path }
        return (image?["system-entities"] as? [[String: Any]])?.compactMap { $0["mount-point"] as? String }.first
    }

    /// The image that a volume comes from, from the same list. `nil` for a disk.
    public static func image(at volume: String, _ list: Data) -> String? {
        let object = (try? PropertyListSerialization.propertyList(from: list, format: nil)) as? [String: Any]
        let image = (object?["images"] as? [[String: Any]])?.first { image in
            (image["system-entities"] as? [[String: Any]])?.contains { $0["mount-point"] as? String == volume } == true
        }
        return image?["image-path"] as? String
    }

    /// Asks for the list with owners as numbers: a name with a space would move the columns.
    public static let listing = ["--numeric-owner", "-tvf"]

    /// How much is inside, from the list of the tool, before anything is written. `nil` for what is not a list to trust.
    public static func measure(_ list: String) -> (files: Int, bytes: Int64)? {
        var files = 0
        var bytes: Int64 = 0
        for line in list.split(whereSeparator: \.isNewline) {
            // Mode, links, number of the owner, number of the group, size.
            let parts = line.split(separator: " ", maxSplits: 5, omittingEmptySubsequences: true)
            guard parts.count > 5, Int64(parts[2]) != nil, Int64(parts[3]) != nil, let size = Int64(parts[4]), size >= 0 else { return nil }
            files += 1
            let sum = bytes.addingReportingOverflow(size)
            guard !sum.overflow else { return nil }
            bytes = sum.partialValue
        }
        return files > 0 ? (files, bytes) : nil
    }

    /// A small file can hold a huge one. Half of the free space is always left alone.
    public static func fits(_ list: String, room: Int64, used: Allowance = Allowance()) -> Bool {
        guard let size = measure(list) else { return false }
        return used.files + size.files <= mostFiles && size.bytes <= mostBytes - used.bytes && size.bytes <= room / 2
    }

    /// What a file already took, with all the ones inside it. Many archives inside each other share one limit.
    public struct Allowance: Sendable, Equatable {
        public var files = 0
        public var bytes: Int64 = 0
        public var parcels = 0
        public init() {}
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
