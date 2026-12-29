import BrisaCore
import SwiftUI

struct ProcessView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(Router.self) private var router
    @State private var group = "All"
    @State private var target: ProcessRow?
    @State private var key: ProcessRow.Key?
    @Environment(\.accessibilityReduceMotion) private var still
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
            if let message = monitor.message { Note(message, tint: Ink.mint) }
            HStack(alignment: .top, spacing: 24) {
                VStack(spacing: 4) {
                    HStack(spacing: 0) {
                        Text("Name")
                        Spacer()
                        Text("CPU").frame(width: 78, alignment: .trailing)
                        Text("Memory").frame(width: 100, alignment: .trailing)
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
                "Quit \(target?.name ?? "")?",
                isPresented: Binding(
                    get: { target != nil }, set: { if !$0 { target = nil } }
                ), presenting: target
            ) { row in
                Button("Cancel", role: .cancel) {}
                Button("Quit") { Task { await monitor.quit(row) } }
            } message: { _ in
                Text(
                    "Save your work first. The app may ask you to confirm."
                )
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
                        }.monospacedDigit().padding(.horizontal, 12).frame(height: 38)
                            .rowSurface(
                                active: key == row.id, share: (byCPU ? row.cpu ?? 0 : Double(row.bytes)) / top,
                                color: byCPU ? Ink.coral : Ink.violet
                            )
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.animation(still || rows.count > 400 ? nil : Motion.flow, value: rows.map(\.id))
        }
    }

    @ViewBuilder private func icon(_ row: ProcessRow) -> some View {
        if row.group == "Apps", let identifier = row.appID, let image = AppInfo.find(identifier).icon {
            Image(nsImage: image).resizable().accessibilityHidden(true)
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
                    }
                    Stat(title: "CPU", value: row.cpu.map(Fmt.percent) ?? "—", tint: Ink.coral, size: 30)
                    Stat(title: "Memory", value: Fmt.bytes(row.bytes), tint: Ink.violet, size: 30)
                    if row.consecutive >= 3 {
                        Chip("High use", symbol: "flame.fill", tint: Ink.gold)
                    }
                    if row.mayQuit {
                        Button("Quit…") { target = row }.buttonStyle(ActionStyle(primary: true))
                        Button("Show app") { _ = monitor.application(row)?.activate(options: []) }
                            .buttonStyle(ActionStyle())
                    } else {
                        Chip("View only", symbol: "lock.fill")
                    }
                } else {
                    Text("It ended or left this filter.").secondaryText()
                }
            }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
        }.scrollIndicators(.never)
    }
}
