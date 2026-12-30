import BrisaCore
import Foundation
import Observation

/// The conversations of the person, kept only on this Mac. The list stays in memory and each one is read when it opens.
@MainActor @Observable final class Conversations {
    struct Line: Identifiable, Equatable {
        let id: UUID
        var title: String
        var updated: Date
        var authors: [ChatProvider]
        /// Everything that was said, in a form that is easy to compare.
        fileprivate var words: String
        fileprivate init(_ item: Conversation) {
            id = item.id
            title = item.title
            updated = item.updated
            authors = item.authors
            words = Conversations.plain(([item.title] + item.messages.map(\.text)).joined(separator: "\n"))
        }
    }

    private(set) var list = [Line]()
    /// Files that could not be read. They stay where they are.
    private(set) var damaged = 0
    private(set) var problem: String?
    /// The person may prefer that nothing is kept. What was kept before stays until it is deleted.
    var keeps: Bool { didSet { settings?.set(keeps, forKey: Self.setting) } }

    static let setting = "chatKeeps"
    private let store: ConversationStore?
    private let settings: UserDefaults?
    /// One line, so that a conversation is never read before the last thing written in it.
    private let disk = DispatchQueue(label: "org.brisa.conversations", qos: .userInitiated)
    private var loaded = false

    /// Without a folder the conversations last while the app is open, as in some tests.
    init(folder: URL?, settings: UserDefaults? = nil) {
        store = folder.map(ConversationStore.init)
        self.settings = settings
        keeps = settings?.object(forKey: Self.setting) as? Bool ?? true
    }

    /// Beside the data of other apps, with the name that the cleanup already knows as Brisa and never offers to remove.
    static func place(_ home: String) -> URL {
        URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/org.brisa.app/Conversations")
    }

    func load() async {
        guard !loaded, let store else { return }
        loaded = true
        let (lines, count) = await work { () -> ([Line], Int) in
            let read = store.all()
            return (read.list.map(Line.init), read.damaged)
        }
        // Something may have been written while the folder was being read.
        let known = Set(list.map(\.id))
        list = (list + lines.filter { !known.contains($0.id) }).sorted { $0.updated > $1.updated }
        damaged = count
    }

    func open(_ id: UUID) async -> Conversation? {
        guard let store else { return nil }
        let item = await work { store.read(id) }
        if item == nil { problem = "This conversation could not be read." } else { problem = nil }
        return item
    }

    func save(_ item: Conversation) {
        guard keeps, let store, !item.messages.isEmpty else { return }
        put(Line(item))
        write { try store.save(item) }
    }

    func rename(_ id: UUID, _ title: String) {
        guard let store, let index = list.firstIndex(where: { $0.id == id }) else { return }
        var name = Conversation()
        name.rename(title)
        guard !name.title.isEmpty else { return }
        list[index].title = name.title
        list[index].words += "\n" + Self.plain(name.title)
        write {
            guard var item = store.read(id) else { return }
            item.rename(title)
            try store.save(item)
        }
    }

    func delete(_ id: UUID) {
        list.removeAll { $0.id == id }
        guard let store else { return }
        write { try store.remove(id) }
    }

    func deleteAll() {
        list = []
        damaged = 0
        guard let store else { return }
        write { try store.removeAll() }
    }

    /// All the words, in any order, without capitals or accents.
    func find(_ text: String) -> [Line] {
        let words = Self.plain(text).split(whereSeparator: \.isWhitespace)
        return words.isEmpty ? list : list.filter { line in words.allSatisfy { line.words.contains($0) } }
    }

    /// Waits for what is still being written, before the app closes.
    nonisolated func settle() { disk.sync {} }

    // MARK: Disk

    private func put(_ line: Line) {
        list.removeAll { $0.id == line.id }
        let place = list.firstIndex { $0.updated <= line.updated } ?? list.endIndex
        list.insert(line, at: place)
    }

    private func write(_ change: @escaping @Sendable () throws -> Void) {
        problem = nil
        disk.async { [weak self] in
            do { try change() } catch {
                Task { @MainActor in self?.problem = "The conversation could not be written on this Mac." }
            }
        }
    }

    private func work<Value: Sendable>(_ job: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { next in disk.async { next.resume(returning: job()) } }
    }

    nonisolated private static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
