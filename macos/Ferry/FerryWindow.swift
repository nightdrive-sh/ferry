import AppKit
import SwiftUI

/// The popover's view in a window of its own, for the Dock icon (DockIcon): a click on it, or files dropped on it, open
/// this, since the menu bar icon may be hidden and a popover can only hang from a visible one. One window, made once.
/// The model has one open view at a time: this window or the popover, each closing the other as it opens.
@MainActor
enum FerryWindow {
    private static var window: NSWindow?
    private static let watcher = Watcher()

    static var isVisible: Bool { window?.isVisible ?? false }

    static func show(model: MenuModel) {
        model.closePopover()
        if window == nil {
            let host = NSHostingController(rootView: MenuView(model: model))
            // The window follows the view's size, as the popover does, so the list grows and shrinks it
            host.sizingOptions = .preferredContentSize
            let w = NSWindow(contentViewController: host)
            w.title = "Ferry"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.center()
            // Where its user last left it
            w.setFrameAutosaveName("Ferry")
            watcher.model = model
            w.delegate = watcher
            window = w
        }
        let wasOpen = isVisible
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        if !wasOpen { model.opened() }
    }

    static func close() {
        guard isVisible else { return }
        window?.close()
    }

    #if DEBUG
    /// The window, title bar and all, as AppKit draws it into a bitmap
    static func snapshot(to file: URL) {
        guard let frame = window?.contentView?.superview,
              let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { return }
        frame.cacheDisplay(in: frame.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: file)
    }
    #endif

    private final class Watcher: NSObject, NSWindowDelegate {
        weak var model: MenuModel?

        /// Files left waiting go with the window: closing it is how a drop is taken back
        func windowWillClose(_ notification: Notification) {
            MainActor.assumeIsolated {
                model?.filesWaiting = []
                model?.closed()
            }
        }
    }
}
