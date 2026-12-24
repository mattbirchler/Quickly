import AppKit
import Observation
import QuicklyKit
import SwiftUI

extension ThemeColor {
    nonisolated var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
    var color: Color { Color(nsColor: nsColor) }

    init?(_ color: Color) {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        func byte(_ value: CGFloat) -> UInt32 { UInt32((min(1, max(0, value)) * 255).rounded()) }
        self.init(byte(rgb.redComponent) << 16 | byte(rgb.greenComponent) << 8 | byte(rgb.blueComponent))
    }
}

extension QuicklyTheme.Corners {
    var radius: CGFloat {
        switch self {
        case .crisp: 8
        case .soft: 22
        case .round: 29
        }
    }
}

extension QuicklyTheme.Typeface {
    func face(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        if self == .instrument { return .instrument(ofSize: size, weight: weight) }
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        let design: NSFontDescriptor.SystemDesign = switch self {
        case .instrument, .system: .default
        case .rounded: .rounded
        case .serif: .serif
        case .mono: .monospaced
        }
        guard self != .system, let descriptor = base.fontDescriptor.withDesign(design) else { return base }
        return NSFont(descriptor: descriptor, size: size) ?? base
    }
}

/// Cache the AppKit colors and fonts for both appearances. Nothing on the
/// typing path needs to parse a document or calculate contrast.
struct ThemeStyle {
    let background, text, muted, accent, selection: NSColor
    let queryFont, titleFont, matchFont: NSFont
    let radius: CGFloat

    private let lightFinish, darkFinish: LauncherFinish?

    func finish(for appearance: NSAppearance) -> LauncherFinish? {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? darkFinish : lightFinish
    }

    init(_ theme: QuicklyTheme) {
        lightFinish = LauncherFinish(theme.light, dark: false)
        darkFinish = LauncherFinish(theme.dark, dark: true)
        let light = theme.light.resolved(dark: false)
        let dark = theme.dark.resolved(dark: true)
        func pair(_ a: ThemeColor, _ b: ThemeColor) -> NSColor {
            NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? b.nsColor : a.nsColor
            }
        }
        background = pair(light.background, dark.background)
        text = pair(light.text, dark.text)
        muted = pair(light.muted, dark.muted)
        accent = pair(light.accent, dark.accent)
        selection = pair(light.selection, dark.selection)
        radius = theme.corners.radius
        queryFont = theme.font.face(size: 23)
        titleFont = theme.font.face(size: 15)
        matchFont = theme.font.face(size: 15, weight: .semibold)
    }
}

@Observable final class ThemeStore {
    static let shared = ThemeStore()
    private static let key = "quicklyThemes.v1"
    private(set) var library: ThemeLibrary
    private(set) var style: ThemeStyle
    var onApply: (() -> Void)?

    private init() {
        let saved = UserDefaults.standard.data(forKey: Self.key)
        var library = saved.flatMap { try? JSONDecoder().decode(ThemeLibrary.self, from: $0) } ?? ThemeLibrary()
        library.updateBuiltInTypeface()
        self.library = library
        style = ThemeStyle(library.active)
    }

    func apply(_ theme: QuicklyTheme) {
        library.apply(theme)
        style = ThemeStyle(library.active)
        save()
        onApply?()
        Usage.record(.themeApplied)
    }

    func remove(_ theme: QuicklyTheme) {
        library.remove(theme)
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(library) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

/// The draft belongs to the editor, never to the active appearance. Only
/// Apply changes the library or the colors used by the rest of Quickly.
@Observable final class ThemeEditor {
    let store = ThemeStore.shared
    var draft = ThemeStore.shared.library.active
    var prompt = ""
    var failure: String?
    var openID: UUID?
    private var task: Task<Void, Never>?
    var designing: Bool { task != nil }

    func open(_ request: String) {
        openID = UUID()
        guard !request.isEmpty else { return }
        prompt = request
        design()
    }

    func choose(_ theme: QuicklyTheme) {
        cancel()
        draft = theme
        prompt = ""
        failure = nil
    }

    func apply() {
        AppearanceSweep.around(SettingsWindowController.window) { store.apply(draft) }
        choose(store.library.active)
    }

    func cancel() {
        task?.cancel()
        task = nil
    }

    func design() {
        let description = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !description.isEmpty else { return }
        cancel()
        failure = nil
        if let known = store.library.named(description) {
            return choose(known)
        }
        let base = draft
        task = Task {
            defer { if !Task.isCancelled { task = nil } }
            do {
                let path = try await ClaudeService.shared.locate().get()
                try Task.checkCancellation()
                let cli = ClaudeCLI(executable: path, workingDirectory: AppDelegate.supportFolder.appendingPathComponent("claude"))
                let request = try ThemeRequest.request(description, base: base)
                let reply = try await cli.run(request).get()
                try Task.checkCancellation()
                draft = try ThemeRequest.decode(reply)
                prompt = ""
            } catch {
                guard !Task.isCancelled else { return }
                if let issue = error as? ClaudeFailure {
                    failure = issue.title + ". " + issue.message.firstLine
                } else {
                    failure = error.localizedDescription
                }
            }
        }
    }
}
