import BrisaCore
import SwiftUI

/// Everything that was asked before, beside the conversation. It never leaves this Mac.
struct HistoryView: View {
    @Environment(Talk.self) private var talk
    @Environment(Router.self) private var router
    private enum Question { case delete(Conversations.Line), deleteAll, stop }
    @State private var question: Question?
    @State private var renaming: Conversations.Line?
    @State private var name = ""

    private var history: Conversations { talk.history }

    var body: some View {
        let groups = Self.groups(history.find(router.search))
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                SearchField(placeholder: "Search", fill: Ink.track)
                options
            }.padding(.leading, 4)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(groups, id: \.title) { group in
                        Text(group.title).secondaryText(11).padding(.leading, 10).padding(.top, 10).padding(.bottom, 4)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(group.lines) { line in
                            HistoryRow(
                                line: line, rename: { rename(line) }, delete: { question = .delete(line) })
                        }
                    }
                    if groups.isEmpty && !router.search.isEmpty {
                        Text("Nothing found").secondaryText().frame(maxWidth: .infinity).padding(.top, 24)
                    }
                }
            }.scrollIndicators(.never)
            footer
        }
        .padding(10).frame(maxHeight: .infinity, alignment: .top).card()
        .alert("Rename the conversation", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { line in
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { talk.rename(line.id, name) }
        }
        .alert(title, isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }), presenting: question) { item in
            switch item {
            case .delete(let line):
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) { talk.delete(line.id) }
            case .deleteAll:
                Button("Cancel", role: .cancel) {}
                Button("Delete all", role: .destructive) { talk.deleteAll() }
            case .stop:
                Button("Keep them", role: .cancel) {}
                Button("Delete all", role: .destructive) { talk.deleteAll() }
            }
        } message: { item in
            switch item {
            case .delete, .deleteAll: Text("It is erased from this Mac, without passing through the Trash, and cannot come back.")
            case .stop: Text("From now on nothing is kept. The \(Fmt.count(history.list.count)) kept before can stay or go.")
            }
        }
    }

    private var title: String {
        switch question {
        case .delete(let line): "Delete “\(line.title)”?"
        case .deleteAll: "Delete every conversation?"
        case .stop: "Delete the old conversations too?"
        case nil: ""
        }
    }

    private func rename(_ line: Conversations.Line) {
        name = line.title
        renaming = line
    }

    private var options: some View {
        Menu {
            Toggle(
                "Keep conversations on this Mac",
                isOn: Binding(
                    get: { history.keeps },
                    set: { on in
                        history.keeps = on
                        if !on && !history.list.isEmpty { question = .stop }
                    }))
            Divider()
            Button("Delete all…") { question = .deleteAll }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.muted)
                .frame(width: 28, height: 34).contentShape(Rectangle())
        }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain).fixedSize()
            .accessibilityLabel("Options of the history").accessibilityIdentifier("history-options")
    }

    @ViewBuilder private var footer: some View {
        if !history.keeps {
            Text("New conversations are not kept").secondaryText(11).padding(.leading, 10).padding(.bottom, 2)
        }
        if history.damaged > 0 {
            HStack(spacing: 0) {
                Text(history.damaged == 1 ? "1 could not be read" : "\(Fmt.count(history.damaged)) could not be read").secondaryText(11)
                InfoTip("A file of the history is damaged. Brisa leaves it where it is, and “Delete all” takes it out.")
            }.padding(.leading, 10)
        }
    }

    // MARK: Days

    struct Group {
        let title: String
        var lines: [Conversations.Line]
    }

    static func groups(_ lines: [Conversations.Line], now: Date = Date()) -> [Group] {
        var groups = [Group]()
        for line in lines {
            let title = period(line.updated, now)
            if groups.last?.title == title { groups[groups.count - 1].lines.append(line) } else { groups.append(Group(title: title, lines: [line])) }
        }
        return groups
    }

    private static func period(_ date: Date, _ now: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) || date > now { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday" }
        if now.timeIntervalSince(date) < 7 * 86_400 { return "Last 7 days" }
        let style = Date.FormatStyle(locale: Fmt.locale).month(.wide)
        return date.formatted(calendar.isDate(date, equalTo: now, toGranularity: .year) ? style : style.year())
    }
}

private struct HistoryRow: View {
    @Environment(Talk.self) private var talk
    @Environment(Router.self) private var router
    let line: Conversations.Line
    let rename, delete: () -> Void
    @State private var hovering = false

    private var moment: String {
        let style = Date.FormatStyle(locale: Fmt.locale)
        if Calendar.current.isDateInToday(line.updated) || Calendar.current.isDateInYesterday(line.updated) {
            return line.updated.formatted(Date.FormatStyle(locale: Locale(identifier: "en_GB")).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        }
        return line.updated.formatted(
            Date().timeIntervalSince(line.updated) < 7 * 86_400 ? style.weekday(.wide) : style.month(.abbreviated).day())
    }

    var body: some View {
        Button {
            Task { await talk.open(line.id) }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(line.title).font(Face.text(13, .medium)).lineLimit(1).padding(.trailing, 18)
                HStack(spacing: 4) {
                    ForEach(line.authors) { AssistantLogo(assistant: $0.assistant, size: 18) }
                    Text(moment).secondaryText(11).padding(.leading, line.authors.isEmpty ? 0 : 3)
                }
            }.padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                .rowSurface(active: talk.current.id == line.id)
        }.buttonStyle(.plain).accessibilityLabel(line.title)
            .accessibilityValue((line.authors.map(\.rawValue) + [moment]).joined(separator: ", "))
            .accessibilityAddTraits(talk.current.id == line.id ? .isSelected : []).accessibilityIdentifier("conversation")
            .overlay(alignment: .topTrailing) { more }.contextMenu { choices }.onHover { hovering = $0 }
    }

    private var more: some View {
        Menu { choices } label: {
            Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.muted)
                .frame(width: 26, height: 30).contentShape(Rectangle())
        }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain).fixedSize().opacity(hovering ? 1 : 0)
            .accessibilityLabel("Options of “\(line.title)”").accessibilityIdentifier("conversation-options")
    }

    @ViewBuilder private var choices: some View {
        Button("Rename…", action: rename)
        Button("Delete…", role: .destructive, action: delete)
    }
}
