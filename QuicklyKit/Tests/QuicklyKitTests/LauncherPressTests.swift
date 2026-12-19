import Testing
import QuicklyKit

@Suite struct LauncherPressTests {
    @Test func tapsOpenAndCloseWithoutDictating() {
        var gesture = LauncherPress()
        #expect(gesture.press(isOpen: false) == .open)
        #expect(gesture.release() == .none)
        #expect(gesture.hold() == .none)
        #expect(gesture.press(isOpen: true) == .none)
        #expect(gesture.release() == .close)
    }

    @Test(arguments: [true, false]) func holdsStartAndFinishOnce(isOpen: Bool) {
        var gesture = LauncherPress()
        _ = gesture.press(isOpen: isOpen)
        #expect(gesture.hold() == .start)
        #expect(gesture.press(isOpen: true) == .none)
        #expect(gesture.hold() == .none)
        #expect(gesture.release() == .finish)
        #expect(gesture.release() == .none)
    }

    @Test(arguments: [true, false]) func cancellationBeforeOrAfterThreshold(after: Bool) {
        var gesture = LauncherPress()
        _ = gesture.press(isOpen: true)
        if after { _ = gesture.hold() }
        gesture.cancel()
        #expect(gesture.hold() == .none)
        #expect(gesture.release() == .none)
        #expect(gesture.press(isOpen: false) == .open)
    }
}
