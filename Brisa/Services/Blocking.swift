import BrisaCore
import Foundation
import Observation

/// The list of blocked sites and addresses, as it is now and as the person wants it. Nothing changes until it is
/// applied, with the password of the administrator.
@MainActor @Observable final class Blocker {
    private let plan: BlockPlan
    private(set) var current = BlockList()
    private(set) var wanted = BlockList()
    private(set) var busy = false
    private(set) var problem: String?
    /// Filled by another screen, for the person to confirm.
    var draft = ""

    init(plan: BlockPlan = .system) {
        self.plan = plan
        refresh()
    }
    var changed: Bool { current != wanted }
    /// How many entries go in or out.
    var changes: Int {
        Set(entries(current)).symmetricDifference(entries(wanted)).count
    }
    private func entries(_ list: BlockList) -> [String] { list.sites + list.addresses }

    func refresh() {
        let clean = !changed
        current = plan.current()
        if clean { wanted = current }
    }

    func add(_ text: String, needed: [String]) -> Bool {
        do {
            try wanted.add(text, needed: needed)
            problem = nil
            return true
        } catch {
            problem = (error as? BlockList.Problem)?.text
            return false
        }
    }
    func remove(_ entry: String) {
        wanted.remove(entry)
        problem = nil
    }
    func revert() {
        wanted = current
        problem = nil
    }

    func apply() async {
        guard changed && !busy else { return }
        busy = true
        problem = nil
        let script = plan.script(wanted)
        let failure: Problem?
        if plan.live {
            failure = await Administrator.run(script, reason: "Brisa needs your password to change what this Mac blocks.")
        } else {
            // Copies of the files, for the tests.
            let answer = await Command.run("/bin/sh", ["-c", script])
            failure = answer.status == 0 ? nil : Problem(answer.error)
        }
        current = plan.current()
        busy = false
        problem = failure?.text ?? (changed ? "Part of the list was not applied. Try again." : nil)
    }
}
