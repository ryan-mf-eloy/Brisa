import BrisaCore
import Foundation
import Observation

/// Measures the internet with the tool that comes with macOS, which talks to servers of Apple. While it runs, the
/// speed on screen is what the network card really moves.
@MainActor @Observable final class SpeedTest {
    enum Phase { case start, down, up }
    static let key = "speedHistory"
    private(set) var running = false
    private(set) var phase = Phase.start
    /// Bits per second now, and the samples of the current phase.
    private(set) var now = 0.0
    private(set) var samples = [Double]()
    private(set) var history = [SpeedResult]()
    private(set) var problem: String?
    private var work: Task<Void, Never>?
    private let store: UserDefaults?

    init(store: UserDefaults? = .standard) {
        self.store = store
        if let data = store?.data(forKey: Self.key) {
            history = (try? JSONDecoder().decode([SpeedResult].self, from: data)) ?? []
        }
    }
    var last: SpeedResult? { history.first }

    /// - Parameter interface: the connection that carries the route, to follow it while the test runs.
    func start(_ interface: String?, tunnel: Bool) {
        guard !running else { return }
        running = true
        phase = .start
        problem = nil
        now = 0
        samples = []
        work = Task {
            let meter = Task { await follow(interface) }
            // One direction at a time, as most tests do, and with an end: a fast connection moves a lot of data.
            var answer = await Command.run("/usr/bin/networkQuality", ["-c", "-s", "-M", "20"])
            if SpeedResult(Data(answer.out.utf8)) == nil && !Task.isCancelled && !answer.error.isEmpty {
                // An older version of the tool does not know the limit of time.
                answer = await Command.run("/usr/bin/networkQuality", ["-c", "-s"])
            }
            meter.cancel()
            running = false
            guard !Task.isCancelled else { return }
            if var result = SpeedResult(Data(answer.out.utf8)) {
                result.tunnel = tunnel
                history = Array(([result] + history).prefix(12))
                store?.set(try? JSONEncoder().encode(history), forKey: Self.key)
            } else {
                problem = "The internet did not answer the test. Check the connection and try again."
            }
        }
    }

    func stop() {
        work?.cancel()
        running = false
    }

    private func follow(_ interface: String?) async {
        var old = NetworkProbe.counters()
        var time = ProcessInfo.processInfo.systemUptime
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(400))
            let new = NetworkProbe.counters()
            let moment = ProcessInfo.processInfo.systemUptime
            let id = interface ?? new.max { $0.value.received < $1.value.received }?.key ?? ""
            defer {
                old = new
                time = moment
            }
            guard let a = old[id], let b = new[id], b.received >= a.received, b.sent >= a.sent, moment > time else { continue }
            let down = Double(b.received - a.received) * 8 / (moment - time)
            let up = Double(b.sent - a.sent) * 8 / (moment - time)
            // The first direction is always the download.
            let next: Phase = phase == .up || (phase == .down && up > down * 1.5) ? .up : down > 500_000 ? .down : phase
            if next != phase {
                phase = next
                samples = []
                now = 0
            }
            let value = phase == .up ? up : down
            now = now == 0 ? value : now * 0.6 + value * 0.4
            samples = Array((samples + [now]).suffix(80))
        }
    }
}
