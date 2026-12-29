import AppKit
import BrisaCore
import Observation
import Security

/// Keys of the person, in the Keychain of macOS. They never go to a file, to a log or to the screen.
struct Vault: Sendable {
    let read: @Sendable (String) -> String?
    let write: @Sendable (String, String?) -> Bool

    static let keychain = Vault(
        read: { name in
            var query = place(name)
            query[kSecReturnData as String] = true
            var item: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
            return String(decoding: data, as: UTF8.self)
        },
        write: { name, value in
            SecItemDelete(place(name) as CFDictionary)
            guard let value else { return true }
            var item = place(name)
            item[kSecValueData as String] = Data(value.utf8)
            item[kSecAttrLabel as String] = "Brisa, key of " + name
            return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
        })

    private static func place(_ name: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "org.brisa.app.chat",
            kSecAttrAccount as String: name,
        ]
    }

    /// Only in memory, for the tests.
    static func memory() -> Vault {
        let box = Shelf()
        return Vault(read: { box[$0] }, write: { box[$0] = $1; return true })
    }
    private final class Shelf: @unchecked Sendable {
        private let lock = NSLock()
        private var values = [String: String]()
        subscript(_ name: String) -> String? {
            get { lock.withLock { values[name] } }
            set { lock.withLock { values[name] = newValue } }
        }
    }
}

/// The conversation inside Brisa. Each question goes with the readings of that moment, to the provider the person chose
/// and nowhere else. Nothing is kept after the app closes.
@MainActor @Observable final class Talk {
    enum Setup { static let provider = "chatProvider" }
    typealias Transport = @Sendable (Chat.Request) async throws -> (Int, Data)

    private(set) var messages = [ChatMessage]()
    private(set) var busy = false
    private(set) var problem: String?
    /// Readings that go with each question. What the person takes out stays out, on every screen and next time.
    var subjects = Set(ReadingKind.allCases) {
        didSet { store?.set(ReadingKind.allCases.filter { !subjects.contains($0) }.map(\.rawValue), forKey: "chatWithout") }
    }
    /// What was typed and not sent yet. Another screen may fill it.
    var draft = ""
    private(set) var provider: ChatProvider?
    /// Path of Codex, and whether it is signed in with a ChatGPT account.
    private(set) var codex: String?
    private(set) var signedIn = false
    private(set) var signing = false
    /// Codex was asked at least once since the app opened.
    private(set) var looked = false
    private(set) var ready = Set<ChatProvider>()
    private(set) var models = [ChatProvider: [String]]()
    private(set) var chosen = [ChatProvider: String]()
    private(set) var connecting: ChatProvider?
    /// Answers written for a picture. The screen says so.
    let scripted: Bool

    private let vault: Vault
    private let transport: Transport
    private let store: UserDefaults?
    private let isolated: Bool
    private var work: Task<Void, Never>?
    private var login: Task<Void, Never>?

    init(vault: Vault? = nil, store: UserDefaults? = nil, transport: Transport? = nil) {
        var test = false
        var script = false
        #if DEBUG
            test = ProcessInfo.processInfo.environment["BRISA_TEST_HOME"] != nil
            script = ProcessInfo.processInfo.environment["BRISA_TEST_CHAT"] != nil
        #endif
        isolated = test || vault != nil
        scripted = script
        self.vault = vault ?? (test ? .memory() : .keychain)
        self.store = store ?? (test || vault != nil ? nil : .standard)
        self.transport = transport ?? Self.send
        provider = self.store?.string(forKey: Setup.provider).flatMap(ChatProvider.init(rawValue:))
        for item in ChatProvider.allCases where item.usesKey {
            chosen[item] = self.store?.string(forKey: "chatModel-" + item.rawValue)
            // Only whether there is a key. The key itself is read when a question goes.
            if self.store?.bool(forKey: "chatKey-" + item.rawValue) == true { ready.insert(item) }
        }
        let without = Set(self.store?.stringArray(forKey: "chatWithout") ?? [])
        subjects = Set(ReadingKind.allCases.filter { !without.contains($0.rawValue) })
        if script {
            provider = .claude
            ready = [.claude]
        }
    }
    var canSend: Bool { provider.map(ready.contains) == true && !busy }
    /// The chosen one stopped working, as when Codex signs out.
    var lost: Bool { provider.map { !ready.contains($0) && ($0 != .plan || looked) } ?? false }

    private static let send: Transport = { request in
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        var ask = URLRequest(url: request.url, timeoutInterval: 180)
        ask.allHTTPHeaderFields = request.headers
        if !request.body.isEmpty {
            ask.httpMethod = "POST"
            ask.httpBody = request.body
        }
        do {
            let (data, answer) = try await session.data(for: ask)
            return ((answer as? HTTPURLResponse)?.statusCode ?? 0, data)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw Chat.Failure("No answer from \(request.url.host ?? "the provider"). Check the internet.")
        }
    }

    // MARK: Who answers

