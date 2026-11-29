import AppKit
import os

/// The colour space of the screen showing the window, read by the render thread. Written on the main
/// actor when the screen changes; guarded by a lock because the render thread reads it.
enum DisplayColor {
    private static let lock = OSAllocatedUnfairLock<CGColorSpace>(initialState: CGColorSpace(name: CGColorSpace.displayP3)!)

    static var space: CGColorSpace { lock.withLock { $0 } }

    @MainActor static func update() {
        let screen = NSApp.keyWindow?.screen ?? NSApp.mainWindow?.screen ?? NSScreen.main
        guard let cs = screen?.colorSpace?.cgColorSpace else { return }
        lock.withLock { $0 = cs }
    }
}
