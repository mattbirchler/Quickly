import Foundation
import Testing
import QuicklyKit

@Suite struct SettingsPlacementTests {
    @Test func centersTheWholeWindowOnTheUsableScreen() {
        // Left Dock and top menu bar on a 1512-point wide laptop display.
        let visible = CGRect(x: 89, y: 0, width: 1423, height: 948)
        let frame = SettingsPlacement.frame(in: visible, titleBarHeight: 32)
        #expect(frame.size == CGSize(width: 746, height: 542))
        #expect(abs(frame.midX - visible.midX) <= 0.5)
        #expect(abs(frame.midY - visible.midY) <= 0.5)
        #expect(visible.contains(frame))
    }

    @Test func fitsSmallAndOffsetDisplays() {
        for visible in [
            CGRect(x: -1920, y: 75, width: 1920, height: 940),
            CGRect(x: 0, y: -600, width: 1024, height: 480),
            CGRect(x: 1512, y: -250, width: 640, height: 440),
            CGRect(x: 0, y: 66, width: 560, height: 740)
        ] {
            let frame = SettingsPlacement.frame(in: visible, titleBarHeight: 28)
            #expect(visible.insetBy(dx: 16, dy: 16).contains(frame))
            #expect(abs(frame.midX - visible.midX) <= 0.5)
            #expect(abs(frame.midY - visible.midY) <= 0.5)
        }
    }
}
