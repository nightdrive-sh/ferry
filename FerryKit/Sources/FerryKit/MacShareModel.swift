import Foundation
import Observation

/// The Mac Share extension's view of a share (MacShare): what is being sent, the app's devices, and how the send the
/// user picked goes. The app does the sending; this asks it about twice a second while the view is open.
@MainActor @Observable
public final class MacShareModel {
    public enum Phase: Equatable, Sendable {
        /// Before the app has answered once
        case connecting
        /// Ferry isn't running
        case noApp
        case ready
        /// The share had nothing Ferry can send
        case nothing
        case sending(Double?)
        case sent(String)
        case waiting(String)
        case failed(String)
    }

    public private(set) var phase = Phase.connecting
    /// Online first, the order within each the app's; nil until the app has asked the server
    public private(set) var devices: [MacShare.Device]?
    /// The share's files and texts, nil while they load
    public private(set) var payloads: [SendPayload]?
    /// The device of the last send, for Try Again
    public private(set) var picked: String?

    /// How often the app is asked while the view is open
    static let every: Duration = .milliseconds(400)

    @ObservationIgnored private let ask: @Sendable (MacShare.Request) async -> MacShare.Reply?
    @ObservationIgnored private let loadPayloads: @Sendable () async -> [SendPayload]
    @ObservationIgnored private var sendID: String?

    public init(ask: @escaping @Sendable (MacShare.Request) async -> MacShare.Reply?,
                load: @escaping @Sendable () async -> [SendPayload]) {
        self.ask = ask
        loadPayloads = load
    }

    /// The real app, over its port; the ask blocks its thread, so it runs off the main one
    public static func toApp(load: @escaping @Sendable () async -> [SendPayload]) -> MacShareModel {
        MacShareModel(ask: { request in
            #if os(macOS)
            await Task.detached { MacSharePort.ask(request) }.value
            #else
            nil
            #endif
        }, load: load)
    }

    /// Loads the share and asks the app until the view goes (the caller's task is cancelled): both at once, so the
    /// devices show while a big file is still being copied
    public func run() async {
        let loading = Task { await load() }
        defer { loading.cancel() }
        while !Task.isCancelled {
            await poll()
            try? await Task.sleep(for: Self.every)
        }
    }

    public func load() async {
        let found = await loadPayloads()
        payloads = found
        if found.isEmpty { phase = .nothing }
    }

    public var summary: String? {
        guard let payloads, !payloads.isEmpty else { return nil }
        return ShareContent.summary(payloads)
    }

    public var sendsFiles: Bool {
        payloads?.contains { if case .file = $0 { true } else { false } } ?? false
    }

    /// Whether a click on a device sends now
    public var canPick: Bool {
        guard payloads?.isEmpty == false else { return false }
        switch phase {
        case .ready, .failed: return true
        default: return false
        }
    }

    public func poll() async {
        let reply = await ask(MacShare.Request(follow: sendID))
        apply(reply)
    }

    public func pick(_ device: String) async {
        guard canPick, let payloads else { return }
        picked = device
        let id = UUID().uuidString
        sendID = id
        var texts: [String] = [], files: [String] = []
        for p in payloads {
            switch p {
            case .text(let t, _): texts.append(t)
            case .file(let url, _, _, _): files.append(url.path)
            }
        }
        phase = .sending(nil)
        apply(await ask(MacShare.Request(send: MacShare.Send(id: id, device: device, texts: texts, files: files))))
    }

    public func retry() async {
        guard let picked else { return }
        await pick(picked)
    }

    /// The view is closing: copies no send took are removed; one that is going, or went, is the app's to remove
    public func discard() {
        switch phase {
        case .sending, .sent, .waiting: return
        default: break
        }
        for case .file(let url, _, _, _) in payloads ?? [] {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
    }

    private func apply(_ reply: MacShare.Reply?) {
        guard let reply else {
            switch phase {
            case .connecting, .ready: phase = .noApp
            case .sending: phase = .failed("Ferry quit before it was sent.")
            default: break
            }
            return
        }
        if let list = reply.devices { devices = list.filter(\.online) + list.filter { !$0.online } }
        switch phase {
        case .connecting, .noApp: phase = .ready
        case .sending:
            // The app forgot the send: it was restarted in between
            phase = reply.state.map(Self.phase) ?? .failed("Ferry quit before it was sent.")
        default: break
        }
    }

    private static func phase(_ state: MacShare.State) -> Phase {
        switch state {
        case .sending(let p): .sending(p)
        case .sent(let to): .sent(to)
        case .waiting(let to): .waiting(to)
        case .failed(let why): .failed(why)
        }
    }
}
