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
/// and nowhere else. What was said stays on this Mac, if the person lets it.
@MainActor @Observable final class Talk {
    enum Setup { static let provider = "chatProvider" }
    typealias Transport = @Sendable (Chat.Request) async throws -> (Int, Data)

    /// The conversation on screen. The others wait in the history.
    private(set) var current = Conversation()
    /// Conversations with an answer on its way. The person may look at another one meanwhile.
    private var waiting = [UUID: Conversation]()
    private var works = [UUID: Task<Void, Never>]()
    private(set) var problem: String?
    /// Something that changed by itself, as a model that is no longer offered.
    private(set) var notice: String?
    /// Readings that go with each question. What the person takes out stays out, on every screen and next time.
    var subjects = Set(ReadingKind.allCases) {
        didSet { store?.set(ReadingKind.allCases.filter { !subjects.contains($0) }.map(\.rawValue), forKey: "chatWithout") }
    }
    /// What was typed and not sent yet. Another screen may fill it. Each conversation has its own.
    var draft = ""
    private var drafts = [UUID: String]()
    private(set) var provider: ChatProvider?
    /// Path of Codex, and whether it is signed in with a ChatGPT account.
    private(set) var codex: String?
    private(set) var signedIn = false
    private(set) var signing = false
    /// Codex was asked at least once since the app opened.
    private(set) var looked = false
    private(set) var ready = Set<ChatProvider>()
    private(set) var models = [ChatProvider: [ChatModel]]()
    private(set) var chosen = [ChatProvider: String]()
    private var efforts = [ChatProvider: ChatEffort]()
    /// Providers that were asked for their models and did not answer yet.
    private(set) var listing = Set<ChatProvider>()
    private(set) var connecting: ChatProvider?
    /// What the last check of each one said.
    private(set) var proofs = [ChatProvider: Proof]()
    private(set) var checking = false
    /// Answers written for a picture. The screen says so.
    let scripted: Bool
    let history: Conversations

    private let vault: Vault
    private let transport: Transport
    private let store: UserDefaults?
    private let isolated: Bool
    private let tool: String?
    private var login: Task<Void, Never>?
    /// Settings that this version of Codex does not understand, so that they are not sent twice.
    private var strange = Set<String>()

    /// `tool` is a Codex for the tests, in place of the one of this Mac.
    init(
        vault: Vault? = nil, store: UserDefaults? = nil, history: Conversations? = nil, tool: String? = nil,
        transport: Transport? = nil
    ) {
        var home: String?
        var script = false
        #if DEBUG
            home = ProcessInfo.processInfo.environment["BRISA_TEST_HOME"]
            script = ProcessInfo.processInfo.environment["BRISA_TEST_CHAT"] != nil
        #endif
        isolated = home != nil || vault != nil
        self.tool = tool
        scripted = script
        self.vault = vault ?? (home != nil ? .memory() : .keychain)
        let store = store ?? (isolated ? nil : .standard)
        self.store = store
        #if DEBUG
            self.transport = transport ?? (script ? Self.rehearsal : Self.send)
        #else
            self.transport = transport ?? Self.send
        #endif
        let place = isolated ? home : NSHomeDirectory()
        self.history = history ?? Conversations(folder: vault == nil ? place.map(Conversations.place) : nil, settings: store)
        provider = store?.string(forKey: Setup.provider).flatMap(ChatProvider.init(rawValue:))
        for item in ChatProvider.allCases {
            chosen[item] = store?.string(forKey: "chatModel-" + item.rawValue)
            efforts[item] = store?.string(forKey: "chatEffort-" + item.rawValue).flatMap(ChatEffort.init(rawValue:))
            // Only whether there is a key. The key itself is read when a question goes.
            if item.usesKey && store?.bool(forKey: "chatKey-" + item.rawValue) == true { ready.insert(item) }
        }
        let without = Set(store?.stringArray(forKey: "chatWithout") ?? [])
        subjects = Set(ReadingKind.allCases.filter { !without.contains($0.rawValue) })
        #if DEBUG
            if script { rehearse() }
        #endif
    }

    var messages: [ChatMessage] { current.messages }
    var busy: Bool { works[current.id] != nil }
    /// The chosen one answers now. It may have stopped, as when Codex signs out.
    var answers: Bool { provider.map(ready.contains) == true }
    /// Nobody was chosen, or the one that was is gone. Codex takes a moment to say whether it is there.
    var silent: Bool { !answers && (provider != .plan || looked) }
    /// Not even another one is connected.
    var nobody: Bool { silent && ready.isEmpty }

