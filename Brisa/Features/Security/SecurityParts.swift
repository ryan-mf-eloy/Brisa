import BrisaCore
import SwiftUI

enum SecurityPane { case protection, startup, quarantine, history }

extension Finding.Level {
    var color: Color {
        switch self {
        case .malware: Ink.coral
        case .suspicious: Ink.gold
        case .notice: Ink.sky
        }
    }
    var symbol: String {
        switch self {
        case .malware: "exclamationmark.triangle.fill"
        case .suspicious: "eye.fill"
        case .notice: "info.circle.fill"
        }
    }
    var word: String {
        switch self {
        case .malware: "Threat"
        case .suspicious: "Worth a look"
        case .notice: "Good to know"
        }
    }
}

struct FinderButton: View {
    let path: String
    var body: some View {
        Button {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        } label: {
            Image(systemName: "folder").font(.system(size: 12)).foregroundStyle(Ink.muted).frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help("Show in Finder: " + path).accessibilityLabel("Show in Finder")
    }
}

/// How many were not read, and which ones. A clean result says nothing about them.
struct ClosedFact: View {
    let count: ScanCount
    let home: String
    @State private var open = false
    var body: some View {
        Button {
            open.toggle()
        } label: {
            Fact("Not read", Fmt.count(count.unread), tint: Ink.gold).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Show which ones").accessibilityIdentifier("security-closed")
            .popover(isPresented: $open, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Brisa could not read these").font(Face.text(13, .bold))
                    Text("They have a password, are damaged or too large, or macOS keeps them closed.").secondaryText(12).fixedSize(horizontal: false, vertical: true)
                    ForEach(Array(count.closed.prefix(12).enumerated()), id: \.offset) { _, path in
                        Text(Fmt.path(path, home: home)).font(Face.text(12)).lineLimit(1).truncationMode(.middle).help(path)
                    }
                    if count.unread > min(12, count.closed.count) { Text("and \(Fmt.count(count.unread - min(12, count.closed.count))) more").secondaryText(12) }
                }.frame(width: 340, alignment: .leading).padding(16).background(Ink.panel)
            }
    }
}

// MARK: One finding

/// One thing to decide. Closed, it is a name and a reason. Open, it answers what anybody would ask: what it is, how sure
/// Brisa is, what it could do and what to do now.
struct CaseRow: View {
    @Environment(Guardian.self) private var guardian
    @Environment(Router.self) private var router
    @Environment(\.still) private var still
    let item: Guardian.Case
    @Binding var open: String?
    /// Inside a panel, where the open one is darker instead of lighter.
    var inset = false
    let remove: (Finding) -> Void

    private var finding: Finding { item.main }
    private var expanded: Bool { open == item.id }
    private var movable: Bool { Guardian.movable(finding, home: guardian.home) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if expanded { details.transition(.opacity) }
        }
        .background((inset ? Ink.background : Ink.panel).opacity(expanded ? inset ? 0.6 : 1 : 0), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .animation(still ? nil : Motion.flow, value: expanded)
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button {
                open = expanded ? nil : item.id
            } label: {
                label.contentShape(Rectangle())
            }.buttonStyle(.plain).help(finding.path).accessibilityLabel("\(finding.level.word), \(finding.name), \(finding.reason)")
                .accessibilityIdentifier("case-\(finding.name)")
            if !expanded && movable && finding.level != .notice {
                Button("Quarantine") { guardian.isolate(finding) }.buttonStyle(ActionStyle(quiet: finding.level != .malware)).disabled(guardian.moving)
                    .accessibilityLabel("Put \(finding.name) in quarantine")
            }
            Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(Ink.muted)
                .rotationEffect(.degrees(expanded ? 180 : 0)).frame(width: 16).allowsHitTesting(false).accessibilityHidden(true)
        }.padding(.horizontal, 12).frame(height: 56).rowSurface()
    }

