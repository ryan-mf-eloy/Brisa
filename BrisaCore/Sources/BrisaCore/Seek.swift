import FileProbe
import Foundation

/// What the person asked for: a few words and the filters beside them. The filters alone are a question too, as in
/// every app or every video over 1 GB.
public struct Wanted: Sendable, Equatable {
    public enum Size: Int64, CaseIterable, Sendable, Identifiable {
        case any = 0
        case medium = 10_000_000
        case large = 100_000_000
        case huge = 1_000_000_000
        public var id: Self { self }
        public var label: String {
            switch self {
            case .any: "Any size"
            case .medium: "Over 10 MB"
            case .large: "Over 100 MB"
            case .huge: "Over 1 GB"
            }
        }
    }
    /// By the last use or the last change, whichever came later.
    public enum Age: Int, CaseIterable, Sendable, Identifiable {
        case any, week, month, half, year, years
        public var id: Self { self }
        public var label: String {
            switch self {
            case .any: "Any date"
            case .week: "Used this week"
            case .month: "Used this month"
            case .half: "Not used in 6 months"
            case .year: "Not used in a year"
            case .years: "Not used in 2 years"
            }
        }
        /// Days counted from now, and whether the date has to be after them or before.
        public var limit: (days: Double, recent: Bool)? {
            switch self {
            case .any: nil
            case .week: (7, true)
            case .month: (30, true)
            case .half: (182, false)
            case .year: (365, false)
            case .years: (730, false)
            }
        }
        /// A thing without a date is not old. Nobody knows.
        func takes(_ date: Date?, now: Date) -> Bool {
            guard let limit else { return true }
            guard let date else { return false }
            let edge = now.addingTimeInterval(-limit.days * 86400)
            return limit.recent ? date >= edge : date < edge
        }
    }
    public enum Order: String, CaseIterable, Sendable, Identifiable {
        case best = "Best match"
        case size = "Size"
        case newest = "Newest"
        case oldest = "Oldest"
        public var id: Self { self }
    }

    public var text = ""
    public var genre = Genre.all
    public var size = Size.any
    public var age = Age.any
    public var order = Order.best
    public init() {}

    public var filtered: Bool { genre != .all || size != .any || age != .any }
    public var isEmpty: Bool { text.allSatisfy(\.isWhitespace) && !filtered }
    /// The same question in another order needs no new search.
    public func asks(_ other: Wanted) -> Bool {
        var other = other
        other.order = order
        return self == other
    }
}

/// The words of a search, ready to be compared: without accents or case, in any order. An ending such as `.dmg` and a
/// place such as `~/Movies` are understood too.
public struct Terms: Sendable, Equatable {
    public let words: [String]
    public let endings: [String]
    /// Only what is inside this folder.
    public let place: String

