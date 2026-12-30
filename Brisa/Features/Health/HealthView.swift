import BrisaCore
import SwiftUI

/// The battery and the disks.
struct HealthView: View {
    @Environment(Health.self) private var health
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Health") { EmptyView() }
            Spacer()
        }.padding(.horizontal, 32).padding(.bottom, 28)
    }
}
