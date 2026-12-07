import AppKit
import FerryServer
import os

/// Settings › Show in Dock: a way to Ferry that doesn't depend on the menu bar, where the front app's menus and the
/// notch often push its icon out of sight. Off by default, and then the app is the menu bar icon alone (LSUIElement
/// stays YES in the build settings; this changes the activation policy at run time). On, the icon in the Dock opens
/// Ferry's window (FerryWindow), files dropped on it wait there for a device to be picked, and its menu sends the
/// clipboard to the computer chosen. The badge counts what arrived unseen, as the menu bar icon's dot does.
@MainActor
final class DockIcon: NSObject {
    static let key = "showInDock"

    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    /// The one the app delegate made, for Settings' toggle
    private static weak var current: DockIcon?
    private let model: MenuModel
    /// The badge shows a checkmark for a moment after a send from the menu
    private var flashing = false
    private let log = Logger(subsystem: "fi.feature.ferry.mac", category: "dock")

    init(model: MenuModel) {
        self.model = model
        super.init()
        Self.current = self
        Self.apply(Self.isOn)
        follow()
    }

    /// Turns the Dock icon on or off now, as Settings' toggle does
    static func set(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: key)
        apply(on)
        // A badge set while the app had no Dock icon isn't on the new one
        current?.update()
    }

    private static func apply(_ on: Bool) {
        let policy: NSApplication.ActivationPolicy = on ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        // Whichever window is in front (Settings, when its toggle is used) stays there: becoming an accessory app
        // deactivates it, which would leave Settings behind the app the user came from
        let key = NSApp.keyWindow
        NSApp.setActivationPolicy(policy)
        if NSApp.isActive || key != nil {
            NSApp.activate()
            key?.makeKeyAndOrderFront(nil)
        }
    }

    // MARK: The Dock menu

    /// A section of the computers and phones; choosing one sends the clipboard there, as the popover's Send Clipboard
    /// does to the device picked. nil with the setting off (only an Open With can bring the app to the Dock then).
    func menu() -> NSMenu? {
        guard Self.isOn else { return nil }
        // The list is the model's last; the online dots are asked for now, for the next time the menu opens
        Task { await model.refresh() }
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(.sectionHeader(title: String(localized: "Send Clipboard To")))
        if model.devices.isEmpty {
            let none = NSMenuItem(title: String(localized: "No devices yet"), action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        for device in model.devicesOnlineFirst {
            let item = NSMenuItem(title: device.name, action: #selector(sendClipboard(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = device.id
            item.image = NSImage(systemSymbolName: device.kind.symbol, accessibilityDescription: nil)
            // As the popover's device list: a computer has to answer now, a phone takes it when it wakes
            item.isEnabled = (device.kind != .computer || device.online) && !model.isSending
            menu.addItem(item)
        }
        return menu
    }

    @objc private func sendClipboard(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String, let device = model.devices.first(where: { $0.id == id }) else { return }
        Task {
            let state = await model.sendClipboard(to: device)
            log.notice("dock menu send to \(device.name, privacy: .public): \(String(describing: state), privacy: .public)")
            switch state {
            case .sent, .waiting:
                flash()
            default:
                // Why not (Try Again), or that the clipboard had nothing to send: the window says it
                FerryWindow.show(model: model)
            }
        }
    }

    #if DEBUG
    func choose(_ name: String) {
        guard let menu = menu() else { return log.notice("dock menu: off") }
        for item in menu.items {
            log.notice("dock menu: \(item.title, privacy: .public) enabled: \(item.isEnabled)")
        }
        guard let index = menu.items.firstIndex(where: { $0.title == name && $0.action != nil }) else { return }
        menu.performActionForItem(at: index)
    }
    #endif

    // MARK: The badge

    private func flash() {
        flashing = true
        NSApp.dockTile.badgeLabel = "✓"
        Task {
            try? await Task.sleep(for: .seconds(2))
            flashing = false
            update()
        }
    }

    /// The badge follows the model's count of what arrived unseen
    private func follow() {
        withObservationTracking {
            update()
        } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
    }

    private func update() {
        let unseen = model.unseen
        guard !flashing else { return }
        NSApp.dockTile.badgeLabel = unseen > 0 ? "\(unseen)" : nil
    }
}
