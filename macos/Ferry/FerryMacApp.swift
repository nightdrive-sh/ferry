import AppKit
import SwiftUI

/// Ferry for Mac: the server runs while the app does, and the menu bar icon's popover shows what arrived and sends.
@main
struct FerryMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // The popover and the Settings window are AppKit's, made by the delegate; an App needs a scene all the same.
        // Not a Settings scene: that would put a ⌘, item in the app's menu, opening an empty window.
        MenuBarExtra("Ferry", isInserted: .constant(false)) { EmptyView() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = MenuModel()
    private var status: StatusItem?
    private var share: ShareService?
    private var dock: DockIcon?
    /// Files the app was opened with come before applicationDidFinishLaunching, which sets up what shows them
    private var launched = false
    private var openedWith: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        Fonts.register()
        Notifications.shared.setUp()
        Notifications.shared.copyItem.withLock { $0 = { [model] id in await model.copy(id: id) } }
        LoginItem.ensureDefault()
        Updates.shared.start()
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "appearance") {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        #endif
        status = StatusItem(model: model)
        share = ShareService(model: model)
        dock = DockIcon(model: model)
        // A send started in Ferry's window (the + button's open panel) shows how it went there, not in the popover
        model.showPopover = { [weak self, model] in
            if FerryWindow.isVisible { FerryWindow.show(model: model) } else { self?.status?.show() }
        }
        // Opened from the Dock or Finder rather than at login: a Dock app shows its window. Not when it was opened
        // with files, whose window application(_:open:) opens.
        let launch = NSAppleEventManager.shared().currentAppleEvent
        if DockIcon.isOn, launch?.eventID == kAEOpenApplication,
           launch?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue != keyAELaunchedAsLogInItem {
            FerryWindow.show(model: model)
        }
        launched = true
        if !openedWith.isEmpty { application(NSApp, open: openedWith) }
        // Tailscale may have changed while the Mac slept, nothing else asks while the popover is closed; and the phones
        // hear the Mac is back, so a send waiting for it goes
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) {
            [model] _ in Task { @MainActor in await model.woke() }
        }
        Task {
            await model.start()
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "openPopover") {
                try? await Task.sleep(for: .seconds(1))
                status?.show()
            }
            if UserDefaults.standard.bool(forKey: "openSettings") { SettingsWindow.show(model: model) }
            if UserDefaults.standard.bool(forKey: "openWindow") { FerryWindow.show(model: model) }
            // `-dockMenu NAME` builds the Dock menu, logs it and chooses NAME in it, as a click in the Dock would
            if let name = UserDefaults.standard.string(forKey: "dockMenu") { dock?.choose(name) }
            // `-snapshot FILE` draws Ferry's popover, when `-openPopover` opened it, or its window into a PNG, for a
            // picture without Screen Recording
            if let file = UserDefaults.standard.string(forKey: "snapshot") {
                try? await Task.sleep(for: .seconds(2))
                if status?.snapshot(to: URL(filePath: file)) != true { FerryWindow.snapshot(to: URL(filePath: file)) }
            }
            #endif
        }
    }

    // MARK: The Dock icon (DockIcon)

    /// A click on the Dock icon opens Ferry's window. With the setting off this is Finder opening Ferry again, which
    /// did nothing before and still doesn't.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if DockIcon.isOn { FerryWindow.show(model: model) }
        return false
    }

    /// Files dropped on the Dock icon (Info.plist's CFBundleDocumentTypes lets the Dock take them): they wait in the
    /// window for a device to be picked
    func application(_ application: NSApplication, open urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return }
        guard launched else { openedWith = files; return }
        FerryWindow.show(model: model)
        model.filesWaiting = files
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        dock?.menu()
    }
}
