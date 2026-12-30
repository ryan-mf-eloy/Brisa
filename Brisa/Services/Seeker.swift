import AppKit
import BrisaCore
import CoreServices
import Observation
import os

/// The index that macOS keeps of the names of the disk. It answers in a moment, and it leaves out hidden folders, caches
/// and what arrived a second ago.
enum Spotlight {
    /// The person may turn it off, and then only the folders themselves know what they have.
    static func isOn() async -> Bool {
        let question = Task { await Command.run("/usr/bin/mdutil", ["-s", "/"]) }
        let limit = Task {
            try? await Task.sleep(for: .seconds(5))
            question.cancel()
        }
        let answer = await question.value
        limit.cancel()
        return answer.status == 0 && !(answer.out + answer.error).contains("disabled")
    }

    /// While it still learns the disk, apps that are there are not in its answer.
    static func knows(_ folder: String) async -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        // A second name for an app is a link, and the index knows only the app.
        let there = Set(
            names.filter { $0.hasSuffix(".app") }.map { folder + "/" + $0 }.filter {
                (try? FileManager.default.destinationOfSymbolicLink(atPath: $0)) == nil
            })
        guard there.count > 2 else { return true }
        let question = "kMDItemContentTypeTree == 'com.apple.application'"
        guard let list = await find(question, in: folder, limit: 0, patience: 8) else { return false }
        let known = Set(list.map(\.path))
        return Double(there.subtracting(known).count) <= max(2, Double(there.count) * 0.25)
    }

    private static func quote(_ word: String) -> String {
        word.reduce(into: "") { text, letter in
            if "\\'\"*".contains(letter) { text.append("\\") }
            text.append(letter)
        }
    }

    /// From the most likely to the rest, so that the first answer is already a good one.
    static func questions(_ terms: Terms, _ wanted: Wanted) -> [String] {
        // The index knows names. A word with a slash is checked in the path after.
        let words = terms.words.map { quote(String($0.split(separator: "/").last ?? "")) }.filter { !$0.isEmpty }
        let ending = terms.endings.flatMap { ["kMDItemFSName == '*.\(quote($0))'c", "kMDItemFSName == '.\(quote($0))*'c"] }
            .joined(separator: " || ")
        let apps = "kMDItemContentTypeTree == 'com.apple.application'"
        func all(_ parts: [String]) -> String {
            parts.filter { !$0.isEmpty }.map { "(" + $0 + ")" }.joined(separator: " && ")
        }
        guard !words.isEmpty else {
            let rest = all([ending, kind(wanted.genre), size(wanted.size), age(wanted.age)])
            return [rest.isEmpty ? "kMDItemFSName == '*'" : rest]
        }
        let begins = words.map { "kMDItemFSName == '\($0)*'cdw" }
        let holds = words.map { "kMDItemFSName == '*\($0)*'cd" }
        // Apps are also known by the name in the language of the Mac.
        let named = words.map { "(kMDItemFSName == '*\($0)*'cd || kMDItemDisplayName == '*\($0)*'cd)" }
        var list = [String]()
        if [.all, .apps].contains(wanted.genre) { list.append(all([apps, ending] + named)) }
        guard wanted.genre != .apps else { return list }
        let rest = [ending, kind(wanted.genre)]
        // A single letter begins too many words, and then this question is the slow one.
        if words.allSatisfy({ $0.count > 1 }) { list.append(all(begins + rest)) }
        return list + [all(holds + rest)]
    }

    private static func kind(_ genre: Genre) -> String {
        func types(_ names: [String], _ endings: String = "") -> String {
            (names.map { "kMDItemContentTypeTree == '\($0)'" }
                + endings.split(separator: " ").map { "kMDItemFSName == '*.\($0)'c" }).joined(separator: " || ")
        }
        switch genre {
        case .all, .others: return ""
        case .apps: return types(["com.apple.application"])
        case .folders: return types(["public.folder"])
        case .images: return types(["public.image", "com.apple.photos.library"])
        case .audio: return types(["public.audio"], "ogg opus wma ape")
        case .video: return types(["public.movie"], "mkv webm flv wmv avi ogv divx mxf braw r3d")
        case .archives:
            return types(["public.archive", "public.disk-image", "com.apple.package"], "dmg iso rar 7z xz zst pkg jar")
        case .documents:
            return types(
                ["public.text", "com.adobe.pdf", "public.presentation", "public.spreadsheet", "public.composite-content"],
                "doc docx xls xlsx ppt pptx pages numbers key epub odt ods odp psd ai fig sketch")
        }
    }
    private static func size(_ size: Wanted.Size) -> String {
        size == .any ? "" : "kMDItemFSSize >= \(size.rawValue)"
    }
    private static func age(_ age: Wanted.Age) -> String {
        guard let limit = age.limit else { return "" }
        let edge = "$time.now(-\(Int(limit.days * 86400)))"
        return limit.recent
            ? "kMDItemFSContentChangeDate >= \(edge) || kMDItemLastUsedDate >= \(edge)" : "kMDItemFSContentChangeDate < \(edge)"
    }

    /// - Parameters:
    ///   - limit: zero for everything.
    ///   - patience: seconds to wait. Now and then macOS never answers.
    /// - Returns: nil without an answer, which is not the same as nothing.
    static func find(
        _ question: String, in place: String, limit: Int, largest: Bool = false, patience: Double = 25
    ) async -> [Sighting]? {
        await Inquiry().answer(question, in: place, limit: limit, largest: largest, patience: patience)
    }

    fileprivate static func read(_ query: MDQuery) -> [Sighting] {
        var others = [Sighting]()
        var apps = [(item: MDItem, path: String)]()
        for index in 0..<MDQueryGetResultCount(query) {
            guard let raw = MDQueryGetResultAtIndex(query, index) else { continue }
            let item = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
            guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String else { continue }
            if path.hasSuffix(".app") { apps.append((item, path)) } else { others.append(Sighting(path)) }
        }
        return facts(apps) + others
    }

    /// The last use of an app and its name in the language of the Mac. Each question to the index about a single item
    /// takes long, so all of them go in one. The date of other files is written beside them.
    private static func facts(_ apps: [(item: MDItem, path: String)]) -> [Sighting] {
        guard !apps.isEmpty else { return [] }
        let names = [kMDItemLastUsedDate, kMDItemDisplayName] as CFArray
        let answer = MDItemsCopyAttributes(apps.map(\.item) as CFArray, names) as? [[Any]] ?? []
        guard answer.count == apps.count else { return apps.map { Sighting($0.path) } }
        return zip(apps, answer).map { app, values in
            Sighting(app.path, used: values.first as? Date, label: values.last as? String)
        }
    }
}

