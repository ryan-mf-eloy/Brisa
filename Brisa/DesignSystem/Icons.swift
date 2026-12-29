import AppKit
import BrisaCore
import SwiftUI
import UniformTypeIdentifiers

/// Name and icon of an app, found by its identifier or by its place. Otherwise the identifier itself.
@MainActor struct AppInfo {
    let name: String
    let icon: NSImage?
    private static var known = [String: AppInfo]()

    static func find(_ identifier: String) -> AppInfo {
        if let info = known[identifier] { return info }
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier)
        let info = url.map { at($0.path) } ?? AppInfo(name: identifier, icon: nil)
        known[identifier] = info
        return info
    }

    static func at(_ path: String) -> AppInfo {
        if let info = known[path] { return info }
        let name = FileManager.default.displayName(atPath: path)
        let info = AppInfo(
            name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name,
            icon: NSWorkspace.shared.icon(forFile: path))
        known[path] = info
        return info
    }
}

struct AppIcon: View {
    let info: AppInfo
    let size: CGFloat
    var body: some View {
        if let icon = info.icon {
            Image(nsImage: icon).resizable().frame(width: size, height: size).accessibilityHidden(true)
        } else {
            TileIcon(symbol: "archivebox", size: size)
        }
    }
}

/// The icon the Finder shows, so that the person recognizes the item before reading its name.
struct ItemIcon: View {
    let item: Entry
    let size: CGFloat
    @MainActor private static var kinds = [String: NSImage]()

    var body: some View {
        Image(nsImage: Self.image(item)).resizable().interpolation(.high).frame(width: size, height: size)
            .opacity(item.canSelect ? 1 : 0.6).accessibilityHidden(true)
    }

    /// Apps and packages have an icon of their own. For the others the kind is enough, and the disk is left alone.
    @MainActor private static func image(_ item: Entry) -> NSImage {
        switch item.kind {
        case .application, .package: return AppInfo.at(item.path).icon ?? kind("")
        case .directory: return kind("/")
        case .file: return kind((item.path as NSString).pathExtension.lowercased())
        }
    }

    @MainActor private static func kind(_ name: String) -> NSImage {
        if let image = kinds[name] { return image }
        if kinds.count > 400 { kinds.removeAll() }
        let type: UTType = name == "/" ? .folder : UTType(filenameExtension: name) ?? .data
        let image = NSWorkspace.shared.icon(for: type)
        kinds[name] = image
        return image
    }
}

extension Tier {
    var color: Color {
        switch self {
        case .recommended: Ink.mint
        case .check: Ink.gold
        case .high: Ink.coral
        case .protected: Ink.muted
        }
    }
    var symbol: String {
        switch self {
        case .recommended: "checkmark.circle.fill"
        case .check: "eye.fill"
        case .high: "exclamationmark.triangle.fill"
        case .protected: "lock.fill"
        }
    }
    /// Why the items are in this group, in a few words.
    var reason: String {
        switch self {
        case .recommended: "Apps create these again"
        case .check: "Look before they go"
        case .high: "Your apps and files"
        case .protected: "Your Mac needs these"
        }
    }
}

extension BrisaCore.Category {
    var title: String {
        switch self {
        case .all: "Everything"
        case .cache: "App caches"
        case .empty: "Empty items"
        case .old: "Old files"
        case .large: "Large files"
        case .installer: "Installers"
        case .apps: "Apps"
        }
    }
    var symbol: String {
        switch self {
        case .all: "square.grid.2x2"
        case .cache: "archivebox"
        case .empty: "folder"
        case .old: "clock"
        case .large: "externaldrive"
        case .installer: "shippingbox"
        case .apps: "app.dashed"
        }
    }
}

extension Entry {
    /// With its own icon beside it, an app needs no extension.
    var title: String { kind == .application ? (name as NSString).deletingPathExtension : name }
}

/// The mark of each company, so that the person recognizes it before reading. They belong to their owners.
struct AssistantLogo: View {
    let assistant: Assistant
    var size: CGFloat = 36
    var body: some View {
        let (name, color): (String, Color) =
            switch assistant {
            case .claude: ("LogoClaude", Color(hex: 0xD97757))
            case .chatgpt: ("LogoOpenAI", Ink.text)
            case .gemini: ("LogoGemini", Color(hex: 0x7C9BFF))
            }
        Image(name).resizable().scaledToFit().foregroundStyle(color).frame(width: size * 0.56, height: size * 0.56)
            .frame(width: size, height: size)
            .background(Ink.track, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The advice as a small label. The word is always there: color is never the only sign.
struct TierBadge: View {
    let tier: Tier
    var body: some View {
        Label(tier.label, systemImage: tier.symbol).font(Face.text(12, .medium)).foregroundStyle(tier.color)
            .lineLimit(1).fixedSize()
    }
}
