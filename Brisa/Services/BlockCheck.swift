import AppKit
import BrisaCore
import CFNetwork
import Foundation
import SystemConfiguration

/// Tries the list on this Mac, because a list that was written is not yet a site that does not open.
protocol BlockProbing: Sendable {
    /// Beginnings of the addresses these sites answer from now, before they are blocked.
    func places(_ sites: [String]) async -> [String]
    func flows() async -> [Flow]
    func facts(_ list: BlockList, _ plan: BlockPlan) async -> BlockFacts
}

/// Asks macOS the same questions as an app that opens a site. When the block holds, nothing leaves the Mac.
struct BlockProbe: BlockProbing {
    func places(_ sites: [String]) async -> [String] {
        let names = Set(sites.flatMap(BlockList.zones).flatMap { [$0, "www." + $0] })
        return BlockPlan.near(await Self.each(names, limit: 2) { Self.addresses($0) }.flatMap(\.1).sorted())
    }

    func flows() async -> [Flow] {
        Flow.read(await Command.run("/usr/bin/nettop", ["-L", "1", "-n", "-x", "-J", "state"]).out)
    }

    func facts(_ list: BlockList, _ plan: BlockPlan) async -> BlockFacts {
        var facts = BlockFacts()
        let written = plan.named()
        // Names: what is in the file and what macOS really answers.
        let answers = await Self.each(Set(list.sites), limit: 8) { Self.addresses($0) }
        let real = Set(answers.filter { !$0.1.allSatisfy { $0 == "0.0.0.0" || $0 == "::" } }.map(\.0))
        facts.named = Set(list.sites.filter { written.contains($0) && !real.contains($0) })
        facts.routed = Self.routed(list.sites)
        let automatic = Self.automatic()
        facts.automatic = automatic.0
        facts.covered = automatic.1 ?? Set(list.sites)
        if facts.automatic == .ours && !facts.covered.isSuperset(of: list.sites) { facts.automatic = .missing }
        async let kept = Command.run("/bin/launchctl", ["print", "system/" + BlockPlan.label]).status == 0
        async let sites = Self.answering(list.sites)
        let doors = Set(list.addresses.flatMap { [$0 + " 443", $0 + " 80"] })
        let addresses = await Self.each(doors, limit: 4) { door in
            let words = door.split(separator: " ")
            return BlockList.sample(String(words[0])).map { Self.connects($0, String(words[1])) } ?? false
        }
        facts.loaded = list.addresses.isEmpty || plan.isLoaded(session: Self.session())
        facts.reached = await sites.union(addresses.filter(\.1).map { String($0.0.prefix { $0 != " " }) })
        facts.kept = await kept
        return facts
    }

    // MARK: Names