    /// - Parameter folder: the real place of a folder of this Mac, or nil. Names may have spaces, so only the disk can
    ///   tell where a place ends and the words begin.
    public init(_ text: String, home: String, folder: (String) -> String? = { _ in nil }) {
        var rest = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var place = ""
        if rest.hasPrefix("/") || rest == "~" || rest.hasPrefix("~/") {
            let whole = rest.hasPrefix("~") ? home + rest.dropFirst() : rest
            (place, rest) = Self.split(whole, folder)
        }
        self.place = place
        var words = [String]()
        var endings = [String]()
        for part in rest.split(whereSeparator: \.isWhitespace) {
            let bare = part.trimmingCharacters(in: CharacterSet(charactersIn: "*\"“”"))
            let word = fold(bare)
            guard !word.isEmpty, word != "." else { continue }
            let ending = word.dropFirst()
            if word.hasPrefix("."), ending.count <= 14, ending.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) {
                endings.append(String(ending))
            } else {
                words.append(word)
            }
        }
        self.words = words
        self.endings = endings
    }

    private static func split(_ whole: String, _ folder: (String) -> String?) -> (String, String) {
        func clean(_ path: Substring) -> String {
            var path = path
            while path.count > 1 && path.hasSuffix("/") { path = path.dropLast() }
            return String(path)
        }
        var end = whole.endIndex
        while end > whole.startIndex {
            let path = clean(whole[..<end])
            if Scope.valid(path), let real = folder(path) {
                return (real, String(whole[end...]).trimmingCharacters(in: CharacterSet(charactersIn: "/ ")))
            }
            // Back to the previous slash or space.
            let before = whole[..<end].dropLast()
            guard let cut = before.lastIndex(where: { $0 == "/" || $0 == " " }) else { break }
            end = cut == whole.startIndex ? whole.index(after: cut) : cut
            if end == whole.index(after: whole.startIndex) && before.count <= 1 { break }
        }
        return ("", whole)
    }

    public var isEmpty: Bool { words.isEmpty && endings.isEmpty && place.isEmpty }
    /// Every folder of the Mac is an answer to a question without words, and a list of all of them helps nobody.
    func skipsFolders(_ wanted: Wanted) -> Bool { isEmpty && wanted.genre == .all }

    /// - Parameters:
    ///   - name: already without accents and case, as `fold` gives.
    ///   - path: the whole path in the same form. A word with a slash is looked for in it.
    func matches(name: String, path: @autoclosure () -> String) -> Bool {
        for word in words {
            guard name.contains(word) || (word.contains("/") && path().contains(word)) else { return false }
        }
        guard !endings.isEmpty else { return true }
        // `.dmg` is an ending, and `.zshrc` is a whole name.
        return endings.contains { name.hasSuffix("." + $0) || name.hasPrefix("." + $0) }
    }

    /// Whether a walk brings this name. The filters come early, to not look with care at thousands of files for nothing.
    public func takes(_ name: String, in folder: String, _ isFolder: Bool, _ wanted: Wanted) -> Bool {
        switch wanted.genre {
        case .all: if isFolder && isEmpty && !name.lowercased().hasSuffix(".app") { return false }
        case .apps: guard isFolder && name.lowercased().hasSuffix(".app") else { return false }
        case .folders: guard isFolder else { return false }
        case .others: break
        default: guard Genre.of(name, .file) == wanted.genre else { return false }
        }
        guard matches(name: fold(name), path: fold(folder + "/" + name)) else { return false }
        guard wanted.size != .any, !isFolder else { return true }
        var meta = BrisaStat()
        return br_info(AT_FDCWD, folder + "/" + name, &meta) == 0 && meta.allocated >= wanted.size.rawValue
    }

    /// How likely this is the one the person wants. The name decides, then whose it is, then how recent it is.
    func score(name: String, path: String, genre: Genre, home: String, date: Date?, now: Date) -> Int {
        let bare = genre == .folders ? name : (name as NSString).deletingPathExtension
        let phrase = words.joined(separator: " ")
        var points = 0
        if !words.isEmpty {
            if bare == phrase || name == phrase {
                points += 1000
            } else if bare.hasPrefix(phrase) {
                points += 600
            } else {
                points += words.reduce(0) { $0 + (Self.begins($1, in: name) ? 260 : 60) } / words.count
            }
        }
        if genre == .apps { points += path.hasPrefix("/Applications/") || path.hasPrefix(home + "/Applications/") ? 500 : 200 }
        points += Self.place(path, home)
        if let date {
            let days = now.timeIntervalSince(date) / 86400
            points += days < 7 ? 90 : days < 30 ? 60 : days < 365 ? 25 : 0
        }
        points -= path.utf8.count { $0 == 0x2F } * 6
        return points - min(name.count, 80) / 2
    }

    /// Whether some word of the name begins like this one.
    private static func begins(_ word: String, in name: String) -> Bool {
        var from = name.startIndex
        while let range = name.range(of: word, range: from..<name.endIndex) {
            if range.lowerBound == name.startIndex { return true }
            let before = name[name.index(before: range.lowerBound)]
            if !before.isLetter && !before.isNumber { return true }
            from = name.index(after: range.lowerBound)
        }
        return false
    }

    /// The folders the person made come first, then what apps keep, then what belongs to macOS.
    private static func place(_ path: String, _ home: String) -> Int {
        var points = 0
        if path.hasPrefix(home + "/") {
            let inside = path.dropFirst(home.count + 1)
            points = inside.hasPrefix("Library/") ? -320 : 160
            if inside.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { points -= 620 }
        } else if !path.hasPrefix("/Applications/") {
            points = path.hasPrefix("/Volumes/") ? 40 : -260
        }
        for noise in ["/node_modules/", "/DerivedData/", "/site-packages/", "/.build/"] where path.contains(noise) {
            return points - 520
        }
        return points
    }
}

/// One thing the search found, with everything the person needs to decide.
public struct Found: Identifiable, Sendable, Equatable {
    /// The same rules and the same form of what a scan finds, so that both are selected and moved together.
    public var entry: Entry
    public let genre: Genre
    /// The name in the language of the Mac, when it is not the one on the disk.
    public let label: String?
    /// The last time the person opened it, when macOS knows.
    public let used: Date?
    let score: Int
    public var id: Int64 { entry.id }
    public var path: String { entry.path }
    /// The last sign of life.
    public var date: Date? { [used, entry.date].compactMap { $0 }.max() }
}

/// Something an app left, ready for the list.
public struct Trace: Identifiable, Sendable, Equatable {
    public let part: Leftover.Part
    public var item: Found
    public var id: Int64 { item.id }
}

/// A place that some index or some walk brought, before anybody looked at it.
public struct Sighting: Sendable {
    public let path: String
    public let used: Date?
    public let label: String?
    public init(_ path: String, used: Date? = nil, label: String? = nil) {
        self.path = path
        self.used = used
        self.label = label
    }
}

