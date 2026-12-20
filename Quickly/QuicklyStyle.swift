import AppKit
import SwiftUI

enum Appearance: String, CaseIterable {
    case system = "System", light = "Light", dark = "Dark"
    static let key = "quicklyAppearance"

    func apply() {
        NSApp.appearance = switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

enum QuicklyStyle {
    private static var style: ThemeStyle { ThemeStore.shared.style }
    static var launcherRadius: CGFloat { ThemeStore.shared.library.active.corners == .soft ? 28 : style.radius }
    static var surface: NSColor { style.background }
    static var text: NSColor { style.text }
    static var muted: NSColor { style.muted }
    static var highlight: NSColor { style.accent }
    static var selected: NSColor { style.selection }
    static var canvas: Color { Color(nsColor: surface) }
    static var ink: Color { Color(nsColor: text) }
    static var secondary: Color { Color(nsColor: muted) }
    static var line: Color { ink.opacity(0.11) }
    static var subtle: Color { ink.opacity(0.045) }
    static var accent: Color { Color(nsColor: highlight) }
    static var selection: Color { Color(nsColor: selected) }

    /// The two paths from AppIcon.icon at menu bar scale, with a small
    /// knockout separating the pointer from the ring in monochrome.
    static func mark(size: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.scaleBy(x: rect.width / 750, y: rect.height / 750)
            context.translateBy(x: -148, y: -148)
            context.setFillColor(NSColor.black.cgColor)
            context.addEllipse(in: CGRect(x: 159, y: 159, width: 630, height: 630))
            context.addEllipse(in: CGRect(x: 305, y: 305, width: 338, height: 338))
            context.fillPath(using: .evenOdd)
            let pointer = CGMutablePath()
            pointer.move(to: CGPoint(x: 417, y: 476))
            pointer.addCurve(to: CGPoint(x: 476, y: 417), control1: CGPoint(x: 395, y: 421), control2: CGPoint(x: 421, y: 395))
            pointer.addLine(to: CGPoint(x: 850, y: 567))
            pointer.addCurve(to: CGPoint(x: 846, y: 648), control1: CGPoint(x: 902, y: 588), control2: CGPoint(x: 899, y: 634))
            pointer.addLine(to: CGPoint(x: 752, y: 674))
            pointer.addQuadCurve(to: CGPoint(x: 674, y: 752), control: CGPoint(x: 691, y: 691))
            pointer.addLine(to: CGPoint(x: 648, y: 846))
            pointer.addCurve(to: CGPoint(x: 567, y: 850), control1: CGPoint(x: 634, y: 899), control2: CGPoint(x: 588, y: 902))
            pointer.closeSubpath()
            context.addPath(pointer)
            context.setBlendMode(.clear)
            context.setLineWidth(94)
            context.strokePath()
            context.setBlendMode(.normal)
            context.addPath(pointer)
            context.fillPath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Quickly"
        return image
    }
}

struct ActionStyle: ButtonStyle {
    enum Kind { case primary, secondary, quiet, row }
    var kind: Kind = .secondary
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false

    func makeBody(configuration: Configuration) -> some View {
        let primary = kind == .primary
        let ink = primary ? QuicklyStyle.canvas : QuicklyStyle.ink
        let fill: Color = primary ? QuicklyStyle.accent : Color.primary.opacity(kind == .secondary ? 0.065 : 0)
        let shape = RoundedRectangle(cornerRadius: kind == .row ? 9 : 7)
        configuration.label
            .font(.instrument(size: 12, weight: configuration.role == .destructive ? .bold : .medium))
            .foregroundStyle(ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(fill, in: shape)
            .background(QuicklyStyle.ink.opacity(configuration.isPressed ? 0.085 : hover ? 0.05 : 0), in: shape)
            .overlay(shape.strokeBorder(configuration.role == .destructive ? QuicklyStyle.secondary : QuicklyStyle.line.opacity(kind == .secondary ? 1 : 0)))
            .contentShape(shape)
            .opacity(!enabled ? 0.42 : primary && (hover || configuration.isPressed) ? 0.93 : 1)
            .onHover { hover = $0 }
    }
}

struct ChoiceBar<Value: Hashable>: View {
    @Binding var selection: Value
    let items: [(String, Value)]
    @FocusState private var focused: Value?
    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.1) { title, value in
                Button(title) { selection = value }
                    .buttonStyle(ActionStyle(kind: selection == value ? .primary : .quiet))
                    .focused($focused, equals: value)
                    .accessibilityAddTraits(selection == value ? .isSelected : [])
            }
        }
        .padding(3)
        .background(QuicklyStyle.subtle, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(QuicklyStyle.line))
        .fixedSize()
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { key in
            guard let index = items.firstIndex(where: { $0.1 == focused }) else { return .ignored }
            let target = index + (key.key == .rightArrow ? 1 : -1)
            guard items.indices.contains(target) else { return .ignored }
            focused = items[target].1
            selection = items[target].1
            return .handled
        }
    }
}

struct SwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                configuration.label.font(.instrument(size: 13))
                Capsule().fill(configuration.isOn ? QuicklyStyle.accent : QuicklyStyle.ink.opacity(0.22))
                    .frame(width: 31, height: 18)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(configuration.isOn ? QuicklyStyle.canvas : .white)
                            .padding(3)
                    }
            }
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch) }
    }
}

struct PageHeading: View {
    let symbol: String
    let title: String
    let subtitle: String
    var artwork: VeilArt?
    var body: some View {
        HStack(alignment: .top, spacing: 13) {
            Group {
                if let artwork {
                    Image(nsImage: artwork.image(size: 44))
                } else {
                    Image(systemName: symbol).font(.instrument(size: 20, weight: .medium))
                        .foregroundStyle(QuicklyStyle.accent)
                        .frame(width: 44, height: 44)
                        .background {
                            LinearGradient(colors: [QuicklyStyle.ink.opacity(0.12), QuicklyStyle.ink.opacity(0.025)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                                .clipShape(.rect(cornerRadius: 14))
                        }
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(QuicklyStyle.line))
                }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.instrument(size: 22, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text(subtitle).font(.instrument(size: 13)).foregroundStyle(QuicklyStyle.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    func plate(radius: CGFloat = 8) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        return background(QuicklyStyle.subtle, in: shape).overlay(shape.strokeBorder(QuicklyStyle.line))
    }

    func groupPanel() -> some View {
        frame(maxWidth: .infinity, alignment: .leading).padding(14).plate(radius: 12)
    }

    func inputStyle() -> some View {
        textFieldStyle(.plain).padding(.horizontal, 9).padding(.vertical, 7).plate()
    }

    func quicklyWindow() -> some View {
        font(.instrument(size: 13))
            .buttonStyle(ActionStyle())
            .toggleStyle(SwitchStyle())
            .foregroundStyle(QuicklyStyle.ink)
            .tint(QuicklyStyle.accent)
            .background(QuicklyStyle.canvas.ignoresSafeArea())
    }
}

/// Keep every child control individually reachable by VoiceOver. SwiftUI's
/// LabeledContent combines segmented choices into a single static label.
struct SettingRow<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 9) {
            Text(title)
            Spacer(minLength: 2)
            content
        }
        .accessibilityElement(children: .contain)
    }
}