    private var label: some View {
        HStack(spacing: 12) {
            Image(systemName: finding.level.symbol).font(.system(size: 15)).foregroundStyle(finding.level.color).frame(width: 20)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(finding.name).font(Face.text(14, .bold)).layoutPriority(1)
                    Text(finding.reason).secondaryText(12)
                }
                Text(Fmt.path(finding.path, home: guardian.home)).secondaryText(12).truncationMode(.middle)
            }.lineLimit(1)
            Spacer(minLength: 8)
        }
    }

    private var details: some View {
        let meaning = finding.meaning
        return VStack(alignment: .leading, spacing: 14) {
            Grid(alignment: .topLeading, horizontalSpacing: 24, verticalSpacing: 14) {
                GridRow {
                    answer("What it is", meaning.what)
                    answer("How sure", meaning.sure)
                }
                GridRow {
                    answer("What it could do", meaning.could)
                    answer("What to do now", meaning.now)
                }
            }
            if !item.evidence.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("What Brisa saw").font(Face.text(12, .medium)).foregroundStyle(Ink.muted)
                    ForEach(item.evidence.prefix(9), id: \.self) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Circle().fill(finding.level.color).frame(width: 5, height: 5).offset(y: -2)
                            Text(line.replacingOccurrences(of: guardian.home + "/", with: "~/")).font(Face.text(13)).lineLimit(2).textSelection(.enabled)
                        }
                    }
                }.accessibilityElement(children: .combine)
            }
            if movable, let warning = Self.warning(finding, guardian) {
                Note(warning, symbol: "macwindow", tint: finding.level.color).accessibilityIdentifier("case-open")
            }
            actions
        }.padding(.leading, 44).padding(.trailing, 14).padding(.top, 2).padding(.bottom, 16)
    }

    /// What will happen to an app that is open.
    static func warning(_ finding: Finding, _ guardian: Guardian) -> String? {
        guard let name = guardian.running(finding) else { return nil }
        return finding.level == .malware ? "“\(name)” is open. Brisa ends it at once." : "“\(name)” is open. Brisa asks it to quit first."
    }

    private func answer(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(Face.text(12, .medium)).foregroundStyle(Ink.muted)
            Text(text).font(Face.text(13)).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }

    private var actions: some View {
        HStack(spacing: 10) {
            if movable {
                Button("Quarantine") { guardian.isolate(finding) }.buttonStyle(ActionStyle(primary: finding.level == .malware))
                    .accessibilityLabel("Put \(finding.name) in quarantine")
                Button("Move to Trash") { remove(finding) }.buttonStyle(ActionStyle()).accessibilityLabel("Move \(finding.name) to Trash")
            } else {
                place
            }
            if finding.harm != .sample {
                Button("I trust it") { guardian.trust(item) }.buttonStyle(ActionStyle(quiet: true)).accessibilityLabel("Trust \(finding.name)")
                    .help("Brisa does not say it again while it stays as it is now")
            }
            Spacer(minLength: 0)
            if movable { FinderButton(path: finding.path) }
        }.disabled(guardian.moving)
    }

    /// What is not a file of its own is changed where it lives.
    @ViewBuilder private var place: some View {
        if finding.harm == .running {
            Button("Open Processes") { router.go(.processes) }.buttonStyle(ActionStyle())
        } else if finding.path == "Network settings" {
            Button("Network Settings") { settings("com.apple.Network-Settings.extension") }.buttonStyle(ActionStyle())
        } else if finding.path == "Device Management" {
            Button("Device Management") { settings("com.apple.preferences.configurationprofiles") }.buttonStyle(ActionStyle())
        } else if finding.path == "crontab" {
            Text("Change it with “crontab -e” in the Terminal").secondaryText(12)
        } else if finding.path.hasPrefix("/") {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: finding.path)]) }.buttonStyle(ActionStyle())
        }
    }
    private func settings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:" + pane) { NSWorkspace.shared.open(url) }
    }
}

