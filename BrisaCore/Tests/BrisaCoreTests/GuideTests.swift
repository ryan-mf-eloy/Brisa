import CSQLite
import Foundation
import XCTest

@testable import BrisaCore

final class GuideTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 33, width: 1512, height: 900)

    func testCardStaysBelowTheWindowWhenThereIsRoom() {
        let window = CGRect(x: 300, y: 100, width: 715, height: 620)
        let place = GuidePlace(window: window, screen: screen, line: 184)
        XCTAssertGreaterThan(place.card.minY, window.maxY)
        XCTAssertLessThanOrEqual(place.card.maxY, screen.maxY)
        XCTAssertEqual(place.card.midX, window.maxX - 250, accuracy: 1)
        XCTAssertTrue(window.contains(place.row))
        XCTAssertGreaterThan(place.row.minX, window.maxX - 500, "The sidebar stays free")
        XCTAssertTrue(place.layer.contains(place.card) && place.layer.contains(place.row))
    }

    func testCardGoesInsideATallWindow() {
        let window = CGRect(x: 300, y: 40, width: 715, height: 880)
        let place = GuidePlace(window: window, screen: screen, line: 184)
        XCTAssertTrue(window.contains(place.card))
        XCTAssertLessThan(place.row.maxY, place.card.minY)
    }

    func testCardNeverLeavesTheScreen() {
        for window in [
            CGRect(x: 1200, y: 100, width: 715, height: 500), CGRect(x: -600, y: 100, width: 715, height: 500),
            CGRect(x: 300, y: 700, width: 715, height: 620), CGRect(x: 300, y: 33, width: 400, height: 300),
        ] {
            let place = GuidePlace(window: window, screen: screen, line: 184)
            XCTAssertTrue(screen.contains(place.card), "\(window) \(place.card)")
            XCTAssertLessThan(place.row.maxY, place.card.minY + 20, "\(window)")
        }
        // A second screen, above and on the left of the first.
        let second = CGRect(x: -1920, y: -1080, width: 1920, height: 1040)
        let place = GuidePlace(window: CGRect(x: -1500, y: -900, width: 715, height: 600), screen: second, line: 184)
        XCTAssertTrue(second.contains(place.card))
    }

    func testRegisterSaysWhatThePersonDecided() throws {
        let path = NSTemporaryDirectory() + "register-\(UUID().uuidString).db"
        defer { try? FileManager.default.removeItem(atPath: path) }
        var connection: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &connection), SQLITE_OK)
        let sql = """
            CREATE TABLE access (service TEXT, client TEXT, client_type INTEGER, auth_value INTEGER, csreq BLOB);
            INSERT INTO access VALUES ('Apps', 'org.example.on', 0, 2, x'FADE0C');
            INSERT INTO access VALUES ('Apps', 'org.example.off', 0, 0, NULL);
            INSERT INTO access VALUES ('Disk', 'org.example.other', 0, 2, NULL);
            """
        XCTAssertEqual(sqlite3_exec(connection, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(connection)
        let on = try Register.entry("Apps", app: "org.example.on", at: path)
        XCTAssertEqual(on, Register.Entry(allowed: true, signature: Data([0xFA, 0xDE, 0x0C])))
        XCTAssertEqual(try Register.entry("Apps", app: "org.example.off", at: path)?.allowed, false)
        XCTAssertNil(try Register.entry("Apps", app: "org.example.other", at: path))
        XCTAssertThrowsError(try Register.entry("Apps", app: "org.example.on", at: path + ".missing"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: path + ".missing"), "Reading creates nothing")
    }
}