/// One question to the index, on a queue of its own. It stops when nobody waits for it any more, as when another letter
/// is typed, and gives up when macOS takes too long. No thread waits for the answer.
private final class Inquiry: @unchecked Sendable {
    private let queue = DispatchQueue(label: "org.brisa.spotlight", qos: .userInitiated)
    private let lock = NSLock()
    private var next: CheckedContinuation<[Sighting]?, Never>?
    private var query: MDQuery?
    private var observer: NSObjectProtocol?
    private var over = false

    func answer(
        _ question: String, in place: String, limit: Int, largest: Bool, patience: Double
    ) async -> [Sighting]? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { next in
                let late = lock.withLock {
                    if !over { self.next = next }
                    return over
                }
                if late { return next.resume(returning: nil) }
                queue.async { self.begin(question, place, limit, largest) }
                DispatchQueue.global().asyncAfter(deadline: .now() + patience) { self.end(nil) }
            }
        } onCancel: {
            end(nil)
        }
    }

    private func begin(_ question: String, _ place: String, _ limit: Int, _ largest: Bool) {
        let order = largest ? [kMDItemFSSize] as CFArray : nil
        guard let query = MDQueryCreate(kCFAllocatorDefault, question as CFString, nil, order) else { return end([]) }
        if largest {
            MDQuerySetSortOptionFlagsForAttribute(query, kMDItemFSSize, UInt32(kMDQueryReverseSortOrderFlag.rawValue))
        }
        if !place.isEmpty && place != "/" { MDQuerySetSearchScope(query, [place] as CFArray, 0) }
        if limit > 0 { MDQuerySetMaxCount(query, limit) }
        MDQuerySetDispatchQueue(query, queue)
        let done = Notification.Name(kMDQueryDidFinishNotification as String)
        let observer = NotificationCenter.default.addObserver(forName: done, object: query, queue: nil) { [weak self] _ in
            self?.collect()
        }
        let late = lock.withLock {
            if !over { (self.query, self.observer) = (query, observer) }
            return over
        }
        if late { return NotificationCenter.default.removeObserver(observer) }
        if !MDQueryExecute(query, 0) { end([]) }
    }

    private func collect() {
        guard let query = lock.withLock({ query }) else { return }
        MDQueryDisableUpdates(query)
        end(Spotlight.read(query))
    }

    private func end(_ result: [Sighting]?) {
        let (next, observer) = lock.withLock {
            defer {
                over = true
                (self.next, self.observer) = (nil, nil)
            }
            return (self.next, self.observer)
        }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        queue.async { self.stop() }
        next?.resume(returning: result)
    }

    private func stop() {
        let query = lock.withLock {
            defer { self.query = nil }
            return self.query
        }
        if let query { MDQueryStop(query) }
    }
}

