import Foundation

/// What Brisa may do with a running process. macOS has the last word, and Brisa asks for less than it could.
public enum StopKind: Sendable, Equatable {
    /// A normal request, as in the menu of the app. The app can save or ask.
    case quit
    /// A request to end, for programs without windows.
    case stop
    case protected(String)

    public var allowed: Bool {
        if case .protected = self { return false }
        return true
    }
}

public enum ProcessPolicy {
    /// Programs that draw the desktop or keep the session alive. Ending one would close windows or log the person out.
    static let essential: Set<String> = [
        "launchd", "loginwindow", "WindowServer", "Finder", "Dock", "SystemUIServer", "ControlCenter",
        "Control Center", "NotificationCenter", "Notification Center", "WindowManager", "Spotlight", "cfprefsd",
        "distnoted", "UserEventAgent", "secd", "trustd", "tccd", "lsd", "pboard", "coreaudiod", "talagent",
        "universalaccessd", "sharedfilelistd", "pbs",
    ]
    private static let system = ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/"]

    /// - Parameters:
    ///   - app: it has a place in the Dock, so it can be asked to quit like any other app.
    ///   - mine: it is Brisa itself.
    public static func decide(
        name: String, path: String, uid: UInt32, me: UInt32, app: Bool, mine: Bool = false
    ) -> StopKind {
        if mine { return .protected("This is Brisa.") }
        guard uid == me else { return .protected("Runs for macOS or another user.") }
        guard path.hasPrefix("/") else { return .protected("macOS does not say where it is.") }
        let file = (path as NSString).lastPathComponent
        guard !essential.contains(name), !essential.contains(file), !path.contains("/CoreServices/") else {
            return .protected("The desktop needs it.")
        }
        if app { return .quit }
        guard !system.contains(where: path.hasPrefix) else { return .protected("Part of macOS.") }
        return .stop
    }

    /// The app that contains this program: a helper lives inside the app that opened it.
    public static func owner(_ path: String) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard let index = parts.firstIndex(where: { $0.hasSuffix(".app") }) else { return nil }
        return parts[...index].joined(separator: "/")
    }
}
