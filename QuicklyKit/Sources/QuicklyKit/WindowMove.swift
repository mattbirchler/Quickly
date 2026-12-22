import CoreGraphics
import Foundation

/// Places for the front window to go. The sums are here, in screen
/// coordinates with y going down, the way Accessibility gives them.
public enum WindowMove: String, CaseIterable, Sendable {
    case leftHalf = "left", rightHalf = "right", topHalf = "top", bottomHalf = "bottom"
    case maximize, center
    case nextDisplay = "next-display"

    public var title: String {
        switch self {
        case .leftHalf: "Window to Left Half"
        case .rightHalf: "Window to Right Half"
        case .topHalf: "Window to Top Half"
        case .bottomHalf: "Window to Bottom Half"
        case .maximize: "Maximize Window"
        case .center: "Center Window"
        case .nextDisplay: "Window to Next Display"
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
        case .nextDisplay: "display.2"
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
        }
    }

    private static func half(_ side: String) -> [String] {
        ["\(side) half", "window \(side)", "window \(side) half", "move window \(side)", "move window to \(side)", "move window to \(side) half"]
    }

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
        case .nextDisplay:
            guard screens.count > 1 else { return nil }
            // The same share of the next display, so a left half stays a left half.
            let next = screens[(index + 1) % screens.count]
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
