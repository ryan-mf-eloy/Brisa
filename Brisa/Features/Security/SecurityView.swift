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

/// Looks for malware in the whole Mac or in what the person chooses, and says what was checked and what was not.
struct SecurityView: View {
    @Environment(Guardian.self) private var guardian
    @Environment(LibraryModel.self) private var library
    @Environment(Permissions.self) private var permissions
    @Environment(Router.self) private var router
    @State private var removing: Finding?
    @State private var dropping = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Security") {
                if let library = guardian.library {
                    Chip("\(Fmt.count(library.rules.count)) rules of Apple", symbol: "checkmark.shield", tint: Ink.mint)
                }
                InfoTip(limits)
            }
            if let problem = guardian.problem {
                Note(problem, symbol: "exclamationmark.triangle", tint: Ink.coral)
            }
            if guardian.busy {
                progress.entrance()
            } else if guardian.finished != nil {
                result
            } else {
                start
            }
        }
        .padding(.horizontal, 32).padding(.bottom, 24)
        .task {
            await guardian.prepare()
            await guardian.readShields()
        }
        // The person may come back from System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await guardian.readShields() }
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

    private var limits: String {
        var text = "Brisa compares files with the malware rules that Apple keeps on this Mac"
        if let library = guardian.library {
            text += library.version.map { ", version \($0)" } ?? ""
            if library.rules.skipped > 0 { text += ". \(library.rules.skipped) of them could not be used" }
        }
        text += ". It opens archives, installers and disk images that you choose or keep in Downloads and on the Desktop, looks at who signed each app and at what opens by itself. "
        text += guardian.clam == nil ? "With ClamAV installed, chosen items are checked by it too. " : "ClamAV also checks the items you choose. "
        return text + "Nothing leaves the Mac. Pictures, video and large documents are left out of a wide scan. A clean result means that nothing known was found, not that the Mac is proven safe."
    }

    // MARK: Before

    private var start: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    card("bolt", "Quick scan", "Apps, downloads and startup", "quick") { guardian.quick() }.entrance()
                    card("internaldrive", "Full scan", "All your files and apps", "full") { guardian.full(everything: permissions.disk == .on) }.entrance(1)
                    card("doc.viewfinder", "Choose…", "An app, a folder or a file", "choose") { guardian.choose() }.entrance(2)
                }
                HStack(spacing: 18) {
                    if let last = guardian.last {
                        let found = last.found == 0 ? "nothing found" : "\(last.found) to look at"
                        Fact(
                            last.full ? "Last full scan" : "Last quick scan", "\(Fmt.date(last.date)), \(found)",
                            tint: last.found == 0 ? Ink.mint : Ink.gold)
                    } else {
                        Text("You can also drop items here").secondaryText()
                    }
                    Spacer(minLength: 0)
                    if permissions.missing {
                        Button("Give more access") { router.permissions = true }.buttonStyle(LinkStyle())
                            .help("Without full access, macOS hides some folders from the scan")
                    }
                }.padding(.horizontal, 4).frame(height: 24).entrance(3)
                protections.entrance(4)
                opening.entrance(5)
            }
        }.scrollIndicators(.never)
    }

    private func card(_ symbol: String, _ title: String, _ text: String, _ id: String, _ run: @escaping () -> Void) -> some View {
        ChoiceCard(symbol: symbol, title: title, text: text, active: false, choose: run)
            .accessibilityIdentifier("scan-malware-" + id)
    }

    /// The doors that macOS itself keeps. Brisa only reads them.
    private var protections: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("Protections of macOS").sectionTitle()
                InfoTip(
                    "Gatekeeper checks new apps. System Integrity Protection keeps macOS from being changed. FileVault locks the disk with your password. The Firewall refuses connections that come from outside.")
                Spacer()
                Button("Privacy & Security") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension") { NSWorkspace.shared.open(url) }
                }.buttonStyle(LinkStyle())
            }.padding(.horizontal, 10)
            HStack(spacing: 10) { ForEach(Shield.allCases) { shield in cell(shield) } }
        }.padding(14).card()
    }

    private func cell(_ shield: Shield) -> some View {
        let on = guardian.shields[shield]
        let color: Color = on == nil ? Ink.muted : on == true ? Ink.mint : Ink.gold
        let word = on == nil ? "Unknown" : on == true ? "On" : "Off"
        return HStack(spacing: 10) {
            Image(systemName: shield.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(color)
                .frame(width: 34, height: 34).background(Ink.track, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(shield == .integrity ? "System Integrity" : shield.rawValue).font(Face.text(13, .bold)).lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(word).font(Face.text(12)).foregroundStyle(color)
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 10).frame(maxWidth: .infinity).frame(height: 52)
            .accessibilityElement(children: .ignore).accessibilityLabel(shield.rawValue).accessibilityValue(word)
            .accessibilityIdentifier("shield-\(shield)")
    }

    /// Where unwanted programs like to live. Seeing the list already helps.
    private var opening: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Opens by itself").sectionTitle()
                if guardian.loaded { Text(Fmt.count(guardian.openers.count)).secondaryText(14).monospacedDigit() }
                InfoTip(
                    "Programs that macOS opens when the Mac starts or you log in, besides the ones in Login Items. Remove them with the app that installed them.")
                Spacer()
                Button("Login Items") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!) }
                    .buttonStyle(LinkStyle())
            }.padding(.horizontal, 10).padding(.bottom, 4)
            if !guardian.loaded {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(20)
            } else if guardian.openers.isEmpty {
                Text("Nothing here").secondaryText().padding(.horizontal, 10).padding(.vertical, 12)
            } else {
                ForEach(guardian.openers) { opener($0) }
            }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private func opener(_ item: OpenerState) -> some View {
        let (word, color): (String, Color) =
            switch item.signature {
            case .signed: ("Signed", Ink.mint)
            case .unsigned: ("Not signed", Ink.gold)
            case .gone: ("Its program is gone", Ink.muted)
            case .unknown: ("Runs a command", Ink.muted)
            }
        return HStack(spacing: 12) {
            Circle().fill(color).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.opener.label).font(Face.text(13, .bold)).lineLimit(1).truncationMode(.middle)
                Text(Fmt.path(item.opener.program ?? item.id, home: library.home)).secondaryText(12).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text(word).secondaryText(12)
            finder(item.id)
        }.padding(.horizontal, 10).frame(height: 48).rowSurface().accessibilityElement(children: .contain)
    }

    private func finder(_ path: String) -> some View {
        Button {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        } label: {
            Image(systemName: "folder").font(.system(size: 12)).foregroundStyle(Ink.muted).frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help("Show in Finder: " + path).accessibilityLabel("Show in Finder")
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
                Fact("Found", Fmt.count(guardian.findings.count), tint: guardian.findings.isEmpty ? Ink.mint : Ink.coral)
            }.padding(.top, 18)
            Text(count.path.isEmpty ? " " : Fmt.path(count.path, home: library.home)).secondaryText(12).lineLimit(1)
                .truncationMode(.middle).frame(maxWidth: 440).padding(.top, 10)
            Button(guardian.stopping ? "Stopping…" : "Stop") { guardian.stop() }.buttonStyle(ActionStyle())
                .disabled(guardian.stopping).padding(.top, 24).accessibilityIdentifier("stop-malware")
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: After

    private var title: String {
        let malware = guardian.findings.count { $0.level == .malware }
        if malware > 0 { return malware == 1 ? "1 threat found" : Fmt.count(malware) + " threats found" }
        if !guardian.findings.isEmpty { return "Worth a look" }
        if guardian.stopped { return "Scan stopped" }
        return guardian.count.read == 0 ? "Not checked" : "Nothing found"
    }

    /// Only what was really checked, and what was not.
    private var clean: String {
        if guardian.stopped { return "What was checked until now looks clean." }
        if guardian.count.read == 0 { return "macOS did not let Brisa read it, or there are no files to read." }
        var parts = ["Nothing here matches the rules of Apple."]
        if guardian.signed > 0 && guardian.untold == 0 {
            parts.append(guardian.signed == 1 ? "The app is signed." : "The \(Fmt.count(guardian.signed)) apps are signed.")
        } else if guardian.untold > 0 {
            parts.append("macOS could not tell who made \(guardian.untold == 1 ? "one app" : "\(guardian.untold) apps").")
        }
        if guardian.count.unread > 0 { parts.append("\(Fmt.items(guardian.count.unread)) could not be read.") }
        return parts.joined(separator: " ")
    }

    private var result: some View {
        let count = guardian.count
        let malware = guardian.findings.contains { $0.level == .malware }
        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 20) {
                if malware {
                    DoneMark(color: Ink.coral, symbol: "exclamationmark")
                } else if guardian.findings.isEmpty && !guardian.stopped && count.read == 0 {
                    DoneMark(color: Ink.gold, symbol: "questionmark")
                } else if !guardian.findings.isEmpty || guardian.stopped {
                    DoneMark(color: Ink.gold, symbol: guardian.findings.isEmpty ? "stop.fill" : "eye.fill")
                } else {
                    DoneMark()
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Face.display(40)).accessibilityIdentifier("security-title")
                    Text(place).secondaryText(14).truncationMode(.middle)
                }
                Spacer()
                HStack(spacing: 22) {
                    Fact("Files", Fmt.count(count.seen))
                    Fact("Read", Fmt.bytes(count.bytes))
                    if count.passed > 0 {
                        Fact("Left out", Fmt.count(count.passed)).help("Pictures, video and large documents, which never run. Choose one by hand to read it too.")
                    }
                    if guardian.opened > 0 { Fact("Opened", Fmt.count(guardian.opened)) }
                    if count.unread > 0 { Fact("Not read", Fmt.count(count.unread), tint: Ink.gold) }
                    if guardian.usedClam { Fact("With", "ClamAV", tint: Ink.sky) }
                }
            }.lineLimit(1).padding(.top, 6)
            if guardian.partial {
                HStack(spacing: 10) {
                    Note("Mail, Messages, Photos and data of other apps were left out. macOS only shows them with full access.", symbol: "hand.raised", tint: Ink.gold)
                    Button("Give more access") { router.permissions = true }.buttonStyle(LinkStyle())
                }
            }
            if guardian.findings.isEmpty {
                EmptyPane(
                    symbol: guardian.stopped ? "stop.circle" : guardian.count.read == 0 ? "questionmark.circle" : "checkmark.shield",
                    title: guardian.stopped ? "It did not finish" : guardian.count.read == 0 ? "Nothing was read" : "No known malware",
                    text: clean, tint: guardian.stopped || guardian.count.read == 0 ? Ink.gold : Ink.mint)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(guardian.findings) { row($0) }
                    }
                }.padding(.horizontal, -10)
            }
            HStack(spacing: 10) {
                Spacer()
                Button("Done") { guardian.reset() }.buttonStyle(ActionStyle(primary: true))
                    .accessibilityIdentifier("security-done")
            }
        }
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

    private func row(_ finding: Finding) -> some View {
        let malware = finding.level == .malware
        return HStack(spacing: 12) {
            Image(systemName: malware ? "exclamationmark.triangle.fill" : "eye.fill").font(.system(size: 15))
                .foregroundStyle(malware ? Ink.coral : Ink.gold).frame(width: 20)
                .accessibilityLabel(malware ? "Threat" : "Worth a look")
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(finding.name).font(Face.text(14, .bold))
                    Text(finding.reason).secondaryText(12)
                }
                Text(Fmt.path(finding.path, home: library.home)).secondaryText(12).truncationMode(.middle).textSelection(.enabled)
            }.lineLimit(1)
            Spacer(minLength: 8)
            finder(finding.path)
            Button("Move to Trash") { removing = finding }.buttonStyle(ActionStyle(quiet: !malware))
                .accessibilityLabel("Move \(finding.name) to Trash")
        }.padding(.horizontal, 12).frame(height: 56).rowSurface().help(finding.path)
            .accessibilityElement(children: .contain)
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