/// Findings one under the other, the first threat already open.
struct CaseList: View {
    let items: [Guardian.Case]
    var inset = false
    let remove: (Finding) -> Void
    @State private var open: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 2) { ForEach(items) { CaseRow(item: $0, open: $open, inset: inset, remove: remove) } }
            .onAppear { if items.first?.main.level == .malware { open = items.first?.id } }
            .onChange(of: items.map(\.id)) { _, ids in
                if let open, !ids.contains(open) { self.open = nil }
            }
    }
}

/// What was just done, with the way back.
struct DoneNote: View {
    @Environment(Guardian.self) private var guardian
    let done: Guardian.Done
    var body: some View {
        HStack(spacing: 12) {
            Note(done.text, symbol: "checkmark.circle.fill", tint: Ink.mint).accessibilityIdentifier("security-moved")
            Button("Undo") { guardian.restore(done.kept, trust: false) }.buttonStyle(LinkStyle()).disabled(guardian.moving)
                .accessibilityIdentifier("security-undo")
        }
    }
}

// MARK: Live protection

/// The wind of the logo around the shield. It is mint while Brisa watches, and a gust runs each time something is checked.
private struct LiveWind: View {
    let on: Bool
    let pulse: Int
    @Environment(\.still) private var still
    @State private var gust = 1.4
    var body: some View {
        GeometryReader { geo in
            let height = geo.size.height
            let width = height * 0.085
            let style = StrokeStyle(lineWidth: width, lineCap: .round)
            let tone = LinearGradient(
                colors: [(on ? Ink.mint : Ink.raised).opacity(0), on ? Ink.mint : Ink.raised], startPoint: .leading, endPoint: UnitPoint(x: 0.6, y: 0.5))
            ForEach(0..<2, id: \.self) { index in
                let line = WindLine(fraction: 1, inset: CGFloat(1 - index) * height * 0.16, width: width, lead: CGFloat(index) * height * 0.2)
                line.stroke(tone, style: style)
                line.trim(from: max(0, gust - 0.35), to: min(1, max(0, gust))).stroke(Ink.text.opacity(gust < 1.35 ? 0.75 : 0), style: style)
            }
            Image(systemName: on ? "shield.fill" : "shield.slash").font(.system(size: height * 0.24, weight: .semibold))
                .foregroundStyle(on ? Ink.mint : Ink.muted).frame(width: height, height: height).offset(x: geo.size.width - height)
        }
        .accessibilityHidden(true)
        .onChange(of: pulse) { _, _ in
            guard !still, on else { return }
            gust = 0
            withAnimation(.easeInOut(duration: 1.2)) { gust = 1.4 }
        }
    }
}

