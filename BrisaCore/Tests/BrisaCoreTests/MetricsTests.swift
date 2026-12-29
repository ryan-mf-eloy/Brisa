import BrisaCore
import XCTest

final class MetricsTests: XCTestCase {
    func testFirstSampleAndRollback() {
        let a = Ticks(user: 100, system: 100, nice: 0, idle: 100)
        let b = Ticks(user: 120, system: 110, nice: 0, idle: 170)
        XCTAssertNil(a.percent(since: nil))
        XCTAssertNil(a.percent(since: b))
        XCTAssertNil(a.percent(since: a))
        XCTAssertEqual(b.percent(since: a), 30)
    }
    func testMemoryAndMulticore() {
        XCTAssertEqual(
            Metrics.memory(anonymous: 100, purgeable: 10, wired: 10, compressed: 10, page: 4096, total: 999999),
            450560)
        XCTAssertNil(Metrics.memory(anonymous: 0, purgeable: 0, wired: 0, compressed: 0, page: 0, total: 1))
        XCTAssertEqual(Metrics.processCPU(seconds: 5, previous: 1, elapsed: 2), 200)
        XCTAssertNil(Metrics.processCPU(seconds: 1, previous: 5, elapsed: 2))
    }
    func testNetwork() {
        XCTAssertEqual(RouteState.available.guidance(expensive: true, constrained: true, dns: false).count, 3)
        XCTAssertEqual(RouteState.offline.guidance(expensive: true, constrained: true, dns: false).count, 1)
    }
}
