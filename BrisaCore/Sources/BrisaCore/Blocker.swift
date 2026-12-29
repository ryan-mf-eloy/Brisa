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
    public var isEmpty: Bool { sites.isEmpty && addresses.isEmpty }
    public init(sites: [String] = [], addresses: [String] = []) {
        self.sites = sites
        self.addresses = addresses
    }

    /// - Parameter needed: addresses the connection uses now, which may not be blocked.
    public mutating func add(_ text: String, needed: [String] = []) throws {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let block = Block(text) {
            guard !block.isLocal else { throw Problem.local }
            guard !block.isWide else { throw Problem.tooWide }
            guard !needed.compactMap(Block.init).contains(where: block.contains) else { throw Problem.needed }
            if !addresses.contains(block.text) { addresses = (addresses + [block.text]).sorted() }
            return
        }
        let site = try Self.site(text)
        if !sites.contains(site) { sites = (sites + [site]).sorted() }
    }
    public mutating func remove(_ entry: String) {
        sites.removeAll { $0 == entry }
        addresses.removeAll { $0 == entry }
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

    /// Names in the file of hosts. It has no wildcards, so the other doors of the same site go along: the usual ones,
    /// and the ones known for the sites people block the most.
    var hosts: [String] {
        var seen = Set<String>()
        return sites.flatMap { [$0] + Self.others($0) }.filter { seen.insert($0).inserted }
    }

    public static func others(_ site: String) -> [String] {
        let usual = ["www.", "m.", "mobile.", "web.", "app.", "login."]
        let known: [String: [String]] = [
            "youtube.com": ["youtu.be", "music.youtube.com", "youtubei.googleapis.com", "youtube-nocookie.com", "www.youtube-nocookie.com"],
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
        guard site.split(separator: ".").count == 2 || known[site] != nil else { return ["www." + site] }
        return usual.map { $0 + site } + (known[site] ?? [])
    }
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
    private init(bytes: [UInt8], length: Int) {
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

/// What has to be written so that macOS blocks the list: the file of hosts for sites and its own firewall for addresses.
/// Both belong to the administrator, so the person types the password for each change.
public struct BlockPlan: Sendable {
    public static let anchor = "com.apple/org.brisa.blocker"
    static let begin = "# Brisa blocked sites, begin"
    static let end = "# Brisa blocked sites, end"
    static let mark = "# site "
    let hosts, rules, daemon: String
    public let live: Bool

    /// The files of the system.
    public static let system = BlockPlan(
        hosts: "/etc/hosts", rules: "/etc/pf.anchors/org.brisa.blocker",
        daemon: "/Library/LaunchDaemons/org.brisa.blocker.plist", live: true)

    /// Other places are for the tests, which never touch the firewall.
    public init(hosts: String, rules: String, daemon: String, live: Bool) {
        self.hosts = hosts
        self.rules = rules
        self.daemon = daemon
        self.live = live
    }

    /// What is blocked now, read from the same files. It needs no password.
    public func current() -> BlockList {
        // Other tools may leave Windows line endings or odd bytes in the file.
        let text = FileManager.default.contents(atPath: hosts).map { String(decoding: $0, as: UTF8.self) } ?? ""
        var inside = false
        var sites = [String]()
        for line in text.split(whereSeparator: \.isNewline) {
            if line == Self.begin { inside = true }
            if line == Self.end { inside = false }
            // Only the names the person wrote. The ones that go along are below each of them.
            if inside, line.hasPrefix(Self.mark) { sites.append(String(line.dropFirst(Self.mark.count))) }
        }
        let firewall = (try? String(contentsOfFile: rules, encoding: .utf8)) ?? ""
        let start = "block drop quick from any to "
        let addresses = firewall.split(separator: "\n").filter { $0.hasPrefix(start) }.map { String($0.dropFirst(start.count)) }
        // The same letters are accepted from the files as from the person.
        var list = BlockList()
        for entry in sites + addresses { try? list.add(entry) }
        return list
    }

    /// Every entry was checked letter by letter before it got here, so nothing in it can become a command.
    public func script(_ list: BlockList) -> String {
        var lines = [
            "set -e", "umask 022", "H='\(hosts)'", "B='\(Self.begin)'", "E='\(Self.end)'",
            // With only one of the marks, somebody edited the file by hand. It is better to stop than to lose lines.
            "if [ \"$(grep -cxF \"$B\" \"$H\" || true)\" != \"$(grep -cxF \"$E\" \"$H\" || true)\" ]; then echo 'The file of hosts was edited by hand.' >&2; exit 3; fi",
            "[ -e \"$H.before-brisa\" ] || cp -p \"$H\" \"$H.before-brisa\"",
            "T=$(mktemp \"$H.XXXXXX\")",
            "awk -v b=\"$B\" -v e=\"$E\" '$0==b{s=1} !s{print} $0==e{s=0}' \"$H\" > \"$T\"",
        ]
        if !list.sites.isEmpty {
            let entries = [Self.begin] + list.sites.map { Self.mark + $0 }
                + list.hosts.flatMap { ["0.0.0.0 " + $0, ":: " + $0] } + [Self.end]
            lines.append("[ -z \"$(tail -c 1 \"$T\")\" ] || echo >> \"$T\"")
            lines.append("cat >> \"$T\" <<'BRISA'\n" + entries.joined(separator: "\n") + "\nBRISA")
        }
        lines += ["chmod 644 \"$T\"", "mv -f \"$T\" \"$H\""]
        if live { lines += ["chown root:wheel \"$H\"", "dscacheutil -flushcache", "killall -HUP mDNSResponder || true"] }
        if list.addresses.isEmpty {
            lines.append("rm -f '\(rules)' '\(daemon)'")
            if live { lines.append("pfctl -q -a \(Self.anchor) -F rules 2>/dev/null || true") }
        } else {
            let entries = list.addresses.flatMap { ["block drop quick from any to " + $0, "block drop quick from \($0) to any"] }
            lines.append("cat > '\(rules)' <<'BRISA'\n" + entries.joined(separator: "\n") + "\nBRISA")
            // The firewall forgets when the Mac restarts. This item only loads the same file again.
            lines.append("cat > '\(daemon)' <<'BRISA'\n" + property + "\nBRISA")
            if live {
                lines += [
                    "chown root:wheel '\(rules)' '\(daemon)'",
                    "if ! pfctl -q -E -a \(Self.anchor) -f '\(rules)' 2>/dev/null; then rm -f '\(rules)' '\(daemon)'; echo 'The firewall of macOS refused the list.' >&2; exit 4; fi",
                ]
                // Connections already open would go on until they end.
                for address in list.addresses {
                    let all = address.contains(":") ? "::/0" : "0.0.0.0/0"
                    lines.append("pfctl -q -k \(all) -k \(address) 2>/dev/null || true")
                }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private var property: String {
        let arguments = ["/sbin/pfctl", "-q", "-E", "-a", Self.anchor, "-f", rules]
        return """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0"><dict>
            <key>Label</key><string>org.brisa.blocker</string>
            <key>ProgramArguments</key><array>\(arguments.map { "<string>\($0)</string>" }.joined())</array>
            <key>RunAtLoad</key><true/>
            </dict></plist>
            """
    }
}
