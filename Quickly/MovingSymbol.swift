import SwiftUI

/// An SF Symbol that answers the selection: the lid lifts off the trash, the
/// arrow leaves its box, a pin leans in.
///
/// The rules come from Workbench's icons. Moves are small, say what the
/// action does, and hold until the selection moves on. Nothing loops.
struct MovingSymbol: View {
    let name: String
    let isSelected: Bool
    @Environment(\.accessibilityReduceMotion) private var isStill

    var body: some View {
        let motion = SymbolMotion.table[name] ?? SymbolMotion.standard
        if isStill {
            Image(systemName: name)
        } else {
            ZStack {
                ForEach(motion.indices, id: \.self) { index in
                    let piece = motion[index]
                    let pose = isSelected ? piece.pose : .init()
                    Image(systemName: name)
                        .mask { piece.part.shape.fill(style: FillStyle(eoFill: true)) }
                        .modifier(Posed(pose: pose, anchor: piece.anchor))
                }
            }
            .animation(.spring(duration: 0.32, bounce: 0.3), value: isSelected)
            // One image to VoiceOver, however many pieces draw it.
            .accessibilityRepresentation { Image(systemName: name) }
        }
    }

    /// Offsets are fractions of the symbol's height, so a move looks the
    /// same at every size.
    private struct Posed: ViewModifier {
        let pose: SymbolMotion.Pose
        let anchor: UnitPoint

        func body(content: Content) -> some View {
            content
                .scaleEffect(x: pose.scaleX, y: pose.scaleY, anchor: anchor)
                .rotationEffect(.degrees(pose.degrees), anchor: anchor)
                .visualEffect { [pose] view, proxy in view.offset(x: pose.x * proxy.size.height, y: pose.y * proxy.size.height) }
        }
    }
}

/// What the pieces of one symbol do.
struct SymbolMotion {
    struct Pose: Equatable, Sendable {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var degrees = 0.0
        var scaleX: CGFloat = 1
        var scaleY: CGFloat = 1
    }

    /// A symbol comes in one piece, so a part of it is the whole thing seen
    /// through a window. That works where the parts don't overlap.
    enum Part: Sendable {
        case all
        case inside(CGRect)
        case outside(CGRect)

        var shape: Window { Window(part: self) }
    }

    struct Window: Shape {
        let part: Part

        nonisolated func path(in rect: CGRect) -> Path {
            func scaled(_ unit: CGRect) -> CGRect {
                CGRect(x: rect.minX + unit.minX * rect.width, y: rect.minY + unit.minY * rect.height,
                       width: unit.width * rect.width, height: unit.height * rect.height)
            }
            // Some symbols draw a little past their bounds.
            let everything = rect.insetBy(dx: -4, dy: -4)
            var path = Path()
            switch part {
            case .all: path.addRect(everything)
            case .inside(let unit): path.addRect(scaled(unit))
            case .outside(let unit):
                path.addRect(everything)
                path.addRect(scaled(unit))
            }
            return path
        }
    }

    var part = Part.all
    var pose: Pose
    var anchor = UnitPoint.center

    /// For a symbol with nothing of its own to say: it swells a touch.
    static let standard = [SymbolMotion(pose: Pose(scaleX: 1.1, scaleY: 1.1))]

    private static func whole(_ pose: Pose, anchor: UnitPoint = .center) -> [SymbolMotion] { [SymbolMotion(pose: pose, anchor: anchor)] }

    /// The arrow in a box, without the box.
    private static let boxed = CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6)
    /// The lid and handle of the trash can. A margin takes in the edges.
    private static let lid = CGRect(x: -0.2, y: -0.2, width: 1.4, height: 0.47)

    static let table: [String: [SymbolMotion]] = [
        "trash": [SymbolMotion(part: .outside(lid), pose: Pose()),
                  SymbolMotion(part: .inside(lid), pose: Pose(y: -0.06, degrees: 12), anchor: UnitPoint(x: 0.9, y: 0.2))],
        "arrow.up.right.square": [SymbolMotion(part: .outside(boxed), pose: Pose()),
                                  SymbolMotion(part: .inside(boxed), pose: Pose(x: 0.08, y: -0.08))],
        "doc.on.doc": whole(Pose(x: 0.04, y: -0.06, degrees: 4)),
        "doc.on.clipboard": whole(Pose(x: 0.04, y: -0.06, degrees: 4)),
        "plus.square.on.square": whole(Pose(x: 0.04, y: -0.06)),
        "square.and.arrow.up": whole(Pose(y: -0.1)),
        "square.and.pencil": whole(Pose(x: 0.02, y: -0.04, degrees: -8), anchor: .bottomLeading),
        "folder": whole(Pose(y: -0.08)),
        "link": whole(Pose(degrees: -14)),
        "pin": whole(Pose(degrees: 18), anchor: .bottom),
        "pin.slash": whole(Pose(degrees: -18), anchor: .bottom),
        "play": whole(Pose(x: 0.1)),
        "plus": whole(Pose(degrees: 90)),
        "xmark": whole(Pose(degrees: 90)),
        "clock": whole(Pose(degrees: 30)),
        "gearshape": whole(Pose(degrees: 60)),
        "globe": whole(Pose(degrees: 18)),
        "arrow.clockwise": whole(Pose(degrees: 50)),
        "arrow.turn.down.left": whole(Pose(x: -0.1)),
        "delete.left": whole(Pose(x: -0.1)),
        "arrow.left.arrow.right": whole(Pose(scaleX: 1.16, scaleY: 1)),
        "slider.horizontal.3": whole(Pose(scaleX: 1.12, scaleY: 1)),
        "chart.bar": whole(Pose(scaleX: 1, scaleY: 1.14), anchor: .bottom),
        "magnifyingglass": whole(Pose(x: -0.05, y: -0.05, degrees: -10)),
        "hand.raised": whole(Pose(degrees: 14), anchor: .bottom),
        "face.smiling": whole(Pose(degrees: 14)),
        "power": whole(Pose(degrees: 20)),
        "bolt": whole(Pose(degrees: 10, scaleX: 1.06, scaleY: 1.06)),
    ]
}
