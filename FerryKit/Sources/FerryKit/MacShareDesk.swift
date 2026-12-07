import Foundation

/// The app's side of the Share extension (MacShare): answers each ask at once, from the devices it has and the sends
/// it started, and does the slow part (asking the server, sending) in tasks the next ask hears the end of.
@MainActor
public final class MacShareDesk {
    public typealias Sender = @MainActor (_ send: MacShare.Send, _ progress: @escaping @MainActor (Double) -> Void) async
        -> MacShare.State

    /// The devices are asked again when an ask finds them older than this (the extension asks about twice a second)
    static let fresh: TimeInterval = 2
    /// A copy left by a share that never went (the extension closed on a failure, the app quit mid-send)
    static let leftOver: TimeInterval = 86_400

    private let folder: URL
    private let loadDevices: @MainActor () async -> [MacShare.Device]
    private let busy: @MainActor () -> Bool
    private let sender: Sender

    private var devices: [MacShare.Device]?
    private var loadedAt: Date?
    private var loading = false
    private var states: [String: MacShare.State] = [:]

    /// `folder` is the share folder: only files in it are sent, so whatever can reach the port can't have Ferry send
    /// a file it couldn't read itself (Ferry may read Downloads or Desktop where another app may not)
    public init(folder: URL, devices: @escaping @MainActor () async -> [MacShare.Device],
                busy: @escaping @MainActor () -> Bool, send: @escaping Sender) {
        self.folder = folder.standardizedFileURL.resolvingSymlinksInPath()
        loadDevices = devices
        self.busy = busy
        sender = send
    }

    public func answer(_ request: MacShare.Request) -> MacShare.Reply {
        loadIfStale()
        var state: MacShare.State?
        if let send = request.send {
            state = start(send)
        } else if let id = request.follow {
            state = states[id]
        }
        return MacShare.Reply(devices: devices, state: state, busy: busy())
    }

    private func loadIfStale() {
        guard !loading, (loadedAt.map { Date().timeIntervalSince($0) >= Self.fresh } ?? true) else { return }
        loading = true
        Task {
            devices = await loadDevices()
            loadedAt = Date()
            loading = false
        }
    }

    private func start(_ send: MacShare.Send) -> MacShare.State {
        if let known = states[send.id] { return known }   // the same ask again, after a timeout
        guard send.files.allSatisfy(isShared) else { return .failed("Ferry sends only what was shared with it") }
        guard !busy() else { return .failed("Ferry is sending something else. Try again once it's done.") }
        states[send.id] = .sending(nil)
        Task {
            let end = await sender(send) { fraction in
                // A report that comes in after the end changes nothing
                if case .sending = self.states[send.id] { self.states[send.id] = .sending(fraction) }
            }
            states[send.id] = end
            switch end {
            case .sent, .waiting: removeCopies(send.files)   // the box and the outbox keep their own
            case .failed, .sending: break                    // kept for Try Again
            }
        }
        return .sending(nil)
    }

    private func isShared(_ path: String) -> Bool {
        let url = URL(filePath: path).standardizedFileURL.resolvingSymlinksInPath()
        return url.path.hasPrefix(folder.path + "/")
    }

    /// Each copy is in a folder of its own (ShareContent.payloads), which goes with it
    private func removeCopies(_ paths: [String]) {
        for path in paths where isShared(path) {
            let dir = URL(filePath: path).deletingLastPathComponent()
            try? FileManager.default.removeItem(at: dir.standardizedFileURL == folder ? URL(filePath: path) : dir)
        }
    }

    /// What earlier shares left behind, at launch
    public static func sweep(_ folder: URL) {
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for item in items {
            let modified = (try? item.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, Date().timeIntervalSince(modified) > leftOver { try? fm.removeItem(at: item) }
        }
    }

    /// For the tests: lets the tasks started so far run to where they wait
    func settled() async {
        for _ in 0..<20 { await Task.yield() }
    }
}
