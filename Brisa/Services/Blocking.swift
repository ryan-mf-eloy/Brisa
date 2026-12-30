import AppKit
import BrisaCore
import Observation

/// The list of blocked sites and addresses, and the truth about it: each change is applied at once, with the password of
/// the administrator, and then tried. What the screen says comes from that test, never from the wish.
@MainActor @Observable final class Blocker {
    private let plan: BlockPlan
    @ObservationIgnored private let probe: any BlockProbing
    @ObservationIgnored private let store: UserDefaults?
    private(set) var current = BlockList()
    /// Nil until the list was tried for the first time.
    private(set) var report: BlockReport?
    private(set) var checked: Date?
    /// Entries that wait for the password to change.
    private(set) var moving = Set<String>()
    private(set) var busy = false
    private(set) var problem: String?
    /// The list is empty, but macOS still has a part of the last one. The item of the system tries again by itself.
    private(set) var unfinished = false
    /// The screen shows facts invented by a test.
    private(set) var invented = false
    /// Filled by another screen, for the person to confirm.
    var draft = ""

    /// Called when a list that worked stops working.
    @ObservationIgnored var alarm: ((_ title: String, _ text: String) -> Void)?
    /// Hidden connections of Safari with a site, from before it was blocked.
    @ObservationIgnored private var held = Set<Flow>()
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var watch: Task<Void, Never>?
    private static let since = "blockSince"
    private static let worked = "blockWorked"
    private static let refused = "Nothing changed. The password was not given."

    init(plan: BlockPlan = .system, probe: (any BlockProbing)? = nil, store: UserDefaults? = .standard) {
        self.plan = plan
        self.probe = probe ?? (plan.live ? BlockProbe() : BlockFileProbe())
        self.store = store
        refresh()
    }

    /// Reads the list again. It costs nothing and asks nothing.
    func refresh() {
        guard !busy else { return }
        let now = plan.current()
        if now != current { current = now }
        if current.isEmpty && report != nil { report = nil }
        let left = plan.isUnfinished()
        if left != unfinished { unfinished = left }
    }

    // MARK: Changes

    /// - Parameter needed: addresses the connection uses now, which may not be blocked.
    /// - Returns: whether everything in the text is blocked now.
    @discardableResult
    func block(_ text: String, for span: BlockSpan = .always, needed: [String] = []) async -> Bool {
        let parts = BlockList.parts(text)
        guard !busy && !parts.isEmpty else { return false }
        var list = plan.current()
        var new = Set<String>()
        for part in parts {
            do {
                new.insert(try list.add(part, until: span.end(from: Date()), needed: needed))
            } catch {
                let reason = (error as? BlockList.Problem)?.text ?? "Brisa did not understand it."
                problem = parts.count == 1 ? reason : part + ": " + reason
                return false
            }
        }
        return await change(to: list, moving: new, closing: true)
    }

    func unblock(_ entries: [String]) async {
        guard !busy else { return }
        var list = plan.current()
        entries.forEach { list.remove($0) }
        await change(to: list, moving: Set(entries), closing: false)
    }

    /// Writes the same list again, with everything this version knows. With an empty one, it takes out what stayed.
    func repair() async {
        guard !busy else { return }
        let list = plan.current()
        await change(to: list, moving: Set(list.entries), closing: !list.isEmpty)
    }

    @discardableResult
    private func change(to list: BlockList, moving entries: Set<String>, closing: Bool) async -> Bool {
        busy = true
        moving = entries
        problem = nil
        // Where the sites are now. After the change, macOS no longer tells.
        let places = closing ? await probe.places(list.sites.filter(entries.contains)) : []
        let hidden = places.isEmpty ? [] : Set(await probe.flows().filter { $0.isHidden(near: places) })
        let failure = await run(plan.script(list, near: places))
        busy = false
        moving = []
        problem = failure
        refresh()
        guard failure != Self.refused else { return false }
        guard current == list.at(Date()) else {
            if problem == nil { problem = "macOS did not accept the change. Try again." }
            await check()
            return false
        }
        if closing {
            held.formUnion(hidden)
            store?.set(Date(), forKey: Self.since)
        }
        await check()
        return true
    }

    private func run(_ script: String) async -> String? {
        let answer: Command.Answer
        if plan.live {
            let reason = "Brisa needs your password to change what this Mac blocks."
            answer = await Command.run("/usr/bin/osascript", Administrator.lines + [script, reason])
        } else {
            answer = await Command.run("/bin/sh", ["-c", script])
        }
        guard answer.status != 0 else { return nil }
        if answer.error.contains("-128") { return Self.refused }
        return Self.reason(answer.error)
    }

