import Foundation

/// Something that opens, runs or acts on this Mac without anybody asking at that moment.
public struct Resident: Sendable, Identifiable, Equatable {
    public enum Kind: String, Sendable, CaseIterable {
        case agent, daemon, login, timer, shell, boot, plugin, hook
        public var title: String {
            switch self {
            case .agent: "Opens with your session"
            case .daemon: "Opens with the Mac"
            case .login: "Login item"
            case .timer: "Runs at set times"
            case .shell: "Runs with the Terminal"
            case .boot: "Runs with the Mac"
            case .plugin: "Works inside macOS"
            case .hook: "Runs when you log in"
            }
        }
    }
    /// Who answers for a program.
    public enum Maker: Sendable, Equatable {
        case apple
        case known(String)
        /// Without a signature, or with one that names nobody.
        case nobody
        case changed, revoked
        case gone, unknown
    }
    public let kind: Kind
    public let name: String
    /// The file that declares it, which is what can be taken away.
    public let place: String
    public let program: String?
    public let maker: Maker
    /// It is a text that another program runs.
    public let script: Bool
    public let off: Bool
    public let finding: Finding?
    public var id: String { kind.rawValue + "\u{0}" + place + "\u{0}" + name }

    public init(
        kind: Kind, name: String, place: String, program: String? = nil, maker: Maker = .unknown, script: Bool = false, off: Bool = false,
        finding: Finding? = nil
    ) {
        self.kind = kind
        self.name = name
        self.place = place
        self.program = program
        self.maker = maker
        self.script = script
        self.off = off
        self.finding = finding
    }
}

/// What the program of an item is, as read from the disk.
public struct Tenant: Sendable {
    public let exists: Bool
    public let maker: Resident.Maker
    public let script: Bool
    /// What its text does, when it is a script.
    public let behavior: Behavior?
    public init(exists: Bool, maker: Resident.Maker, script: Bool = false, behavior: Behavior? = nil) {
        self.exists = exists
        self.maker = maker
        self.script = script
        self.behavior = behavior
    }
}

/// Decides what deserves a look among everything that opens alone. One odd thing is common on the Mac of a person who
/// writes programs, so an item is only suspicious for what honest ones do not do.
public enum Residents {
    // MARK: Places

    private static let passing = ["/tmp/", "/private/tmp/", "/var/tmp/", "/private/var/tmp/", "/var/folders/", "/private/var/folders/", "/dev/shm/"]
    /// Folders that programs made for programmers use, with a dot in the name. They are not a hiding place.
    private static let workshops: Set<String> = [
        ".local", ".cargo", ".rustup", ".config", ".nvm", ".npm", ".npm-global", ".volta", ".bun", ".deno", ".rbenv", ".rvm", ".pyenv", ".asdf",
        ".sdkman", ".jenv", ".goenv", ".nodenv", ".fnm", ".docker", ".orbstack", ".colima", ".lima", ".rd", ".ollama", ".lmstudio", ".vscode",
        ".cursor", ".windsurf", ".gradle", ".m2", ".dotnet", ".krew", ".nix-profile", ".nix-defexpr", ".pixi", ".conda", ".mise", ".proto", ".foundry",
        ".composer", ".gem", ".pub-cache", ".platformio", ".espressif", ".claude", ".codex", ".gemini", ".oh-my-zsh", ".tmux", ".vim", ".emacs.d",
        ".dotfiles", ".venv", ".virtualenvs", ".git", ".build", ".jetbrains", ".yarn", ".azure", ".aws", ".fly", ".tailscale", ".syncthing",
    ]
    private static let shops = ["/opt/homebrew/", "/usr/local/", "/opt/local/", "/nix/", "/opt/pkg/"]

    public static func isPassing(_ path: String) -> Bool { passing.contains(where: path.hasPrefix) && !path.contains("/AppTranslocation/") }

    /// A name with a dot in front is not shown by the Finder.
    public static func isHidden(_ path: String) -> Bool {
        let parts = path.split(separator: "/").map(String.init)
        guard let odd = parts.firstIndex(where: { $0.hasPrefix(".") && $0.count > 1 }) else { return false }
        return odd == parts.count - 1 || !workshops.contains(parts[odd].lowercased())
    }

    /// Where tools of programmers live. Many of them come without a signature.
    public static func isWorkshop(_ path: String) -> Bool {
        if shops.contains(where: path.hasPrefix) { return true }
        let parts = path.split(separator: "/").map { $0.lowercased() }
        let rooms: Set<String> = [
            "node_modules", "deriveddata", "developer", "cellar", "miniconda3", "anaconda3", "miniforge3", "mambaforge", "go", "venv", "target", "sdk",
        ]
        return parts.contains { workshops.contains($0) || rooms.contains($0) }
    }

