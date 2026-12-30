import BrisaCore
import SwiftUI

struct ReviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.still) private var still
    let review: Review
    let confirm: (Review, Bool) -> Void
    @State private var removed = Set<Int64>()
    @State private var askForApps = false
    @State private var open = Set<String>()

    private struct Part: Identifiable {
        let tier: Tier
        let sections: [Section]
        var id: Tier { tier }
        var items: [Entry] { sections.flatMap(\.items) }
    }
    /// Cache files of one app read as a single line. Personal files and apps always appear one by one.
    private struct Section: Identifiable {
        let origin: String
        let items: [Entry]
        var id: String { origin.isEmpty ? "item-\(items[0].id)" : origin }
        var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    }
    private let parts: [Part]

    init(review: Review, confirm: @escaping (Review, Bool) -> Void) {
        self.review = review
        self.confirm = confirm
        let caches = Dictionary(grouping: review.items.filter { !$0.origin.isEmpty }, by: \.origin)
        let single = review.items.filter { $0.origin.isEmpty }.map { Section(origin: "", items: [$0]) }
        let groups = caches.map { Section(origin: $0.key, items: $0.value.sorted { $0.bytes > $1.bytes }) }
        let sections = (single + groups).sorted { $0.bytes > $1.bytes }
        // What deserves more attention comes first.
        parts = [Tier.high, .check, .recommended].compactMap { tier in
            let own = sections.filter { $0.items[0].tier == tier }
            return own.isEmpty ? nil : Part(tier: tier, sections: own)
        }
    }

    var body: some View {
        let final = review.removing(removed)
        let count = final?.items.count ?? 0
        let high = final?.items.filter { $0.tier == .high }.count ?? 0
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .lastTextBaseline, spacing: 14) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Move to Trash?").sectionTitle().foregroundStyle(Ink.muted)
                    HStack(alignment: .lastTextBaseline, spacing: 12) {
                        RollingFigure(Fmt.bytes(final?.bytes ?? 0), size: 52)
                        Text(Fmt.items(count)).secondaryText(16).monospacedDigit()
                    }
                }
                Spacer()
                if high > 0 {
                    Label("\(Fmt.count(high)) high risk", systemImage: Tier.high.symbol)
                        .font(Face.text(13, .bold)).foregroundStyle(Ink.coral)
                }
            }.lineLimit(1)
            Steps(steps: [
                .init("trash.fill", "Goes to the Trash"), .init("arrow.uturn.backward", "You can undo"),
                .init("sparkles", "Empty it to free space"),
            ])
            let holders = AppPolicy.holders(of: final?.items ?? [], caches: review.scope.caches).compactMap(\.localizedName)
            if !holders.isEmpty {
                Note(
                    "\(ListFormatter.localizedString(byJoining: holders)) will be asked to quit first. Save your work there.",
                    symbol: "exclamationmark.circle", tint: Ink.gold)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(parts) { part in
                        heading(part)
                        ForEach(part.sections) { section in
                            if section.origin.isEmpty { single(section.items[0]) } else { group(section) }
                        }
                    }
                }.padding(6)
            }.card()
            HStack(spacing: 10) {
                Text("Clear what you want to keep").secondaryText(12)
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(ActionStyle(quiet: true)).keyboardShortcut(.cancelAction)
                Button(title(count, apps: final?.hasApps == true)) {
                    guard let final else { return }
                    if final.hasApps { askForApps = true } else { confirm(final, false) }
                }.buttonStyle(ActionStyle(primary: true)).disabled(final == nil)
                    .accessibilityIdentifier("confirm-trash")
            }
        }.padding(28).frame(width: 700, height: 600).background(Ink.background).foregroundStyle(Ink.text)
            .font(Face.text())
            .alert("Remove these apps too?", isPresented: $askForApps) {
                Button("Back", role: .cancel) {}
                Button("Move to Trash", role: .destructive) { if let final { confirm(final, true) } }
            } message: {
                Text(
                    (final?.items.contains { $0.searched && $0.path.hasPrefix(review.scope.home + "/Library/") } == true
                        ? "What you chose of their files goes too. The rest stays.\n\n"
                        : "Only the app itself goes. Its files stay.\n\n")
                        + (final?.items ?? []).filter { $0.kind == .application }.map(\.name).joined(separator: "\n"))
            }
    }

    private func title(_ count: Int, apps: Bool) -> String {
        if count == 0 { return "Nothing to move" }
        return apps ? "Continue…" : "Move \(Fmt.items(count))"
    }
    private func set(_ items: [Entry], kept: Bool) {
        for item in items { if kept { removed.remove(item.id) } else { removed.insert(item.id) } }
        Soundboard.shared.tap(kept ? .mark : .unmark)
    }

    private func heading(_ part: Part) -> some View {
        let kept = part.items.filter { !removed.contains($0.id) }
        return HStack(spacing: 8) {
            TierBadge(tier: part.tier)
            Text(part.tier.reason).secondaryText(12)
            Spacer(minLength: 8)
            Text(Fmt.bytes(kept.reduce(0) { $0 + $1.bytes })).secondaryText(12).monospacedDigit()
        }.lineLimit(1).padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 4)
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }

    /// Name and place on one side, size and date on the other. The rest waits in the help of the row.
    private func single(_ item: Entry) -> some View {
        let kept = !removed.contains(item.id)
        let reasons = item.reasons(review.criteria).map(\.title).joined(separator: ", ")
        return HStack(spacing: 10) {
            Mark(label: "Include " + item.name, value: kept ? .on : .off) { set([item], kept: !kept) }
            HStack(spacing: 12) {
                ItemIcon(item: item, size: 32)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).font(Face.text(14, .bold))
                    Text(Fmt.path(item.path, home: review.scope.home)).secondaryText(12).textSelection(.enabled)
                    // What may be lost is read before it goes, not after.
                    if item.tier == .high { Text(item.impact).font(Face.text(12)).foregroundStyle(Ink.coral) }
                }.lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(Fmt.bytes(item.bytes)).font(Face.text(14, .bold)).monospacedDigit()
                    Text(Fmt.date(item.date)).secondaryText(12)
                }.fixedSize().frame(minWidth: 92, alignment: .trailing)
            }.opacity(kept ? 1 : 0.4)
        }.padding(.horizontal, 10).frame(height: item.tier == .high ? 74 : 54).rowSurface()
            .help(item.path + "\n" + reasons + ". " + item.impact)
    }

    @ViewBuilder private func group(_ section: Section) -> some View {
        let info = AppInfo.find(section.origin)
        let kept = section.items.count { !removed.contains($0.id) }
        let expanded = open.contains(section.id)
        HStack(spacing: 10) {
            Mark(
                label: "Include cache of " + info.name,
                value: kept == 0 ? .off : kept == section.items.count ? .on : .mixed
            ) { set(section.items, kept: kept < section.items.count) }
            Button {
                withAnimation(still ? nil : Motion.touch) {
                    if expanded { open.remove(section.id) } else { open.insert(section.id) }
                }
            } label: {
                HStack(spacing: 12) {
                    AppIcon(info: info, size: 32)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(info.name).font(Face.text(14, .bold)).lineLimit(1).truncationMode(.middle)
                        Text("Cache · \(Fmt.count(kept)) of \(Fmt.items(section.items.count))").secondaryText(12)
                    }
                    Spacer(minLength: 8)
                    Text(Fmt.bytes(section.bytes)).font(Face.text(14, .bold)).monospacedDigit()
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Ink.muted).rotationEffect(.degrees(expanded ? 90 : 0))
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint(expanded ? "Hide files" : "Show files")
        }.padding(.horizontal, 10).frame(height: 54).rowSurface()
        if expanded {
            ForEach(section.items) { item in
                let kept = !removed.contains(item.id)
                HStack(spacing: 10) {
                    Mark(label: "Include " + item.name, value: kept ? .on : .off) { set([item], kept: !kept) }
                    Text(item.path.replacingOccurrences(of: review.scope.caches + "/" + section.origin + "/", with: ""))
                        .secondaryText(12).lineLimit(1).truncationMode(.middle).help(item.path)
                    Spacer()
                    Text(Fmt.bytes(item.bytes)).secondaryText(12).monospacedDigit()
                }.padding(.leading, 44).padding(.trailing, 12).frame(height: 32)
            }
        }
    }
}