    /// Looks for Codex and asks it, without a question, whether an account is signed in.
    func look() async {
        guard !isolated else { return }
        defer { looked = true }
        let home = NSHomeDirectory()
        var places: [String] = Chat.codexPlaces.map { $0.hasPrefix("/") ? $0 : "\(home)/\($0)" }
        places.append("/Applications/Codex.app/Contents/Resources/codex")
        places.append("/Applications/ChatGPT.app/Contents/Resources/codex")
        codex = places.first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let codex else {
            signedIn = false
            ready.remove(.plan)
            return
        }
        let answer = await Command.run(codex, ["login", "status"], environment: Self.surroundings(codex))
        signedIn = answer.status == 0
        if signedIn { ready.insert(.plan) } else { ready.remove(.plan) }
    }

    /// Codex opens the browser and does the whole sign-in by itself. Brisa only waits for it to finish.
    func signIn() {
        guard let codex, !signing else { return }
        signing = true
        problem = nil
        login = Task {
            let answer = await Command.run(codex, ["login"], environment: Self.surroundings(codex))
            signing = false
            guard !Task.isCancelled else { return }
            await look()
            if signedIn { use(.plan) } else if answer.status != 0 { problem = "The sign-in did not finish. Try again." }
        }
    }
    func stopSigning() { login?.cancel() }

    /// Programs installed with npm need to find node, and an app does not get the PATH of the Terminal.
    static func surroundings(_ program: String) -> [String: String] {
        var values = ProcessInfo.processInfo.environment
        values["PATH"] = [
            (program as NSString).deletingLastPathComponent, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin",
        ].joined(separator: ":")
        return values
    }

    func use(_ item: ChatProvider) {
        guard ready.contains(item) else { return }
        provider = item
        problem = nil
        store?.set(item.rawValue, forKey: Setup.provider)
    }

    /// The key is tried before it is kept, by asking which models it can use. That costs nothing.
    func connect(_ item: ChatProvider, key: String) async -> Bool {
        connecting = item
        problem = nil
        defer { connecting = nil }
        do {
            let (status, data) = try await transport(Chat.catalog(item, key: key))
            let list = try Chat.models(item, status: status, data: data)
            guard vault.write(item.rawValue, key.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                throw Chat.Failure("The Keychain did not keep the key.")
            }
            models[item] = list.all
            if chosen[item].map(list.all.contains) != true { choose(list.first, for: item) }
            ready.insert(item)
            store?.set(true, forKey: "chatKey-" + item.rawValue)
            use(item)
            return true
        } catch {
            problem = (error as? Chat.Failure)?.text ?? "The key could not be tried."
            return false
        }
    }

    func choose(_ model: String, for item: ChatProvider) {
        chosen[item] = model
        store?.set(model, forKey: "chatModel-" + item.rawValue)
    }

    func forget(_ item: ChatProvider) {
        _ = vault.write(item.rawValue, nil)
        ready.remove(item)
        store?.removeObject(forKey: "chatKey-" + item.rawValue)
        if provider == item {
            provider = nil
            store?.removeObject(forKey: Setup.provider)
        }
    }

    /// The other models of the key, for the menu.
    func loadModels() async {
        guard !scripted, let provider, provider.usesKey, models[provider] == nil, let key = vault.read(provider.rawValue),
            let request = try? Chat.catalog(provider, key: key), let (status, data) = try? await transport(request),
            let list = try? Chat.models(provider, status: status, data: data)
        else { return }
        models[provider] = list.all
        if chosen[provider].map(list.all.contains) != true { choose(list.first, for: provider) }
    }

    // MARK: Conversation

    func ask(_ text: String, readings: @escaping @MainActor () async -> String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy, let provider else { return }
        guard ready.contains(provider) else {
            problem = "One moment. Codex is still answering whether it is signed in."
            return
        }
        messages.append(ChatMessage(mine: true, text: text))
        draft = ""
        problem = nil
        busy = true
        work = Task {
            defer { busy = false }
            do {
                let instructions = Chat.instructions(await readings())
                // Long conversations keep the last part, which always begins with a question.
                let recent = Array(messages.suffix(21).drop { !$0.mine })
                let answer = try await answer(provider, instructions, recent)
                try Task.checkCancellation()
                let (words, actions) = ChatAction.read(answer)
                messages.append(ChatMessage(mine: false, text: Chat.readable(words), actions: actions))
            } catch {
                // The question goes back to the field, so that nothing has to be typed again.
                if messages.last?.mine == true {
                    let last = messages.removeLast().text
                    if draft.isEmpty { draft = last }
                }
                if error as? Chat.Failure == .signedOut {
                    ready.remove(.plan)
                    signedIn = false
                }
                problem = error is CancellationError ? nil : (error as? Chat.Failure)?.text ?? "The question did not go. Try again."
            }
        }
    }

