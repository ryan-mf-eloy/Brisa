import BrisaCore
import SwiftUI

struct ProcessView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(Router.self) private var router
    @State private var group = "All"
    @State private var target: Target?
    @State private var key: ProcessRow.Key?
    @Environment(\.still) private var still

    /// A program and what the person asked for, until it is confirmed.
    private struct Target {
        let row: ProcessRow
        let force: Bool
    }
    private var filtered: [ProcessRow] {
        monitor.rows.filter { row in
            (group == "All" || group == row.group)
                && (router.search.isEmpty || row.name.localizedCaseInsensitiveContains(router.search)
                    || "\(row.id.pid)".contains(router.search))
        }.sorted { a, b in
            if router.processByCPU, (a.cpu ?? -1) != (b.cpu ?? -1) { return (a.cpu ?? -1) > (b.cpu ?? -1) }
            return a.bytes == b.bytes ? a.id.pid < b.id.pid : a.bytes > b.bytes
        }
    }
    var body: some View {
        @Bindable var router = router
        let rows = filtered
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Processes") {
                SearchField(placeholder: "Search name or PID")
                PillMenu(label: "Group", title: group) {
                    Picker("Group", selection: $group) {
                        ForEach(["All", "Apps", "Background", "System"], id: \.self) { Text($0) }
                    }.pickerStyle(.inline)
                }
                Segmented(
                    label: "Sort by", options: [(false, "Memory"), (true, "CPU")],
                    selection: $router.processByCPU)
            }
            HStack(spacing: 24) {
                Fact("CPU", monitor.reading?.cpu.map(Fmt.percent) ?? "—", tint: Ink.coral)
                Fact("Memory", monitor.reading?.ram.map(Fmt.bytes) ?? "—", tint: Ink.violet)
                Fact(
                    "Pressure", monitor.pressure ?? "Unknown",
                    tint: monitor.pressure == nil ? Ink.muted : monitor.pressure == "Normal" ? Ink.mint : Ink.gold)
                InfoTip(
                    "\(Fmt.count(rows.count)) processes shown, \(Fmt.count(monitor.unavailable)) could not be read. CPU is per core and can pass 100%. Memory can be shared between processes. The flame marks high use in three readings in a row."
                )
                Spacer(minLength: 0)
                Button("Activity Monitor") {
                    NSWorkspace.shared.open(
                        URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
                }.buttonStyle(ActionStyle(quiet: true)).padding(.trailing, -10)
            }.frame(height: 28)
            if let message = monitor.message {
                Note(
                    message.text, symbol: message.good ? "checkmark.circle" : "exclamationmark.triangle",
                    tint: message.good ? Ink.mint : Ink.gold
                ).accessibilityIdentifier("process-message")
            }
            HStack(alignment: .top, spacing: 24) {
                VStack(spacing: 4) {
                    HStack(spacing: 0) {
                        Text("Name")
                        Spacer()
                        Text("CPU").frame(width: 78, alignment: .trailing)
                        Text("Memory").frame(width: 100, alignment: .trailing)
                        Color.clear.frame(width: 44, height: 1)
                    }.secondaryText(12).padding(.horizontal, 12)
                    if rows.isEmpty { nothing } else { list(rows) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                if key != nil {
                    detail(rows.first { $0.id == key }).frame(width: 252).frame(maxHeight: .infinity).card()
                        .transition(.opacity)
                }
            }
        }.padding(.horizontal, 32).padding(.bottom, 24)
            .alert(
                target.map { StopWords(row: $0.row, force: $0.force).title } ?? "",
                isPresented: Binding(
                    get: { target != nil }, set: { if !$0 { target = nil } }
                ), presenting: target
            ) { target in
                Button("Cancel", role: .cancel) {}
                Button(StopWords(row: target.row, force: target.force).verb, role: target.force ? .destructive : nil) {
                    Task { await monitor.end(target.row, force: target.force) }
                }
            } message: { target in
                Text(StopWords(row: target.row, force: target.force).warning)
            }
    }

    @ViewBuilder private var nothing: some View {
        if monitor.processesAt == nil {
            ProgressView("Reading processes…").controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if monitor.rows.isEmpty {
            EmptyPane(
                symbol: "cpu", title: "No processes to show",
                text: "macOS did not report them. Try to refresh.", tint: Ink.coral)
        } else {
            EmptyPane(
                symbol: "magnifyingglass", title: "Nothing found", text: "Check the search and the group."
            ) {
                Button("Show all") {
                    group = "All"
                    router.search = ""
                }.buttonStyle(ActionStyle())
            }
        }
    }

    /// The line under each row compares it with the largest one, in the measure that orders the list.
    private func list(_ rows: [ProcessRow]) -> some View {
        let byCPU = router.processByCPU
        let top = byCPU ? max(1, rows.first?.cpu ?? 0) : Double(max(1, rows.first?.bytes ?? 0))
        return ScrollView {
            LazyVStack(spacing: 3) {
                ForEach(rows) { row in
                    line(row, byCPU: byCPU, top: top)
                }
            }.animation(still || rows.count > 400 ? nil : Motion.flow, value: rows.map(\.id))
        }
    }

    private func line(_ row: ProcessRow, byCPU: Bool, top: Double) -> some View {
        let share: Double = (byCPU ? row.cpu ?? 0 : Double(row.bytes)) / top
        return HStack(spacing: 0) {
            Button {
                withAnimation(still ? nil : .smooth(duration: 0.2)) { key = key == row.id ? nil : row.id }
            } label: {
                HStack(spacing: 0) {
                    icon(row).frame(width: 24, height: 24).padding(.trailing, 11)
                    Text(row.name).font(Face.text(14, .medium)).lineLimit(1)
                    if row.consecutive >= 3 {
                        Image(systemName: "flame.fill").font(.system(size: 11)).foregroundStyle(Ink.gold)
                            .padding(.leading, 8).help("High use").accessibilityLabel("High use")
                    }
                    Spacer(minLength: 8)
                    Text(row.cpu.map(Fmt.percent) ?? "—").font(Face.text(13, byCPU ? .bold : .regular))
                        .frame(width: 78, alignment: .trailing)
                        .foregroundStyle(byCPU ? Ink.text : Ink.muted)
                    Text(Fmt.bytes(row.bytes)).font(Face.text(13, byCPU ? .regular : .bold))
                        .frame(width: 100, alignment: .trailing)
                        .foregroundStyle(byCPU ? Ink.muted : Ink.text)
                }.monospacedDigit().padding(.leading, 12).frame(height: 38).contentShape(Rectangle())
            }.buttonStyle(.plain)
            StopButton(row: row) { target = Target(row: row, force: $0) }.frame(width: 44)
        }.padding(.trailing, 12)
            .rowSurface(
                active: key == row.id, share: (byCPU ? row.cpu ?? 0 : Double(row.bytes)) / top,
                color: byCPU ? Ink.coral : Ink.violet)
    }

    /// The app a helper works for. Ending the app ends its helpers too.
    private func parent(_ row: ProcessRow) -> String? {
        guard let owner = row.owner else { return nil }
        let name = AppInfo.at(owner).name
        return name == row.name ? nil : name
    }

    @ViewBuilder private func actions(_ row: ProcessRow) -> some View {
        let words = StopWords(row: row, force: false)
        VStack(alignment: .leading, spacing: 10) {
            if case .protected(let reason) = row.stop {
                Chip("Protected", symbol: "lock.fill")
                Text(reason).secondaryText(12)
            } else if monitor.stubborn.contains(row.id) {
                Button("Force…") { target = Target(row: row, force: true) }.buttonStyle(ActionStyle(primary: true))
                    .accessibilityIdentifier("force-process")
                Text("It did not answer. Work that was not saved is lost.").secondaryText(12)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Button(monitor.ending.contains(row.id) ? "Waiting…" : words.verb + "…") {
                    target = Target(row: row, force: false)
                }.buttonStyle(ActionStyle(primary: true)).disabled(monitor.ending.contains(row.id))
                    .accessibilityIdentifier("stop-process")
            }
            if row.stop == .quit {
                Button("Show app") { _ = monitor.application(row)?.activate(options: []) }.buttonStyle(ActionStyle())
            } else if !row.path.isEmpty {
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: row.owner ?? row.path)])
                }.buttonStyle(ActionStyle())
            }
            Button("Ask AI") {
                router.ask(.slow, question: "What is the process “\(row.name)”, and is it safe to stop it?")
            }.buttonStyle(ActionStyle(quiet: true)).padding(.leading, -10)
        }
    }

    @ViewBuilder private func icon(_ row: ProcessRow) -> some View {
        if let owner = row.owner, let image = AppInfo.at(owner).icon {
            Image(nsImage: image).resizable().opacity(row.group == "Apps" ? 1 : 0.75).accessibilityHidden(true)
        } else {
            Image(systemName: "gearshape").font(.system(size: 14)).foregroundStyle(Ink.muted)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private func detail(_ row: ProcessRow?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    if let row { icon(row).frame(width: 36, height: 36) }
                    Spacer()
                    Button {
                        withAnimation(still ? nil : .smooth(duration: 0.2)) { key = nil }
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.muted)
                            .frame(width: 24, height: 24).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("Close details")
                }
                if let row {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.name).sectionTitle().fixedSize(horizontal: false, vertical: true)
                        Text(row.group + " · PID " + String(row.id.pid)).secondaryText(12).textSelection(.enabled)
                        if let app = parent(row) { Text("Part of " + app).secondaryText(12) }
                    }
                    Stat(title: "CPU", value: row.cpu.map(Fmt.percent) ?? "—", tint: Ink.coral, size: 30)
                    Stat(title: "Memory", value: Fmt.bytes(row.bytes), tint: Ink.violet, size: 30)
                    if row.consecutive >= 3 {
                        Chip("High use", symbol: "flame.fill", tint: Ink.gold)
                    }
                    actions(row)
                } else {
                    Text("It ended or left this filter.").secondaryText()
                }
            }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
        }.scrollIndicators(.never)
    }
}

