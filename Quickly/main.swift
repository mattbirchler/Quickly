import AppKit

// No SwiftUI app lifecycle: an AppKit entry point gets to "ready" sooner,
// and nothing here needs a scene.
let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
