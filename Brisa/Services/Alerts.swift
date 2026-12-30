import AppKit
import BrisaCore
import Observation
import UserNotifications

/// Tells the person what cannot wait, once, and keeps a list of it. Readings of the Mac come from `AlertWatch`, and the
/// other parts of the app call `raise`.
@MainActor @Observable final class Alerts {
    enum Key {
        static let on = "alerts"
        static let silent = "alertsSilent"
        static let page = "alertsTestPage"
    }
    private(set) var log = AlertLog()
    /// The one that just came, shown beside the bell while the person is looking at Brisa.
    private(set) var fresh: AlertNote?

    var on: Bool {
        didSet {
            store?.set(on, forKey: Key.on)
            adjust()
        }
    }
    /// Groups the person does not want to hear about.
    private(set) var silent: Set<AlertGroup> {
        didSet {
            store?.set(silent.map(\.rawValue).sorted(), forKey: Key.silent)
            adjust()
        }
    }
    /// Asks for the test page of Apple before it says that the internet is gone.
    var usesPage: Bool {
        didSet {
            store?.set(usesPage, forKey: Key.page)
            adjust()
        }
    }
    /// The person has Brisa in front, so a notification of macOS would only repeat what is on screen.
    @ObservationIgnored var isShowing: () -> Bool = { false }
    /// Opens the place where it is solved. The second value is what the alert follows, as in "program:node".
    @ObservationIgnored var go: (AlertKind, String?) -> Void = { _, _ in }

    @ObservationIgnored private let file: AlertFile?
    @ObservationIgnored private let store: UserDefaults?
    @ObservationIgnored private let herald: Herald?
    @ObservationIgnored let watch: AlertWatch?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var fading: Task<Void, Never>?
    /// Hours made up for a test, instead of this Mac.
    @ObservationIgnored private let story: Bool
    /// Seconds until the last part of the story, which happens while somebody looks.
    @ObservationIgnored var suspense = 4.0

    init(file: AlertFile?, store: UserDefaults?, herald: Herald?, watch: AlertWatch?, story: Bool = false) {
        self.file = file
        self.store = store
        self.herald = herald
        self.watch = watch
        self.story = story
        on = store?.object(forKey: Key.on) as? Bool ?? true
        silent = Set((store?.stringArray(forKey: Key.silent) ?? []).compactMap(AlertGroup.init(rawValue:)))
        usesPage = store?.object(forKey: Key.page) as? Bool ?? true
        // Here and not in `start`: an assistant reads the list from another process, which warns nobody.
        if let file { log = file.load() }
    }

    convenience init() {
        #if DEBUG
            // In a test, the Mac of the test machine says nothing by itself and macOS shows nothing, unless asked for.
            let environment = ProcessInfo.processInfo.environment
            if let home = environment["BRISA_TEST_HOME"] {
                let wish = environment["BRISA_TEST_ALERTS"] ?? ""
                self.init(
                    file: AlertFile(URL(fileURLWithPath: home).appendingPathComponent("org.brisa.app/alerts.json")), store: nil,
                    herald: wish.contains("macos") ? Herald() : nil, watch: wish.contains("real") ? AlertWatch() : nil,
                    story: wish.contains("story"))
                // Time to close the window first, when the test wants a notification of macOS.
                if wish.contains("macos") { suspense = 15 }
                return
            }
        #endif
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        self.init(
            file: folder.map { AlertFile($0.appendingPathComponent("org.brisa.app/alerts.json")) }, store: .standard,
            herald: Herald(), watch: AlertWatch())
    }

    var notes: [AlertNote] { log.notes }
    var unread: Int { log.unread }
    func hears(_ group: AlertGroup) -> Bool { on && !silent.contains(group) }
    func set(_ group: AlertGroup, _ heard: Bool) {
        if heard { silent.remove(group) } else { silent.insert(group) }
    }

    /// Called once, when the app opens.
    func start() {
        guard !started else { return }
        started = true
        herald?.start { [weak self] note, kind, action in self?.answer(note, kind, action) }
        watch?.report = { [weak self] changes, date in self?.apply(changes, date) }
        adjust()
        #if DEBUG
            if story { tellStory() }
        #endif
    }

    /// Nothing runs for what nobody wants to hear.
    private func adjust() {
        guard started, let watch else { return }
        watch.groups = Set(AlertGroup.allCases.filter { $0 != .security && hears($0) })
        watch.usesPage = usesPage
        watch.muted = Set(log.muted.keys)
        if watch.groups.isEmpty { watch.stop() } else { watch.start(memory: log.memory) }
    }

    // MARK: What happens

