import FerryKit
import Foundation

/// What the Mac sends: a text or files. clip: it is the clipboard, so another computer puts it on its own (an image's
/// too, bin/ferry's `clip=1`).
public enum Outgoing: Sendable {
    case text(String, clip: Bool)
    case files([URL], clip: Bool = false)
}

/// A computer running Ferry: the server on localhost, and what the app does with it (send, pick a device, publish).
public actor FerryServer {
    let config: ServerConfig
    let system: any FerrySystem
    let tailscale: any TailscaleCLI
    let outbound: any Outbound
    /// The secret path tailscale serve is pointed at: no other local user can reach the server
    nonisolated let key: LocalKey
    let clock: @Sendable () -> TimeInterval
    let tailnet: Tailnet
    let box: Box
    let pusher: Pusher
    let found: Found
    let forgotten: Forgotten
    /// Sends to a computer that was asleep or off, until it is back
    let outbox: Outbox
    /// The phones that have used Ferry here: the device list's (not `phones()`, the count of subscriptions)
    let usedBy: Phones
    /// Yields when Received changes (something lands, or is removed, cleared or pruned), for the menu bar icon's count
    public nonisolated let receivedChanged: AsyncStream<Void>
    private var http: HTTPServer?
    private var boundPort: UInt16?
    private var chores: [Task<Void, Never>] = []
    /// start() failed: the port is someone else's, so it must never go on the tailnet
    private var failedToStart = false
    /// What Tailscale said when it last refused to publish: it stands until publish(true) is asked again (Try Again)
    private var refused: PublishState?
    /// Started and not yet through its first look for the other computers: then it brings itself back if it is
    /// forgotten (docs/protocol.md › Forgetting a device)
    private var comingBack = false
    /// When a computer online but not taking its waiting sends was last tried, by its short name (FerryServer+Waiting)
    var missedAt: [String: TimeInterval] = [:]
    /// An "awake" push is being tried: a wake during launch's doesn't start a second
    var announcing = false

    public init(config: ServerConfig, system: any FerrySystem, tailscale: any TailscaleCLI,
                outbound: any Outbound = URLSessionOutbound(),
                clock: @escaping @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }) throws {
        self.config = config
        self.system = system
        self.tailscale = tailscale
        self.outbound = outbound
        key = try LocalKey.load(orCreateIn: config.state)
        self.clock = clock
        tailnet = Tailnet(cli: tailscale, clock: clock)
        let (receivedChanged, changed) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        self.receivedChanged = receivedChanged
        box = Box(state: config.state, keepDays: config.keepDays, clock: clock, changed: { changed.yield() })
        pusher = Pusher(state: config.state, key: try VAPIDKey.load(orCreateIn: config.state), config: config, outbound: outbound)
        found = Found(config: config, probe: { [config, outbound] host in await Found.probe(host: host, config: config, outbound: outbound) },
                      clock: clock)
        forgotten = Forgotten(state: config.state, clock: clock)
        outbox = Outbox(state: config.state, clock: clock)
        usedBy = Phones(state: config.state)
    }

    /// Listens on 127.0.0.1, prunes the box hourly and looks for the other computers now and then. Returns the port.
    public func start() async throws -> UInt16 {
        let api = FerryAPI(config: config, system: system, tailnet: tailnet, box: box, pusher: pusher, forgotten: forgotten, phones: usedBy,
                           clock: clock,
                           machines: { [weak self] in await self?.machines() ?? [] })
        let http = HTTPServer(port: config.port, key: key) { await api.handle($0) }
        let port: UInt16
        do {
            port = try await http.start()
        } catch {
            failedToStart = true
            throw error
        }
        failedToStart = false
        comingBack = true
        self.http = http
        boundPort = port
        let box = self.box
        let every = config.machinesEvery
        chores = [
            // Every minute: a code or a password leaves the disk within a minute of its 15 (a prune saves only when
            // something goes)
            Task { while !Task.isCancelled { await box.prune(); try? await Task.sleep(for: .seconds(60)) } },
            // A thread that died would leave the list as it was for good, so nothing here throws
            Task { [weak self] in
                while !Task.isCancelled {
                    _ = await self?.machines()
                    try? await Task.sleep(for: .seconds(every))
                }
            },
            // While anything waits, the sends whose computer is back go (FerryServer+Waiting)
            Task { [weak self] in
                while !Task.isCancelled {
                    await self?.deliverWaiting()
                    try? await Task.sleep(for: .seconds(Self.waitingEvery))
                }
            },
        ]
        return port
    }

    public func stop() async {
        for c in chores { c.cancel() }
        chores = []
        await http?.stop()
        http = nil
    }

    /// `https://<this Mac>.<tailnet>.ts.net/ferry/`, nil while Tailscale is off
    public func address() async -> URL? {
        await tailnet.baseURL(mount: config.mount, httpsPort: config.httpsPort)
    }

    private var port: UInt16 { boundPort ?? config.port }

    // MARK: Publishing

    /// Settings' Stop publishing, remembered across launches
    private var unpublished: URL { config.state.appending(path: "unpublished") }
    private var stopped: Bool { FileManager.default.fileExists(atPath: unpublished.path) }

    /// What is true now: published whenever tailscale serve has it, even if its user stopped it once
    public func publishState() async -> PublishState {
        let state = await served()
        guard state == .notPublished else { return state }
        if stopped { return .stopped }
        return refused ?? state
    }

    /// Whether tailscale serve publishes Ferry now, whatever its user chose
    func served() async -> PublishState {
        do {
            let status = try await tailscale.status()
            // Words instead of JSON: something else is wrong than Tailscale being off (then stdout is empty, or JSON
            // says so), and its user should see what
            if let problem = Publisher.notJSON(status) { return problem }
            guard TailnetView(statusJSON: status).running else { return .tailscaleOff }
            let serve = try await tailscale.serveStatus()
            return Publisher.serving(statusJSON: serve, target: key.target(port: port), httpsPort: config.httpsPort,
                                     mount: config.mount)
                ? .published : .notPublished
        } catch is TailscaleNotFound {
            return .tailscaleMissing
        } catch {
            return .tailscaleOff
        }
    }

    /// At launch: publishes unless its user stopped it
    public func publishIfWanted() async -> PublishState {
        if failedToStart { return .notPublished }
        // Stopped by its user, or refused by Tailscale: not asked again until its user says so
        return stopped || refused != nil ? await publishState() : await publish(true)
    }

    /// Publishes or stops, and remembers which, so a stop holds after the app starts again
    public func publish(_ on: Bool) async -> PublishState {
        if failedToStart { return .notPublished }
        refused = nil
        if on { try? FileManager.default.removeItem(at: unpublished) }
        let state = await served()
        // Anything else (missing, off, an answer that isn't JSON) stands in the way of serve too
        guard state == .published || state == .notPublished else { return state }
        if on, state == .published { return state }
        let (ok, output) = await tailscale.serve(on: on, target: key.target(port: port))
        guard ok else {
            let problem = Publisher.problem(output)
            if on { refused = problem }
            return problem
        }
        // Remembered only once it is really off, so "off" is never said of a Mac still reachable
        if !on {
            try? FileManager.default.createDirectory(at: config.state, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: unpublished.path, contents: nil)
        }
        return await publishState()
    }

    // MARK: The other computers and devices

    /// `api/machines`: this Mac first, then the owner's computers that answer as Ferry now and aren't forgotten
    /// (bin/ferry's `Ferry.machines()`). What it finds goes into machines.json for the device list, and what they
    /// forgot into this Mac's list (docs/protocol.md › Forgetting a device).
    public func machines() async -> [[String: JSONValue]] {
        let view = await tailnet.view(force: true)
        let answered = await found.get(online: view.onlineComputers)
        if !(await found.asked).isEmpty {
            let path = config.state.appending(path: "machines.json")
            let known = StateFile.load([KnownComputer].self, path) ?? []
            StateFile.save(Found.merge(known: known, found: answered, ids: view.ids, now: clock()), path)
            if await forgotten.learn(answered.flatMap(\.forgotten)) { await pusher.drop(devices: await forgotten.ids) }
        }
        await comeBack(me: view.me)
        let gone = await forgotten.ids
        let me: [String: JSONValue] = ["url": .string(await address()?.absoluteString ?? ""),
                                       "name": .string(await system.computerName()), "self": .bool(true)]
        return [me] + answered.filter { !gone.contains($0.id) }.map { ["url": .string($0.url), "name": .string($0.name)] }
    }

    private var known: [KnownComputer] {
        StateFile.load([KnownComputer].self, config.state.appending(path: "machines.json")) ?? []
    }

    /// Once per start, after the first look for the others (also when none answered), with what they forgot taken in:
    /// this computer's Ferry starting brings it back. A forget learnt later holds until the next start, so a computer
    /// that is only now and then on can be forgotten after use. me: its tailnet name, "" while Tailscale is off (then
    /// the next look does it).
    private func comeBack(me: String) async {
        guard comingBack, let own = me.split(separator: ".").first.map(String.init) else { return }
        comingBack = false
        if await forgotten.ids.contains(own) { await forgotten.decide(own, forget: false) }
    }

    public func devices() async -> [Device] {
        Devices.list(view: await tailnet.view(), known: known, phones: await usedBy.names, forgotten: await forgotten.ids)
    }

    /// Off every computer's and phone's lists (the others learn it from this Mac's api/ping), its subscriptions here
    /// gone with it
    public func forget(_ id: String) async {
        await forgotten.decide(id, forget: true)
        await pusher.drop(devices: await forgotten.ids)
    }

    /// How many push subscriptions phones made here: one more means a phone was added (bin/ferry's listing's `push`)
    public func phones() async -> Int {
        await pusher.subscriptions().count
    }

    /// The device sends go to: the one picked last, else a phone
    public func target() async -> Device? {
        let picked = (try? String(contentsOf: config.state.appending(path: "target"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Devices.target(await devices(), picked: picked)
    }

    public func pick(_ id: String) {
        try? FileManager.default.createDirectory(at: config.state, withIntermediateDirectories: true)
        try? Data((id + "\n").utf8).write(to: config.state.appending(path: "target"), options: .atomic)
    }

    // MARK: Sending

    /// Sends to one device: into the box for a phone, with a notification, or straight to another computer, where a
    /// send to one that is asleep or off waits until it is back (docs/protocol.md › Clients › Sends that wait).
    /// progress gets the fraction of the files' bytes sent to a computer; anything else reports only its end.
    public func send(_ what: Outgoing, to device: Device, progress: @escaping @Sendable (Double) -> Void = { _ in }) async
        -> SendResult {
        switch what {
        case .files(let urls, let clip):
            let files = Devices.files(urls)
            guard !files.isEmpty else { return .failed("No files to send there") }
            if device.kind == .computer { return await deliver(files: files, clip: clip, to: device, progress: progress) }
            let result = await leave(files: files, for: device)
            if result == .sent { progress(1) }
            return result
        case .text(let text, let clip):
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .failed("Nothing to send") }
            let cut = String(text.prefix(config.maxText))
            let result = device.kind == .computer ? await deliver(text: cut, clip: clip, to: device)
                : await leave(text: cut, for: device)
            if result == .sent { progress(1) }
            return result
        }
    }

    private func leave(text: String, for device: Device) async -> SendResult {
        let item = BoxItem(id: Box.newID(), to: "phone", kind: "text", time: clock(), text: text, for: device.id)
        await box.append([item])
        await notify(String(text.prefix(180)), item: item, device: device)
        return .sent
    }

    private func leave(files: [URL], for device: Device) async -> SendResult {
        var left: [BoxItem] = []
        for f in files {
            guard let it = try? await box.leaveFile(f, for: device.id) else { return .failed("Couldn't read \(f.lastPathComponent)") }
            left.append(it)
        }
        await notify(left.count == 1 ? left[0].name ?? "" : "\(left.count) files", item: left[0], device: device)
        return .sent
    }

    private func notify(_ body: String, item: BoxItem, device: Device) async {
        await pusher.push(title: await system.computerName(), body: body, item: item, device: device.id,
                          own: await address()?.absoluteString ?? "")
    }

    func base(of device: String) -> URL? {
        known.first(where: { $0.id == device }).flatMap { URL(string: $0.url) }
    }

    private func deliver(text: String, clip: Bool, to device: Device) async -> SendResult {
        guard let base = base(of: device.id) else { return .failed("\(device.name) isn't running Ferry") }
        // One Tailscale has offline isn't tried: the try would only wait for its timeout
        let result: Delivered = device.online ? await Delivery(outbound: outbound).text(text, clip: clip, to: base) : .missed
        switch result {
        case .sent: return .sent
        case .refused(let said): return .failed("\(device.name) refused it: \(said)")
        case .missed:
            _ = await outbox.add(text: text, for: device)
            return .waiting
        }
    }

    private func deliver(files: [URL], clip: Bool, to device: Device, progress: @escaping @Sendable (Double) -> Void) async
        -> SendResult {
        guard let base = base(of: device.id) else { return .failed("\(device.name) isn't running Ferry") }
        // Each file counts by its size, so one big video isn't a quarter of the bar
        let sizes = files.map { Double((try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        let total = max(sizes.reduce(0, +), 1)
        var before = 0.0
        for (i, (f, size)) in zip(files, sizes).enumerated() {
            let done = before
            let result: Delivered = device.online
                ? await Delivery(outbound: outbound).file(f, name: f.lastPathComponent, clip: clip, to: base) { p in
                    progress((done + p * size) / total)
                }
                : .missed
            switch result {
            case .sent: before += size
            case .refused(let said): return .failed("\(device.name) refused it: \(said)")
            case .missed:
                // The files it hasn't taken wait for it
                guard await outbox.add(files: Array(files[i...]), for: device) != nil else {
                    return .failed("Couldn't keep \(f.lastPathComponent) to send later")
                }
                return .waiting
            }
        }
        return .sent
    }

    // MARK: The menu

    /// What arrived from devices, newest first
    public func received() async -> [BoxItem] {
        await box.items().filter { $0.to == "computer" }.reversed()
    }

    public func markSeen() async {
        await box.markSeen()
    }

    /// Received items not yet seen in the menu
    public func unseen() async -> Int {
        await received().count { $0.seen != true }
    }

    /// Off the list; a received file stays in Downloads
    /// A text copied on this computer (the popover, a notification): a code or a password leaves the box
    public func copied(id: String) async {
        await box.copied(id: id)
    }

    public func remove(id: String) async {
        await box.remove(id: id)
    }

    /// Empties Received; the files stay in Downloads
    public func clearReceived() async {
        await box.clear(to: "computer")
    }
}