    private static let send: Transport = { request in
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        // A model that thinks for long says nothing until it ends.
        var ask = URLRequest(url: request.url, timeoutInterval: request.body.isEmpty ? 30 : 600)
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
            if error.code == .timedOut && !request.body.isEmpty {
                throw Chat.Failure("The answer took too long. Try again, or choose a quicker model.")
            }
            throw Chat.Failure("No answer from \(request.url.host ?? "the provider"). Check the internet.")
        }
    }

    // MARK: Who answers

    /// The plan is used only while the person wants it. Codex stays signed in for the rest of the Mac.
    private var planOff: Bool { store?.bool(forKey: "chatPlanOff") ?? false }

    /// Looks for Codex and asks it, without a question, whether an account is signed in.
    func look() async {
        guard !isolated || tool != nil else {
            looked = true
            return
        }
        defer { looked = true }
        let home = NSHomeDirectory()
        var places: [String] = Chat.codexPlaces.map { $0.hasPrefix("/") ? $0 : "\(home)/\($0)" }
        places.append("/Applications/Codex.app/Contents/Resources/codex")
        places.append("/Applications/ChatGPT.app/Contents/Resources/codex")
        if let tool { places = [tool] }
        codex = places.first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let codex else {
            signedIn = false
            ready.remove(.plan)
            return
        }
        let answer = await Command.run(codex, ["login", "status"], environment: Self.surroundings(codex))
        signedIn = answer.status == 0
        if signedIn && !planOff { ready.insert(.plan) } else { ready.remove(.plan) }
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
            store?.set(false, forKey: "chatPlanOff")
            await look()
            if signedIn { use(.plan) } else if answer.status != 0 { problem = "The sign-in did not finish. Try again." }
        }
    }
    func stopSigning() { login?.cancel() }

    /// Codex is already signed in, so one click is enough.
    func connectPlan() {
        guard signedIn else { return }
        store?.set(false, forKey: "chatPlanOff")
        ready.insert(.plan)
        use(.plan)
    }

    /// Programs installed with npm need to find node, and an app does not get the PATH of the Terminal.
    static func surroundings(_ program: String) -> [String: String] {
        var values = ProcessInfo.processInfo.environment
        values["PATH"] = [
            (program as NSString).deletingLastPathComponent, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin",
        ].joined(separator: ":")
        return values
    }

    /// Also in the middle of a conversation, which goes on with the new one.
    func use(_ item: ChatProvider) {
        guard ready.contains(item) else { return }
        provider = item
        problem = nil
        notice = nil
        store?.set(item.rawValue, forKey: Setup.provider)
    }

    /// The key is tried before it is kept, by asking which models it can use. That costs nothing. Returns what went wrong.
    func connect(_ item: ChatProvider, key: String) async -> String? {
        connecting = item
        defer { connecting = nil }
        do {
            let (status, data) = try await transport(Chat.catalog(item, key: key))
            let list = try Chat.models(item, status: status, data: data)
            guard vault.write(item.rawValue, key.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                throw Chat.Failure("The Keychain did not keep the key.")
            }
            offer(list.all, first: list.first, for: item)
            let new = !ready.contains(item)
            ready.insert(item)
            store?.set(true, forKey: "chatKey-" + item.rawValue)
            proofs[item] = nil
            // A new key for one that was already connected does not change who answers.
            if new || !answers { use(item) }
            return nil
        } catch {
            guard let failure = error as? Chat.Failure else { return "The key could not be tried." }
            return failure.cause == .key ? "\(item.rawValue) did not accept this key. Copy it again, whole." : failure.text
        }
    }

    /// Asks each one that is connected again whether it is still good: the sign-in of the plan, or the key and its list of
    /// models. No question goes, so it costs nothing.
    func check() async {
        guard !checking else { return }
        checking = true
        defer { checking = false }
        for item in ChatProvider.allCases where ready.contains(item) {
            let words = await test(item)
            guard !Task.isCancelled else { return }
            if ready.contains(item) { proofs[item] = Proof(seen: item == .plan ? "Signed in" : "The key works", problem: words) }
        }
    }

    private func test(_ item: ChatProvider) async -> String? {
        guard !scripted else { return nil }
        guard item != .plan else {
            await look()
            guard signedIn else { return Chat.Failure.signedOut.text }
            await loadModels(.plan, again: true)
            return nil
        }
        guard let key = vault.read(item.rawValue) else { return "The key is no longer in the Keychain. Add it again." }
        do {
            let (status, data) = try await transport(Chat.catalog(item, key: key))
            let list = try Chat.models(item, status: status, data: data)
            offer(list.all, first: list.first, for: item)
            return nil
        } catch {
            guard let failure = error as? Chat.Failure else { return "It did not answer. Try again." }
            return failure.cause == .key ? "\(item.rawValue) does not accept the key any more. Change it." : failure.text
        }
    }

    /// Takes the key out of the Keychain, or leaves the plan alone. When it was answering, another one that is ready takes
    /// its place, but only after a click of the person: a question never goes to a company that was not expected.
    func forget(_ item: ChatProvider, next: Bool = true) {
        if item.usesKey {
            _ = vault.write(item.rawValue, nil)
            store?.removeObject(forKey: "chatKey-" + item.rawValue)
        } else {
            store?.set(true, forKey: "chatPlanOff")
        }
        ready.remove(item)
        models[item] = nil
        proofs[item] = nil
        guard provider == item else { return }
        provider = nil
        store?.removeObject(forKey: Setup.provider)
        if next, let other = ChatProvider.allCases.first(where: ready.contains) { use(other) }
    }

    // MARK: Models

    /// The model that answers now. Before the list arrives, only its exact name is known.
    func model(_ item: ChatProvider) -> ChatModel? {
        guard let id = chosen[item] else { return nil }
        return models[item]?.first { $0.id == id } ?? ChatModel(id: id)
    }

    /// The level chosen for this provider, when the model of now takes it.
    func effort(_ item: ChatProvider) -> ChatEffort? {
        guard let model = self.model(item) else { return nil }
        if let level = efforts[item], model.levels.contains(level) { return level }
        return model.usual
    }

    func choose(_ model: String, for item: ChatProvider) {
        chosen[item] = model
        problem = nil
        notice = nil
        store?.set(model, forKey: "chatModel-" + item.rawValue)
    }

    func choose(_ effort: ChatEffort, for item: ChatProvider) {
        efforts[item] = effort
        store?.set(effort.rawValue, forKey: "chatEffort-" + item.rawValue)
    }

    /// Asks the provider which models the account may use. It costs nothing.
    func loadModels(_ item: ChatProvider, again: Bool = false) async {
        guard !scripted, ready.contains(item), again || models[item] == nil else { return }
        listing.insert(item)
        defer { listing.remove(item) }
        if item == .plan {
            guard let codex else { return }
            let answer = await Command.run(codex, Chat.codexCatalog, environment: Self.surroundings(codex))
            // Leaving the screen stops Codex half way, and that says nothing about the choice of the person.
            guard !Task.isCancelled else { return }
            // An older Codex has no list. Without a choice, it answers with the model that it prefers.
            let list = Chat.codexModels(answer.out)
            if let first = list.first { offer(list, first: first, for: item) }
        } else {
            guard let key = vault.read(item.rawValue), let request = try? Chat.catalog(item, key: key),
                let (status, data) = try? await transport(request), let list = try? Chat.models(item, status: status, data: data)
            else { return }
            offer(list.all, first: list.first, for: item)
        }
    }

    /// The last choice stays while it is offered. When it is gone, the person is told what took its place.
    private func offer(_ all: [ChatModel], first: ChatModel, for item: ChatProvider) {
        models[item] = all
        let old = chosen[item]
        guard old.map({ id in all.contains { $0.id == id } }) != true else { return }
        choose(first.id, for: item)
        if let old { notice = "\(ChatModel.readable(old)) is no longer offered. \(first.name) answers now." }
    }

    // MARK: Conversation

    func ask(_ text: String, readings: @escaping @MainActor () async -> String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy, let provider else { return }
        guard ready.contains(provider) else {
            problem = looked ? nil : "One moment. Codex is still answering whether it is signed in."
            return
        }
        current.add(ChatMessage(mine: true, text: text))
        draft = ""
        problem = nil
        notice = nil
        let id = current.id
        waiting[id] = current
        history.save(current)
        works[id] = Task {
            var words: String?
            do {
                let instructions = Chat.instructions(await readings())
                // Long conversations keep the last part, which always begins with a question.
                let recent = Array((waiting[id]?.messages ?? []).suffix(21).drop { !$0.mine })
                let (answer, author) = try await answer(provider, instructions, recent)
                try Task.checkCancellation()
                let (said, actions) = ChatAction.read(answer)
                waiting[id]?.add(ChatMessage(mine: false, text: Chat.readable(said), actions: actions, author: author))
            } catch {
                words = explain(error, provider)
            }
            finish(id, problem: words)
        }
    }

    /// The conversation may have been left, renamed or deleted while the answer was on its way.
    private func finish(_ id: UUID, problem words: String?) {
        works[id] = nil
        guard let item = waiting.removeValue(forKey: id) else { return }
        guard current.id == id else {
            history.save(item)
            return
        }
        current = item
        problem = words
        giveBack()
        if current.messages.isEmpty { history.delete(id) } else { history.save(current) }
    }

    /// A question without an answer goes back to the field, so that nothing has to be typed again.
    private func giveBack() {
        // What was typed in the meantime stays below it.
        if let question = current.takeBack() { draft = draft.isEmpty ? question : question + "\n" + draft }
    }

    private func explain(_ error: Error, _ provider: ChatProvider) -> String? {
        if error is CancellationError { return nil }
        guard let failure = error as? Chat.Failure else { return "The question did not go. Try again." }
        switch failure.cause {
        case .other, .key: return failure.text
        case .signedOut:
            ready.remove(.plan)
            signedIn = false
            return failure.text
        case .model:
            // The list is asked again, because it changed.
            models[provider] = nil
            Task { await loadModels(provider) }
            return model(provider).map { Chat.Failure.missing($0.name).text } ?? failure.text
        }
    }

    private func answer(
        _ provider: ChatProvider, _ instructions: String, _ messages: [ChatMessage]
    ) async throws -> (String, ChatAuthor) {
        if scripted { return await rehearsed(provider) }
        // The list tells which levels the model takes, and whether it is still offered.
        await loadModels(provider)
        let model = self.model(provider)
        let author = ChatAuthor(provider, model: model?.id ?? "", name: model?.short(provider) ?? "")
        guard provider == .plan else {
            guard let key = vault.read(provider.rawValue) else {
                forget(provider, next: false)
                throw Chat.Failure("The key is no longer in the Keychain. Add it again in Connections.")
            }
            guard let model else { throw Chat.Failure("The models of \(provider.rawValue) did not arrive. Check the internet and try again.") }
            var status = 0
            var data = Data()
            for substitute in [true, false] {
                (status, data) = try await transport(
                    Chat.request(
                        provider, key: key, model: model.id, effort: effort(provider), instructions: instructions,
                        messages: messages, substitute: substitute))
                guard Chat.refusesSubstitute(provider, status: status, data: data) else { break }
            }
            return (try Chat.answer(provider, status: status, data: data), author)
        }
        guard let codex else { throw Chat.Failure("Codex was not found on this Mac.") }
        // An empty folder of its own: there is nothing of the person for it to read.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Brisa-chat-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        while true {
            let result = await Command.run(
                codex, Chat.codexArguments(model: model?.id, effort: effort(provider), without: strange),
                input: Chat.transcript(instructions, messages), folder: folder, environment: Self.surroundings(codex))
            try Task.checkCancellation()
            // It stops at once, before asking anybody. What this version does not understand is left out.
            if result.status != 0, let names = Chat.codexStrange(result.error, without: strange) {
                strange.formUnion(names)
                continue
            }
            return (try Chat.codexAnswer(result.out, errors: result.error), author)
        }
    }

    func stop() { works[current.id]?.cancel() }

    // MARK: Other conversations

    /// The one before stays in the history, with its answer still on its way if there was one.
    func startNew() {
        guard !current.messages.isEmpty else { return }
        if !history.keeps { cancel(current.id) }
        show(Conversation())
    }

    func open(_ id: UUID) async {
        guard id != current.id else { return }
        let found: Conversation?
        if let item = waiting[id] { found = item } else { found = await history.open(id) }
        guard let found else { return }
        show(found)
        if waiting[id] == nil { giveBack() }
    }

    private func show(_ item: Conversation) {
        drafts[current.id] = draft
        current = item
        draft = drafts[item.id] ?? ""
        problem = nil
        notice = nil
    }

    func rename(_ id: UUID, _ title: String) {
        if current.id == id { current.rename(title) }
        waiting[id]?.rename(title)
        history.rename(id, title)
    }

    func delete(_ id: UUID) {
        cancel(id)
        history.delete(id)
        if current.id == id { show(Conversation()) }
        drafts[id] = nil
    }

    func deleteAll() {
        works.keys.forEach(cancel)
        history.deleteAll()
        show(Conversation())
        drafts = [:]
    }

    private func cancel(_ id: UUID) {
        works[id]?.cancel()
        waiting[id] = nil
    }

    // MARK: Test data

    /// Two providers ready, with models that nobody could take for real ones.
    private func rehearse() {
        provider = .plan
        ready = [.plan, .claude]
        codex = "/test/codex"
        signedIn = true
        looked = true
        // As many as a real plan has, so that the list does not fit.
        let old = (1...7).map { ChatModel(id: "example-old-\($0)", name: "Example Old \($0)", about: "One from before.", levels: ChatEffort.allCases, usual: .low) }
        models = [
            .plan: [
                ChatModel(id: "example-large", name: "Example Large", about: "The most capable one.", levels: ChatEffort.allCases, usual: .low),
                ChatModel(id: "example-small", name: "Example Small", about: "Fast, for everyday questions.", levels: ChatEffort.allCases, usual: .medium),
            ] + old,
            .claude: [
                ChatModel(id: "sample-one", name: "Sample One", levels: ChatEffort.allCases, usual: .low), ChatModel(id: "sample-two", name: "Sample Two"),
            ],
        ]
        chosen = [.plan: "example-large", .claude: "sample-one"]
    }

    #if DEBUG
        /// Two companies that take only one key, so that a picture can show both answers.
        private static let rehearsal: Transport = { request in
            guard request.headers.values.contains(where: { $0.hasSuffix("test-key") }) else { return (401, Data("{}".utf8)) }
            return (
                200,
                Data(
                    #"{"data":[{"id":"gpt-trial-one"},{"id":"gpt-trial-two"},{"name":"models/gemini-trial-two","displayName":"Trial Two"},{"name":"models/gemini-trial-one","displayName":"Trial One"}]}"#
                        .utf8)
            )
        }
    #endif

    private func rehearsed(_ provider: ChatProvider) async -> (String, ChatAuthor) {
        try? await Task.sleep(for: .seconds(1))
        let model = self.model(provider)
        let text = provider == .plan
            ? "This answer was written for a test. A real one comes from your own account, with the readings of this moment.\n[[processes]]\n[[cleanup]]\n[[speed]]"
            : "This one was also written for a test, by **another provider**, with everything said before.\n[[health]]"
        return (text, ChatAuthor(provider, model: model?.id ?? "", name: model?.short(provider) ?? ""))
    }
}

