import AppKit
import BrisaCore
import Observation

/// Tells the person what cannot wait, once, and keeps a list of it.
@MainActor @Observable final class Alerts {
    private(set) var notes = [AlertNote]()

    /// Called once, when the app opens.
    func start() {}

    /// The door for every other part of the app.
    func raise(_ kind: AlertKind, _ level: AlertLevel, _ title: String, _ text: String) {
        notes.insert(AlertNote(kind: kind, level: level, title: title, text: text), at: 0)
    }
}
