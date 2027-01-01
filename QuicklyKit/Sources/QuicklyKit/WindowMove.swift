import CoreGraphics
import Foundation

/// Places for the front window to go. The sums are here, in screen
/// coordinates with y going down, the way Accessibility gives them.
public enum WindowMove: String, CaseIterable, Sendable {
    case leftHalf = "left", rightHalf = "right", topHalf = "top", bottomHalf = "bottom"
    case maximize, center
    case nextDisplay = "next-display"
    // Added later. The raw values are saved with shortcuts, so new ones go at the end.
    case leftThird = "left-third", centerThird = "center-third", rightThird = "right-third"
    case leftTwoThirds = "left-two-thirds", rightTwoThirds = "right-two-thirds"
    case topLeft = "top-left", topRight = "top-right", bottomLeft = "bottom-left", bottomRight = "bottom-right"
    case previousDisplay = "previous-display"
    case fullScreen = "full-screen", minimize
    /// Back to where the window was before Quickly first moved it.
    case restore

    public var title: String {
        switch self {
        case .leftHalf: "Window to Left Half"
        case .rightHalf: "Window to Right Half"
        case .topHalf: "Window to Top Half"
        case .bottomHalf: "Window to Bottom Half"
        case .maximize: "Maximize Window"
        case .center: "Center Window"
        case .nextDisplay: "Window to Next Display"
        case .leftThird: "Window to Left Third"
        case .centerThird: "Window to Center Third"
        case .rightThird: "Window to Right Third"
        case .leftTwoThirds: "Window to Left Two Thirds"
        case .rightTwoThirds: "Window to Right Two Thirds"
        case .topLeft: "Window to Top Left"
        case .topRight: "Window to Top Right"
        case .bottomLeft: "Window to Bottom Left"
        case .bottomRight: "Window to Bottom Right"
        case .previousDisplay: "Window to Previous Display"
        case .fullScreen: "Full Screen On or Off"
        case .minimize: "Minimize Window"
        case .restore: "Restore Window"
        }
    }

    var symbol: String {
        switch self {
        case .leftHalf: "rectangle.lefthalf.filled"
        case .rightHalf: "rectangle.righthalf.filled"
        case .topHalf: "rectangle.tophalf.filled"
        case .bottomHalf: "rectangle.bottomhalf.filled"
        case .maximize: "rectangle.fill"
        case .center: "rectangle.center.inset.filled"
        case .nextDisplay, .previousDisplay: "display.2"
        case .leftThird: "rectangle.leadingthird.inset.filled"
        case .centerThird: "rectangle.center.inset.filled"
        case .rightThird: "rectangle.trailingthird.inset.filled"
        case .leftTwoThirds: "rectangle.leadinghalf.inset.filled"
        case .rightTwoThirds: "rectangle.trailinghalf.inset.filled"
        case .topLeft: "rectangle.inset.topleft.filled"
        case .topRight: "rectangle.inset.topright.filled"
        case .bottomLeft: "rectangle.inset.bottomleft.filled"
        case .bottomRight: "rectangle.inset.bottomright.filled"
        case .fullScreen: "arrow.up.left.and.arrow.down.right"
        case .minimize: "minus.rectangle"
        case .restore: "arrow.uturn.backward"
        }
    }

    var phrases: [String] {
        switch self {
        case .leftHalf: Self.half("left")
        case .rightHalf: Self.half("right")
        case .topHalf: Self.half("top")
        case .bottomHalf: Self.half("bottom")
        case .maximize: ["maximize", "maximize window", "maximise", "maximise window", "fill screen"]
        case .center: ["center window", "centre window"]
        case .nextDisplay: ["next display", "next screen", "next monitor", "other display", "other screen", "other monitor",
                            "move window to next display", "move window to other display", "move window to other screen"]
        case .previousDisplay: ["previous display", "previous screen", "previous monitor", "move window to previous display"]
        case .leftThird: Self.part("left third", also: ["first third"])
        case .centerThird: Self.part("center third", also: ["middle third", "centre third"])
        case .rightThird: Self.part("right third", also: ["last third"])
        case .leftTwoThirds: Self.part("left two thirds", also: ["left 2/3", "first two thirds"])
        case .rightTwoThirds: Self.part("right two thirds", also: ["right 2/3", "last two thirds"])
        case .topLeft: Self.part("top left", also: ["top left quarter", "top left corner"])
        case .topRight: Self.part("top right", also: ["top right quarter", "top right corner"])
        case .bottomLeft: Self.part("bottom left", also: ["bottom left quarter", "bottom left corner"])
        case .bottomRight: Self.part("bottom right", also: ["bottom right quarter", "bottom right corner"])
        case .fullScreen: ["full screen", "fullscreen", "toggle full screen", "enter full screen", "exit full screen", "leave full screen"]
        case .minimize: ["minimize", "minimize window", "minimise", "minimise window"]
        case .restore: ["restore window", "restore", "put window back", "undo window move", "window back", "original size"]
        }
    }

