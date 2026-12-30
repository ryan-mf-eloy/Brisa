import AppKit
import BrisaCore
import Darwin
import Foundation
import Observation
import SystemConfiguration

/// Everything that opens, runs or decides alone on this Mac, with what deserves a look first. It only reads places that
/// macOS shows without a question, and says which ones it could not see.
@MainActor @Observable final class Startup {
    struct Snapshot: Sendable {
        var residents = [Resident]()
        /// About settings and open programs, which are not items of a list.
        var others = [Finding]()
        /// How many kinds of places were read, and the ones that macOS kept closed.
        var places = 0
        var closed = [String]()
        var programs = 0
    }
    private(set) var residents = [Resident]()
    private(set) var others = [Finding]()
    private(set) var closed = [String]()
    private(set) var places = 0
    /// Programs that were open and were looked at.
    private(set) var programs = 0
    private(set) var loaded = false
    private(set) var date: Date?
    private(set) var looked: Date?
    private(set) var trusted = 0
    let home: String
    let isolated: Bool

    init(home: String, isolated: Bool) {
        self.home = home
        self.isolated = isolated
    }

    var findings: [Finding] { Guardian.merge(residents.compactMap(\.finding), others) }

    /// - Parameters:
    ///   - quiet: nobody is in front of the Mac, so the tables of cron stay as they were read before: they belong to a part
    ///     of macOS that may ask.
    ///   - trusts: what the person already said is fine.
    func refresh(_ list: AppleList?, again: Bool = false, quiet: Bool = false, trusts: @escaping @Sendable (Finding) -> Bool) async {
        if !again, let date, Date().timeIntervalSince(date) < 60 { return }
        let (home, isolated) = (home, isolated)
        let known = quiet ? residents.filter { $0.kind == .timer } : []
        let (snapshot, trusted) = await Task.detached(priority: quiet ? .utility : .userInitiated) { () -> (Snapshot, Int) in
            var all = Self.read(home: home, isolated: isolated, list: list, quiet: quiet)
            all.residents += known
            var count = 0
            func keep(_ finding: Finding) -> Bool {
                if trusts(finding) { count += 1 } else { return true }
                return false
            }
            all.residents = all.residents.map { item in
                guard let finding = item.finding, !keep(finding) else { return item }
                return Resident(
                    kind: item.kind, name: item.name, place: item.place, program: item.program, maker: item.maker, script: item.script, off: item.off)
            }
            all.others = all.others.filter(keep)
            return (all, count)
        }.value
        residents = snapshot.residents
        others = snapshot.others
        var seen = Set<String>()
        closed = snapshot.closed.filter { seen.insert($0).inserted }
        places = snapshot.places
        programs = snapshot.programs
        self.trusted = trusted
        // The screen reads everything again after a quiet look.
        if !quiet { date = Date() }
        looked = Date()
        loaded = true
    }

    nonisolated static func folders(_ home: String, _ isolated: Bool) -> [String] {
        let own = home + "/Library/LaunchAgents"
        return isolated ? [own] : ["/Library/LaunchAgents", "/Library/LaunchDaemons", own]
    }

    // MARK: Reading

