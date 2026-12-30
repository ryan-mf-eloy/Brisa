import BrisaCore
import SwiftUI

/// The part of the settings about alerts: one line, and the details only for who asks.
struct AlertSettings: View {
    @Environment(Alerts.self) private var alerts
    @Environment(\.still) private var still
    @State private var details = false

    var body: some View {
        @Bindable var alerts = alerts
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Toggle("Alerts", isOn: $alerts.on).accessibilityIdentifier("alerts-on")
                Spacer(minLength: 0)
                if alerts.on {
                    Button(details ? "Done" : "Choose") {
                        withAnimation(still ? nil : Motion.touch) { details.toggle() }
                    }.buttonStyle(LinkStyle()).accessibilityIdentifier("alerts-choose")
                }
            }
            if alerts.on && details {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(AlertGroup.allCases) { group in
                        Toggle(group.title, isOn: Binding(get: { alerts.hears(group) }, set: { alerts.set(group, $0) }))
                            .accessibilityIdentifier("alerts-" + group.rawValue)
                        if group == .connection && alerts.hears(group) { page.padding(.leading, 28) }
                    }
                    if !alerts.log.muted.isEmpty {
                        HStack {
                            Text("Silent: " + alerts.log.muted.values.sorted().joined(separator: ", ")).secondaryText(12).lineLimit(2)
                            Spacer(minLength: 8)
                            Button("Hear again") { alerts.unmuteAll() }.buttonStyle(LinkStyle())
                        }
                    }
                }.padding(.leading, 28)
            }
            AlertDoor()
        }
    }

    /// The only time the alerts use the internet, and the person may say no.
    private var page: some View {
        @Bindable var alerts = alerts
        return HStack(spacing: 2) {
            Toggle("Confirm with Apple", isOn: $alerts.usesPage).accessibilityIdentifier("alerts-page")
            InfoTip(
                "Brisa follows the connections your apps already have, and sends nothing. Only when they stop getting "
                    + "answers, it asks Apple for the small page macOS uses to test a network. Then an outage is not "
                    + "confused with one site that is down.")
        }.frame(height: 18)
    }
}
