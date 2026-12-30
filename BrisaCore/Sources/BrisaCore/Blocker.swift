import Foundation

/// Sites and addresses the person does not want this Mac to reach.
public struct BlockList: Sendable, Equatable {
    public enum Problem: Error, Equatable, Sendable {
        case unreadable, local, needed, tooWide
        public var text: String {
            switch self {
            case .unreadable: "Write a site, as in example.com, or an IP address."
            case .local: "This one is the Mac itself or the local network."
            case .needed: "The connection depends on it: it is your router, your DNS or this Mac."
            case .tooWide: "This range is too wide. The Mac could lose the internet."
            }
        }
    }
    public private(set) var sites: [String]
    public private(set) var addresses: [String]
    /// When an entry opens again by itself. The others stay until the person takes them out.
    public private(set) var ends = [String: Date]()
    public var entries: [String] { sites + addresses }
    public var isEmpty: Bool { sites.isEmpty && addresses.isEmpty }
    public init(sites: [String] = [], addresses: [String] = []) {
        self.sites = sites
        self.addresses = addresses
    }

    /// Adding an entry again changes only its limit of time.
    /// - Parameter needed: addresses the connection uses now, which may not be blocked.
    /// - Returns: the entry as it is kept, clean and always written in the same way.
    @discardableResult
    public mutating func add(_ text: String, until end: Date? = nil, needed: [String] = []) throws -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let entry: String
        if let block = Block(text) {
            guard !block.isLocal else { throw Problem.local }
            guard !block.isWide else { throw Problem.tooWide }
            guard !needed.compactMap(Block.init).contains(where: block.contains) else { throw Problem.needed }
            entry = block.text
            if !addresses.contains(entry) { addresses = (addresses + [entry]).sorted() }
        } else {
            entry = try Self.site(text)
            if !sites.contains(entry) { sites = (sites + [entry]).sorted() }
        }
        // Whole seconds, as they are written in the file.
        ends[entry] = end.map { Date(timeIntervalSince1970: $0.timeIntervalSince1970.rounded()) }
        return entry
    }
    public mutating func remove(_ entry: String) {
        sites.removeAll { $0 == entry }
        addresses.removeAll { $0 == entry }
        ends[entry] = nil
    }
    /// Without what is over.
    public func at(_ now: Date) -> BlockList {
        var list = self
        for (entry, end) in ends where end <= now { list.remove(entry) }
        return list
    }

    /// Several entries at once, as people paste them.
    public static func parts(_ text: String) -> [String] {
        text.split { $0.isWhitespace || ",;".contains($0) }.map(String.init)
    }

    /// One address of an entry, to try it. In a range, the first that a machine may have.
    public static func sample(_ entry: String) -> String? {
        guard let block = Block(entry) else { return nil }
        guard block.length < block.bytes.count * 8 else { return block.text }
        var bytes = block.bytes
        bytes[bytes.count - 1] |= 1
        return Block(bytes: bytes, length: bytes.count * 8).text
    }

    /// Accepts what people paste: with "https://", a path or "www.".
    static func site(_ text: String) throws -> String {
        var host = Substring(text)
        if let cut = host.range(of: "://") { host = host[cut.upperBound...] }
        host = host.prefix { !"/?#:".contains($0) }
        if host.hasPrefix("www.") { host = host.dropFirst(4) }
        if host.hasSuffix(".") { host = host.dropLast() }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        let letters = Set("abcdefghijklmnopqrstuvwxyz0123456789-")
        guard host.count <= 253, labels.count >= 2,
            labels.allSatisfy({
                (1...63).contains($0.count) && $0.allSatisfy(letters.contains) && $0.first != "-" && $0.last != "-"
            }), labels.last?.contains(where: \.isLetter) == true
        else { throw Problem.unreadable }
        guard !["local", "localhost", "localdomain", "home", "lan"].contains(labels.last!) else { throw Problem.local }
        return String(host)
    }

    /// Names for the file of hosts. It has no wildcards, so the other doors of the same site go along: the usual ones,
    /// and the ones known for the sites people block the most.
    public static func names(_ site: String) -> [String] {
        var seen = Set<String>()
        return ([site] + others(site)).filter { seen.insert($0).inserted }
    }
    /// All of them for the whole list, each one once.
    var hosts: [String] {
        var seen = Set<String>()
        return sites.flatMap(Self.names).filter { seen.insert($0).inserted }
    }
    /// Domains for the settings that understand "this one and everything below it".
    public static func zones(_ site: String) -> [String] { [site] + (family[site] ?? []) }

    /// Whether an address is in the list, alone or inside a range.
    public func closes(_ address: String) -> Bool {
        guard let one = Block(address) else { return false }
        return addresses.contains { Block($0)?.contains(one) == true }
    }

    public static func others(_ site: String) -> [String] {
        let usual = ["www.", "m.", "mobile.", "web.", "app.", "login."]
        guard site.split(separator: ".").count == 2 || known[site] != nil else { return ["www." + site] }
        return usual.map { $0 + site } + (known[site] ?? [])
    }

    private static let known: [String: [String]] = [
        "youtube.com": [
            "youtu.be", "www.youtu.be", "music.youtube.com", "studio.youtube.com", "tv.youtube.com", "consent.youtube.com",
            "accounts.youtube.com", "s.youtube.com", "gaming.youtube.com", "kids.youtube.com", "youtubekids.com",
            "www.youtubekids.com", "youtubei.googleapis.com", "youtube.googleapis.com", "youtubeembeddedplayer.googleapis.com",
            "youtube-nocookie.com", "www.youtube-nocookie.com", "i.ytimg.com", "s.ytimg.com", "redirector.googlevideo.com",
            "manifest.googlevideo.com",
        ],
        "facebook.com": ["fb.com", "www.fb.com", "messenger.com", "www.messenger.com", "static.xx.fbcdn.net", "graph.facebook.com"],
        "instagram.com": ["i.instagram.com", "graph.instagram.com", "static.cdninstagram.com"],
        "tiktok.com": ["vm.tiktok.com", "webcast.tiktok.com", "v16-webapp.tiktok.com"],
        "x.com": ["twitter.com", "www.twitter.com", "mobile.twitter.com", "api.x.com", "abs.twimg.com"],
        "twitter.com": ["x.com", "www.x.com", "api.x.com", "abs.twimg.com"],
        "reddit.com": ["old.reddit.com", "new.reddit.com", "oauth.reddit.com", "redd.it", "www.redditstatic.com"],
        "netflix.com": ["api-global.netflix.com", "assets.nflxext.com"],
        "whatsapp.com": ["whatsapp.net", "static.whatsapp.net", "wa.me"],
        "discord.com": ["discordapp.com", "gateway.discord.gg", "discord.gg", "cdn.discordapp.com"],
        "twitch.tv": ["static.twitchcdn.net", "gql.twitch.tv", "player.twitch.tv"],
        "linkedin.com": ["static.licdn.com"], "pinterest.com": ["pin.it", "i.pinimg.com"],
        "telegram.org": ["t.me", "web.telegram.org"],
    ]

    /// Other domains of the same service, which serve nothing else.
    private static let family: [String: [String]] = [
        "youtube.com": [
            "youtu.be", "youtube-nocookie.com", "youtubekids.com", "ytimg.com", "googlevideo.com", "youtubei.googleapis.com",
            "youtube.googleapis.com", "youtubeembeddedplayer.googleapis.com",
        ],
        "facebook.com": ["fb.com", "messenger.com", "static.xx.fbcdn.net"],
        "instagram.com": ["cdninstagram.com"],
        "tiktok.com": ["tiktokv.com", "tiktokcdn.com", "ttwstatic.com"],
        "x.com": ["twitter.com", "twimg.com"],
        "twitter.com": ["x.com", "twimg.com"],
        "reddit.com": ["redd.it", "redditstatic.com", "redditmedia.com"],
        "netflix.com": ["nflxext.com", "nflximg.net", "nflxvideo.net", "nflxso.net"],
        "whatsapp.com": ["whatsapp.net", "wa.me"],
        "discord.com": ["discordapp.com", "discordapp.net", "discord.gg"],
        "twitch.tv": ["twitchcdn.net", "ttvnw.net", "jtvnw.net"],
        "linkedin.com": ["licdn.com"],
        "pinterest.com": ["pin.it", "pinimg.com"],
        "telegram.org": ["t.me"],
    ]
}