    // MARK: launchd

    private static let runners: Set<String> = [
        "sh", "bash", "zsh", "ksh", "dash", "csh", "tcsh", "osascript", "python", "python3", "perl", "ruby", "node", "curl", "env", "php", "caffeinate", "nohup", "java", "deno", "bun", "swift", "tclsh", "expect",
    ]

    /// A program that only runs what others write, as `python3.12`. It is not to blame for what it reads.
    public static func isRunner(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        return runners.contains(name)
            || ["python", "ruby", "perl", "php", "node"].contains { name.hasPrefix($0) && name.dropFirst($0.count).allSatisfy { $0.isNumber || $0 == "." || $0 == "-" } }
    }

    /// An item of LaunchAgents or LaunchDaemons, or one that an app registered with macOS.
    /// - Parameters:
    ///   - words: the program and what it receives, in order.
    ///   - look: reads what a program is. Called only for paths of the disk.
    public static func judge(
        kind: Resident.Kind, name: String, place: String, program: String?, words: [String], environment: [String: String] = [:], off: Bool = false,
        look: (String) -> Tenant
    ) -> Resident {
        let first = program ?? words.first
        // `/bin/sh /Users/me/x.sh`: what matters is the script.
        let runner = first.map { ($0 as NSString).lastPathComponent.lowercased() } ?? ""
        let isRunner = first.map(isRunner) ?? false
        let target = isRunner ? words.dropFirst().first { $0.hasPrefix("/") && !$0.contains(" ") } ?? first : first
        let tenant = target.flatMap { $0.hasPrefix("/") ? look($0) : nil }
        var signs = [String]()
        var weight = 0
        var harm = Harm.startup
        var title: String?
        var certain = false
        func add(_ text: String, _ value: Int) {
            signs.append(text)
            weight += value
        }
        func add(_ behavior: Behavior) {
            title = title ?? behavior.name
            harm = behavior.harm
            certain = certain || behavior.level == .malware
            // What it does says more than where it lives.
            signs = behavior.habits.map(\.text) + signs
            weight += behavior.level == .malware ? 6 : 3
        }
        let signed: Bool =
            switch tenant?.maker {
            case .apple, .known: true
            default: false
            }
        if let target, target.hasPrefix("/") {
            if isPassing(target) { add("Lives in a folder of temporary files", signed ? 1 : 3) }
            if isHidden(target) { add("Lives in a hidden place", signed ? 1 : 3) }
            if target.hasPrefix("/Users/Shared/") && !signed { add("Lives in the folder that every account shares", 2) }
        }
        if let tenant, tenant.exists {
            switch tenant.maker {
            case .nobody where !tenant.script && !isRunner && target.map(isWorkshop) != true: add("Nobody signed its program", 3)
            case .changed: add("Its program changed after it was signed", 3)
            case .revoked:
                add("Apple took the trust away from its maker", 6)
                certain = true
            default: break
            }
            if let behavior = tenant.behavior { add(behavior) }
        }
        if words.count > 1, isRunner || words.contains("-c") || words.contains("-e"),
            let behavior = Habits.judge(words.joined(separator: " "), alone: true)
        {
            add(behavior)
        }
        if runner == "curl" { add("Downloads something every time it opens", 3) }
        // A name of Apple on something that is not from Apple.
        if name.lowercased().hasPrefix("com.apple."), !place.hasPrefix("/System/"), let tenant, tenant.exists, tenant.maker != .apple {
            add("Uses the name of Apple, and is not from Apple", 3)
        }
        if environment.keys.contains(where: { $0.hasPrefix("DYLD_INSERT") }) { add("Puts its own code inside other programs", 3) }
        var level: Finding.Level?
        // Three odd things at once are not a coincidence.
        if certain || weight >= 9 { level = .malware } else if weight >= 3 { level = .suspicious } else if weight > 0 { level = .notice }
        var maker = tenant?.maker ?? .unknown
        if level == nil, let tenant, !tenant.exists {
            level = .notice
            maker = .gone
            signs = ["Its program is no longer on this Mac"]
            harm = .leftover
        }
        if tenant?.exists == false { maker = .gone }
        let finding = level.map { level -> Finding in
            let reason = signs.isEmpty ? "Opens by itself." : signs[0] + ", and opens by itself."
            return Finding(
                path: place, name: title ?? name, level: level, reason: maker == .gone && weight == 0 ? "What is left of a program that is gone." : reason,
                source: .startup, harm: harm, evidence: signs + (target.map { ["Opens \($0)"] } ?? []))
        }
        return Resident(kind: kind, name: name, place: place, program: target, maker: maker, script: tenant?.script == true || isRunner, off: off, finding: finding)
    }

