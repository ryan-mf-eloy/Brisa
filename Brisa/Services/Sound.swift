import AppKit

/// Sounds made for Brisa by `Tools/make_sounds.py`. Each one belongs to an action: air for what moves, bells for what is
/// marked or done, lower notes for what stops or needs attention.
enum Cue: String, CaseIterable {
    case mark, unmark, glide, stop, restore, notice
    case scanStart = "scan-start"
    case scanDone = "scan-done"
    case cleanStart = "clean-start"
    case cleanDone = "clean-done"
}

@MainActor
final class Soundboard {
    static let shared = Soundboard()
    static let setting = "sounds"
    private var sounds = [Cue: NSSound]()
    private var last = [Cue: ContinuousClock.Instant]()

    /// The switch of the app, and the one of macOS for the sounds of every interface.
    var enabled: Bool {
        let defaults = UserDefaults.standard
        let own = defaults.object(forKey: Self.setting) as? Bool ?? true
        let system = defaults.object(forKey: "com.apple.sound.uiaudio.enabled") as? Int ?? 1
        return own && system != 0
    }

    static func file(_ cue: Cue) -> URL? {
        Bundle.main.url(forResource: cue.rawValue, withExtension: "wav", subdirectory: "Sounds")
    }

    func play(_ cue: Cue) {
        guard enabled else { return }
        // Marking many items in a row should not become noise.
        let now = ContinuousClock.now
        if let before = last[cue], before.duration(to: now) < .milliseconds(60) { return }
        last[cue] = now
        if sounds[cue] == nil, let url = Self.file(cue) { sounds[cue] = NSSound(contentsOf: url, byReference: false) }
        guard let sound = sounds[cue] else { return }
        sound.stop()
        sound.volume = 0.6
        sound.play()
    }

    /// A light tap on trackpads that have one, together with the smallest sounds.
    func tap(_ cue: Cue) {
        play(cue)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
    }
}