/// Finds any file, folder or app of this Mac by its name. The index of macOS answers first, and then the folders of the
/// person are read name by name, for what the index does not have. It only reads, and nothing is chosen by itself.
@MainActor @Observable final class Seeker {
    enum Stage { case rest, looking, deeper, done }
    /// What the answer may be missing. Something that was not found is not always something that is not there.
    enum Gap: Int, CaseIterable, Sendable { case index, closed, full }
    /// What macOS lets Brisa open without a question to the person.
    struct Access: Sendable, Equatable {
        var everything = false
        var common = false
    }
    /// What an app left in the Library, shown apart when the person asks.
    struct Remains: Equatable {
        let app: Found
        var items: [Trace]
        /// Folders of the Library that did not open, where something of the app may be.
        var closed = [String]()
        var looking = true
    }

    private static let walks = DispatchQueue(label: "org.brisa.names", qos: .utility, attributes: .concurrent)
    private static let short = 5
    private static let page = 200

    let home: String
    var wanted = Wanted() {
        didSet {
            guard wanted != oldValue else { return }
            long = Self.page
            if wanted.asks(oldValue) { refresh() } else { ask() }
        }
    }
    private(set) var answer = Answer()
    private(set) var stage = Stage.rest
    private(set) var gaps = Set<Gap>()
    /// Folders and apps being read now, to know their size.
    private(set) var reading = Set<Int64>()
    private(set) var remains: Remains?
    /// From the question to the first results, and to the last one.
    private(set) var pace: (first: Duration, last: Duration?)?
    /// Connected by the app, because the permissions live in another place.
    @ObservationIgnored var access: () -> Access = { Access(everything: true) }

    private let indexed: Bool
    private let hunter: Hunter
    @ObservationIgnored private let policy: OSAllocatedUnfairLock<AppPolicy>
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var fade: Task<Void, Never>?
    @ObservationIgnored private var long = Seeker.page
    @ObservationIgnored private var queue = [Found]()
    @ObservationIgnored private var works = [Int64: (task: Task<Entry?, Never>, number: Int)]()
    @ObservationIgnored private var begun = 0
    /// The number that the hunter gave to the question on screen.
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var due = false
    /// Asking macOS about its index takes a moment, and the answer is good for a while.
    @ObservationIgnored private var health: (good: Bool, time: ContinuousClock.Instant)?
    @ObservationIgnored private var checking: Task<Bool, Never>?

    /// - Parameter indexed: whether the index of macOS is asked. A disposable home is not in it.
    init(home: String? = nil, indexed: Bool? = nil) {
        var folder = home
        #if DEBUG
            folder = folder ?? ProcessInfo.processInfo.environment["BRISA_TEST_HOME"]
        #endif
        let place = folder ?? FileManager.default.homeDirectoryForCurrentUser.path
        self.home = place
        self.indexed = indexed ?? (folder == nil)
        let lock = OSAllocatedUnfairLock(initialState: AppPolicy(caches: place + "/Library/Caches"))
        policy = lock
        hunter = Hunter(home: place) { path, kind in lock.withLock { $0 }.state(path, kind) }
    }

    var isEmpty: Bool { wanted.isEmpty }
    /// Whether the search goes on, with or without something on screen.
    var busy: Bool { stage == .looking || stage == .deeper }

