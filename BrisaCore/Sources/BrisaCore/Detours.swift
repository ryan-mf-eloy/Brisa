import Foundation

/// Settings that change where the Mac goes, or that somebody else decided for the person. Honest programs change them too,
/// so almost all of this is only worth knowing.
public enum Detours {
    // MARK: Names

    private static let ours = (begin: "# Brisa blocked sites, begin", end: "# Brisa blocked sites, end")
    /// Places that protect the Mac. Only malware, or somebody hiding something, closes the way to them.
    private static let guards = [
        "swscan.apple.com", "swcdn.apple.com", "swdist.apple.com", "gdmf.apple.com", "xp.apple.com", "ocsp.apple.com", "ocsp2.apple.com", "crl.apple.com",
        "valid.apple.com", "malwarebytes.com", "clamav.net", "objective-see.org", "objective-see.com", "virustotal.com", "kaspersky.com", "bitdefender.com",
        "avast.com", "avg.com", "sophos.com", "eset.com", "norton.com", "mcafee.com", "intego.com", "macpaw.com",
    ]
    /// Accounts and money. Nobody needs another address for these.
    private static let doors = [
        "apple.com", "icloud.com", "google.com", "gmail.com", "microsoft.com", "live.com", "outlook.com", "facebook.com", "instagram.com", "whatsapp.com",
        "amazon.com", "paypal.com", "github.com", "binance.com", "coinbase.com", "kraken.com", "blockchain.com", "x.com", "twitter.com", "linkedin.com",
        "netflix.com", "yahoo.com", "bing.com", "duckduckgo.com", "openai.com", "claude.ai",
    ]
    private static func belongs(_ name: String, _ list: [String]) -> Bool { list.contains { name == $0 || name.hasSuffix("." + $0) } }

    enum Reach { case here, house, outside }
    static func reach(_ address: String) -> Reach? {
        if address.contains(":") {
            let text = address.lowercased()
            if text == "::1" || text == "::" || text == "0:0:0:0:0:0:0:1" { return .here }
            return text.hasPrefix("fe80") || text.hasPrefix("fc") || text.hasPrefix("fd") ? .house : .outside
        }
        let parts = address.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 4, let a = parts[0], let b = parts[1], parts.allSatisfy({ $0.map { (0...255).contains($0) } ?? false }) else { return nil }
        if a == 127 || a == 0 || a == 255 { return .here }
        let house = a == 10 || (a == 192 && b == 168) || (a == 172 && (16...31).contains(b)) || (a == 169 && b == 254) || (a == 100 && (64...127).contains(b))
        return house ? .house : .outside
    }

    /// `/etc/hosts`, without the part that Brisa writes to block sites.
    public static func hosts(_ text: String, place: String = "/etc/hosts") -> [Finding] {
        var closed = [String]()
        var stolen = [String]()
        var moved = [String]()
        var inside = false
        for line in text.split(whereSeparator: \.isNewline) {
            let line = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix(ours.begin) { inside = true }
            if line.hasPrefix(ours.end) { inside = false }
            guard !inside, !line.hasPrefix("#") else { continue }
            let words = line.prefix { $0 != "#" }.split(whereSeparator: \.isWhitespace).map { $0.lowercased() }
            guard words.count > 1, let reach = reach(String(words[0].prefix { $0 != "%" })) else { continue }
            for name in words.dropFirst() where name.contains(".") && ![".local", ".localhost", ".test", ".internal", ".lan", ".home", ".localdomain", ".example", ".invalid"].contains(where: name.hasSuffix) {
                if reach == .here {
                    if belongs(name, guards) { closed.append(name) }
                } else if belongs(name, doors) || belongs(name, guards) {
                    stolen.append("\(name) goes to \(words[0])")
                } else if reach == .outside {
                    moved.append("\(name) goes to \(words[0])")
                }
            }
        }
        func finding(_ name: String, _ level: Finding.Level, _ reason: String, _ list: [String]) -> Finding? {
            guard !list.isEmpty else { return nil }
            let more = list.count > 8 ? ["and \(list.count - 8) more"] : []
            return Finding(path: place, name: name, level: level, reason: reason, source: .startup, harm: .setting, evidence: list.prefix(8) + more)
        }
        return [
            finding("Sites sent to another place", .suspicious, "A list of names in this Mac sends you to servers that may not be the real ones.", stolen),
            finding("Protection closed", .suspicious, "A list of names in this Mac stops updates or protection.", closed),
            finding("Names with their own address", .notice, "Common for who makes sites. Unusual for anybody else.", moved),
        ].compactMap { $0 }
    }

    // MARK: Proxy and DNS

