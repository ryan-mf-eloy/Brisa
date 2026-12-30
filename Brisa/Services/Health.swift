import BrisaCore
import Foundation
import Observation

/// How the parts that wear out are doing: the battery and the disks.
@MainActor @Observable final class Health {
    /// Short lines for the assistants, without serial numbers.
    var summary: [String] { [] }

    /// Called once, when the app opens.
    func start() {}
}