    /// The same work outside the main thread, which ends when nobody waits for it.
    private nonisolated static func away<T: Sendable>(
        _ priority: TaskPriority = .userInitiated, _ work: @escaping @Sendable () async -> T
    ) async -> T {
        let task = Task.detached(priority: priority) { await work() }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    // MARK: Asking

    func clear() {
        wanted = Wanted()
        remains = nil
    }

    private func ask() {
        task?.cancel()
        fade?.cancel()
        remains = nil
        queue = []
        // A reading that was stopped knows nothing. The new answer asks for it again.
        for work in works.values { work.task.cancel() }
        works = [:]
        reading = []
        gaps = []
        pace = nil
        guard !wanted.isEmpty else {
            stage = .rest
            answer = Answer()
            return
        }
        stage = .looking
        fade = Task { [self] in
            // The last answer stays for a moment, so that nothing blinks between two letters. After that it would be the
            // answer to another question.
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled && pace == nil && stage == .looking { answer = Answer() }
        }
        let wanted = wanted
        let home = home
        let apps = AppPolicy(caches: home + "/Library/Caches")
        policy.withLock { $0 = apps }
        task = Task { [self] in
            // Letters come in groups. The last one of each group asks.
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let began = ContinuousClock.now
            let terms = await Self.away { Self.terms(wanted.text, home) }
            guard !Task.isCancelled else { return }
            let turn = await hunter.start(wanted, terms)
            guard !Task.isCancelled else { return }
            self.turn = turn
            // The folders of the person are read whatever the index says. They begin a little later, because most
            // questions are over by then, and a slow one already shows something.
            let everywhere = terms.place.isEmpty || terms.place == "/"
            async let near = stroll([everywhere ? home : terms.place], terms, wanted, turn, began, after: 0.4)
            if indexed {
                async let health = indexIsGood()
                var list = Spotlight.questions(terms, wanted)[...]
                // Apps are few, and macOS tells about them in a moment even without its index.
                if wanted.genre == .apps || (wanted.genre == .all && !terms.words.isEmpty), let apps = list.popFirst() {
                    guard await ask(apps, terms, turn, began) else { return }
                }
                let good = await health
                guard !Task.isCancelled else { return }
                // Without the index the other questions would make macOS read the whole disk each time.
                if !good { gaps.insert(.index) }
                while !gaps.contains(.index), let question = list.popFirst() {
                    guard await ask(question, terms, turn, began) else { return }
                }
            }
            stage = .deeper
            guard await near else { return }
            if gaps.contains(.index) && everywhere {
                let rest = ["/Applications", "/System/Applications", "/Library", "/usr/local", "/opt", "/Users/Shared"]
                guard await stroll(rest, terms, wanted, turn, began) else { return }
            }
            if await hunter.full { gaps.insert(.full) }
            guard !Task.isCancelled else { return }
            await show()
            pace = (pace?.first ?? began.duration(to: .now), began.duration(to: .now))
            stage = .done
        }
    }

    private func ask(
        _ question: String, _ terms: Terms, _ turn: Int, _ began: ContinuousClock.Instant
    ) async -> Bool {
        let largest = terms.words.isEmpty && terms.endings.isEmpty
        let sights = await Spotlight.find(question, in: terms.place, limit: Hunter.most, largest: largest)
        guard !Task.isCancelled else { return false }
        guard let sights else {
            // No answer at all. The folders have the last word, and the person knows that something may be missing.
            gaps.insert(.index)
            health = (false, .now)
            return true
        }
        return await take(sights, turn, began)
    }

    /// The person is about to type. What is slow to know can be known before the first letter.
    func prepare() { if indexed { Task { _ = await indexIsGood() } } }

    private nonisolated static func terms(_ text: String, _ home: String) -> Terms {
        let disks = Disks(home: home)
        return Terms(text, home: home) { path in
            // A server that is gone would hold the search. Its folder is taken at its word, and only the index looks in it.
            disks.isRemote(path) ? path : folder(path)
        }
    }

    /// The real place of a folder. Some of macOS, as /tmp, are only a second name for another.
    private nonisolated static func folder(_ path: String) -> String? {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue,
            let real = realpath(path, nil)
        else { return nil }
        defer { free(real) }
        return String(cString: real)
    }

    private func indexIsGood() async -> Bool {
        if let health, health.time.duration(to: .now) < .seconds(60) { return health.good }
        if let checking { return await checking.value }
        let work = Task {
            let on = await Spotlight.isOn()
            return on ? await Spotlight.knows("/Applications") : false
        }
        checking = work
        let good = await work.value
        health = (good, .now)
        checking = nil
        return good
    }

    /// - Returns: false when the question changed meanwhile.
    private func take(_ sights: [Sighting], _ turn: Int, _ began: ContinuousClock.Instant) async -> Bool {
        // A few hundred at a time, so that a broad question shows something while the rest is looked at.
        for start in stride(from: 0, to: sights.count, by: 400) {
            let part = Array(sights[start..<min(sights.count, start + 400)])
            guard let new = await hunter.add(part, turn: turn), !Task.isCancelled else { return false }
            guard new else { continue }
            await show()
            // The question may have changed meanwhile, and the times are of the new one.
            guard !Task.isCancelled else { return false }
            if pace == nil { pace = (began.duration(to: .now), nil) }
        }
        return !Task.isCancelled
    }

    /// Reads names folder by folder, for what the index does not have.
    /// - Parameter pause: seconds to wait before it begins.
    private func stroll(
        _ roots: [String], _ terms: Terms, _ wanted: Wanted, _ turn: Int, _ began: ContinuousClock.Instant,
        after pause: Double = 0
    ) async -> Bool {
        if pause > 0 && indexed { try? await Task.sleep(for: .seconds(pause)) }
        let access = access()
        var skip = Set([home + "/.Trash", home + "/Library/Mobile Documents", home + "/Library/CloudStorage"])
        if !access.everything {
            gaps.insert(.closed)
            skip.formUnion(Stroll.guarded(home))
            if !access.common { skip.formUnion(Stroll.common(home)) }
        }
        // Another disk is only known by its index, because opening it makes macOS ask too.
        let roots = roots.filter { root in
            !root.hasPrefix("/Volumes/") && !skip.contains { root == $0 || root.hasPrefix($0 + "/") }
        }
        // With too many already, more of them help nobody.
        guard !roots.isEmpty, await !hunter.full else { return !Task.isCancelled }
        let home = home
        let left = skip
        let (stream, line) = AsyncStream.makeStream(of: [String].self)
        let over = OSAllocatedUnfairLock(initialState: false)
        // A disk may take long to answer, and the threads that the rest of the app shares cannot wait for it.
        Self.walks.async {
            _ = Stroll(roots: roots, skip: left, disks: Disks(home: home)).look(
                limit: Hunter.most * 2, takes: { name, folder, isFolder in terms.takes(name, in: folder, isFolder, wanted) },
                stop: { over.withLock { $0 } }, found: { line.yield($0) })
            line.finish()
        }
        defer { over.withLock { $0 = true } }
        return await withTaskCancellationHandler {
            for await batch in stream {
                guard await take(batch.map { Sighting($0) }, turn, began) else { return false }
                if await hunter.full { break }
            }
            return !Task.isCancelled
        } onCancel: {
            over.withLock { $0 = true }
            line.finish()
        }
    }

    // MARK: Showing

    private func show() async {
        let new = await hunter.answer(order: wanted.order, short: Self.short, long: long)
        // Two lists may be on the way at the same time, and only the one of this question counts.
        guard !Task.isCancelled, !wanted.isEmpty, new.turn == turn else { return }
        if new != answer { answer = new }
        // A filter cannot decide about a folder before somebody reads it. The last of the queue goes first.
        for item in new.waiting.prefix(300).reversed() {
            if reads(item.path) { measure(item) } else { gaps.insert(.closed) }
        }
        // The first ones are on screen already. The others ask when the person gets to them.
        for item in new.items.prefix(14).reversed() { measure(item) }
    }

    func more() {
        long += Self.page
        refresh()
    }

    /// Several folders end almost together, and one new list is enough for all.
    private func refresh() {
        guard !due else { return }
        due = true
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            due = false
            await show()
        }
    }