struct LiveCard: View {
    @Environment(Sentinel.self) private var sentinel
    private var working: Bool { sentinel.on && sentinel.trouble == nil }
    private var text: String {
        guard sentinel.on else { return "Nothing is checked until you ask. macOS goes on with its own protection." }
        if let trouble = sentinel.trouble { return trouble + " Nothing is being checked now." }
        if let current = sentinel.current { return "Checking \(current)" }
        return sentinel.wide
            ? "Checks downloads, the Desktop, new apps and what starts to open by itself." : "Checks new apps and what starts to open by itself."
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 20) {
                LiveWind(on: working, pulse: sentinel.checked).frame(width: 118, height: 66)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 10) {
                        Text("Live protection").font(Face.display(21))
                        Text(working ? "On" : sentinel.on ? "Not working" : "Off").font(Face.text(13, .bold)).foregroundStyle(working ? Ink.mint : Ink.gold).steady()
                            .accessibilityIdentifier("live-state")
                    }
                    Text(text).secondaryText(13).lineLimit(2).truncationMode(.middle)
                }
                Spacer(minLength: 8)
                if sentinel.trouble != nil { Button("Try again") { sentinel.retry() }.buttonStyle(ActionStyle()).accessibilityIdentifier("live-retry") }
                if working && sentinel.checked > 0 {
                    Fact("Today", sentinel.checked == 1 ? "1 checked" : "\(Fmt.count(sentinel.checked)) checked", tint: Ink.mint)
                }
                Button(sentinel.on ? "Turn off" : "Turn on") { sentinel.turn(!sentinel.on) }
                    .buttonStyle(ActionStyle(primary: !sentinel.on)).accessibilityIdentifier("live-switch")
            }.padding(.horizontal, 20).frame(height: 104)
            if working && !sentinel.wide { more }
        }.card()
    }

    private var more: some View {
        HStack(spacing: 10) {
            Note(
                sentinel.refused
                    ? "macOS did not open Downloads and the Desktop to Brisa. You can allow it in Privacy & Security."
                    : "Downloads and the Desktop are not watched yet. macOS asks you once.", symbol: "hand.raised", tint: Ink.gold)
            if sentinel.refused {
                Button("Open Settings") { PrivacyPane.files.open() }.buttonStyle(LinkStyle())
            } else {
                Button("Watch them too") { sentinel.widen() }.buttonStyle(LinkStyle()).disabled(sentinel.asking).accessibilityIdentifier("live-widen")
            }
        }.padding(.horizontal, 20).padding(.bottom, 16)
    }
}

/// The last things that arrived, so that a quiet protection can still be seen at work.
struct ArrivalsCard: View {
    @Environment(Sentinel.self) private var sentinel
    @Environment(Guardian.self) private var guardian
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Arrived now").sectionTitle()
                Spacer()
            }.padding(.horizontal, 10).padding(.bottom, 4)
            if sentinel.recent.isEmpty {
                Text(sentinel.on ? "Nothing arrived since Brisa opened" : "Live protection is off").secondaryText().padding(.horizontal, 10).padding(.vertical, 10)
            } else {
                ForEach(sentinel.recent.prefix(4)) { row($0) }
            }
            Spacer(minLength: 0)
        }.padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).card()
    }

    private func row(_ item: Sentinel.Arrival) -> some View {
        let decided = !guardian.ledger.waiting.contains { Guardian.target($0) == item.path || $0.path.hasPrefix(item.path) }
        let (word, color): (String, Color) =
            switch item.verdict {
            case .found where decided: ("You decided", Ink.muted)
            case .clean: ("Nothing found", Ink.mint)
            case .found: ("Look at it", Ink.coral)
            case .unread: ("Not all of it opened", Ink.gold)
            case .waiting: ("", Ink.muted)
            }
        return HStack(spacing: 10) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(item.name).font(Face.text(13, .bold)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 6)
            if item.verdict == .waiting {
                Button("Look inside") { guardian.check([item.path]) }.buttonStyle(LinkStyle()).accessibilityLabel("Look inside \(item.name)")
                    .help("Brisa does not open a disk image by itself")
            } else {
                Text(word).secondaryText(12).lineLimit(1).layoutPriority(1)
            }
        }.padding(.horizontal, 10).frame(height: 34).rowSurface().help(item.path + ", " + Fmt.time(item.date)).accessibilityElement(children: .contain)
    }
}

// MARK: What opens alone

struct StartupView: View {
    @Environment(Guardian.self) private var guardian
    let remove: (Finding) -> Void
    private var startup: Startup { guardian.startup }
    private var cases: [Guardian.Case] { Guardian.cases(startup.findings) }
    private var serious: Int { cases.count { $0.main.level != .notice } }

