import CSQLite
import Foundation

#if canImport(CoreGraphics)
    import CoreGraphics
#endif

/// Where the guide stays over System Settings. Everything is in the coordinates of the screen list of macOS, with the
/// origin at the top left of the first screen.
public struct GuidePlace: Equatable, Sendable {
    /// The part of the window on the right of the sidebar. Its width does not change when the window is resized.
    public static let pane: CGFloat = 500
    public static let card = CGSize(width: 400, height: 136)

    /// The card with the app to drag.
    public let card: CGRect
    /// The clear layer above everything, where the drawing goes from the card to the list.
    public let layer: CGRect
    /// The row inside the list.
    public let row: CGRect

    /// The row is drawn `line` points under the top of the window. The text before each list has its own height.
    /// The card goes below the window when there is room, so that nothing is covered. Inside it, at the bottom, when there is not.
    public init(window: CGRect, screen: CGRect, line: CGFloat) {
        let width = min(Self.pane, window.width)
        let middle = window.maxX - width / 2
        let below = window.maxY + 14
        let fits = below + Self.card.height <= screen.maxY
        let inside = min(window.maxY, screen.maxY) - Self.card.height - 14
        let top = fits ? below : inside
        let last = screen.maxX - Self.card.width - 8
        let left = min(max(middle - Self.card.width / 2, screen.minX + 8), last)
        card = CGRect(origin: CGPoint(x: left, y: top), size: Self.card).integral
        let line = min(window.minY + line, top - 40)
        row = CGRect(x: window.maxX - width + 22, y: line - 22, width: width - 44, height: 44).integral
        layer = row.union(card).insetBy(dx: -30, dy: -30)
    }
}

/// Whether a permission counts for this copy of Brisa, from what macOS answers and from what this copy already does.
public enum Grant: Sendable, Equatable {
    case on, off, ask
    /// Allowed while Brisa was open. macOS gives it from the next time it opens.
    case later
    /// Allowed, but for another build of Brisa. macOS keeps the signature together with the answer, and the list goes on
    /// showing it turned on.
    case old
    /// The person put Brisa in the list. macOS confirms some permissions only to apps with full access to the disk.
    case added

    public enum Answer: Sendable { case given, refused, unknown }

    /// - `answer`: of macOS now, and nil when it does not say.
    /// - `first`: the same, when this copy opened.
    /// - `works`: what the permission allows was tried, when that asks nothing.
    /// - `last`: the signature of the last build that had it, and `mine`, the one of this copy.
    public static func read(answer: Answer?, first: Answer?, works: Bool? = nil, last: Data? = nil, mine: Data? = nil) -> Grant? {
        if works == true { return .on }
        // Once allowed from the beginning, macOS knows better than a file that did not open.
        if answer == .given { return first == .given ? .on : .later }
        if let last, let mine, last != mine { return .old }
        switch answer {
        case .refused: return .off
        case .unknown: return .ask
        default: return works == false ? .off : nil
        }
    }

    /// Whether macOS already said yes to this copy, even if it has to open again.
    public var given: Bool { self == .on || self == .later }
}

/// What the register of permissions of macOS says about one app. It opens only for apps with full access to the disk.
public enum Register {
    public struct Entry: Equatable, Sendable {
        public let allowed: Bool
        /// The signature that the app had when the person allowed it.
        public let signature: Data?
    }

    /// Nil when the app is not in the list, and an error when the register cannot be read.
    public static func entry(_ service: String, app: String, at path: String) throws -> Entry? {
        var connection: OpaquePointer?
        defer { sqlite3_close(connection) }
        guard sqlite3_open_v2(path, &connection, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { throw InventoryError.unavailable }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let question = "SELECT auth_value, csreq FROM access WHERE service = ?1 AND client = ?2 AND client_type = 0"
        guard sqlite3_prepare_v2(connection, question, -1, &statement, nil) == SQLITE_OK else { throw InventoryError.unavailable }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, service, -1, copy)
        sqlite3_bind_text(statement, 2, app, -1, copy)
        switch sqlite3_step(statement) {
        case SQLITE_DONE: return nil
        case SQLITE_ROW:
            let bytes = sqlite3_column_blob(statement, 1)
            let count = Int(sqlite3_column_bytes(statement, 1))
            return Entry(
                allowed: sqlite3_column_int(statement, 0) == 2,
                signature: bytes.map { Data(bytes: $0, count: count) })
        default: throw InventoryError.unavailable
        }
    }
}
