import AppKit

// AppKit lifecycle rather than the SwiftUI App lifecycle: it gives direct
// control over the status item, the non-activating floating panel, and the
// single window, all of which SwiftUI scenes make awkward.
let application = NSApplication.shared
let appDelegate = AppDelegate()

application.delegate = appDelegate
// A menu bar app. It joins the Dock only while its window is open, which
// MainWindowController looks after.
application.setActivationPolicy(.accessory)
application.run()
