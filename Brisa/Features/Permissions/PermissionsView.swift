import SwiftUI

/// Opens by itself only the first time, and later from the settings, the overview and the security screen.
struct PermissionSheet: ViewModifier {
    @Environment(Permissions.self) private var permissions
    @Environment(Router.self) private var router
    @Environment(Monitor.self) private var monitor
    func body(content: Content) -> some View {
        @Bindable var router = router
        content.sheet(isPresented: $router.permissions) { PermissionsView() }
            .task {
                let returning = UserDefaults.standard.bool(forKey: Guide.returning)
                if returning && UserDefaults.standard.string(forKey: Guide.last) == PrivacyPane.apps.rawValue { Permissions.remember() }
                UserDefaults.standard.removeObject(forKey: Guide.last)
                await permissions.refresh()
                if returning { UserDefaults.standard.removeObject(forKey: Guide.returning) }
                if permissions.never || returning {
                    UserDefaults.standard.set(true, forKey: Permissions.seen)
                    router.permissions = true
                }
            }
            // The person comes back from System Settings.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { await permissions.refresh() }
            }
    }
}

/// What Brisa needs, why, and one button for each. macOS always asks the person, never Brisa.
struct PermissionsView: View {
    @Environment(Permissions.self) private var permissions
    @Environment(Guide.self) private var guide
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Permissions.quiet) private var quiet = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("What Brisa may see").font(Face.display(30))
                Text("Brisa works without these, and sees less. Everything stays on this Mac.").secondaryText(14)
            }
            VStack(spacing: 2) {
                row(
                    "externaldrive.fill", "Full Disk Access", "Measures every folder, and lets the malware scan read all of them.",
                    permissions.disk, "Open Settings", "disk"
                ) { guide.start(.disk) }
                row(
                    "folder", "Downloads, Documents and Desktop", "For the scans, when full access is off.",
                    permissions.folders, permissions.folders == .off ? "Open Settings" : "Allow", "folders"
                ) { Task { await permissions.askFolders() } }
                row(
                    "trash", "Finder", "Empties the Trash, and removes apps that need your password.",
                    permissions.finder, permissions.finder == .off ? "Open Settings" : "Allow", "finder"
                ) { Task { await permissions.askFinder() } }
                row(
                    "app.dashed", "App Management",
                    permissions.apps == nil
                        ? "Moves apps to the Trash. macOS asks the first time, and confirms it here only with Full Disk Access."
                        : "macOS asks the first time Brisa moves an app to the Trash.",
                    permissions.apps, "Open Settings", "apps"
                ) { guide.start(.apps) }
                row(
                    "bell", "Notifications", permissions.askingNotices ? "Answer at the top of the screen." : "Tells you what cannot wait, also with the window closed.",
                    permissions.notices, permissions.notices == .off ? "Open Settings" : "Allow", "notifications"
                ) { Task { await permissions.askNotices() } }
            }.padding(8).card()
            if permissions.disk == .old || permissions.apps == .old {
                Note(
                    Signature.passing
                        ? "macOS ties a permission to the signature of the app, and each build of this copy has a new one. The list shows the old one turned on. To keep them, run Tools/keep_permissions.sh of the project once and build again."
                        : "The list of macOS still shows the build before this one, turned on. The guide takes it out and puts this one in.",
                    symbol: "signature", tint: Ink.gold
                ).accessibilityIdentifier("permissions-note")
            } else if !permissions.disk.given {
                Note("A guide opens beside System Settings. Drag Brisa from it into the list.", symbol: "hand.draw", tint: Ink.gold)
            }
            HStack(spacing: 10) {
                if permissions.missing { Toggle("Do not remind me", isOn: $quiet).toggleStyle(MarkToggle()).font(Face.text(13)) }
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("permissions-done")
            }
        }.padding(28).frame(width: 620).background(Ink.background).foregroundStyle(Ink.text).font(Face.text())
            .task { await permissions.refresh() }
    }

    private func words(_ state: Permissions.State?) -> String? {
        switch state {
        case .later: "Allowed. It counts from the next time Brisa opens."
        case .old: "Allowed for the build before this one. This one needs it too."
        case .added: "You put Brisa in the list. macOS confirms it only with Full Disk Access."
        default: nil
        }
    }

    private func row(
        _ symbol: String, _ title: String, _ reason: String, _ state: Permissions.State?, _ action: String, _ id: String,
        run: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 14) {
            TileIcon(symbol: symbol, size: 38).foregroundStyle(state?.given == true ? Ink.mint : Ink.muted)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Face.text(14, .bold))
                Text(words(state) ?? reason)
                    .secondaryText(12).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if state == .on {
                Label("Allowed", systemImage: "checkmark.circle.fill").font(Face.text(12, .medium)).foregroundStyle(Ink.mint)
                    .fixedSize()
            } else if state == .added {
                Button("Added", systemImage: "checkmark.circle", action: run).labelStyle(.titleAndIcon).buttonStyle(ActionStyle(quiet: true))
                    .help("You put Brisa in this list. Click to see it.").accessibilityIdentifier("added-" + id)
            } else if state == .later {
                Button("Reopen Brisa") {
                    // It comes back to this same place.
                    UserDefaults.standard.set(true, forKey: Guide.returning)
                    guide.reopen()
                }.buttonStyle(ActionStyle(primary: true)).accessibilityIdentifier("reopen-" + id)
            } else {
                Button(action, action: run).buttonStyle(ActionStyle(primary: id == "disk", quiet: state == nil)).disabled(permissions.asking || id == "notifications" && permissions.askingNotices)
                    .accessibilityIdentifier("allow-" + id)
            }
        }.padding(.horizontal, 12).frame(minHeight: 64).rowSurface().accessibilityElement(children: .contain)
    }
}