    /// - Parameter settings: as SystemConfiguration gives them.
    public static func proxy(_ settings: [String: Any]) -> Finding? {
        func on(_ key: String) -> Bool { (settings[key] as? NSNumber)?.intValue == 1 || settings[key] as? Int == 1 }
        let place = "Network settings"
        // The one that Brisa writes to block sites sends nothing anywhere.
        if on("ProxyAutoConfigEnable"), let file = settings["ProxyAutoConfigURLString"] as? String, BlockPlan.zones(ofAutomaticFile: file) == nil {
            let host = URL(string: file)?.host ?? ""
            let bare = reach(host) == .outside
            let hidden = file.hasPrefix("file:") && (Residents.isPassing(URL(string: file)?.path ?? "") || Residents.isHidden(URL(string: file)?.path ?? ""))
            return Finding(
                path: place, name: "A file decides the way to the internet", level: bare || hidden ? .suspicious : .notice,
                reason: "Common in companies and schools. If you are at home and did not do it, turn it off.", source: .startup, harm: .setting,
                evidence: ["Automatic proxy at \(file.prefix(200))"] + (bare ? ["The server has only a number, without a name"] : []))
        }
        for kind in ["HTTPS", "HTTP", "SOCKS"] where on(kind + "Enable") {
            guard let host = settings[kind + "Proxy"] as? String, !host.isEmpty else { continue }
            let port = (settings[kind + "Port"] as? NSNumber).map { ":\($0)" } ?? ""
            let here = host == "localhost" || reach(host) == .here
            return Finding(
                path: place, name: "Everything goes through a proxy", level: .notice,
                reason: here ? "A program of this Mac sees what you do on the internet." : "Another computer sees where you go on the internet.",
                source: .startup, harm: .setting, evidence: ["\(kind) proxy at \(host)\(port)"])
        }
        return nil
    }

    private static let resolvers = [
        "1.1.1.", "1.0.0.", "8.8.8.8", "8.8.4.4", "9.9.9.", "149.112.112.", "208.67.22", "94.140.14.", "94.140.15.", "45.90.28.", "45.90.30.", "76.76.2.",
        "76.76.10.", "185.228.168.", "185.228.169.", "194.242.2.", "8.26.56.26", "8.20.247.20", "4.2.2.", "77.88.8.", "223.5.5.5", "223.6.6.6", "119.29.29.29",
        "84.200.69.80", "84.200.70.40", "64.6.64.6", "64.6.65.6", "156.154.70.", "156.154.71.", "2606:4700:", "2001:4860:", "2620:fe:", "2620:119:", "2a10:50c0:",
        "2a07:a8c",
    ]
    /// Servers of names that malware put in Macs. Their owners are gone, and an address there is never right.
    private static let rogues = ["82.163.142.137", "82.163.143.135"]

    /// - Parameter servers: the ones written by hand, or by a program. The ones that the network gives are not here.
    public static func resolvers(_ servers: [String]) -> Finding? {
        if let rogue = servers.first(where: rogues.contains) {
            return Finding(
                path: "Network settings", name: "DNS of a known malware", level: .malware, reason: "Whoever answers for the names decides where you go.",
                source: .startup, harm: .setting, evidence: ["This Mac asks \(rogue) where each site is"])
        }
        let odd = servers.filter { server in reach(server) == .outside && !resolvers.contains(where: server.lowercased().hasPrefix) }
        guard !odd.isEmpty else { return nil }
        return Finding(
            path: "Network settings", name: "A DNS that is not a usual one", level: .notice, reason: "Somebody wrote it by hand. It decides where each name goes.",
            source: .startup, harm: .setting, evidence: odd.prefix(4).map { "This Mac asks \($0) where each site is" })
    }

    // MARK: Browsers