    private var title: String {
        if serious > 0 { return serious == 1 ? "1 thing to look at" : "\(serious) things to look at" }
        // What nobody read is not in place, and not out of it.
        return startup.closed.contains { $0 != Startup.loginItems } ? "Nothing odd in what was read" : "Nothing out of place"
    }
    private var closed: String {
        let names = startup.closed.map { Fmt.path($0, home: guardian.home) }
        let more = names.count > 3 ? " and \(names.count - 3) more" : ""
        return "Not read: \(names.prefix(3).joined(separator: ", "))\(more). macOS or the administrator keeps it closed."
    }
    private var scope: String {
        var text = Fmt.items(startup.residents.count) + (startup.residents.count == 1 ? " that opens by itself" : " that open by themselves")
        if startup.programs > 0 { text += ", \(Fmt.count(startup.programs)) open programs" }
        return text + " and the settings that programs like to change"
    }

    var body: some View {
        if !startup.loaded {
            ProgressView("Looking at what opens by itself…").controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 18) {
                    DoneMark(color: serious > 0 ? cases[0].main.level.color : Ink.mint, symbol: serious > 0 ? cases[0].main.level.symbol : nil)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(Face.display(30)).accessibilityIdentifier("startup-title")
                        Text(scope).secondaryText(13)
                    }.lineLimit(1)
                    Spacer(minLength: 8)
                    Button("Login Items") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!) }
                        .buttonStyle(ActionStyle())
                }.padding(.top, 4)
                if !startup.closed.isEmpty {
                    Note(closed, symbol: "hand.raised", tint: Ink.gold).help(startup.closed.joined(separator: "\n"))
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if !cases.isEmpty { CaseList(items: cases, remove: remove) }
                        list
                    }
                }.scrollIndicators(.never)
            }.entrance()
        }
    }

    /// Everything else, by the moment when it opens.
    private var list: some View {
        let quiet = startup.residents.filter { $0.finding == nil }
        return VStack(alignment: .leading, spacing: 14) {
            ForEach(Resident.Kind.allCases, id: \.self) { kind in
                let items = quiet.filter { $0.kind == kind }
                if !items.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(kind.title).sectionTitle()
                            Text(Fmt.count(items.count)).secondaryText(14).monospacedDigit()
                        }.padding(.horizontal, 10).padding(.bottom, 4)
                        ForEach(items) { row($0) }
                    }.padding(14).frame(maxWidth: .infinity, alignment: .leading).card()
                }
            }
            if startup.residents.isEmpty { Text("Nothing opens by itself on this Mac besides what came with it").secondaryText().padding(.horizontal, 10) }
        }
    }

    private func row(_ item: Resident) -> some View {
        let (word, color): (String, Color) =
            switch item.maker {
            case .apple: ("Apple", Ink.mint)
            case .known(let name): (name, Ink.mint)
            case .nobody: (item.script ? "A script" : "Not signed", Ink.muted)
            case .gone: ("Its program is gone", Ink.muted)
            case .changed, .revoked: ("Changed", Ink.gold)
            case .unknown: (startup.closed.contains(item.program ?? "") ? "Not read" : "Runs a command", Ink.muted)
            }
        return HStack(spacing: 12) {
            Circle().fill(item.off ? Ink.raised : color).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(Face.text(13, .bold)).lineLimit(1).truncationMode(.middle)
                Text(Fmt.path(item.program ?? item.place, home: guardian.home)).secondaryText(12).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text(item.off ? "Turned off" : word).secondaryText(12).lineLimit(1)
            if item.place.hasPrefix("/") { FinderButton(path: item.place) }
        }.padding(.horizontal, 10).frame(height: 48).rowSurface().accessibilityElement(children: .contain)
    }
}

// MARK: Quarantine

