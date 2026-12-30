import BrisaCore
import SwiftUI

struct StorageView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(Monitor.self) private var monitor
    @Environment(\.still) private var still
    @State private var issues = false
    @State private var confirmReset = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Storage") {
                if model.status.skipped > 0 && !model.busy {
                    Button {
                        issues = true
                    } label: {
                        Label(Fmt.count(model.status.skipped) + " skipped", systemImage: "exclamationmark.triangle")
                    }.buttonStyle(ActionStyle(quiet: true)).accessibilityIdentifier("skipped")
                }
                if model.hasResults {
                    Button("New scan") {
                        if model.selected.isEmpty {
                            model.reset()
                            router.search = ""
                        } else {
                            confirmReset = true
                        }
                    }.buttonStyle(ActionStyle()).disabled(model.cleaning).accessibilityIdentifier("new-scan")
                    Button("Review files") { router.go(.cleanup) }
                        .buttonStyle(ActionStyle(primary: true)).disabled(!model.canReview)
                        .accessibilityIdentifier("review-files")
                }
            }
            if let error = model.errorText {
                Note(error, symbol: "exclamationmark.triangle", tint: Ink.coral).transition(.opacity)
            }
            if model.cleaning {
                EmptyPane(
                    symbol: "trash", title: "Moving items to the Trash", text: "You can scan again when it ends.",
                    tint: Ink.mint
                ) {
                    Button("Follow") { router.go(.cleanup) }.buttonStyle(ActionStyle(primary: true))
                }
            } else if model.busy {
                ScanProgress().entrance()
            } else if model.hasResults {
                metrics.entrance()
                Explorer().id(model.scanID).entrance(1)
            } else {
                setup
            }
        }
        .padding(.horizontal, 32).padding(.bottom, 24)
        .sheet(isPresented: $issues) { SkippedList(status: model.status) { issues = false } }
        .alert("Discard the current selection?", isPresented: $confirmReset) {
            Button("Cancel", role: .cancel) {}
            Button("Discard") {
                model.reset()
                router.search = ""
            }
        } message: {
            Text("Only the scan and the marks are discarded. Your files stay as they are.")
        }
    }

    // MARK: Before the scan

    private var setup: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let volume = monitor.disk {
                VolumeStats(volume: volume).padding(.top, 10).padding(.bottom, 30).entrance()
            }
            HStack(spacing: 14) {
                ChoiceCard(
                    symbol: "folder", title: "Quick scan", text: "Only the folders you pick", active: !model.deep
                ) { deep(false) }.accessibilityIdentifier("scan-quick")
                ChoiceCard(
                    symbol: "internaldrive", title: "Deep scan", text: "The whole internal disk", active: model.deep
                ) { deep(true) }.accessibilityIdentifier("scan-deep")
            }.entrance(1)
            ScrollView {
                Group {
                    if model.deep { depth } else { places }
                }.padding(.top, 16)
            }.scrollBounceBehavior(.basedOnSize).entrance(2)
            HStack(spacing: 14) {
                Button("Start scan") {
                    router.search = ""
                    model.scan()
                }
                .buttonStyle(ActionStyle(primary: true)).disabled(!model.deep && model.chosen.isEmpty)
                .accessibilityIdentifier("start-scan")
                Chip("Read only", symbol: "eye", tint: Ink.mint)
                InfoTip(
                    "Nothing is moved or deleted. macOS may ask for access to some folders. If you say no, the scan goes on with the others."
                )
            }.padding(.top, 16).entrance(3)
        }
    }

    private func deep(_ value: Bool) {
        withAnimation(still ? nil : Motion.flow) { model.deep = value }
    }

    private var depth: some View {
        HStack(spacing: 10) {
            Chip("May take a while", symbol: "clock")
            Chip("System items are view only", symbol: "lock.fill")
            Chip("Skips cloud and external disks", symbol: "externaldrive")
            Spacer(minLength: 0)
        }.transition(.opacity)
    }

    private var places: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(model.defaults + model.extra, id: \.self) { path in
                HStack(spacing: 10) {
                    Toggle(
                        isOn: Binding(
                            get: { model.chosen.contains(path) },
                            set: { value in
                                if value { model.chosen.insert(path) } else { model.chosen.remove(path) }
                                Soundboard.shared.tap(value ? .mark : .unmark)
                            })
                    ) {
                        HStack(spacing: 10) {
                            Image(systemName: symbol(path)).foregroundStyle(Ink.muted).frame(width: 20)
                            Text(display(path)).font(Face.text(14, .bold))
                            Text(Fmt.path(path, home: model.home)).secondaryText(12).lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 0)
                        }
                    }.toggleStyle(MarkToggle()).help(path)
                    if model.extra.contains(path) {
                        Button {
                            withAnimation(still ? nil : Motion.touch) { model.removeExtra(path) }
                        } label: {
                            Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Ink.muted).frame(width: 24, height: 24).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Take off the list")
                            .accessibilityLabel("Take \(display(path)) off the list")
                    }
                }.padding(.horizontal, 10).frame(height: 42).rowSurface()
            }
            Button {
                model.choose()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "plus").font(.system(size: 12, weight: .semibold)).frame(width: 18)
                    Text("Add folder…").font(Face.text(14, .medium))
                    Spacer(minLength: 0)
                }.foregroundStyle(Ink.muted).padding(.horizontal, 10).frame(height: 42).contentShape(Rectangle())
                    .rowSurface()
            }.buttonStyle(.plain).help("You can also drop folders here from the Finder")
        }
        .padding(.horizontal, -10).transition(.opacity)
        .dropDestination(for: URL.self) { urls, _ in
            model.add(urls)
            return true
        }
    }

    private func symbol(_ path: String) -> String {
        path.hasSuffix("Library/Caches") ? "archivebox" : path.hasSuffix("Applications") ? "app.dashed" : "folder"
    }
    private func display(_ path: String) -> String {
        if path.hasSuffix("Library/Caches") { return "Caches" }
        if path == "/Applications" { return "Applications" }
        if path == model.home + "/Applications" { return "My applications" }
        return (path as NSString).lastPathComponent
    }

    // MARK: After the scan

    private var metrics: some View {
        let info = model.status
        return HStack(spacing: 24) {
            Fact("Found", Fmt.bytes(info.bytes), tint: Ink.violet)
            ForEach([Tier.recommended, .check, .high]) { tier in
                if let part = model.tiers[tier]?[.all], part.count > 0 {
                    Fact(tier.label, Fmt.bytes(part.bytes), tint: tier.color)
                }
            }
            if info.cancelled {
                Chip("Partial scan, view only", symbol: "eye", tint: Ink.gold)
            }
            InfoTip(explanation)
            Spacer(minLength: 0)
        }.frame(height: 28)
    }

    private var explanation: String {
        let info = model.status
        var text = "\(Fmt.items(info.visited)), \(info.cancelled ? "cancelled" : "finished") at \(Fmt.time(info.finished))."
        text += " Sizes are the estimated space on disk. Clones, snapshots and cloud files can change the total."
        if model.deep, let disk = monitor.disk {
            text += " The difference to the used space of the disk is \(Fmt.bytes(abs(disk.used - info.bytes)))."
        }
        if info.cancelled { text += " Finish a scan to clean up." }
        return text
    }
}