    // MARK: Sizes

    /// Whether reading this folder is silent. When it is not, the size waits for the person to ask for it.
    func reads(_ path: String) -> Bool {
        let access = access()
        if access.everything { return true }
        let closed = Stroll.guarded(home) + (access.common ? [] : Stroll.common(home))
        return !closed.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    /// A row on screen that still does not know its size. The last ones to arrive are the ones the person sees.
    func measure(_ item: Found) {
        guard item.entry.glance, works[item.id] == nil, reads(item.path) else { return }
        queue.removeAll { $0.id == item.id }
        queue.append(item)
        work()
    }
    func leave(_ item: Found) { queue.removeAll { $0.id == item.id } }

    private func work() { while works.count < 2, let item = queue.popLast() { _ = start(item) } }

    private func start(_ item: Found) -> Task<Entry?, Never> {
        if let work = works[item.id] { return work.task }
        reading.insert(item.id)
        begun += 1
        let number = begun
        let hunter = hunter
        let task = Task {
            let entry = await Self.away { await hunter.read(item) }
            end(item, entry, number)
            return entry
        }
        works[item.id] = (task, number)
        return task
    }
    private func end(_ item: Found, _ entry: Entry?, _ number: Int) {
        guard works[item.id]?.number == number else { return }
        works[item.id] = nil
        reading.remove(item.id)
        if let entry {
            if let index = remains?.items.firstIndex(where: { $0.id == entry.id }) { remains?.items[index].item.entry = entry }
            refresh()
        }
        work()
    }

    /// The item with everything inside read, as it has to be before it may be chosen.
    func whole(_ item: Found) async -> Entry? {
        guard item.entry.glance else { return item.entry }
        queue.removeAll { $0.id == item.id }
        return await start(item).value
    }

    // MARK: What an app leaves

    /// Looks in the Library for what carries the name of the app. Nothing of it is chosen by itself.
    func trace(_ app: Found) async {
        remains = Remains(app: app, items: [])
        let home = home
        let indexed = indexed
        let (found, closed) = await Self.away { [hunter] in
            let card = AppCard(app.path)
            var others = Set<String>()
            var taken = Set<String>()
            for path in await AppCard.installed(home, indexed) where path != app.path {
                let (id, names) = AppCard.presents(path)
                // A second copy of the same app is not another app.
                guard id == nil || id != card.ids.first else { continue }
                if let id { others.insert(id) }
                taken.formUnion(names)
            }
            let list = Leftovers.find(
                ids: card.ids, names: card.names, groups: card.groups, others: others, taken: taken, home: home)
            return (await hunter.traces(list.items), list.closed)
        }
        guard remains?.app.id == app.id else { return }
        remains?.items = found
        remains?.closed = closed
        remains?.looking = false
        for trace in found.reversed() { measure(trace.item) }
    }
    func closeTrace() { remains = nil }
}

/// How an app presents itself: its identifiers, its names and the folders it shares.
struct AppCard: Sendable {
    let ids, names, groups: [String]