    /// The door for every other part of the app. The same words again within some hours are the same alert.
    func raise(_ kind: AlertKind, _ level: AlertLevel, _ title: String, _ text: String) {
        publish(AlertNote(kind: kind, level: level, title: title, text: text))
    }

    /// What the watch over the Mac found.
    func apply(_ changes: [AlertChange], _ date: Date) {
        for change in changes {
            switch change {
            case .begins(let fact):
                publish(AlertNote(
                    kind: fact.kind, level: fact.level, title: fact.title, text: fact.text, date: date, key: fact.key,
                    sample: story))
            case .ends(let key, let news):
                let old = log.end(key, at: date)
                if fresh?.key == key { fresh = nil }
                guard old != nil else { continue }
                if let news, hears(news.kind.group) {
                    // The good news takes the place of the bad one. In the list, the note itself says that it is over.
                    announce(AlertNote(kind: news.kind, level: news.level, title: news.title, text: news.text, date: date, key: key))
                } else {
                    herald?.withdraw([key])
                }
            case .left(let key):
                log.end(key, at: nil)
                herald?.withdraw([key])
            }
        }
        if let watch { log.memory = watch.memory }
        save()
    }

    private func publish(_ note: AlertNote) {
        guard hears(note.kind.group), log.add(note) else { return }
        save()
        announce(note)
    }

    private func announce(_ note: AlertNote) {
        guard started else { return }
        if isShowing() || herald == nil { return show(note) }
        let sound = note.level >= .warning && Soundboard.shared.enabled
        Task {
            // Refused, or not asked yet: the window and the menu bar say it.
            if await herald?.tell(note, sound: sound) != true { show(note) }
        }
    }

    private func show(_ note: AlertNote) {
        fresh = note
        if isShowing() && note.level >= .warning { Soundboard.shared.play(.notice) }
        fading?.cancel()
        fading = Task { [weak self] in
            try? await Task.sleep(for: .seconds(9))
            if !Task.isCancelled { self?.fresh = nil }
        }
    }
    func hide() { fresh = nil }

    private func save() { file?.save(log) }

    // MARK: What the person does

    func open(_ note: AlertNote) {
        read(note)
        // What is over is not there anymore to be found.
        go(note.kind, note.ended == nil ? note.key : nil)
    }
    func read(_ note: AlertNote) { settle([note]) { $0.read(note.id) } }
    func readAll() { settle(notes) { $0.readAll() } }
    func remove(_ note: AlertNote) { settle([note]) { $0.remove(note.id) } }
    func clear() { settle(notes) { $0.clear() } }

    /// What was seen here has no reason to wait in the Notification Center.
    private func settle(_ gone: [AlertNote], _ change: (inout AlertLog) -> Void) {
        change(&log)
        save()
        if let fresh, gone.contains(where: { $0.id == fresh.id }) { self.fresh = nil }
        herald?.withdraw(gone.map(Herald.name))
    }

    /// Only what follows one program or one VPN can be silenced alone. The rest has its group in the settings.
    static func subject(_ key: String?) -> String? {
        guard let key, let cut = key.firstIndex(of: ":") else { return nil }
        return String(key[key.index(after: cut)...])
    }
    func mute(_ key: String) {
        guard let name = Self.subject(key) else { return }
        log.mute(key, name: name)
        if fresh?.key == key { fresh = nil }
        herald?.withdraw([key])
        save()
        adjust()
    }
    func unmuteAll() {
        log.unmuteAll()
        save()
        adjust()
    }

    /// The person touched a notification of macOS.
    private func answer(_ id: String, _ kind: AlertKind?, _ action: Herald.Action) {
        let note = notes.first { $0.id.uuidString == id }
        if action == .mute {
            if let key = note?.key { mute(key) }
        } else if let note {
            open(note)
        } else if let kind {
            // The list was cleared in the meantime, or it was good news.
            go(kind, nil)
        }
    }

    #if DEBUG
        /// Hours go by at once, and then one more thing happens in front of the person.
        private func tellStory() {
            for (change, date) in AlertStory.tell() {
                if case .begins(let fact) = change {
                    log.add(AlertNote(
                        kind: fact.kind, level: fact.level, title: fact.title, text: fact.text, date: date, key: fact.key,
                        sample: true))
                } else if case .ends(let key, _) = change {
                    log.end(key, at: date)
                }
            }
            Task {
                try? await Task.sleep(for: .seconds(suspense))
                let fact = AlertFact.sample
                publish(AlertNote(
                    kind: fact.kind, level: fact.level, title: fact.title, text: fact.text, key: fact.key, sample: true))
            }
        }
    #endif
}

/// The way to the notifications of macOS. It never asks for the permission: only a button does.
@MainActor final class Herald {
    enum Action { case open, mute }
    private static let mute = "mute"
    private let ear = Ear()