    /// The last line that the script wrote, without what macOS puts around it.
    nonisolated static func reason(_ error: String) -> String {
        var line = Substring(error.split(whereSeparator: \.isNewline).last ?? "")
        if let cut = line.range(of: "execution error: ") { line = line[cut.upperBound...] }
        if let cut = line.range(of: " \\(-?[0-9]+\\)$", options: .regularExpression) { line = line[..<cut.lowerBound] }
        return line.isEmpty ? "macOS did not accept the change. Try again." : String(line.prefix(200))
    }

    // MARK: The truth

    /// Tries each entry on this Mac.
    func check() async {
        refresh()
        guard !busy, !current.isEmpty else { return }
        turn += 1
        let mine = turn
        let list = current
        var facts = await probe.facts(list, plan)
        facts.old = facts.old || plan.isOld
        facts.open += await before(facts)
        // Another change or another test started in the meantime. Its answer is the one that counts.
        guard mine == turn, !busy, list == current else { return }
        invented = (probe as? BlockFileProbe)?.invented ?? false
        let new = BlockReport(list, facts)
        if new != report { report = new }
        checked = Date()
        if new.holds { store?.set(list.entries.joined(separator: " "), forKey: Self.worked) }
    }

    /// Browsers that were open before the last change and may go on with what they had.
    private func before(_ facts: BlockFacts) async -> [Browser] {
        guard plan.live, !current.sites.isEmpty, let since = store?.object(forKey: Self.since) as? Date else { return [] }
        if !held.isEmpty { held.formIntersection(await probe.flows()) }
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications.compactMap { app -> Browser? in
            guard let id = app.bundleIdentifier, Self.browsers.contains(id), (app.launchDate ?? .distantPast) < since,
                seen.insert(id).inserted
            else { return nil }
            let browser = Browser(id: id, name: app.localizedName ?? "A browser")
            // The others ask the automatic file before each request, so what was open is already closed.
            return (browser.isApple ? !held.isEmpty : facts.automatic == .missing) ? browser : nil
        }
    }
    private static let browsers: Set<String> = [
        "com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.kagi.kagimacOS", "com.duckduckgo.macos.browser",
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary", "org.chromium.Chromium", "com.microsoft.edgemac",
        "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "com.brave.Browser", "company.thebrowser.Browser",
        "company.thebrowser.dia", "com.operasoftware.Opera", "com.operasoftware.OperaGX", "com.vivaldi.Vivaldi", "app.zen-browser.zen",
        "com.openai.atlas", "ai.perplexity.comet",
    ]

    /// Asks each one to quit, as in its menu, and opens it again. Only from a click.
    func reopen(_ browsers: [Browser]) async {
        problem = nil
        for browser in browsers {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: browser.id) {
                guard let place = app.bundleURL else { continue }
                app.terminate()
                for _ in 0..<60 where !app.isTerminated { try? await Task.sleep(for: .milliseconds(250)) }
                guard app.isTerminated else {
                    problem = "\(browser.name) is still open. It may be waiting for an answer in one of its windows."
                    continue
                }
                let settings = NSWorkspace.OpenConfiguration()
                settings.activates = false
                _ = try? await NSWorkspace.shared.openApplication(at: place, configuration: settings)
            }
        }
        await check()
    }

    // MARK: Without anyone looking

    /// Called once, when the app opens. The first look comes after what a restart of the Mac puts back.
    func start() {
        guard plan.live, watch == nil else { return }
        watch = Task { [weak self] in
            try? await Task.sleep(for: .seconds(25))
            while !Task.isCancelled {
                await self?.patrol()
                try? await Task.sleep(for: .seconds(1800))
            }
        }
    }

    /// Only a list that worked can stop working, and only what two tests in a row say deserves an alarm.
    func patrol(pause: Duration = .seconds(20)) async {
        func broken() async -> [String] {
            let last = store?.string(forKey: Self.worked)
            await check()
            guard let report, last == current.entries.joined(separator: " ") else { return [] }
            return current.entries.filter { report.states[$0] == .open }
        }
        guard await !broken().isEmpty else { return }
        try? await Task.sleep(for: pause)
        let open = await broken()
        guard !open.isEmpty else { return }
        store?.removeObject(forKey: Self.worked)
        alarm?(
            open.count == 1 ? "\(open[0]) opens again" : "\(open.count) blocked entries open again",
            "The block worked and something changed it. In Brisa, open Network and then Block to close it.")
    }
}