/// The scan while it runs, on the screen where the person started it.
struct ScanProgress: View {
    @Environment(LibraryModel.self) private var model
    var body: some View {
        let info = model.status
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            WindProgress().frame(width: 320, height: 182)
            Figure(Fmt.count(info.visited), size: 54).padding(.top, 22)
            Text("items").secondaryText(15)
            HStack(spacing: 22) {
                Fact("Size", Fmt.bytes(info.bytes))
                TimelineView(.periodic(from: model.started, by: 1)) { clock in
                    Fact(
                        "Time",
                        Duration.seconds(max(0, Int(clock.date.timeIntervalSince(model.started)))).formatted(
                            .time(pattern: .minuteSecond)))
                }
                if info.denied > 0 { Fact("No access", Fmt.count(info.denied), tint: Ink.coral) }
            }.padding(.top, 18)
            Text(info.path.isEmpty ? " " : Fmt.path(info.path, home: model.home)).secondaryText(12)
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: 440).padding(.top, 10)
            Button(model.cancelling ? "Cancelling…" : "Cancel") { model.cancel() }
                .buttonStyle(ActionStyle()).disabled(model.cancelling).padding(.top, 24)
                .accessibilityIdentifier("cancel-scan")
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// What the scan could not read, one line per place, with the reason beside it.
private struct SkippedList: View {
    let status: ProgressInfo
    let close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text("Skipped").pageTitle()
                Fact("Places", Fmt.count(status.skipped), tint: Ink.gold)
                if status.denied > 0 { Fact("No access", Fmt.count(status.denied), tint: Ink.coral) }
                Spacer()
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(status.issues.enumerated()), id: \.offset) { _, issue in
                        let parts = issue.components(separatedBy: " — ")
                        VStack(alignment: .leading, spacing: 3) {
                            Text(parts[0]).font(Face.text(13, .medium)).lineLimit(1).truncationMode(.middle)
                                .textSelection(.enabled).help(parts[0])
                            if parts.count > 1 { Text(parts[1]).secondaryText(12) }
                        }.padding(.horizontal, 10).padding(.vertical, 7).rowSurface()
                    }
                }.padding(6)
            }.card()
            HStack(spacing: 10) {
                if status.denied > 0 {
                    Button("Files and Folders") { PrivacyPane.files.open() }.buttonStyle(ActionStyle())
                    Button("Full Disk Access") { Engine.shared.guide.start(.disk) }.buttonStyle(ActionStyle(quiet: true))
                    InfoTip(
                        "Optional. Allow Brisa in Privacy & Security, reopen the app and scan again. Some places stay protected by macOS even so."
                    )
                }
                Spacer()
                Button("Close", action: close).buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.cancelAction)
            }
        }.frame(width: 560, height: 440).padding(28).background(Ink.background).foregroundStyle(Ink.text)
            .font(Face.text())
    }
}