/// The same words for the same action on every screen.
struct StopWords {
    let row: ProcessRow
    let force: Bool
    var verb: String { force ? "Force" : row.stop == .quit ? "Quit" : "Stop" }
    var title: String { force ? "Force \(row.name) to end?" : "\(verb) \(row.name)?" }
    var warning: String {
        if force { return "It ends at once. Work that was not saved is lost." }
        if row.stop == .quit { return "Save your work first. The app may ask you to confirm." }
        if let owner = row.owner {
            return "It works for \((((owner as NSString).lastPathComponent) as NSString).deletingPathExtension). "
                + "Part of that app may stop working until you open it again."
        }
        return "It runs in the background. What it is doing now is interrupted."
    }
}

/// Only where Brisa can do something. Protected processes keep the row clean, and their panel says why.
struct StopButton: View {
    @Environment(Monitor.self) private var monitor
    let row: ProcessRow
    let ask: (Bool) -> Void
    @State private var hovering = false
    var body: some View {
        let stuck = monitor.stubborn.contains(row.id)
        ZStack {
            // Keeps the columns in line also where there is no button.
            Color.clear.frame(width: 32, height: 32)
            if monitor.ending.contains(row.id) {
                ProgressView().controlSize(.small)
            } else if row.stop.allowed {
                Button {
                    ask(stuck)
                } label: {
                    Image(systemName: stuck ? "exclamationmark.octagon.fill" : "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(stuck ? Ink.gold : hovering ? Ink.pink : Ink.muted.opacity(0.55))
                        .frame(width: 32, height: 32).contentShape(Rectangle())
                }.buttonStyle(.plain).onHover { hovering = $0 }
                    .help(StopWords(row: row, force: stuck).title)
                    .accessibilityLabel(StopWords(row: row, force: stuck).verb + " " + row.name)
            }
        }
    }
}