    private func answer(_ provider: ChatProvider, _ instructions: String, _ messages: [ChatMessage]) async throws -> String {
        if scripted {
            try? await Task.sleep(for: .seconds(1))
            return "This answer was written for a test. A real one comes from your own account, with the readings of this moment.\n[[processes]]\n[[cleanup]]\n[[speed]]"
        }
        guard provider == .plan else {
            guard let key = vault.read(provider.rawValue) else {
                forget(provider)
                throw Chat.Failure("The key is no longer in the Keychain. Add it again.")
            }
            if chosen[provider] == nil { await loadModels() }
            guard let model = chosen[provider] else { throw Chat.Failure("Choose a model and try again.") }
            let request = try Chat.request(provider, key: key, model: model, instructions: instructions, messages: messages)
            let (status, data) = try await transport(request)
            return try Chat.answer(provider, status: status, data: data)
        }
        guard let codex else { throw Chat.Failure("Codex was not found on this Mac.") }
        // An empty folder of its own: there is nothing of the person for it to read.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Brisa-chat-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let result = await Command.run(
            codex, Chat.codexArguments, input: Chat.transcript(instructions, messages), folder: folder,
            environment: Self.surroundings(codex))
        try Task.checkCancellation()
        return try Chat.codexAnswer(result.out, errors: result.error)
    }

    func stop() { work?.cancel() }
    func clear() {
        work?.cancel()
        messages = []
        problem = nil
    }
}

/// Connects assistants to Brisa by writing in their settings, one click each, and takes it out the same way.
@MainActor @Observable final class Links {
    struct Link: Identifiable {
        let connector: Connector
        let installed: Bool
        let state: Connector.State
        var id: Connector { connector }
    }
    private(set) var list = [Link]()
    private(set) var busy: Connector?
    private(set) var problem: String?
    /// The last one that changed, to say what to do next.
    private(set) var changed: Connector?
    let program: String
    private let home: String
    private let isolated: Bool

    init(home: String? = nil, program: String? = nil) {
        var folder = home
        #if DEBUG
            folder = folder ?? ProcessInfo.processInfo.environment["BRISA_TEST_HOME"]
        #endif
        isolated = folder != nil
        self.home = folder ?? NSHomeDirectory()
        self.program = program ?? Bundle.main.executablePath ?? "/Applications/Brisa.app/Contents/MacOS/Brisa"
        refresh()
    }

    /// macOS opens a downloaded app from a temporary place until it is moved. That place does not last.
    var movable: Bool { program.contains("/AppTranslocation/") }

    func refresh() {
        let fm = FileManager.default
        list = Connector.allCases.map { item in
            // In a test only what is inside the disposable home counts.
            let traces = item.traces(home).filter { !isolated || $0.hasPrefix(home) }
            let text = (try? String(contentsOfFile: item.file(home), encoding: .utf8)) ?? ""
            return Link(
                connector: item, installed: traces.contains { fm.fileExists(atPath: $0) } || !text.isEmpty,
                state: item.state(text, program: program))
        }
    }

    func set(_ item: Connector, _ on: Bool) async {
        guard busy == nil else { return }
        problem = nil
        changed = nil
        guard !on || !movable else {
            problem = "Move Brisa to Applications and open it from there. Then connect."
            return
        }
        busy = item
        defer { busy = nil }
        // Claude Code writes its own file while it runs, so the change goes through its own command.
        if item == .claudeCode, !isolated, let tool = tool() {
            if on || list.first(where: { $0.id == item })?.state != .off {
                _ = await Command.run(
                    tool, ["mcp", "remove", "--scope", "user", "brisa"], environment: Talk.surroundings(tool))
            }
            if on {
                _ = await Command.run(
                    tool, ["mcp", "add", "--transport", "stdio", "--scope", "user", "brisa", "--", program, "mcp"],
                    environment: Talk.surroundings(tool))
            }
        } else {
            do { try write(item, on) } catch {
                problem = error is Connector.Problem
                    ? "The settings of \(item.name) have something Brisa does not understand, so nothing was changed."
                    : "The settings of \(item.name) could not be changed. " + error.localizedDescription
            }
        }
        refresh()
        let done = list.first { $0.id == item }?.state == (on ? .on : .off)
        if done { changed = item } else if problem == nil { problem = "\(item.name) did not accept the change." }
    }

    private func tool() -> String? {
        [home + "/.local/bin/claude", home + "/.claude/local/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Keeps a copy of the file as it was the first time, and replaces it in one step.
    private func write(_ item: Connector, _ on: Bool) throws {
        let fm = FileManager.default
        // Some people keep the settings elsewhere and leave a link in this place. The link stays.
        let url = URL(fileURLWithPath: item.file(home)).resolvingSymlinksInPath()
        let exists = fm.fileExists(atPath: url.path)
        let old = exists ? try String(contentsOf: url, encoding: .utf8) : ""
        let new = on ? try item.adding(old, program: program) : try item.removing(old)
        guard new != old else { return }
        if !exists { try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true) }
        let copy = url.appendingPathExtension("before-brisa")
        if exists && !fm.fileExists(atPath: copy.path) { try fm.copyItem(at: url, to: copy) }
        let rights = exists ? try fm.attributesOfItem(atPath: url.path)[.posixPermissions] : 0o600
        try Data(new.utf8).write(to: url, options: .atomic)
        if let rights { try fm.setAttributes([.posixPermissions: rights], ofItemAtPath: url.path) }
    }
}
