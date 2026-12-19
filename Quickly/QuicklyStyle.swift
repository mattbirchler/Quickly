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
    // Clean Slate and Northern Lights with a shared green accent. Resolve at draw time
    // so existing windows change along with the system or the app override.
    private static func pair(_ light: Int, _ dark: Int) -> NSColor {
        NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(value >> 16) / 255,
                           green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        }
    }

    static let surface = pair(0xFFFFFF, 0x111522)
    static let text = pair(0x202227, 0xD8E0F0)
    static let muted = pair(0x505866, 0xB2BED4)
    static let highlight = pair(0x006446, 0x7CF0C0)
    static let selected = pair(0xD8F1E6, 0x1B3C38)
    static let recording = pair(0xA0152D, 0xFFA4B6)
    static let stringColor = Color(nsColor: pair(0x166C38, 0x7CE0A8))
    static let variableColor = Color(nsColor: pair(0x6835A9, 0xC8A6FF))
    static let canvas = Color(nsColor: surface)
    static let ink = Color(nsColor: text)
    static let secondary = Color(nsColor: muted)
    static let line = ink.opacity(0.11)
    static let subtle = ink.opacity(0.045)
    static let accent = Color(nsColor: highlight)
    static let selection = Color(nsColor: selected)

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
        let ink: Color = primary ? QuicklyStyle.canvas : configuration.role == .destructive ? Color(nsColor: QuicklyStyle.recording) : QuicklyStyle.ink
        let fill: Color = primary ? QuicklyStyle.accent : Color.primary.opacity(kind == .secondary ? 0.065 : 0)
        let shape = RoundedRectangle(cornerRadius: kind == .row ? 9 : 7)
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(fill, in: shape)
            .background(Color.primary.opacity(configuration.isPressed ? 0.13 : hover ? 0.065 : 0), in: shape)
            .overlay(shape.strokeBorder(QuicklyStyle.line.opacity(kind == .secondary ? 1 : 0)))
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
                configuration.label.font(.system(size: 13))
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
    var body: some View {
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: symbol).font(.system(size: 20, weight: .medium))
                .foregroundStyle(QuicklyStyle.accent)
                .frame(width: 44, height: 44)
                .plate(radius: 12)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 22, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text(subtitle).font(.system(size: 13)).foregroundStyle(QuicklyStyle.secondary)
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
        font(.system(size: 13))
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