    /// Signatures already read, by file and date. The same programs are asked about many times.
    private final class Memory {
        let list: AppleList?
        private var known = [String: Tenant]()
        /// Programs that open alone and that only the administrator can read.
        private(set) var closed = [String]()
        init(_ list: AppleList?) { self.list = list }
        func look(_ path: String) -> Tenant {
            if let tenant = known[path] { return tenant }
            let tenant = read(path)
            known[path] = tenant
            return tenant
        }
        private func read(_ path: String) -> Tenant {
            var folder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &folder) else {
                var info = stat()
                guard stat(path, &info) != 0, errno == EACCES || errno == EPERM else { return Tenant(exists: false, maker: .gone) }
                // Inside a folder that is closed there is no way to know.
                closed.append(path)
                return Tenant(exists: true, maker: .unknown)
            }
            guard Darwin.access(path, R_OK) == 0 else {
                closed.append(path)
                return Tenant(exists: true, maker: .unknown)
            }
            var behavior: Behavior?
            var script = false
            if !folder.boolValue, let handle = FileHandle(forReadingAtPath: path) {
                defer { try? handle.close() }
                let head = (try? handle.read(upToCount: 4)) ?? Data()
                let kind = (path as NSString).pathExtension.lowercased()
                let compiled = head.starts(with: [0x46, 0x61, 0x73, 0x64])
                script = head.starts(with: [0x23, 0x21]) || compiled || ["sh", "py", "rb", "pl", "scpt", "js", "command", "zsh", "bash"].contains(kind)
                if script, let rest = try? handle.read(upToCount: 2_900_000) {
                    behavior = (head + rest).withUnsafeBytes { Habits.judge($0, alone: true) }
                }
            }
            if script { return Tenant(exists: true, maker: .nobody, script: true, behavior: behavior) }
            return Tenant(exists: true, maker: SignatureCheck.identity(path, list: list).maker)
        }
    }

    nonisolated static func read(home: String, isolated: Bool, list: AppleList?, quiet: Bool = false) -> Snapshot {
        var all = Snapshot()
        let memory = Memory(list)
        launchd(home, isolated, memory, &all)
        terminal(home, isolated, &all)
        names(home, isolated, &all)
        guard !isolated else {
            all.closed += memory.closed
            return all
        }
        background(memory, &all)
        timers(quiet, &all)
        boot(home, memory, &all)
        network(&all)
        policies(home, &all)
        running(memory, &all)
        all.closed += memory.closed
        return all
    }

    private nonisolated static func contents(_ folder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted()
    }
    /// The same, for the places where a closed door has to be told.
    private nonisolated static func contents(_ folder: String, _ all: inout Snapshot) -> [String] {
        if FileManager.default.fileExists(atPath: folder), Darwin.access(folder, R_OK) != 0 { all.closed.append(folder) }
        return contents(folder)
    }
    private nonisolated static func text(_ path: String, _ all: inout Snapshot) -> String? {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size]) as? Int, size > 0 else { return nil }
        guard size < 2_000_000, let data = FileManager.default.contents(atPath: path) else {
            all.closed.append(path)
            return nil
        }
        return String(decoding: data, as: UTF8.self)
    }

    private nonisolated static func launchd(_ home: String, _ isolated: Bool, _ memory: Memory, _ all: inout Snapshot) {
        for folder in folders(home, isolated) {
            all.places += 1
            for name in contents(folder, &all) where name.hasSuffix(".plist") {
                let path = folder + "/" + name
                guard let data = FileManager.default.contents(atPath: path) else {
                    // It may have left between the list and now.
                    guard FileManager.default.fileExists(atPath: path) else { continue }
                    all.closed.append(path)
                    all.residents.append(Residents.unread(path, closed: true))
                    continue
                }
                // An empty file opens nothing.
                guard !data.isEmpty else { continue }
                guard let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else {
                    all.closed.append(path)
                    all.residents.append(Residents.unread(path, closed: false))
                    continue
                }
                all.residents.append(Residents.launch(path, plist, look: memory.look))
            }
        }
    }

    private nonisolated static func terminal(_ home: String, _ isolated: Bool, _ all: inout Snapshot) {
        let own = [".zshrc", ".zprofile", ".zshenv", ".zlogin", ".zlogout", ".bashrc", ".bash_profile", ".bash_login", ".profile", ".bash_logout"]
        var files = own.map { home + "/" + $0 }
        if !isolated { files += ["/etc/zshrc", "/etc/zprofile", "/etc/zshenv", "/etc/zlogin", "/etc/bashrc", "/etc/profile"] }
        all.places += 1
        for path in files {
            guard let text = text(path, &all) else { continue }
            let item = Residents.script(path, text, kind: .shell)
            // Almost everybody has one. Only the odd ones are shown.
            if item.finding != nil { all.residents.append(item) }
        }
    }

    private nonisolated static func names(_ home: String, _ isolated: Bool, _ all: inout Snapshot) {
        let path = isolated ? home + "/hosts" : "/etc/hosts"
        all.places += 1
        if let text = text(path, &all) { all.others += Detours.hosts(text, place: path) }
    }

    // MARK: What macOS keeps

    /// The list behind Login Items, which Apple does not describe. The fields that Brisa does not know are ignored.
    @objc(BrisaItemRecord) private final class ItemRecord: NSObject, NSCoding {
        let name, identifier, program: String?
        let words: [String]
        let url: URL?
        let kind, state: Int
        init?(coder: NSCoder) {
            name = coder.decodeObject(forKey: "name") as? String
            identifier = coder.decodeObject(forKey: "identifier") as? String
            program = coder.decodeObject(forKey: "executablePath") as? String
            words = coder.decodeObject(forKey: "programArguments") as? [String] ?? []
            url = coder.decodeObject(forKey: "url") as? URL
            kind = coder.decodeInteger(forKey: "type")
            state = coder.decodeInteger(forKey: "disposition")
        }
        func encode(with coder: NSCoder) {}
    }
    @objc(BrisaItemStorage) private final class ItemStorage: NSObject, NSCoding {
        let items: [ItemRecord]
        init?(coder: NSCoder) {
            let users = coder.decodeObject(forKey: "itemsByUserIdentifier") as? [String: [ItemRecord]] ?? [:]
            items = users.sorted { $0.key < $1.key }.flatMap(\.value)
        }
        func encode(with coder: NSCoder) {}
    }
    @objc(BrisaUserSettings) private final class UserSettings: NSObject, NSCoding {
        init?(coder: NSCoder) {}
        func encode(with coder: NSCoder) {}
    }

    nonisolated static let loginItems = "the items that apps registered in Login Items"

    struct Registered: Sendable {
        let name, identifier, program: String?
        let words: [String]
        let url: URL?
        let kind, state: Int
    }

    /// `nil` when macOS keeps the list closed, or when it changed in a way that Brisa does not know.
    nonisolated static func registered() -> [Registered]? {
        let folder = "/private/var/db/com.apple.backgroundtaskmanagement"
        func number(_ name: String) -> Int { Int(name.filter(\.isNumber)) ?? 0 }
        let file = contents(folder).filter { $0.hasPrefix("BackgroundItems") && $0.hasSuffix(".btm") }.max { number($0) < number($1) }
        guard let file, let data = FileManager.default.contents(atPath: folder + "/" + file), let reader = try? NSKeyedUnarchiver(forReadingFrom: data) else {
            return nil
        }
        reader.requiresSecureCoding = false
        reader.decodingFailurePolicy = .setErrorAndReturn
        reader.setClass(ItemRecord.self, forClassName: "ItemRecord")
        reader.setClass(ItemStorage.self, forClassName: "Storage")
        reader.setClass(UserSettings.self, forClassName: "BTMUserSettings")
        let storage = reader.decodeObject(forKey: "store") as? ItemStorage
        reader.finishDecoding()
        return storage?.items.map {
            Registered(name: $0.name, identifier: $0.identifier, program: $0.program, words: $0.words, url: $0.url, kind: $0.kind, state: $0.state)
        }
    }

    private nonisolated static func background(_ memory: Memory, _ all: inout Snapshot) {
        guard let items = registered() else {
            all.closed.append(loginItems)
            return
        }
        all.places += 1
        var seen = Set(all.residents.map(\.place))
        for item in items {
            // 0x4 opens at login, 0x8 and 0x10 work in the background, and 0x10000 is a property list that was already read.
            let kind: Resident.Kind? = item.kind & 0x4 != 0 ? .login : item.kind & 0x10 != 0 ? .daemon : item.kind & 0x8 != 0 ? .agent : nil
            let id = item.identifier ?? ""
            guard let kind, item.kind & 0x10000 == 0, !id.contains("com.apple."), let name = item.name ?? item.identifier else { continue }
            var program = item.program
            if program == nil, let url = item.url, url.isFileURL { program = url.path }
            let place = item.url?.isFileURL == true ? item.url!.path : program ?? id
            guard seen.insert(place + name).inserted, !seen.contains(place) else { continue }
            all.residents.append(
                Residents.judge(kind: kind, name: name, place: place, program: program, words: item.words, off: item.state & 1 == 0, look: memory.look))
        }
    }

    private nonisolated static func timers(_ quiet: Bool, _ all: inout Snapshot) {
        all.places += 1
        if !quiet {
            // Without a table the tool ends with an error, and that is what most Macs have.
            let table = Command.wait("/usr/bin/crontab", ["-l"])
            if table.status == 0 { all.residents += Residents.table(table.out, place: "crontab") }
        }
        for folder in ["/etc/periodic/daily", "/etc/periodic/weekly", "/etc/periodic/monthly", "/usr/local/etc/periodic/daily"] {
            for name in contents(folder) where Int(name.prefix(3)) == nil || folder.hasPrefix("/usr/local") {
                if let text = text(folder + "/" + name, &all) { all.residents.append(Residents.script(folder + "/" + name, text, kind: .boot)) }
            }
        }
    }

    private nonisolated static func boot(_ home: String, _ memory: Memory, _ all: inout Snapshot) {
        all.places += 1
        for path in ["/etc/rc.local", "/etc/launchd.conf", "/etc/daily.local", "/etc/weekly.local", "/etc/monthly.local"] {
            if let text = text(path, &all) { all.residents.append(Residents.script(path, text, kind: .boot)) }
        }
        for name in contents("/Library/StartupItems") where !name.hasPrefix(".") {
            let path = "/Library/StartupItems/\(name)/\(name)"
            if let text = text(path, &all) { all.residents.append(Residents.script(path, text, kind: .boot)) }
        }
        let window = NSDictionary(contentsOfFile: "/Library/Preferences/com.apple.loginwindow.plist")
        for key in ["LoginHook", "LogoutHook"] {
            guard let program = window?[key] as? String else { continue }
            let item = Residents.judge(
                kind: .hook, name: (program as NSString).lastPathComponent, place: program, program: program, words: [program], look: memory.look)
            let finding = item.finding ?? Finding(
                path: program, name: item.name, level: .notice, reason: "An old way to run something when you log in.", source: .startup, harm: .startup,
                evidence: ["macOS runs it as the administrator"])
            all.residents.append(Resident(kind: .hook, name: item.name, place: program, program: program, maker: item.maker, script: item.script, finding: finding))
        }
        // Parts that other programs or macOS itself load.
        let inside: [(String, Bool)] = [
            ("/Library/Security/SecurityAgentPlugins", true), ("/Library/ScriptingAdditions", true), (home + "/Library/ScriptingAdditions", true),
            ("/Library/Input Methods", false), (home + "/Library/Input Methods", false), ("/Library/Spotlight", false), (home + "/Library/Spotlight", false),
            ("/Library/QuickLook", false), (home + "/Library/QuickLook", false), ("/Library/Screen Savers", false), (home + "/Library/Screen Savers", false),
            ("/Library/Audio/Plug-Ins/HAL", false), ("/Library/Internet Plug-Ins", false), ("/Library/Extensions", true),
        ]
        for (folder, deep) in inside {
            for name in contents(folder, &all) where !name.hasPrefix(".") && name.contains(".") {
                let path = folder + "/" + name
                let maker = memory.look(path).maker
                guard maker != .apple else { continue }
                var finding: Finding?
                if [.nobody, .changed, .revoked].contains(maker) {
                    finding = Finding(
                        path: path, name: name, level: maker == .revoked ? .malware : deep ? .suspicious : .notice, reason: "Works inside macOS, and nobody answers for it.",
                        source: .startup, harm: .startup, evidence: [maker == .nobody ? "Nobody signed it" : maker == .changed ? "It changed after it was signed" : "Apple took the trust away from its maker"])
                }
                all.residents.append(Resident(kind: .plugin, name: name, place: path, program: path, maker: maker, finding: finding))
            }
        }
        if let text = text(home + "/.ssh/authorized_keys", &all) {
            let keys = text.split(separator: "\n").filter { !$0.hasPrefix("#") && $0.contains(" ") }
            if !keys.isEmpty {
                all.others.append(
                    Finding(
                        path: home + "/.ssh/authorized_keys", name: keys.count == 1 ? "A key opens this Mac from outside" : "\(keys.count) keys open this Mac from outside",
                        level: .notice, reason: "Whoever has one enters by Remote Login, when it is on.", source: .startup, harm: .setting,
                        evidence: keys.prefix(6).map { "Key of " + ($0.split(separator: " ").last.map(String.init) ?? "nobody") }))
            }
        }
    }

    // MARK: Settings

    private nonisolated static func network(_ all: inout Snapshot) {
        all.places += 1
        if let settings = SCDynamicStoreCopyProxies(nil) as? [String: Any], let finding = Detours.proxy(settings) { all.others.append(finding) }
        guard let store = SCDynamicStoreCreate(nil, "Brisa" as CFString, nil, nil),
            let keys = SCDynamicStoreCopyKeyList(store, "Setup:/Network/Service/[^/]+/DNS" as CFString) as? [String]
        else { return }
        let servers = keys.flatMap { (SCDynamicStoreCopyValue(store, $0 as CFString) as? [String: Any])?["ServerAddresses"] as? [String] ?? [] }
        if let finding = Detours.resolvers(servers) { all.others.append(finding) }
    }

    private nonisolated static func policies(_ home: String, _ all: inout Snapshot) {
        all.places += 1
        let browsers = [
            ("com.google.Chrome", "Chrome"), ("com.microsoft.Edge", "Edge"), ("com.brave.Browser", "Brave"), ("org.chromium.Chromium", "Chromium"),
            ("com.vivaldi.Vivaldi", "Vivaldi"), ("com.operasoftware.Opera", "Opera"), ("company.thebrowser.Browser", "Arc"), ("org.mozilla.firefox", "Firefox"),
        ]
        let managed = "/Library/Managed Preferences"
        for (id, name) in browsers {
            for path in ["\(managed)/\(id).plist", "\(managed)/\((home as NSString).lastPathComponent)/\(id).plist", "/Library/Preferences/\(id).plist"] {
                guard let rules = NSDictionary(contentsOfFile: path) as? [String: Any], let finding = Detours.policy(name, rules, place: path) else { continue }
                all.others.append(finding)
                break
            }
        }
        let firefox = "/Applications/Firefox.app/Contents/Resources/distribution/policies.json"
        if let data = FileManager.default.contents(atPath: firefox), let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            let rules = object["policies"] as? [String: Any], let finding = Detours.policy("Firefox", rules, place: firefox)
        {
            all.others.append(finding)
        }
        let report = Command.wait("/usr/sbin/system_profiler", ["-json", "SPConfigurationProfileDataType"])
        if report.status == 0 { all.others += Detours.profiles(Data(report.out.utf8)) }
    }

    // MARK: Programs that are open

    private nonisolated static func running(_ memory: Memory, _ all: inout Snapshot) {
        all.places += 1
        var pids = [Int32](repeating: 0, count: 8192)
        let count = Int(br_pids(&pids, Int32(pids.count)))
        var name = [CChar](repeating: 0, count: 4096)
        var seen = Set<String>()
        let own = Bundle.main.bundleURL.path + "/"
        let readers = ["osascript", "bash", "sh", "zsh", "curl", "python3", "Python", "perl", "ruby"]
        for pid in pids.prefix(max(0, min(count, pids.count))) where pid > 1 && pid != getpid() {
            guard br_process_path(pid, &name, 4096) != 0 else { continue }
            let path = String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            guard !path.isEmpty, !path.hasPrefix(own) else { continue }
            all.programs += 1
            let words = readers.contains((path as NSString).lastPathComponent) ? arguments(pid) : []
            let system = ["/System/", "/usr/libexec/", "/usr/sbin/", "/usr/bin/", "/bin/", "/sbin/", "/Library/Apple/"].contains(where: path.hasPrefix)
            if system && words.count < 2 { continue }
            guard words.count > 1 || seen.insert(path).inserted else { continue }
            let gone = !FileManager.default.fileExists(atPath: path)
            let maker: Resident.Maker = system ? .apple : gone ? .unknown : memory.look(path).maker
            if let finding = Detours.process(path, words: words, maker: maker, gone: gone), !all.others.contains(where: { $0.id == finding.id }) {
                all.others.append(finding)
            }
        }
    }

    /// What a program of the person received when it was opened. macOS does not tell it for the ones of others.
    nonisolated static func arguments(_ pid: Int32) -> [String] {
        var request = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&request, 3, nil, &size, nil, 0) == 0, size > 4, size < 4_000_000 else { return [] }
        var data = [UInt8](repeating: 0, count: size)
        guard sysctl(&request, 3, &data, &size, nil, 0) == 0, size > 4 else { return [] }
        let count = data.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        // The number of words, the path of the program, zeros, and then each word with a zero after it.
        var index = 4
        while index < size, data[index] != 0 { index += 1 }
        while index < size, data[index] == 0 { index += 1 }
        var words = [String]()
        while index < size, words.count < min(count, 200) {
            let end = data[index..<size].firstIndex(of: 0) ?? size
            words.append(String(decoding: data[index..<end], as: UTF8.self))
            index = end + 1
        }
        return words
    }
}
