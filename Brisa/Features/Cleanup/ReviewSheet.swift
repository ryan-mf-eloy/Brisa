import BrisaCore
import SwiftUI

struct ReviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let review: Review
    let confirm: (Review, Bool) -> Void
    @State private var removed = Set<Int64>()
    @State private var askForApps = false
    @State private var open = Set<String>()

    /// Cache files of one app read as a single line. Personal files and apps always appear one by one.
    private struct Section: Identifiable {
        let origin: String
        let items: [Entry]
        var id: String { origin.isEmpty ? "item-\(items[0].id)" : origin }
        var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    }
    private let sections: [Section]

    init(review: Review, confirm: @escaping (Review, Bool) -> Void) {
        self.review = review
        self.confirm = confirm
        let caches = Dictionary(grouping: review.items.filter { !$0.origin.isEmpty }, by: \.origin)
        // Items that deserve more attention come first.
        let single = review.items.filter { $0.origin.isEmpty }.sorted {
            $0.risk.rawValue == $1.risk.rawValue ? $0.bytes > $1.bytes : $0.risk.rawValue > $1.risk.rawValue
        }
        sections =
            single.map { Section(origin: "", items: [$0]) }
            + caches.map { Section(origin: $0.key, items: $0.value.sorted { $0.bytes > $1.bytes }) }
            .sorted { $0.bytes > $1.bytes }
    }

    var body: some View {
        let final = review.removing(removed)
        let count = final?.items.count ?? 0
        let high = final?.items.filter { $0.risk == .high }.count ?? 0
        VStack(alignment: .leading, spacing: 16) {
            Text("Confirmar envio à Lixeira").pageTitle()
            HStack(spacing: 18) {
                Stat(title: "Itens", value: Fmt.count(count))
                Stat(title: "Tamanho estimado", value: Fmt.bytes(final?.bytes ?? 0), tint: Ink.violet)
                Stat(title: "Risco alto", value: Fmt.count(high), tint: high > 0 ? Ink.coral : Ink.text)
            }.padding(16).card()
            Note(
                "Os itens ficam na Lixeira até você esvaziá-la, e só então o espaço é liberado. Desmarque aqui o que quiser manter.",
                tint: Ink.gold)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(sections) { section in
                        if section.origin.isEmpty { single(section.items[0]) } else { group(section) }
                        Divider()
                    }
                }
            }.card()
            HStack {
                Button("Cancelar") { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Spacer()
                Button(title(count, apps: final?.hasApps == true)) {
                    guard let final else { return }
                    if final.hasApps { askForApps = true } else { confirm(final, false) }
                }.buttonStyle(ActionStyle(primary: true)).disabled(final == nil)
                    .accessibilityIdentifier("confirm-trash")
            }
        }.padding(24).frame(width: 700, height: 600).background(Ink.background).foregroundStyle(Ink.text)
            .alert("Remover também os aplicativos?", isPresented: $askForApps) {
                Button("Voltar", role: .cancel) {}
                Button("Mover seleção à Lixeira", role: .destructive) { if let final { confirm(final, true) } }
            } message: {
                Text(
                    "Somente os pacotes marcados serão removidos, sem buscar ou apagar arquivos associados.\n\n"
                        + (final?.items ?? []).filter { $0.kind == .application }.map(\.name).joined(separator: "\n"))
            }
    }

    private func title(_ count: Int, apps: Bool) -> String {
        if count == 0 { return "Nada para mover" }
        return apps ? "Confirmar e revisar apps…" : "Mover \(Fmt.items(count)) para a Lixeira"
    }
    private func set(_ items: [Entry], kept: Bool) {
        for item in items { if kept { removed.remove(item.id) } else { removed.insert(item.id) } }
    }

    private func single(_ item: Entry) -> some View {
        let kept = !removed.contains(item.id)
        return HStack(alignment: .top, spacing: 10) {
            Mark(label: "Incluir " + item.name, value: kept ? .on : .off) { set([item], kept: !kept) }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 10) {
                    Label(item.name, systemImage: Fmt.icon(item)).fontWeight(.semibold).lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    RiskBadge(item: item)
                    Text(Fmt.bytes(item.bytes)).monospacedDigit()
                }
                Text(item.path).textSelection(.enabled).secondaryText(12)
                Text(
                    item.reasons(review.criteria).map(\.rawValue).joined(separator: ", ")
                        + " · modificado em " + Fmt.date(item.date) + ". " + item.impact
                ).secondaryText(12).fixedSize(horizontal: false, vertical: true)
            }.padding(.top, 5).opacity(kept ? 1 : 0.5)
        }.padding(.horizontal, 12).padding(.vertical, 9)
    }

    @ViewBuilder private func group(_ section: Section) -> some View {
        let info = AppInfo.find(section.origin)
        let kept = section.items.count { !removed.contains($0.id) }
        let expanded = open.contains(section.id)
        HStack(spacing: 10) {
            Mark(
                label: "Incluir cache de " + info.name,
                value: kept == 0 ? .off : kept == section.items.count ? .on : .mixed
            ) { set(section.items, kept: kept < section.items.count) }
            Button {
                if expanded { open.remove(section.id) } else { open.insert(section.id) }
            } label: {
                HStack(spacing: 10) {
                    AppIcon(info: info, size: 26)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Cache de " + info.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                        Text("\(Fmt.count(kept)) de \(Fmt.items(section.items.count))").secondaryText(12)
                    }
                    Spacer()
                    RiskBadge(item: section.items[0])
                    Text(Fmt.bytes(section.bytes)).monospacedDigit()
                    Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.caption)
                        .foregroundStyle(Ink.muted)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint(expanded ? "Ocultar arquivos" : "Mostrar arquivos")
        }.padding(.horizontal, 12).padding(.vertical, 9)
        if expanded {
            ForEach(section.items) { item in
                let kept = !removed.contains(item.id)
                HStack(spacing: 10) {
                    Mark(label: "Incluir " + item.name, value: kept ? .on : .off) { set([item], kept: !kept) }
                    Text(item.path.replacingOccurrences(of: review.scope.caches + "/" + section.origin + "/", with: ""))
                        .secondaryText(12).lineLimit(1).truncationMode(.middle).help(item.path)
                    Spacer()
                    Text(Fmt.bytes(item.bytes)).secondaryText(12).monospacedDigit()
                }.padding(.leading, 44).padding(.trailing, 12).frame(height: 32)
            }
        }
    }
}

