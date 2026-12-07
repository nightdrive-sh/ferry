import AppKit
import CoreText
import FerryKit
import SwiftUI

/// Share › Ferry: ShareSheet over the sharing app at once, while the share loads behind it. The app sends
/// (MacShare); this only shows the devices and how the send goes.
final class ShareViewController: NSViewController {
    private var model: MacShareModel?
    private var running: Task<Void, Never>?

    override func loadView() {
        // A Mac bundle has no UIAppFonts: JetBrains Mono is registered for the process, as the app does
        let fonts = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
        CTFontManagerRegisterFontURLs(fonts as CFArray, .process, true, nil)

        let box = SendableItems(extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? [])
        let model = MacShareModel.toApp { await Self.payloads(box.items) }
        self.model = model
        let sheet = ShareSheet(model: model, close: { [weak self] in self?.finish() }, openFerry: Self.openFerry)
        let host = NSHostingView(rootView: sheet)
        host.frame = NSRect(origin: .zero, size: ShareSheet.size)
        view = host
        preferredContentSize = ShareSheet.size
        running = Task { await model.run() }
    }

    /// The share's texts as they are and its files copied into the App Group's share folder, where the app sends
    /// them from
    private nonisolated static func payloads(_ items: [NSExtensionItem]) async -> [SendPayload] {
        let found = await ShareLoader.load(items)
        let folder = MacShare.folder ?? FileManager.default.temporaryDirectory.appending(path: MacShare.folderName)
        let payloads = ShareContent.payloads(found, copyingInto: folder)
        // The loader's own copies in tmp: the share folder's are what is sent
        let tmp = FileManager.default.temporaryDirectory.standardizedFileURL.path()
        for case .file(let url) in found where url.standardizedFileURL.path().hasPrefix(tmp) {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
        return payloads
    }

    /// Closing during a send leaves it to the app, which goes on with it and says how it went in the popover
    private func finish() {
        running?.cancel()
        guard let model else { return }
        model.discard()
        switch model.phase {
        case .sent, .waiting, .sending:
            extensionContext?.completeRequest(returningItems: nil)
        default:
            extensionContext?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
        }
    }

    /// The app this extension is in: Ferry.app/Contents/PlugIns/FerryShare.appex
    private static func openFerry() {
        let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }
}

/// The share's items, handed to the loader: NSExtensionItem isn't Sendable, but only the loader reads them.
private struct SendableItems: @unchecked Sendable {
    let items: [NSExtensionItem]
    init(_ items: [NSExtensionItem]) { self.items = items }
}