    private static func half(_ side: String) -> [String] {
        ["\(side) half", "window \(side)", "window \(side) half", "move window \(side)", "move window to \(side)", "move window to \(side) half"]
    }

    private static func part(_ place: String, also: [String] = []) -> [String] {
        [place, "window \(place)", "window to \(place)", "move window \(place)", "move window to \(place)"] + also
    }

    /// Full screen and minimize change the window's state, not its frame.
    public var changesState: Bool { self == .fullScreen || self == .minimize }

    /// Where the window ends up.
    ///
    /// - Parameter screens: the usable part of each display, without the
    ///   menu bar and Dock.
    /// - Returns: nil when there's nowhere to go, such as one display.
    public func frame(for window: CGRect, screens: [CGRect]) -> CGRect? {
        guard let index = Self.screen(of: window, in: screens) else { return nil }
        let area = screens[index]
        let half = CGSize(width: (area.width / 2).rounded(.down), height: (area.height / 2).rounded(.down))
        switch self {
        case .leftHalf: return CGRect(x: area.minX, y: area.minY, width: half.width, height: area.height)
        case .rightHalf: return CGRect(x: area.minX + half.width, y: area.minY, width: area.width - half.width, height: area.height)
        case .topHalf: return CGRect(x: area.minX, y: area.minY, width: area.width, height: half.height)
        case .bottomHalf: return CGRect(x: area.minX, y: area.minY + half.height, width: area.width, height: area.height - half.height)
        case .maximize: return area
        case .center:
            let size = CGSize(width: min(window.width, area.width), height: min(window.height, area.height))
            return CGRect(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded(), width: size.width, height: size.height)
        case .leftThird, .centerThird, .rightThird, .leftTwoThirds, .rightTwoThirds:
            let third = (area.width / 3).rounded(.down)
            switch self {
            case .leftThird: return CGRect(x: area.minX, y: area.minY, width: third, height: area.height)
            case .centerThird: return CGRect(x: area.minX + third, y: area.minY, width: area.width - third * 2, height: area.height)
            case .rightThird: return CGRect(x: area.maxX - third, y: area.minY, width: third, height: area.height)
            case .leftTwoThirds: return CGRect(x: area.minX, y: area.minY, width: area.width - third, height: area.height)
            default: return CGRect(x: area.minX + third, y: area.minY, width: area.width - third, height: area.height)
            }
        case .topLeft: return CGRect(x: area.minX, y: area.minY, width: half.width, height: half.height)
        case .topRight: return CGRect(x: area.minX + half.width, y: area.minY, width: area.width - half.width, height: half.height)
        case .bottomLeft: return CGRect(x: area.minX, y: area.minY + half.height, width: half.width, height: area.height - half.height)
        case .bottomRight:
            return CGRect(x: area.minX + half.width, y: area.minY + half.height, width: area.width - half.width, height: area.height - half.height)
        case .fullScreen, .minimize, .restore: return nil
        case .nextDisplay, .previousDisplay:
            guard screens.count > 1 else { return nil }
            // The same share of the next display, so a left half stays a left half.
            let next = screens[(index + (self == .nextDisplay ? 1 : screens.count - 1)) % screens.count]
            let width = min(1, window.width / area.width), height = min(1, window.height / area.height)
            let x = min(max(0, (window.minX - area.minX) / area.width), 1 - width)
            let y = min(max(0, (window.minY - area.minY) / area.height), 1 - height)
            return CGRect(x: (next.minX + x * next.width).rounded(), y: (next.minY + y * next.height).rounded(),
                          width: (width * next.width).rounded(), height: (height * next.height).rounded())
        }
    }

    /// The display holding most of the window, or the nearest one.
    static func screen(of window: CGRect, in screens: [CGRect]) -> Int? {
        func overlap(_ screen: CGRect) -> CGFloat {
            let shared = screen.intersection(window)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        func distance(_ screen: CGRect) -> CGFloat { hypot(screen.midX - window.midX, screen.midY - window.midY) }
        return screens.indices.max {
            let a = overlap(screens[$0]), b = overlap(screens[$1])
            return a == b ? distance(screens[$0]) > distance(screens[$1]) : a < b
        }
    }
}