struct CleanupReport: View {
    @Environment(LibraryModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(Monitor.self) private var monitor

    var body: some View {
        let sent = model.report.filter { $0.state == .moved }
        let restored = model.report.count { $0.state == .restored }
        let kept = model.report.count { $0.state == .refused || $0.state == .stopped }
        let restorable = Set(model.report.filter(\.canRestore).map(\.id))
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 18) {
                Stat(title: "Na Lixeira", value: Fmt.count(sent.count), tint: Ink.mint)
                Stat(title: "Tamanho estimado", value: Fmt.bytes(sent.reduce(0) { $0 + $1.item.bytes }))
                Stat(title: "Não movidos", value: Fmt.count(kept), tint: kept > 0 ? Ink.coral : Ink.text)
                if restored > 0 { Stat(title: "Devolvidos", value: Fmt.count(restored), tint: Ink.violet) }
                Stat(title: "Livre agora", value: monitor.disk.map { Fmt.bytes($0.free) } ?? "—")
            }.padding(18).card()
            Note(
                sent.isEmpty
                    ? "Nenhum item desta limpeza está na Lixeira."
                    : "O espaço só é liberado quando você esvazia a Lixeira. Até lá, é possível devolver os itens ao local original."
            )
            if model.report.contains(where: \.denied) {
                HStack(spacing: 10) {
                    Note(
                        "O macOS negou a remoção de alguns itens. Se quiser liberar, ajuste a permissão do Brisa e analise novamente.",
                        symbol: "hand.raised", tint: Ink.coral)
                    if model.report.contains(where: { $0.denied && $0.item.kind == .application }) {
                        Button("Gerenciamento de Apps") { PrivacyPane.apps.open() }.buttonStyle(ActionStyle())
                    }
                    if model.report.contains(where: { $0.denied && $0.item.kind != .application }) {
                        Button("Arquivos e Pastas") { PrivacyPane.files.open() }.buttonStyle(ActionStyle())
                    }
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    // What needs attention first.
                    ForEach(model.report.filter { $0.failure != nil } + model.report.filter { $0.failure == nil }) {
                        result in
                        row(result)
                        Divider()
                    }
                }
            }.card()
            HStack(spacing: 10) {
                if !restorable.isEmpty {
                    Button(model.restoring ? "Devolvendo…" : "Desfazer envio") {
                        model.restore(restorable, monitor: monitor)
                    }.buttonStyle(ActionStyle()).disabled(model.restoring).accessibilityIdentifier("undo-trash")
                }
                Button("Abrir Lixeira") {
                    NSWorkspace.shared.open(
                        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
                }.buttonStyle(ActionStyle())
                Spacer()
                Button("Escolher locais") {
                    model.reset()
                    router.go(.storage)
                }.buttonStyle(ActionStyle()).disabled(model.restoring)
                Button("Analisar novamente") {
                    model.scan()
                    router.go(.storage)
                }.buttonStyle(ActionStyle(primary: true)).disabled(model.restoring)
            }
        }
    }

    private func row(_ result: Outcome) -> some View {
        let (symbol, tint, text): (String, Color, String) =
            switch result.state {
            case .moved: ("checkmark.circle.fill", Ink.mint, "Na Lixeira")
            case .restored: ("arrow.uturn.backward.circle.fill", Ink.violet, "Devolvido ao local original")
            case .refused: ("exclamationmark.triangle.fill", Ink.coral, "Não movido")
            case .stopped: ("pause.circle.fill", Ink.gold, "Não processado")
            }
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(result.item.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(Fmt.bytes(result.item.bytes)).secondaryText(12).monospacedDigit()
                }
                Text(result.item.path).secondaryText(12).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    .help(result.item.path)
                Text(result.failure ?? text).font(.system(size: 12))
                    .foregroundStyle(result.failure == nil ? Ink.muted : tint == Ink.mint ? Ink.coral : tint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if result.canRestore {
                Button("Devolver") { model.restore([result.id], monitor: monitor) }.buttonStyle(ActionStyle())
                    .disabled(model.restoring).accessibilityLabel("Devolver " + result.item.name)
            }
        }.padding(.horizontal, 16).padding(.vertical, 10)
    }
}
