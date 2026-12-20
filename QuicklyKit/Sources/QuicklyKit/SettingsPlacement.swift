import Foundation

public enum SettingsPlacement {
    public static let contentSize = CGSize(width: 746, height: 510)

    /// AppKit's visible frame is already in global coordinates and excludes
    /// the menu bar and Dock. Center the entire window, including its title bar.
    public static func frame(in visible: CGRect, titleBarHeight: CGFloat) -> CGRect {
        let inset = min(16, visible.width / 4, visible.height / 4)
        let area = visible.insetBy(dx: inset, dy: inset)
        let width = min(contentSize.width, area.width)
        let height = min(contentSize.height + titleBarHeight, area.height)
        return CGRect(x: (area.midX - width / 2).rounded(), y: (area.midY - height / 2).rounded(),
                      width: width, height: height)
    }
}
