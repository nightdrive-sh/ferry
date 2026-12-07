import FerryKit
import FerryServer
import Foundation
import os

/// Sends for the Share extension (Share › Ferry, `macos/FerryShare/`): listens on the App Group's port while the app
/// runs and sends through MenuModel, so the popover shows the send as one of its own, and a computer that sleeps gets
/// it from the outbox as a dropped file would.
@MainActor
final class ShareService {
    private var port: MacSharePort?
    private let log = Logger(subsystem: "fi.feature.ferry.mac", category: "share")

    init(model: MenuModel) {
        guard let folder = MacShare.folder else {
            log.error("no App Group container: the Share extension can't reach Ferry")
            return
        }
        MacShareDesk.sweep(folder)
        let desk = MacShareDesk(folder: folder, devices: {
            await model.shareDevices()
        }, busy: { model.isSending }, send: { send, progress in
            await Self.send(send, model: model, progress: progress)
        })
        port = MacSharePort { request in
            // The port's run loop source is on the main run loop
            MainActor.assumeIsolated { desk.answer(request) }
        }
        if port == nil { log.error("another Ferry answers the Share extension (\(MacShare.portName, privacy: .public))") }
    }

    /// The texts first, then the files in one send; the first failure ends it
    private static func send(_ send: MacShare.Send, model: MenuModel,
                             progress: @escaping @MainActor (Double) -> Void) async -> MacShare.State {
        guard let device = await model.server?.devices().first(where: { $0.id == send.device }) else {
            return .failed("That device isn't on Ferry's list any more.")
        }
        var outgoing = send.texts.map { Outgoing.text($0, clip: false) }
        if !send.files.isEmpty { outgoing.append(.files(send.files.map { URL(filePath: $0) })) }
        var end = MacShare.State.failed("Nothing to send")
        for what in outgoing {
            switch await model.send(what, to: device, progress: progress) {
            case .sent(let to): end = .sent(to)
            case .waiting(let to): end = .waiting(to)
            case .failed(let why): return .failed(why)
            case .idle, .sending, .nothing: break
            }
        }
        return end
    }
}

extension MenuModel {
    /// The device list as the Share extension shows it
    func shareDevices() async -> [MacShare.Device] {
        guard let server, startError == nil else { return [] }
        return await server.devices().map {
            MacShare.Device(id: $0.id, name: $0.name, kind: MacShare.Device.Kind(rawValue: $0.kind.rawValue) ?? .computer,
                            online: $0.online)
        }
    }
}