    private static func addresses(_ name: String) -> [String] {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(name, nil, &hints, &list) == 0 else { return [] }
        defer { freeaddrinfo(list) }
        var found = [String]()
        var next = list
        while let item = next {
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(item.pointee.ai_addr, item.pointee.ai_addrlen, &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 {
                found.append(String(decoding: text.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
            }
            next = item.pointee.ai_next
        }
        return found
    }

    /// Runs what blocks a thread for each one, outside the threads of Swift. What does not end in time is left behind.
    private static func each<T: Sendable>(
        _ entries: Set<String>, limit: Double, _ work: @escaping @Sendable (String) -> T
    ) async -> [(String, T)] {
        guard !entries.isEmpty else { return [] }
        let (stream, sink) = AsyncStream.makeStream(of: (String, T)?.self)
        let queue = DispatchQueue(label: "brisa.block", qos: .userInitiated, attributes: .concurrent)
        for entry in entries { queue.async { sink.yield((entry, work(entry))) } }
        DispatchQueue.global().asyncAfter(deadline: .now() + limit) { sink.yield(nil) }
        var results = [(String, T)]()
        for await result in stream {
            guard let result else { break }
            results.append(result)
            if results.count == entries.count { break }
        }
        return results
    }

    // MARK: Ways out

    /// Sites that Safari and the apps of macOS send nowhere. Asked for a name nobody wrote, below the site.
    private static func routed(_ sites: [String]) -> Set<String> {
        guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() else { return [] }
        return Set(
            sites.filter { site in
                guard let url = URL(string: "https://brisa-check." + site + "/"),
                    let way = (CFNetworkCopyProxiesForURL(url as CFURL, settings).takeRetainedValue() as? [[String: Any]])?.first
                else { return false }
                return way[kCFProxyHostNameKey as String] as? String == "127.0.0.1" && way[kCFProxyPortNumberKey as String] as? Int == 9
            })
    }

    /// What Chrome, Edge and Firefox read from the network in use.
    private static func automatic() -> (BlockFacts.Automatic, Set<String>?) {
        let now = SCDynamicStoreCopyProxies(nil) as? [String: Any] ?? [:]
        func on(_ key: String) -> Bool { now[key + "Enable"] as? Int == 1 }
        if on("ProxyAutoConfig") {
            let zones = (now["ProxyAutoConfigURLString"] as? String).flatMap(BlockPlan.zones(ofAutomaticFile:))
            return zones == nil ? (.other, []) : (.ours, zones)
        }
        if ["ProxyAutoDiscovery", "HTTP", "HTTPS", "SOCKS"].contains(where: on) { return (.other, []) }
        // Without any network there is nothing to go around.
        let store = SCDynamicStoreCreate(nil, "Brisa" as CFString, nil, nil)
        let online = ["IPv4", "IPv6"].contains { SCDynamicStoreCopyValue(store, "State:/Network/Global/\($0)" as CFString) != nil }
        return (online ? .missing : .ours, nil)
    }

    /// Sites that answer, as an app that follows the settings of macOS and as one that does not.
    private static func answering(_ sites: [String]) async -> Set<String> {
        let follows = URLSessionConfiguration.ephemeral
        let ignores = URLSessionConfiguration.ephemeral
        ignores.connectionProxyDictionary = [:]
        let sessions = [follows, ignores].map { settings -> URLSession in
            settings.timeoutIntervalForRequest = 6
            return URLSession(configuration: settings, delegate: Still(), delegateQueue: nil)
        }
        defer { sessions.forEach { $0.invalidateAndCancel() } }
        return await withTaskGroup(of: String?.self) { group in
            for site in sites {
                for (session, name) in sessions.flatMap({ session in [site, "www." + site].map { (session, $0) } }) {
                    guard let url = URL(string: "https://" + name + "/") else { continue }
                    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
                    request.httpMethod = "HEAD"
                    group.addTask { [request] in (try? await session.data(for: request))?.1 is HTTPURLResponse ? site : nil }
                }
            }
            var found = Set<String>()
            for await site in group { if let site { found.insert(site) } }
            return found
        }
    }

    /// The first answer is enough. It never goes on to another site.
    private final class Still: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest
        ) async -> URLRequest? { nil }
    }

    // MARK: Addresses

    private static func connects(_ address: String, _ port: String) -> Bool {
        var hints = addrinfo()
        hints.ai_flags = AI_NUMERICHOST
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(address, port, &hints, &list) == 0, let place = list?.pointee else { return false }
        defer { freeaddrinfo(list) }
        let handle = socket(place.ai_family, SOCK_STREAM, 0)
        guard handle >= 0 else { return false }
        defer { close(handle) }
        _ = fcntl(handle, F_SETFL, O_NONBLOCK)
        if connect(handle, place.ai_addr, place.ai_addrlen) == 0 { return true }
        guard errno == EINPROGRESS else { return false }
        var wait = pollfd(fd: handle, events: Int16(POLLOUT), revents: 0)
        guard poll(&wait, 1, 1500) == 1 else { return false }
        var problem: Int32 = 0
        var size = socklen_t(MemoryLayout<Int32>.size)
        return getsockopt(handle, SOL_SOCKET, SO_ERROR, &problem, &size) == 0 && problem == 0
    }

    /// Another one each time the Mac starts.
    private static func session() -> String {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 1 else { return "" }
        var text = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &text, &size, nil, 0) == 0 else { return "" }
        return String(decoding: text.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

/// For the tests, on copies of the files. It never asks the network of the Mac.
struct BlockFileProbe: BlockProbing {
    /// Invented facts, to see the screens a test machine cannot reach.
    var facts: String?
    var invented: Bool { facts.map(FileManager.default.fileExists(atPath:)) ?? false }

    func places(_ sites: [String]) async -> [String] { [] }
    func flows() async -> [Flow] { [] }
    func facts(_ list: BlockList, _ plan: BlockPlan) async -> BlockFacts {
        if let facts, let data = FileManager.default.contents(atPath: facts), let known = try? JSONDecoder().decode(BlockFacts.self, from: data) {
            return known
        }
        var facts = BlockFacts()
        facts.named = plan.named().intersection(list.sites)
        facts.routed = Set(list.sites)
        facts.covered = Set(list.sites)
        return facts
    }
}