struct QuarantineView: View {
    @Environment(Guardian.self) private var guardian
    @State private var leaving: Kept?
    var body: some View {
        Group {
            if guardian.kept.isEmpty && guardian.ledger.trusted.isEmpty {
                EmptyPane(
                    symbol: "lock", title: "Nothing in quarantine",
                    text: "What you put here can no longer run or be opened. It waits until you give it back or send it to the Trash.", tint: Ink.mint)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        section(
                            "In quarantine", guardian.kept.count,
                            "Closed in a folder of Brisa, without permission to run or to be read. “Put back” leaves everything as it was, and Brisa stops warning about it."
                        ) {
                            if guardian.kept.isEmpty { Text("Nothing here").secondaryText().padding(10) }
                            ForEach(guardian.kept) { row($0) }
                        }
                        if !guardian.ledger.trusted.isEmpty {
                            section("You trust these", guardian.ledger.trusted.count, "Brisa finds them and says nothing while they stay as they were. If one changes, it is shown again.") {
                                ForEach(guardian.ledger.trusted) { trusted($0) }
                            }
                        }
                    }.padding(.top, 4)
                }.scrollIndicators(.never)
            }
        }.entrance()
            .alert("Move to the Trash?", isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), presenting: leaving) { item in
                Button("Cancel", role: .cancel) {}
                Button("Move to Trash", role: .destructive) { guardian.discard(item) }
            } message: { item in
                Text("“\(item.name)” leaves the quarantine and stays in the Trash until you empty it. Do not open it there.")
            }
    }

    private func section<Content: View>(_ title: String, _ count: Int, _ tip: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(title).sectionTitle()
                Text(Fmt.count(count)).secondaryText(14).monospacedDigit()
                InfoTip(tip)
            }.padding(.horizontal, 10).padding(.bottom, 4)
            content()
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).card()
    }

    /// Where it was, since when it is here, and the site it came from.
    private func origin(_ item: Kept) -> String {
        let folder = Fmt.path((item.original as NSString).deletingLastPathComponent, home: guardian.home)
        let text = "From \(folder), \(Fmt.date(item.date))"
        guard let site = item.origin.first else { return text }
        return text + ". " + site
    }

    private func row(_ item: Kept) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.fill").font(.system(size: 13)).foregroundStyle(item.finding.level.color).frame(width: 20)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(item.name).font(Face.text(14, .bold)).layoutPriority(1)
                    Text(item.finding.name).secondaryText(12)
                }
                Text(origin(item)).secondaryText(12).truncationMode(.middle)
            }.lineLimit(1)
            Spacer(minLength: 8)
            Text(Fmt.bytes(item.bytes)).secondaryText(12).monospacedDigit().fixedSize()
            Button("Put back") { guardian.restore([item]) }.buttonStyle(ActionStyle(quiet: true)).accessibilityLabel("Give \(item.name) back")
                .help("It returns to where it was, and you trust it")
            Button("Move to Trash") { leaving = item }.buttonStyle(ActionStyle()).accessibilityLabel("Move \(item.name) from quarantine to Trash")
        }.padding(.horizontal, 10).frame(height: 56).rowSurface().disabled(guardian.moving).help(item.original).accessibilityElement(children: .contain)
    }

    private func trusted(_ item: Trusted) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "hand.thumbsup.fill").font(.system(size: 12)).foregroundStyle(Ink.mint).frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(Face.text(13, .bold))
                Text(Fmt.path(item.path, home: guardian.home)).secondaryText(12).truncationMode(.middle)
            }.lineLimit(1)
            Spacer(minLength: 8)
            Text("Since \(Fmt.date(item.date))").secondaryText(12)
            Button("Warn me again") { guardian.distrust(item) }.buttonStyle(ActionStyle(quiet: true)).accessibilityLabel("Stop trusting \(item.name)")
        }.padding(.horizontal, 10).frame(height: 48).rowSurface().help(item.path).accessibilityElement(children: .contain)
    }
}

// MARK: History