/// The result of a check, with its time. It says only what was seen, because no question goes.
struct Proof: Sendable, Equatable {
    let seen: String
    var problem: String?
    var date = Date()
    var text: String { problem ?? seen + ". Checked at " + date.formatted(date: .omitted, time: .shortened) }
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
    /// Whether Brisa answered as the assistants open it. All of them open it the same way.
    private(set) var proof: Proof?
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

    /// Opens Brisa as an assistant does, with the few settings that one passes on, and asks what it offers.
    func check() async {
        refresh()
        guard list.contains(where: { $0.state == .on }) else {
            proof = nil
            return
        }
        let passed: Set = ["HOME", "PATH", "USER", "LOGNAME", "SHELL", "TMPDIR", "LANG", "BRISA_TEST_HOME"]
        let answer = await Command.run(
            program, ["mcp"], input: Bridge.hello, environment: ProcessInfo.processInfo.environment.filter { passed.contains($0.key) })
        guard !Task.isCancelled else { return }
        changed = nil
        proof = Proof(
            seen: "Ready to read this Mac",
            problem: Bridge.tools(in: answer.out).isEmpty ? "Brisa did not answer. Quit it, open it again and check once more." : nil)
    }

    func set(_ item: Connector, _ on: Bool) async {
        guard busy == nil else { return }
        problem = nil
        changed = nil
        proof = nil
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