/// The answer on screen: apps first, then folders, then files.
public struct Answer: Sendable, Equatable {
    public struct Part: Sendable, Equatable, Identifiable {
        public let genre: Genre
        public let items: [Found]
        public let total: Int
        public let bytes: Int64
        public var id: Genre { genre }
    }
    /// Which question it answers.
    public internal(set) var turn = 0
    public var parts = [Part]()
    public var total = 0
    /// Folders and apps that have to be read before anybody knows whether, or where, they appear.
    public var waiting = [Found]()
    public init() {}
    public var items: [Found] { parts.flatMap(\.items) }
}

/// Keeps what a search brings. Each question starts it again, and what comes late for an older one is thrown away.
public actor Hunter {
    /// More than anybody reads. Above this the person needs one more word, and the screen says it.
    public static let most = 3000
    /// For how long the size of a folder is trusted, in nanoseconds. It is read again before the folder moves anyway.
    private static let fresh: Int64 = 600_000_000_000
    private let home: String
    private let inspector: Inspector
    private var ids = [String: Int64]()
    private var turn = 0
    private var wanted = Wanted()
    private var terms = Terms("", home: "")
    private var memory: Inspector.Memory
    private var found = [Int64: Found]()
    /// Folders and apps already read, to not read them again for each letter.
    private var known = [String: Entry]()
    private var now = Date()

    public init(home: String, allowed: @escaping ItemCheck) {
        self.home = home
        inspector = Inspector(home: home, allowed: allowed)
        memory = inspector.memory()
    }

    public func start(_ wanted: Wanted, _ terms: Terms) -> Int {
        turn += 1
        self.wanted = wanted
        self.terms = terms
        memory = inspector.memory()
        found = [:]
        now = Date()
        return turn
    }

    /// The same path has the same number in the whole session, so that a selection stays when the words change.
    private func number(_ path: String) -> Int64 {
        if let id = ids[path] { return id }
        let id = -Int64(ids.count + 1)
        ids[path] = id
        return id
    }

    /// - Returns: whether there is something new, or nil when the question already changed.
    @discardableResult public func add(_ sights: [Sighting], turn: Int) -> Bool? {
        var new = false
        for sight in sights {
            guard turn == self.turn, !Task.isCancelled else { return nil }
            guard found.count < Self.most else { return new }
            let path = Inspector.plain(sight.path)
            let id = number(path)
            guard found[id] == nil, let item = look(path, sight, id) else { continue }
            found[id] = item
            new = true
        }
        return new
    }
    public var full: Bool { found.count >= Self.most }

    private func look(_ path: String, _ sight: Sighting, _ id: Int64) -> Found? {
        let name = (path as NSString).lastPathComponent
        let folded = fold(name)
        let label = sight.label.flatMap { $0 == name || $0 + ".app" == name ? nil : $0 }
        guard terms.place.isEmpty || (Scope.inside(path, terms.place) && path != terms.place) else { return nil }
        guard terms.matches(name: folded, path: fold(path)) || label.map({ terms.matches(name: fold($0), path: "") }) == true
        else { return nil }
        // A name in the language of the Mac is found by it, and is as good as the other.
        guard var entry = inspector.glance(path, id: id, memory: &memory), entry.care != .part else { return nil }
        let genre = Genre.of(name, entry.kind)
        guard wanted.genre == .all || wanted.genre == genre else { return nil }
        guard genre != .folders || !terms.skipsFolders(wanted) else { return nil }
        if entry.glance, let read = known[path], read.same(entry), entry.seen - read.seen < Self.fresh { entry = read }
        let used = sight.used ?? (memory.disks.isRemote(path) ? nil : Self.used(path))
        let date = [used, entry.date].compactMap { $0 }.max()
        guard passes(entry, date) != false else { return nil }
        let named = [folded, label.map(fold)].compactMap { $0 }
        let score = named.map { terms.score(name: $0, path: path, genre: genre, home: home, date: date, now: now) }.max() ?? 0
        // What stays is an answer, and rarely the one that a person who cleans is after.
        return Found(entry: entry, genre: genre, label: label, used: used, score: entry.mayGo ? score : score - 260)
    }

    /// - Returns: nil while only reading the item can tell.
    private func passes(_ entry: Entry, _ date: Date?) -> Bool? {
        var known = true
        if wanted.size != .any {
            if entry.glance { known = false } else if entry.bytes < wanted.size.rawValue { return false }
        }
        guard let limit = wanted.age.limit else { return known ? true : nil }
        let takes = wanted.age.takes(date, now: now)
        // A change inside a folder does not show in its own date. It can only be later.
        guard entry.kind != .file && entry.kind != .application && takes != limit.recent else {
            return takes ? (known ? true : nil) : false
        }
        if entry.glance { return nil }
        // One that stays was not read, so nobody knows when it was used.
        guard entry.newest > 0 || entry.mayGo else { return false }
        return takes
    }

    private static func used(_ path: String) -> Date? {
        let seconds = br_used(path)
        return seconds > 0 ? Date(timeIntervalSince1970: Double(seconds)) : nil
    }

    /// Reads a folder or an app whole: how big it is and whether something inside has to stay.
    public nonisolated func read(_ item: Found) async -> Entry? {
        let entry = inspector.read(item.path, id: item.id)
        if let entry { await keep(entry) }
        return entry
    }
    private func keep(_ entry: Entry) {
        known[entry.path] = entry
        found[entry.id]?.entry = entry
        if let item = found[entry.id], passes(entry, item.date) == false { found[entry.id] = nil }
    }

    /// Items an app left, each one judged like any other.
    public func traces(_ items: [Leftover]) -> [Trace] {
        var memory = inspector.memory()
        return items.compactMap { item in
            guard let entry = inspector.glance(item.path, id: number(item.path), memory: &memory) else { return nil }
            let genre = Genre.of(entry.name, entry.kind)
            return Trace(part: item.part, item: Found(entry: entry, genre: genre, label: nil, used: nil, score: 0))
        }
    }

    /// - Parameter short: how many apps and folders come before the files.
    public func answer(order: Wanted.Order, short: Int, long: Int) -> Answer {
        var answer = Answer()
        answer.turn = turn
        var items = Array(found.values)
        if wanted.size != .any || wanted.age != .any || order == .size {
            let unknown = items.filter { order == .size ? $0.entry.glance : passes($0.entry, $0.date) == nil }
            answer.waiting = unknown.filter(\.entry.mayGo).sorted { $0.score > $1.score }
            items.removeAll { passes($0.entry, $0.date) == nil }
        }
        answer.total = items.count
        func part(_ genre: Genre, _ own: [Found], _ limit: Int) {
            guard !own.isEmpty else { return }
            let sorted = sort(own, order)
            answer.parts.append(
                .init(genre: genre, items: Array(sorted.prefix(limit)), total: own.count, bytes: own.reduce(0) { $0 + $1.entry.bytes }))
        }
        guard wanted.genre == .all, order == .best else {
            part(wanted.genre, items, long)
            return answer
        }
        let apps = items.filter { $0.genre == .apps }
        let folders = items.filter { $0.genre == .folders }
        let files = items.filter { $0.genre != .apps && $0.genre != .folders }
        // A group that is alone does not have to make room for the others.
        part(.apps, apps, folders.isEmpty && files.isEmpty ? long : short)
        part(.folders, folders, apps.isEmpty && files.isEmpty ? long : short)
        part(.all, files, long)
        return answer
    }

    private func sort(_ items: [Found], _ order: Wanted.Order) -> [Found] {
        func name(_ a: Found, _ b: Found) -> Bool {
            let order = a.entry.name.localizedStandardCompare(b.entry.name)
            return order == .orderedSame ? a.path < b.path : order == .orderedAscending
        }
        switch order {
        case .best:
            // Without words nobody matches better. The large files come first, and the rest by name.
            guard terms.words.isEmpty && terms.endings.isEmpty else {
                return items.sorted { $0.score == $1.score ? name($0, $1) : $0.score > $1.score }
            }
            // macOS has hundreds of small apps that nobody opens. The ones of the person come before them.
            func rank(_ item: Found) -> Int {
                item.entry.mayGo ? 0 : item.path.hasPrefix("/System/Applications/") ? 1 : 2
            }
            return items.sorted { a, b in
                guard (a.genre == .apps || a.genre == .folders) && wanted.size == .any else {
                    return a.entry.bytes == b.entry.bytes ? name(a, b) : a.entry.bytes > b.entry.bytes
                }
                return rank(a) == rank(b) ? name(a, b) : rank(a) < rank(b)
            }
        case .size:
            return items.sorted { $0.entry.bytes == $1.entry.bytes ? name($0, $1) : $0.entry.bytes > $1.entry.bytes }
        case .newest, .oldest:
            let sign: Double = order == .newest ? -1 : 1
            // What has no date goes to the end in both.
            func moment(_ item: Found) -> Double { item.date.map { $0.timeIntervalSince1970 * sign } ?? .infinity }
            return items.sorted { moment($0) == moment($1) ? name($0, $1) : moment($0) < moment($1) }
        }
    }
}

extension Entry {
    /// Whether nothing visible from the outside changed since it was read.
    func same(_ other: Entry) -> Bool {
        device == other.device && inode == other.inode && modified == other.modified && changed == other.changed
            && kind == other.kind
    }
}