    /// The identifier and the names, which are several: the file, and what the app calls itself.
    static func presents(_ path: String) -> (id: String?, names: Set<String>) {
        let info = NSDictionary(contentsOfFile: path + "/Contents/Info.plist") as? [String: Any] ?? [:]
        let file = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let named = [info["CFBundleName"] as? String, info["CFBundleDisplayName"] as? String].compactMap { $0 }
        return (info["CFBundleIdentifier"] as? String, Set(named + [file]))
    }

    init(_ path: String) {
        let (id, names) = Self.presents(path)
        self.names = Array(names)
        var ids = [id].compactMap { $0 }
        for folder in ["PlugIns", "Extensions", "Library/LoginItems", "XPCServices"] {
            let place = path + "/Contents/" + folder
            for name in (try? FileManager.default.contentsOfDirectory(atPath: place)) ?? [] {
                if let id = Self.presents(place + "/" + name).id { ids.append(id) }
            }
        }
        self.ids = ids
        var code: SecStaticCode?
        var facts: CFDictionary?
        let url = URL(fileURLWithPath: path) as CFURL
        if SecStaticCodeCreateWithPath(url, [], &code) == errSecSuccess, let code {
            SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &facts)
        }
        let rights = (facts as? [String: Any])?[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        groups = rights?["com.apple.security.application-groups"] as? [String] ?? []
    }

    /// Every app of this Mac, because the files of the others are not of this one. The ones of macOS count too: a folder
    /// called Music or Notes is theirs.
    static func installed(_ home: String, _ indexed: Bool) async -> [String] {
        func names(_ folder: String) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).map { folder + "/" + $0 }
        }
        // Browsers keep the sites that became apps one folder below, and macOS its utilities.
        let shared = indexed ? ["/Applications", "/System/Applications"] : []
        let first = (shared + [home + "/Applications"]).flatMap(names)
        let near = (first + first.filter { !$0.hasSuffix(".app") }.flatMap(names)).filter { $0.hasSuffix(".app") }
        guard indexed else { return near }
        let known = await Spotlight.find("kMDItemContentTypeTree == 'com.apple.application'", in: "", limit: 0) ?? []
        return Array(Set(near + known.map(\.path)))
    }
}