/// One address or a range, as in 203.0.113.0/24.
struct Block {
    let bytes: [UInt8]
    let length: Int
    var text: String {
        var bytes = bytes
        var buffer = [CChar](repeating: 0, count: 64)
        guard inet_ntop(bytes.count == 4 ? AF_INET : AF_INET6, &bytes, &buffer, 64) != nil else { return "" }
        let address = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return length == bytes.count * 8 ? address : address + "/\(length)"
    }
    init?(_ text: String) {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count) else { return nil }
        let six = parts[0].contains(":")
        var bytes = [UInt8](repeating: 0, count: six ? 16 : 4)
        guard inet_pton(six ? AF_INET6 : AF_INET, String(parts[0]), &bytes) == 1 else { return nil }
        var length = bytes.count * 8
        if parts.count == 2 {
            guard let value = Int(parts[1]), (0...length).contains(value), String(value) == parts[1] else { return nil }
            length = value
        }
        // The rest of the address after the range is zero, so that the same range is always written the same way.
        for index in bytes.indices {
            let kept = max(0, min(8, length - index * 8))
            let mask: UInt8 = kept == 0 ? 0 : UInt8.max << UInt8(8 - kept)
            bytes[index] &= mask
        }
        self.bytes = bytes
        self.length = length
    }
    func contains(_ other: Block) -> Bool {
        guard bytes.count == other.bytes.count, other.length >= length else { return false }
        return Block(other.address + "/\(length)")?.bytes == bytes
    }
    private var address: String { Block(bytes: bytes, length: bytes.count * 8).text }
    fileprivate init(bytes: [UInt8], length: Int) {
        self.bytes = bytes
        self.length = length
    }
    var isWide: Bool { length < (bytes.count == 4 ? 8 : 16) }
    var isLocal: Bool {
        let first = bytes[0]
        let second = bytes[1]
        if bytes.count == 4 {
            switch first {
            case 127, 224...255: return true
            case 169: return second == 254
            case 0: return length >= 8
            default: return false
            }
        }
        // Multicast, addresses of one link and the Mac itself.
        if first == 0xFF || (first == 0xFE && second & 0xC0 == 0x80) { return true }
        return length == 128 && bytes.dropLast().allSatisfy { $0 == 0 }
    }
}