/// The result first, in one figure. Then what needs attention, and each item with the way back beside it.
struct CleanupReport: View {
    @Environment(LibraryModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(Monitor.self) private var monitor
    @State private var askBin = false

    var body: some View {
        let sent = model.report.filter { $0.state == .moved }
        let restored = model.report.count { $0.state == .restored }
        let kept = model.report.count { $0.state == .refused || $0.state == .stopped }
        let restorable = model.emptied ? [] : Set(model.report.filter(\.canRestore).map(\.id))
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 20) {
                mark(sent: sent.count, restored: restored)
                VStack(alignment: .leading, spacing: 0) {
                    if !sent.isEmpty {
                        RollingFigure(Fmt.bytes(sent.reduce(0) { $0 + $1.item.bytes }), size: 52)
                        Text(model.emptied ? "erased. The Trash is empty." : "in the Trash. Empty it to free the space.")
                            .secondaryText(14).accessibilityIdentifier("trash-state")
                    } else if restored > 0 {
                        RollingFigure(Fmt.items(restored), size: 52)
                        Text("back in place").secondaryText(14)
                    } else {
                        Text("Nothing moved").font(Face.display(36))
                        Text("See why below").secondaryText(14)
                    }
                }
                Spacer()
                HStack(spacing: 22) {
                    if !sent.isEmpty { Fact("Moved", Fmt.count(sent.count), tint: Ink.mint) }
                    if kept > 0 { Fact("Kept", Fmt.count(kept), tint: Ink.coral) }
                    if restored > 0 && !sent.isEmpty { Fact("Restored", Fmt.count(restored), tint: Ink.violet) }
                    Fact("Free now", monitor.disk.map { Fmt.bytes($0.free) } ?? "—")
                }
            }.lineLimit(1).padding(.top, 6)
            if model.report.contains(where: \.denied) { denied }
            if let problem = model.emptyProblem {
                Note(problem, symbol: "exclamationmark.triangle", tint: Ink.gold)
                    .accessibilityIdentifier("empty-problem")
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    // What needs attention first.
                    let order = model.report.filter { $0.failure != nil } + model.report.filter { $0.failure == nil }
                    ForEach(Array(order.enumerated()), id: \.element.id) { index, result in
                        row(result).entrance(index + 2)
                    }
                }
            }.padding(.horizontal, -10)
            HStack(spacing: 10) {
                if !restorable.isEmpty {
                    Button(model.restoring ? "Restoring…" : "Undo") { model.restore(restorable, monitor: monitor) }
                        .buttonStyle(ActionStyle()).disabled(model.restoring).accessibilityIdentifier("undo-trash")
                }
                Button("Open Trash") {
                    NSWorkspace.shared.open(
                        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
                }.buttonStyle(ActionStyle(quiet: true))
                if !sent.isEmpty && !model.emptied {
                    Button(model.emptying ? "Emptying…" : "Empty Trash…") { askBin = true }
                        .buttonStyle(ActionStyle()).disabled(model.emptying || model.restoring)
                        .accessibilityIdentifier("empty-trash")
                }
                Spacer()
                Button("Choose folders") {
                    model.reset()
                    router.go(.storage)
                }.buttonStyle(ActionStyle(quiet: true)).disabled(model.restoring)
                Button("Scan again") { model.scan() }.buttonStyle(ActionStyle(primary: true)).disabled(model.restoring)
            }
        }.modifier(EmptyBinAlert(shown: $askBin))
    }

    /// Drawn again when the state changes, as after an undo.
    @ViewBuilder private func mark(sent: Int, restored: Int) -> some View {
        if sent > 0 {
            DoneMark().id("sent")
        } else if restored > 0 {
            DoneMark(color: Ink.violet, symbol: "arrow.uturn.backward").id("restored")
        } else {
            DoneMark(color: Ink.coral, symbol: "exclamationmark").id("kept")
        }
    }

    private var denied: some View {
        HStack(spacing: 10) {
            Note("macOS did not allow some items. Allow Brisa and scan again.", symbol: "hand.raised", tint: Ink.coral)
            if model.report.contains(where: { $0.denied && $0.item.kind == .application }) {
                Button("App Management") { Engine.shared.guide.start(.apps) }.buttonStyle(ActionStyle())
            }
            if model.report.contains(where: { $0.denied && $0.item.kind != .application }) {
                Button("Files and Folders") { PrivacyPane.files.open() }.buttonStyle(ActionStyle())
            }
        }
    }

    private func row(_ result: Outcome) -> some View {
        let (symbol, tint, state): (String, Color, String) =
            switch result.state {
            case .moved: ("checkmark.circle.fill", Ink.mint, model.emptied ? "Erased" : "In the Trash")
            case .restored: ("arrow.uturn.backward.circle.fill", Ink.violet, "Restored")
            case .refused: ("exclamationmark.triangle.fill", Ink.coral, "Kept")
            case .stopped: ("pause.circle.fill", Ink.gold, "Not processed")
            }
        return HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(tint).frame(width: 20)
                .accessibilityLabel(state)
            if result.item.origin.isEmpty {
                ItemIcon(item: result.item, size: 28)
            } else {
                AppIcon(info: AppInfo.find(result.item.origin), size: 28)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(result.item.title).font(Face.text(14, .bold)).lineLimit(1).truncationMode(.middle)
                if let failure = result.failure {
                    // It already says where the item is now.
                    Text(failure).font(Face.text(12)).foregroundStyle(tint == Ink.mint ? Ink.coral : tint)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(Fmt.path(result.item.path, home: model.home)).secondaryText(12).lineLimit(1)
                        .truncationMode(.middle).textSelection(.enabled)
                }
            }
            Spacer(minLength: 8)
            Text(Fmt.bytes(result.item.bytes)).font(Face.text(13, .bold)).monospacedDigit()
            if result.canRestore && !model.emptied {
                Button("Restore") { model.restore([result.id], monitor: monitor) }
                    .buttonStyle(ActionStyle(quiet: true))
                    .disabled(model.restoring).accessibilityLabel("Restore " + result.item.name)
            }
        }.padding(.horizontal, 12).padding(.vertical, 8).rowSurface().help(result.item.path)
    }
}

/// The only action of Brisa without a way back, so it says exactly what goes and waits for a clear yes.
struct EmptyBinAlert: ViewModifier {
    @Environment(LibraryModel.self) private var model
    @Environment(Monitor.self) private var monitor
    @Binding var shown: Bool
    func body(content: Content) -> some View {
        content.alert("Empty the Trash?", isPresented: $shown) {
            Button("Cancel", role: .cancel) {}
            Button("Erase everything", role: .destructive) { model.emptyBin(monitor: monitor) }
        } message: {
            Text(
                (model.bin.map { "\(Fmt.items($0)) will be erased" } ?? "Everything in the Trash will be erased")
                    + " for good, including what was there before. You cannot undo this.")
        }
    }
}