    /// An item of launchd, from its property list.
    public static func launch(_ path: String, _ plist: [String: Any], look: (String) -> Tenant) -> Resident {
        let words = (plist["ProgramArguments"] as? [Any])?.compactMap { $0 as? String } ?? []
        let program = plist["Program"] as? String
        let file = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let environment = (plist["EnvironmentVariables"] as? [String: Any])?.mapValues { "\($0)" } ?? [:]
        return judge(
            kind: path.contains("/LaunchDaemons/") ? .daemon : .agent, name: plist["Label"] as? String ?? file, place: path, program: program,
            words: words, environment: environment, off: plist["Disabled"] as? Bool == true, look: look)
    }

    /// An item that Brisa cannot read. macOS reads it all the same, so it may never pass for a good one.
    /// - Parameter closed: macOS or the administrator keeps it closed. Otherwise it opened, and is not a list that Brisa knows.
    public static func unread(_ path: String, closed: Bool) -> Resident {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let text = closed ? "Only the administrator can read it, and macOS opens it all the same" : "It is not written as macOS asks, so Brisa could not read it"
        return Resident(
            kind: path.contains("/LaunchDaemons/") ? .daemon : .agent, name: name, place: path,
            finding: Finding(
                path: path, name: name, level: closed ? .suspicious : .notice, reason: "Brisa could not read what it opens.", source: .startup, harm: .startup,
                evidence: [text, "Nobody knows what it opens"]))
    }

    // MARK: Texts that run alone

    /// The lines of a table of cron.
    public static func table(_ text: String, place: String) -> [Resident] {
        text.split(whereSeparator: \.isNewline).prefix(500).compactMap { line in
            let line = line.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { return nil }
            let first = line.prefix { !$0.isWhitespace }
            // `NAME=value` sets something for the lines below.
            guard !first.contains("=") else { return nil }
            let parts = line.split(maxSplits: line.hasPrefix("@") ? 1 : 5, whereSeparator: \.isWhitespace)
            guard parts.count == (line.hasPrefix("@") ? 2 : 6), let command = parts.last.map(String.init) else { return nil }
            var finding = Habits.judge(command, alone: true).map { Self.finding($0, place, "Runs at set times.") }
            let word = String(command.prefix { !$0.isWhitespace })
            if finding == nil, word.hasPrefix("/"), isPassing(word) || isHidden(word) {
                finding = Finding(
                    path: place, name: (word as NSString).lastPathComponent, level: .suspicious, reason: "Runs at set times, from a place where programs do not live.",
                    source: .startup, harm: .startup, evidence: ["Runs \(command.prefix(200))", isPassing(word) ? "Lives in a folder of temporary files" : "Lives in a hidden place"])
            }
            return Resident(kind: .timer, name: String(command.prefix(200)), place: place, program: word.hasPrefix("/") ? word : nil, script: true, finding: finding)
        }
    }

    /// A file that runs alone: the settings of the Terminal, or a script that macOS runs with the Mac.
    public static func script(_ path: String, _ text: String, kind: Resident.Kind) -> Resident {
        var lines = text
        if kind == .shell {
            // Short names that the person writes only when they want.
            lines = text.split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.drop { $0 == " " }.hasPrefix("alias ") }.joined(separator: "\n")
        }
        var finding = Habits.judge(lines, alone: true).map { Self.finding($0, path, kind.title + ".") }
        let bare = String(decoding: Habits.bare(Array(lines.utf8)), as: UTF8.self)
        func odd(_ name: String, _ text: String) -> Finding {
            Finding(path: path, name: name, level: .suspicious, reason: text + ".", source: .startup, harm: .startup, evidence: [text, kind.title])
        }
        // A false `sudo` that keeps the password.
        if finding == nil, bare.contains("sudo()") || bare.contains("sudo ()") || bare.contains("function sudo"), bare.contains("read -s") || bare.contains("read -rs") {
            finding = odd("A false sudo", "Takes the place of the command that asks for your password")
        }
        if finding == nil, bare.contains("dyld_insert_libraries=") { finding = odd("Code inside other programs", "Puts its own code inside other programs") }
        if finding == nil, kind == .boot {
            finding = Finding(
                path: path, name: (path as NSString).lastPathComponent, level: .notice, reason: "An old way to run something with the Mac.", source: .startup,
                harm: .startup, evidence: ["macOS itself does not have this file"])
        }
        return Resident(kind: kind, name: (path as NSString).lastPathComponent, place: path, script: true, finding: finding)
    }

    private static func finding(_ behavior: Behavior, _ place: String, _ how: String) -> Finding {
        Finding(
            path: place, name: behavior.name, level: behavior.level, reason: (behavior.habits.first.map { $0.text + ". " } ?? "") + how, source: .startup,
            harm: behavior.harm, evidence: behavior.habits.map(\.text))
    }
}
