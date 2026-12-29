import BrisaCore
import SwiftUI

struct ReviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let review: Review
    let confirm: (Bool) -> Void
    @State private var askForApps = false
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Confirmar envio à Lixeira").pageTitle()
            Text("\(review.items.count) itens · \(Fmt.bytes(review.bytes)) estimados").sectionTitle()
            Note(
                "Os arquivos permanecerão na Lixeira até que você a esvazie. O espaço livre pode não mudar. Você pode cancelar agora sem mover nada.",
                tint: Ink.coral)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(review.items) { item in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Label(item.name, systemImage: Fmt.icon(item)).fontWeight(.semibold)
                                Spacer()
                                Text(Fmt.bytes(item.bytes)).monospacedDigit()
                            }
                            Text(item.path).textSelection(.enabled).secondaryText()
                            Text(
                                item.type + " · "
                                    + item.reasons(review.criteria).map(\.rawValue).joined(separator: " · ")
                            )
                            .foregroundStyle(Ink.violet)
                            Text(item.risk.label + " · " + item.impact).secondaryText()
                        }
                        Divider()
                    }
                }.padding(16)
            }.card()
            HStack {
                Button("Cancelar") { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Spacer()
                Button(review.hasApps ? "Confirmar e revisar apps…" : "Mover para a Lixeira") {
                    if review.hasApps { askForApps = true } else { confirm(false) }
                }.buttonStyle(ActionStyle(primary: true))
            }
        }.padding(24).frame(width: 650, height: 520).background(Ink.background)
            .alert("Remover também os aplicativos?", isPresented: $askForApps) {
                Button("Voltar", role: .cancel) {}
                Button("Mover seleção à Lixeira", role: .destructive) { confirm(true) }
            } message: {
                Text(
                    "Somente os pacotes marcados serão removidos, sem buscar ou apagar arquivos associados.\n\n"
                        + review.items.filter { $0.kind == .application }.map(\.name).joined(separator: "\n"))
            }
    }
}

struct CleanupReport: View {
    @Environment(LibraryModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(Monitor.self) private var monitor

    var body: some View {
        let sent = model.report.filter { $0.failure == nil }
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Stat(title: "Enviados à Lixeira", value: String(sent.count), tint: Ink.mint)
                Stat(title: "Tamanho estimado", value: Fmt.bytes(sent.reduce(0) { $0 + $1.item.bytes }))
                Stat(title: "Não movidos", value: String(model.report.count - sent.count), tint: Ink.coral)
                Stat(title: "Livre agora", value: monitor.disk.map { Fmt.bytes($0.free) } ?? "—")
            }.padding(18).card()
            Note(
                "Para recuperar, abra a Lixeira no Dock e escolha Colocar de Volta, quando disponível. Mover itens não libera espaço imediatamente."
            )
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(model.report) { result in
                        VStack(alignment: .leading, spacing: 5) {
                            Label(
                                result.item.path,
                                systemImage: result.failure == nil
                                    ? "checkmark.circle" : "exclamationmark.triangle"
                            )
                            .foregroundStyle(result.failure == nil ? Ink.mint : Ink.coral).textSelection(.enabled)
                            Text(result.failure ?? "Enviado à Lixeira · " + Fmt.bytes(result.item.bytes))
                                .secondaryText()
                        }
                        Divider()
                    }
                }.padding(16)
            }.card()
            Button("Nova análise") {
                model.reset()
                router.go(.storage)
            }.buttonStyle(ActionStyle(primary: true))
        }
    }
}
