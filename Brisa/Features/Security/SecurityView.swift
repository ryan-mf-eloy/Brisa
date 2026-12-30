import BrisaCore
import SwiftUI

/// Checks one item from any screen.
struct CheckButton: View {
    @Environment(Guardian.self) private var guardian
    @Environment(Router.self) private var router
    let paths: [String]
    var body: some View {
        Button("Check for malware") {
            router.go(.security)
            guardian.check(paths)
        }.buttonStyle(LinkStyle()).disabled(guardian.busy).accessibilityIdentifier("check-item")
    }
}

/// Looks for malware in the whole Mac or in what the person chooses, watches what arrives, and says what was checked and
/// what was not.
struct SecurityView: View {
    @Environment(Guardian.self) private var guardian
    @Environment(Sentinel.self) private var sentinel
    @Environment(LibraryModel.self) private var library
    @Environment(Permissions.self) private var permissions
    @Environment(Router.self) private var router
    @AppStorage(Guardian.pace) private var pace = ScanPace.never.rawValue
    @State private var removing: Finding?
    @State private var dropping = false

    private var idle: Bool { !guardian.busy && guardian.finished == nil }

    var body: some View {
        @Bindable var router = router
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Security") {
                if idle {
                    Segmented(
                        label: "Security", options: [(.protection, "Protection"), (.startup, "Opens by itself"), (.quarantine, quarantine), (.history, "History")],
                        selection: $router.securityPane)
                } else if let library = guardian.library {
                    Chip("\(Fmt.count(library.count)) rules of Apple", symbol: "checkmark.shield", tint: Ink.mint)
                }
                InfoTip(limits)
            }
            if let problem = guardian.problem {
                Note(problem, symbol: "exclamationmark.triangle", tint: Ink.coral)
            }
            if let done = guardian.done { DoneNote(done: done) }
            if guardian.busy {
                progress.entrance()
            } else if guardian.finished != nil {
                result
            } else {
                switch router.securityPane {
                case .protection: start
                case .startup: StartupView { removing = $0 }
                case .quarantine: QuarantineView()
                case .history: ScanHistory()
                }
            }
        }
        .padding(.horizontal, 32).padding(.bottom, 24)
        .task {
            guardian.tidy()
            sentinel.review()
            await guardian.prepare()
            await guardian.readShields()
        }
        // The person may come back from System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task {
                guardian.tidy()
                sentinel.review()
                await guardian.readShields()
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !guardian.busy else { return false }
            guardian.check(urls.map(\.path))
            return true
        } isTargeted: { dropping = $0 }
        .overlay {
            RoundedRectangle(cornerRadius: 20).strokeBorder(Ink.pink, lineWidth: 2).padding(12).opacity(dropping ? 1 : 0)
        }
        .alert(
            "Move to the Trash?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { finding in
            Button("Cancel", role: .cancel) {}
            Button("Move to Trash", role: .destructive) { guardian.remove(finding) }
        } message: { finding in
            Text(
                Fmt.path(Guardian.target(finding), home: library.home) + "\n\nIt stays in the Trash until you empty it."
                    + (finding.path.contains("/Library/Launch") ? " Restart the Mac to end what it already opened." : ""))
        }
    }

    private var quarantine: String { guardian.kept.isEmpty ? "Quarantine" : "Quarantine \(guardian.kept.count)" }

    private var limits: String {
        var text = "Brisa compares files with what Apple keeps on this Mac about malware"
        if let library = guardian.library {
            text += library.version.map { ", version \($0)" } ?? ""
            text += ": \(Fmt.count(library.count)) rules, and makers that lost its trust"
            if library.left > 0 { text += ". \(library.left) old entries could not be used" }
        }
        text += ". Its own rules look for habits, as a false window that asks for your password. "
        text += "It opens archives, installers and disk images that you choose or keep in Downloads and on the Desktop. "
        text += guardian.clam == nil ? "With ClamAV installed, chosen items are checked by it too. " : "ClamAV also checks the items you choose. "
        return text + "Nothing leaves the Mac. Pictures, video and large documents are left out of a wide scan. A clean result means that nothing known was found, not that the Mac is proven safe."
    }

    // MARK: Before

    private var start: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !urgent.isEmpty { waiting.entrance() }
                LiveCard().entrance(1)
                HStack(spacing: 14) {
                    card("bolt", "Quick scan", "Apps and downloads", "quick") { guardian.quick() }.entrance(2)
                    card("internaldrive", "Full scan", "All your files", "full") { guardian.full(everything: permissions.disk == .on) }.entrance(3)
                    card("doc.viewfinder", "Choose…", "Or drop it here", "choose") { guardian.choose() }.entrance(4)
                }
                HStack(spacing: 14) {
                    if let last = guardian.last {
                        let found = last.found == 0 ? "nothing found" : "\(last.found) to look at"
                        Fact(
                            last.full ? "Last full scan" : "Last quick scan", "\(Fmt.date(last.date)), \(found)",
                            tint: last.found == 0 ? Ink.mint : Ink.gold)
                    } else {
                        Text("No scan yet").secondaryText()
                    }
                    if permissions.missing {
                        Button("Give more access") { router.permissions = true }.buttonStyle(LinkStyle())
                            .help("Without full access, macOS hides some folders from the scan")
                    }
                    Spacer(minLength: 0)
                    Text("Scan by itself").secondaryText()
                    PillMenu(label: "Scan by itself", title: pace) {
                        Picker("Scan by itself", selection: $pace) { ForEach(ScanPace.allCases) { Text($0.rawValue).tag($0.rawValue) } }.pickerStyle(.inline)
                    }.accessibilityIdentifier("scan-pace").help("A quick scan, without a sound. Brisa has to be open, even if only in the menu bar.")
                }.padding(.horizontal, 4).entrance(5).onChange(of: pace) { _, _ in UserDefaults.standard.set(Date(), forKey: Guardian.paceSince) }
                HStack(alignment: .top, spacing: 16) {
                    ArrivalsCard().entrance(6)
                    protections.entrance(7)
                }.fixedSize(horizontal: false, vertical: true)
            }
        }.scrollIndicators(.never)
    }

    /// What arrived with something wrong, and what opens alone and should not.
    private var urgent: [Guardian.Case] {
        let alone = guardian.startup.findings.filter { $0.level != .notice }
        return Guardian.cases(Guardian.merge(guardian.ledger.waiting, alone))
    }

    private var waiting: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Waiting for you").sectionTitle()
                Text(Fmt.count(urgent.count)).secondaryText(14).monospacedDigit()
            }.padding(.horizontal, 10).accessibilityElement(children: .combine).accessibilityIdentifier("security-waiting")
            CaseList(items: urgent, inset: true) { removing = $0 }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private func card(_ symbol: String, _ title: String, _ text: String, _ id: String, _ run: @escaping () -> Void) -> some View {
        ChoiceCard(symbol: symbol, title: title, text: text, active: false, choose: run)
            .accessibilityIdentifier("scan-malware-" + id)
    }

    /// The doors that macOS itself keeps. Brisa only reads them.
    private var protections: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Protections of macOS").sectionTitle()
                InfoTip(
                    "Gatekeeper checks new apps. System Integrity Protection keeps macOS from being changed. FileVault locks the disk with your password. The Firewall refuses connections that come from outside.")
                Spacer()
                Button("Change") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension") { NSWorkspace.shared.open(url) }
                }.buttonStyle(LinkStyle()).help("Privacy & Security")
            }.padding(.horizontal, 10).padding(.bottom, 4)
            ForEach(Shield.allCases) { cell($0) }
        }.padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).card()
    }

    private func cell(_ shield: Shield) -> some View {
        let on = guardian.shields[shield]
        let color: Color = on == nil ? Ink.muted : on == true ? Ink.mint : Ink.gold
        let word = on == nil ? "Unknown" : on == true ? "On" : "Off"
        return HStack(spacing: 10) {
            Image(systemName: shield.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(color).frame(width: 22)
            Text(shield == .integrity ? "System Integrity" : shield.rawValue).font(Face.text(13, .bold)).lineLimit(1)
            Spacer(minLength: 6)
            Text(word).font(Face.text(12, .medium)).foregroundStyle(color)
        }.padding(.horizontal, 10).frame(height: 34)
            .accessibilityElement(children: .ignore).accessibilityLabel(shield.rawValue).accessibilityValue(word)
            .accessibilityIdentifier("shield-\(shield)")
    }

    // MARK: While it runs

    private var progress: some View {
        let count = guardian.count
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            WindProgress(symbol: "shield.fill").frame(width: 320, height: 182)
            Figure(Fmt.count(count.seen), size: 54).padding(.top, 22)
            Text(guardian.stage).secondaryText(15)
            HStack(spacing: 22) {
                Fact("Read", Fmt.bytes(count.bytes))
                TimelineView(.periodic(from: guardian.started, by: 1)) { clock in
                    Fact(
                        "Time",
                        Duration.seconds(max(0, Int(clock.date.timeIntervalSince(guardian.started)))).formatted(.time(pattern: .minuteSecond)))
                }
                Fact("Found", Fmt.count(cases.count), tint: cases.isEmpty ? Ink.mint : cases[0].main.level.color)
            }.padding(.top, 18)
            Text(count.path.isEmpty ? " " : Fmt.path(count.path, home: library.home)).secondaryText(12).lineLimit(1)
                .truncationMode(.middle).frame(maxWidth: 440).padding(.top, 10)
            Button(guardian.stopping ? "Stopping…" : "Stop") { guardian.stop() }.buttonStyle(ActionStyle())
                .disabled(guardian.stopping).padding(.top, 24).accessibilityIdentifier("stop-malware")
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: After

    private var cases: [Guardian.Case] { Guardian.cases(guardian.findings) }

    private var title: String {
        let malware = cases.count { $0.main.level == .malware }
        if malware > 0 { return malware == 1 ? "1 threat found" : Fmt.count(malware) + " threats found" }
        if cases.contains(where: { $0.main.level == .suspicious }) { return "Worth a look" }
        if guardian.stopped { return "Scan stopped" }
        if guardian.settled > 0 { return "Taken care of" }
        if !cases.isEmpty { return "No threats" }
        return guardian.count.read + guardian.count.same == 0 ? "Not checked" : "Nothing found"
    }

    /// Only what was really checked, and what was not.
    private var clean: String {
        if guardian.stopped { return "What was checked until now looks clean." }
        if guardian.count.read + guardian.count.same == 0 { return "macOS did not let Brisa read it, or there are no files to read." }
        var parts = ["Nothing here matches the rules of Apple or the habits of malware."]
        if guardian.settled > 0 {
            parts = [guardian.settled == 1 ? "What was found is out of the way." : "All \(guardian.settled) that were found are out of the way.", "Nothing else matches the rules."]
        }
        if guardian.signed > 0 && guardian.untold == 0 {
            parts.append(guardian.signed == 1 ? "The app is signed." : "The \(Fmt.count(guardian.signed)) apps are signed.")
        } else if guardian.untold > 0 {
            parts.append("macOS could not tell who made \(guardian.untold == 1 ? "one app" : "\(guardian.untold) apps").")
        }
        if guardian.count.unread > 0 { parts.append("\(Fmt.items(guardian.count.unread)) could not be read.") }
        return parts.joined(separator: " ")
    }

    private var mark: some View {
        let worst = cases.first?.main.level
        return Group {
            if worst == .malware {
                DoneMark(color: Ink.coral, symbol: "exclamationmark")
            } else if worst == .suspicious {
                DoneMark(color: Ink.gold, symbol: "eye.fill")
            } else if guardian.stopped {
                DoneMark(color: Ink.gold, symbol: "stop.fill")
            } else if guardian.count.read + guardian.count.same == 0 {
                DoneMark(color: Ink.gold, symbol: "questionmark")
            } else {
                DoneMark()
            }
        }
    }

    private var result: some View {
        let count = guardian.count
        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 20) {
                mark
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Face.display(40)).minimumScaleFactor(0.7).accessibilityIdentifier("security-title")
                    Text(place).secondaryText(14).truncationMode(.middle)
                }.layoutPriority(1)
                Spacer(minLength: 8)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 22) { facts(count, all: true) }
                    HStack(spacing: 16) { facts(count, all: false) }
                }
            }.lineLimit(1).padding(.top, 6)
            if guardian.partial {
                HStack(spacing: 10) {
                    Note(
                        guardian.mode == .quick
                            ? "Downloads and the Desktop were left out. macOS opens them to Brisa only after you allow it."
                            : "Mail, Messages, Photos and data of other apps were left out. macOS only shows them with full access.", symbol: "hand.raised",
                        tint: Ink.gold)
                    Button("Give more access") { router.permissions = true }.buttonStyle(LinkStyle())
                }
            }
            if cases.isEmpty {
                let nothing = guardian.count.read + guardian.count.same == 0
                EmptyPane(
                    symbol: guardian.stopped ? "stop.circle" : nothing ? "questionmark.circle" : "checkmark.shield",
                    title: guardian.stopped ? "It did not finish" : nothing ? "Nothing was read" : guardian.settled > 0 ? "Nothing left to decide" : "No known malware",
                    text: clean, tint: guardian.stopped || nothing ? Ink.gold : Ink.mint)
            } else {
                ScrollView { CaseList(items: cases) { removing = $0 } }.scrollIndicators(.never)
            }
            HStack(spacing: 10) {
                if count.same > 0 && guardian.mode == .full {
                    Button("Read everything again") { guardian.full(everything: permissions.disk == .on, again: true) }.buttonStyle(ActionStyle(quiet: true))
                        .help("Files that did not change since the last scan were not read again")
                }
                if guardian.trusted > 0 { Text(guardian.trusted == 1 ? "1 that you trust is not here" : "\(guardian.trusted) that you trust are not here").secondaryText(12) }
                Spacer()
                Button("Done") { guardian.reset() }.buttonStyle(ActionStyle(primary: true))
                    .accessibilityIdentifier("security-done")
            }
        }
    }

    @ViewBuilder private func facts(_ count: ScanCount, all: Bool) -> some View {
        Fact("Files", Fmt.count(count.seen))
        if all { Fact("Read", Fmt.bytes(count.bytes)) }
        if count.same > 0 { Fact("Unchanged", Fmt.count(count.same)).help("The same as when they were checked before, with the same rules") }
        if count.passed > 0 && all {
            Fact("Left out", Fmt.count(count.passed)).help("Pictures, video and large documents, which never run. Choose one by hand to read it too.")
        }
        if guardian.opened > 0 && all { Fact("Opened", Fmt.count(guardian.opened)) }
        if count.unread > 0 { ClosedFact(count: count, home: guardian.home) }
        if guardian.usedClam { Fact("With", "ClamAV", tint: Ink.sky) }
    }

    private var place: String {
        switch guardian.mode {
        case .quick: "Quick scan"
        case .full: "Full scan"
        case .chosen: chosen
        }
    }

    private var chosen: String {
        guard let first = guardian.targets.first else { return "" }
        let name = (first as NSString).lastPathComponent
        return guardian.targets.count > 1 ? "\(name) and \(guardian.targets.count - 1) more" : name
    }
}

extension Shield {
    var symbol: String {
        switch self {
        case .gatekeeper: "checkmark.shield"
        case .integrity: "lock.shield"
        case .vault: "externaldrive.badge.checkmark"
        case .firewall: "flame"
        }
    }
}
