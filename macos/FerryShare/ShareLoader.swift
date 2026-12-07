import AppKit
import FerryKit
import UniformTypeIdentifiers

/// What the sharing app put in the share, as `Shared`: Finder's files, Safari's page, selected text, an image some
/// apps hand over only as a picture. iOS's ShareLoader with AppKit's types; files are taken as files, never as Data.
enum ShareLoader {
    static func load(_ items: [NSExtensionItem]) async -> [Shared] {
        var shared: [Shared] = []
        for item in items {
            let providers = item.attachments ?? []
            for provider in providers {
                if let s = await load(provider) { shared.append(s) }
            }
            // Some apps hand selected text over as the item's own text, with nothing attached
            if providers.isEmpty, let text = item.attributedContentText?.string, !text.isEmpty { shared.append(.text(text)) }
        }
        return shared
    }

    private static func load(_ p: NSItemProvider) async -> Shared? {
        if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier), let url = await url(p, .fileURL) {
            return .file(url)
        }
        if p.hasItemConformingToTypeIdentifier(UTType.url.identifier), let url = await url(p, .url) {
            return url.isFileURL ? .file(url) : .link(url)
        }
        // A photo, a video, a document: the first type that is a file's contents rather than text (rich text is
        // `public.text` too, and goes as the plain text beside it)
        if let type = p.registeredContentTypes.first(where: { $0.conforms(to: .data) && !$0.conforms(to: .text) }) {
            if let file = await fileCopy(p, type) { return .file(file) }
            if type.conforms(to: .image), let png = await imageAsPNG(p) { return .file(png) }
            return nil
        }
        if p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier), let text = await text(p) {
            return .text(text)
        }
        if let type = p.registeredContentTypes.first(where: { $0.conforms(to: .data) }), let file = await fileCopy(p, type) {
            return .file(file)
        }
        return nil
    }

    /// A URL comes as a URL from some apps and as its bytes or its string from others
    private static func url(_ p: NSItemProvider, _ type: UTType) async -> URL? {
        switch try? await p.loadItem(forTypeIdentifier: type.identifier) {
        case let url as URL: url
        case let data as Data: URL(dataRepresentation: data, relativeTo: nil)
        case let string as String: URL(string: string)
        default: nil
        }
    }

    private static func text(_ p: NSItemProvider) async -> String? {
        switch try? await p.loadItem(forTypeIdentifier: UTType.plainText.identifier) {
        case let string as String: string
        case let attributed as NSAttributedString: attributed.string
        case let data as Data: String(data: data, encoding: .utf8)
        default: nil
        }
    }

    /// The provider's file is removed when its callback returns: a copy, in a temp folder of its own, outlives it.
    private static func fileCopy(_ p: NSItemProvider, _ type: UTType) async -> URL? {
        await withCheckedContinuation { c in
            _ = p.loadFileRepresentation(for: type, openInPlace: false) { url, _, _ in
                guard let url else { return c.resume(returning: nil) }
                c.resume(returning: try? copy(url, named: url.lastPathComponent))
            }
        }
    }

    /// An image handed over only as a picture (a screenshot's thumbnail, Markup), written out as PNG
    private static func imageAsPNG(_ p: NSItemProvider) async -> URL? {
        let image: NSImage? = switch try? await p.loadItem(forTypeIdentifier: UTType.image.identifier) {
        case let image as NSImage: image
        case let data as Data: NSImage(data: data)
        case let url as URL: NSImage(contentsOf: url)
        default: nil
        }
        guard let tiff = image?.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        else { return nil }
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let file = folder.appending(path: "image.png")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try png.write(to: file)
            return file
        } catch {
            return nil
        }
    }

    private static func copy(_ file: URL, named name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let dest = folder.appending(path: name)
        try FileManager.default.copyItem(at: file, to: dest)
        return dest
    }
}