    /// What a policy decides in the place of the person. Companies do it, and adware does it so that nobody can undo it.
    public static func policy(_ browser: String, _ rules: [String: Any], place: String) -> Finding? {
        var forced = [String]()
        var foreign = false
        func add(_ id: String, _ from: String?) {
            let official = ["clients2.google.com", "edge.microsoft.com", "addons.mozilla.org"]
            let stranger = from.map { text in !text.isEmpty && !official.contains { URL(string: text)?.host == $0 } } ?? false
            foreign = foreign || stranger
            forced.append("Extension \(id.prefix(64))" + (stranger ? " from \(from?.prefix(120) ?? "")" : ""))
        }
        for item in rules["ExtensionInstallForcelist"] as? [String] ?? [] {
            let parts = item.split(separator: ";", maxSplits: 1).map(String.init)
            if let id = parts.first { add(id, parts.count > 1 ? parts[1] : nil) }
        }
        for (id, value) in rules["ExtensionSettings"] as? [String: Any] ?? [:] {
            guard let value = value as? [String: Any], let mode = value["installation_mode"] as? String, ["force_installed", "normal_installed"].contains(mode) else { continue }
            add(id, value["update_url"] as? String ?? value["install_url"] as? String)
        }
        var pages = [String]()
        for key in ["DefaultSearchProviderSearchURL", "HomepageLocation", "NewTabPageLocation"] {
            if let page = rules[key] as? String { pages.append("\(key == "DefaultSearchProviderSearchURL" ? "Search" : "First page"): \(page.prefix(160))") }
        }
        if let page = (rules["Homepage"] as? [String: Any])?["URL"] as? String { pages.append("First page: \(page.prefix(160))") }
        pages += (rules["RestoreOnStartupURLs"] as? [String] ?? []).prefix(3).map { "Opens \($0.prefix(160))" }
        if let search = rules["SearchEngines"] as? [String: Any], let name = search["Default"] as? String { pages.append("Search: \(name)") }
        guard !forced.isEmpty || !pages.isEmpty else { return nil }
        return Finding(
            path: place, name: "\(browser) obeys a rule", level: foreign ? .suspicious : .notice,
            reason: foreign ? "It brings an extension from outside the store." : "Common in a Mac of a company. At home, find out who did it.",
            source: .startup, harm: .setting, evidence: Array((forced.sorted() + pages).prefix(8)))
    }

    /// Profiles that somebody installed to decide settings of this Mac, from the report of macOS.
    public static func profiles(_ report: Data) -> [Finding] {
        guard let object = (try? JSONSerialization.jsonObject(with: report)) as? [String: Any],
            let groups = object["SPConfigurationProfileDataType"] as? [[String: Any]]
        else { return [] }
        return groups.flatMap { $0["_items"] as? [[String: Any]] ?? [] }.prefix(40).map { item in
            let name = item["_name"] as? String ?? "A profile"
            let maker = item["spconfigprofile_organization"] as? String
            let parts = (item["_items"] as? [[String: Any]] ?? []).compactMap { $0["_name"] as? String }
            var evidence = [maker.map { "Made by \($0)" } ?? "It does not say who made it"]
            if !parts.isEmpty { evidence.append("Decides " + Set(parts).sorted().prefix(6).joined(separator: ", ")) }
            return Finding(
                path: "Device Management", name: name, level: .notice, reason: "A profile decides settings of this Mac. Companies and schools use them.",
                source: .startup, harm: .setting, evidence: evidence)
        }
    }

    // MARK: Programs that are open

    /// Names that only macOS uses.
    private static let system: Set<String> = [
        "finder", "dock", "launchd", "kernel_task", "windowserver", "loginwindow", "systemuiserver", "softwareupdated", "mds", "mds_stores", "mdworker", "cfprefsd",
        "securityd", "trustd", "syspolicyd", "tccd", "xprotect", "xprotectservice", "controlcenter", "notificationcenter", "coreaudiod", "bluetoothd", "airportd",
        "opendirectoryd", "distnoted", "sysmond", "diskarbitrationd", "usernoted", "spotlight",
    ]

    /// - Parameters:
    ///   - words: what the program received, when macOS tells.
    ///   - gone: its file was deleted while it was open.
    public static func process(_ path: String, words: [String], maker: Resident.Maker, gone: Bool) -> Finding? {
        let name = (path as NSString).lastPathComponent
        var signs = [String]()
        var level: Finding.Level?
        var harm = Harm.running
        var title = name
        let signed: Bool
        switch maker {
        case .apple, .known: signed = true
        default: signed = false
        }
        if words.count > 1, let behavior = Habits.judge(words.joined(separator: " "), alone: false), behavior.level == .malware || !Residents.isWorkshop(path) {
            level = behavior.level
            title = behavior.name
            harm = behavior.harm
            signs += behavior.habits.map(\.text)
        }
        if maker != .apple, system.contains(name.lowercased()), !path.hasPrefix("/System/"), !path.hasPrefix("/usr/") {
            signs.append("Uses the name of a program of macOS")
            level = min(level ?? .suspicious, .suspicious)
        }
        if !signed, Residents.isPassing(path), !path.contains("/go-build") {
            signs.append("Works from a folder of temporary files")
            level = min(level ?? .suspicious, .suspicious)
        } else if !signed, Residents.isHidden(path) {
            signs.append("Works from a hidden place")
            level = min(level ?? .suspicious, .suspicious)
        }
        if gone, level != nil { signs.append("Its file was deleted while it was open") }
        if maker == .revoked {
            signs.append("Apple took the trust away from its maker")
            level = .malware
        }
        guard let level else { return nil }
        if maker == .nobody { signs.append("Nobody signed it") }
        return Finding(path: path, name: title, level: level, reason: signs[0] + ".", source: .startup, harm: harm, evidence: signs)
    }
}