    nonisolated static func name(_ note: AlertNote) -> String { note.key ?? note.id.uuidString }

    func start(_ answer: @escaping @MainActor (String, AlertKind?, Action) -> Void) {
        guard Notices.available else { return }
        ear.answer = answer
        let center = UNUserNotificationCenter.current()
        // Set before the app finishes opening, so that a click on a notification that opened Brisa is heard too.
        center.delegate = ear
        let mute = UNNotificationAction(identifier: Self.mute, title: "Do not tell me again")
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "one", actions: [mute], intentIdentifiers: []),
            UNNotificationCategory(identifier: "any", actions: [], intentIdentifiers: []),
        ])
    }

    /// False when macOS does not show it.
    func tell(_ note: AlertNote, sound: Bool) async -> Bool {
        guard await Notices.state() == .on else { return false }
        return await Self.post(note, sound: sound, category: Alerts.subject(note.key) == nil ? "any" : "one")
    }

    /// Outside the main actor, because macOS gives the answer on another thread.
    private nonisolated static func post(_ note: AlertNote, sound: Bool, category: String) async -> Bool {
        let content = UNMutableNotificationContent()
        content.title = note.title
        content.body = note.text
        content.sound = sound ? .default : nil
        // Notifications of one subject stay together, and the Focus of the person decides about all of them.
        content.threadIdentifier = note.kind.group.rawValue
        // Good news about something that was told is worth a banner too, without a sound. Other news only goes to the list.
        content.interruptionLevel = note.level == .info && note.key == nil ? .passive : .active
        content.relevanceScore = note.level == .urgent ? 1 : 0.5
        content.categoryIdentifier = category
        content.userInfo = ["note": note.id.uuidString, "kind": note.kind.rawValue]
        // The same subject takes the place of what was there before.
        let request = UNNotificationRequest(identifier: name(note), content: content, trigger: nil)
        return await withCheckedContinuation { next in
            UNUserNotificationCenter.current().add(request) { @Sendable problem in next.resume(returning: problem == nil) }
        }
    }

    func withdraw(_ names: [String]) {
        guard Notices.available, !names.isEmpty else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: names)
    }

    /// macOS calls it on a thread of its own, so its methods may not belong to the main one: Swift would end the app.
    private final class Ear: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
        @MainActor var answer: ((String, AlertKind?, Action) -> Void)?

        nonisolated func userNotificationCenter(
            _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
        ) {
            // It only gets here when the person is not looking at the window, as with the panel of the menu bar open.
            completionHandler([.banner, .list, .sound])
        }
        nonisolated func userNotificationCenter(
            _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
            withCompletionHandler completionHandler: @escaping () -> Void
        ) {
            let info = response.notification.request.content.userInfo
            let id = info["note"] as? String ?? ""
            let kind = (info["kind"] as? String).flatMap(AlertKind.init(rawValue:))
            let action = response.actionIdentifier
            if action != UNNotificationDismissActionIdentifier {
                Task { @MainActor in self.answer?(id, kind, action == Herald.mute ? .mute : .open) }
            }
            completionHandler()
        }
    }
}

/// Whether macOS lets Brisa show notifications.
enum Notices {
    /// Asking about it outside an app ends the program, as in the tests of the services.
    static var available: Bool { Bundle.main.bundleIdentifier != nil && Bundle.main.bundlePath.hasSuffix(".app") }

    static func state() async -> Permissions.State {
        guard available else { return .ask }
        return await withCheckedContinuation { next in
            UNUserNotificationCenter.current().getNotificationSettings { @Sendable settings in
                let state: Permissions.State =
                    switch settings.authorizationStatus {
                    case .notDetermined: .ask
                    case .denied: .off
                    default: .on
                    }
                next.resume(returning: state)
            }
        }
    }

    /// macOS shows its question at the top of the screen, and the answer may take a while.
    static func ask() async -> Permissions.State {
        guard available else { return .ask }
        await withCheckedContinuation { next in
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { @Sendable _, _ in next.resume() }
        }
        return await state()
    }

    static func openSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=" + id) {
            NSWorkspace.shared.open(url)
        }
    }
}

#if DEBUG
    extension AlertFact {
        fileprivate static var sample: AlertFact {
            var rules = AlertRules()
            var look = MacLook(date: Date(), awake: 0)
            _ = rules.look(look)
            look.date += 100
            look.awake += 100
            look.pressure = .critical
            look.programs = [Program(id: "1", name: "Blender", cores: 1, bytes: 11_300_000_000)]
            if case .begins(let fact)? = rules.look(look).first { return fact }
            fatalError("The rules said nothing about a full memory")
        }
    }
#endif