struct ScanHistory: View {
    @Environment(Guardian.self) private var guardian
    @State private var open: UUID?
    @Environment(\.still) private var still
    private var records: [ScanRecord] { guardian.ledger.records }
    var body: some View {
        if records.isEmpty {
            EmptyPane(symbol: "clock", title: "No scan yet", text: "Each scan stays here, with what was read, what was not and what was found.").entrance()
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Scans").sectionTitle()
                        Text(Fmt.count(records.count)).secondaryText(14).monospacedDigit()
                        Spacer()
                        Button("Clear") { guardian.clearHistory() }.buttonStyle(LinkStyle()).accessibilityIdentifier("history-clear")
                    }.padding(.horizontal, 10).padding(.bottom, 4)
                    ForEach(records) { row($0) }
                }.padding(14).frame(maxWidth: .infinity, alignment: .leading).card().padding(.top, 4)
            }.scrollIndicators(.never).entrance()
        }
    }

    private func title(_ record: ScanRecord) -> String {
        switch record.kind {
        case .quick: "Quick scan"
        case .full: "Full scan"
        case .scheduled: "Scan by schedule"
        case .chosen: record.target ?? "Chosen items"
        case .live: record.target ?? "Arrived"
        }
    }
    private func result(_ record: ScanRecord) -> (String, Color) {
        if record.threats > 0 { return (record.threats == 1 ? "1 threat" : "\(record.threats) threats", Ink.coral) }
        let other = record.findings.count { $0.level == .suspicious }
        if other > 0 { return ("\(other) to look at", Ink.gold) }
        if record.stopped { return ("Stopped", Ink.muted) }
        return ("Nothing found", Ink.mint)
    }

    private func moment(_ record: ScanRecord) -> String {
        let text = "\(Fmt.date(record.date)), \(Fmt.time(record.date).prefix(5))"
        return record.kind == .live ? text + ", as it arrived" : text
    }
    private func files(_ record: ScanRecord) -> String {
        record.count.seen == 1 ? "1 file" : "\(Fmt.count(record.count.seen)) files"
    }

    private func row(_ record: ScanRecord) -> some View {
        let (word, color) = result(record)
        let calm = color == Ink.mint || color == Ink.muted
        let expanded = open == record.id
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                open = expanded ? nil : record.id
            } label: {
                HStack(spacing: 12) {
                    Circle().fill(color).frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title(record)).font(Face.text(13, .bold)).truncationMode(.middle)
                        Text(moment(record)).secondaryText(12)
                    }.lineLimit(1)
                    Spacer(minLength: 8)
                    if record.count.unread > 0 { Text("\(Fmt.count(record.count.unread)) not read").secondaryText(12).fixedSize() }
                    Text(files(record)).secondaryText(12).monospacedDigit().fixedSize()
                    Text(word).font(Face.text(13, .bold)).foregroundStyle(calm ? Ink.muted : color).frame(width: 104, alignment: .trailing)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.horizontal, 10).frame(height: 48).rowSurface()
            if expanded { details(record).transition(.opacity) }
        }.animation(still ? nil : Motion.flow, value: expanded)
    }

    private func details(_ record: ScanRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 18) {
                Fact("Read", Fmt.bytes(record.count.bytes))
                if record.count.same > 0 { Fact("Unchanged", Fmt.count(record.count.same)) }
                if record.count.passed > 0 { Fact("Left out", Fmt.count(record.count.passed)) }
                Fact("Time", Duration.seconds(max(0, record.seconds)).formatted(.time(pattern: .minuteSecond)))
            }
            if record.partial { Text("Without the folders that macOS shows only with full access.").secondaryText(12) }
            ForEach(record.findings) { finding in
                HStack(spacing: 8) {
                    Image(systemName: finding.level.symbol).font(.system(size: 11)).foregroundStyle(finding.level.color).frame(width: 16)
                    Text(finding.name).font(Face.text(13, .bold))
                    Text(Fmt.path(finding.path, home: guardian.home)).secondaryText(12).truncationMode(.middle)
                }.lineLimit(1)
            }
        }.padding(.leading, 30).padding(.trailing, 12).padding(.top, 2).padding(.bottom, 14)
    }
}
