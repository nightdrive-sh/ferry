#if os(macOS)
import Foundation
import Testing
@testable import FerryKit

/// The Mac's Share extension and the app that sends for it (MacShare): the port between them, the app's side
/// (MacShareDesk) and the extension's (MacShareModel).
@MainActor
struct MacShareTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "macshare-\(UUID().uuidString)")
    nonisolated static let macBook = MacShare.Device(id: "macbook", name: "MacBook", kind: .computer, online: true)
    nonisolated static let studio = MacShare.Device(id: "studio", name: "Studio", kind: .computer, online: false)
    nonisolated static let iPhone = MacShare.Device(id: "iphone", name: "iPhone", kind: .phone, online: false)

    /// A copy as the extension leaves it: in a folder of its own under the share folder
    func copy(_ name: String, in base: URL? = nil) throws -> URL {
        let dir = (base ?? folder).appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: name)
        try Data("x".utf8).write(to: url)
        return url
    }

    // MARK: The port

    @Test nonisolated func portCarriesARequestAndItsReply() async throws {
        let name = MacShare.appGroup + ".test-\(UUID().uuidString)"
        let listener = PortThread(name: name) { request in
            MacShare.Reply(devices: [Self.macBook], state: request.follow == "a" ? .sent("MacBook") : nil, busy: false)
        }
        defer { listener.stop() }
        try #require(listener.started())
        let reply = try #require(MacSharePort.ask(MacShare.Request(follow: "a"), name: name))
        #expect(reply.devices == [Self.macBook])
        #expect(reply.state == .sent("MacBook"))
    }

    @Test nonisolated func noAppNoReply() {
        #expect(MacSharePort.ask(MacShare.Request(), name: MacShare.appGroup + ".nobody-\(UUID().uuidString)") == nil)
    }

    @Test nonisolated func aSecondListenerOnTheNameIsRefused() throws {
        let name = MacShare.appGroup + ".test-\(UUID().uuidString)"
        let first = PortThread(name: name) { _ in MacShare.Reply(devices: nil, state: nil, busy: false) }
        defer { first.stop() }
        try #require(first.started())
        #expect(MacSharePort(name: name) { _ in MacShare.Reply(devices: nil, state: nil, busy: false) } == nil)
    }

    // MARK: The app's side

    final class FakeApp {
        var devices = [MacShareTests.macBook, MacShareTests.iPhone]
        var loads = 0
        var busy = false
        var sends: [MacShare.Send] = []
        /// What a send ends with, once `finish` is called
        var finish: CheckedContinuation<MacShare.State, Never>?
    }

    func desk(_ app: FakeApp) -> MacShareDesk {
        MacShareDesk(folder: folder, devices: {
            app.loads += 1
            return app.devices
        }, busy: { app.busy }, send: { send, progress in
            app.sends.append(send)
            progress(0.5)
            return await withCheckedContinuation { app.finish = $0 }
        })
    }

    @Test func firstLookStartsLoadingTheDevices() async {
        let app = FakeApp()
        let desk = desk(app)
        #expect(desk.answer(MacShare.Request()).devices == nil)
        await desk.settled()
        #expect(desk.answer(MacShare.Request()).devices == [Self.macBook, Self.iPhone])
        #expect(app.loads == 1)   // fresh enough: not loaded again
    }

    @Test func sendIsFollowedToItsEnd() async throws {
        let app = FakeApp()
        let desk = desk(app)
        let file = try copy("a.txt")
        let send = MacShare.Send(id: "s1", device: "macbook", texts: [], files: [file.path])
        #expect(desk.answer(MacShare.Request(send: send)).state == .sending(nil))
        await desk.settled()
        #expect(app.sends == [send])
        #expect(desk.answer(MacShare.Request(follow: "s1")).state == .sending(0.5))
        // The same request again (a retried ask) doesn't send twice
        _ = desk.answer(MacShare.Request(send: send))
        await desk.settled()
        #expect(app.sends.count == 1)
        app.finish?.resume(returning: .sent("MacBook"))
        await desk.settled()
        #expect(desk.answer(MacShare.Request(follow: "s1")).state == .sent("MacBook"))
        // Sent: the copy and its folder are gone
        #expect(!FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path))
    }

    @Test func aFailedSendKeepsItsCopiesForTryAgain() async throws {
        let app = FakeApp()
        let desk = desk(app)
        let file = try copy("a.txt")
        _ = desk.answer(MacShare.Request(send: MacShare.Send(id: "s1", device: "macbook", texts: [], files: [file.path])))
        await desk.settled()
        app.finish?.resume(returning: .failed("MacBook refused it"))
        await desk.settled()
        #expect(desk.answer(MacShare.Request(follow: "s1")).state == .failed("MacBook refused it"))
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test func onlyCopiesInTheShareFolderAreSent() async throws {
        let app = FakeApp()
        let desk = desk(app)
        let outside = try copy("secret.txt", in: FileManager.default.temporaryDirectory)
        let sneaky = folder.appending(path: "../\(outside.deletingLastPathComponent().lastPathComponent)/secret.txt")
        for path in [outside.path, sneaky.path] {
            let state = desk.answer(MacShare.Request(send: MacShare.Send(id: UUID().uuidString, device: "macbook",
                                                                         texts: [], files: [path]))).state
            #expect(state == .failed("Ferry sends only what was shared with it"))
        }
        await desk.settled()
        #expect(app.sends.isEmpty)
        #expect(FileManager.default.fileExists(atPath: outside.path))
    }

    @Test func oneSendAtATime() async {
        let app = FakeApp()
        app.busy = true
        let desk = desk(app)
        let reply = desk.answer(MacShare.Request(send: MacShare.Send(id: "s1", device: "macbook", texts: ["hi"], files: [])))
        #expect(reply.busy)
        #expect(reply.state == .failed("Ferry is sending something else. Try again once it's done."))
        await desk.settled()
        #expect(app.sends.isEmpty)
    }

    @Test func unknownSendHasNoState() {
        #expect(desk(FakeApp()).answer(MacShare.Request(follow: "nope")).state == nil)
    }

    @Test func sweepTakesOnlyOldCopies() throws {
        let old = try copy("old.txt"), new = try copy("new.txt")
        let day = Date(timeIntervalSinceNow: -2 * 86_400)
        try FileManager.default.setAttributes([.modificationDate: day], ofItemAtPath: old.deletingLastPathComponent().path)
        MacShareDesk.sweep(folder)
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(FileManager.default.fileExists(atPath: new.path))
    }

    // MARK: The extension's side

    /// The app as the extension hears it: a reply per ask, nil while it isn't running
    final class FakeDesk: @unchecked Sendable {
        var reply: MacShare.Reply? = MacShare.Reply(devices: [MacShareTests.studio, MacShareTests.macBook], state: nil, busy: false)
        var asked: [MacShare.Request] = []
    }

    func model(_ desk: FakeDesk, _ payloads: [SendPayload]) -> MacShareModel {
        MacShareModel(ask: { request in
            desk.asked.append(request)
            return desk.reply
        }, load: { payloads })
    }

    @Test func showsTheDevicesOnlineFirst() async {
        let m = model(FakeDesk(), [.text("hello", clip: false)])
        await m.load()
        await m.poll()
        #expect(m.phase == .ready)
        #expect(m.devices?.map(\.id) == ["macbook", "studio"])
        #expect(m.summary == "hello")
    }

    @Test func noAppSaysSo() async {
        let desk = FakeDesk()
        desk.reply = nil
        let m = model(desk, [.text("hello", clip: false)])
        await m.load()
        await m.poll()
        #expect(m.phase == .noApp)
        desk.reply = MacShare.Reply(devices: [Self.macBook], state: nil, busy: false)
        await m.poll()
        #expect(m.phase == .ready)
    }

    @Test func pickSendsTextsAndFilesTogether() async throws {
        let desk = FakeDesk()
        let file = try copy("photo.jpg")
        let m = model(desk, [.text("https://example.com", clip: false), .file(file, name: "photo.jpg", type: "image/jpeg", clip: false)])
        await m.load()
        await m.poll()
        desk.reply?.state = .sending(nil)
        await m.pick("studio")
        let send = try #require(desk.asked.last?.send)
        #expect(send.device == "studio")
        #expect(send.texts == ["https://example.com"])
        #expect(send.files == [file.path])
        #expect(m.phase == .sending(nil))
        // Followed by its id until it ends
        desk.reply?.state = .waiting("Studio")
        await m.poll()
        #expect(desk.asked.last?.follow == send.id)
        #expect(m.phase == .waiting("Studio"))
    }

    @Test func tryAgainSendsAnewToTheSameDevice() async throws {
        let desk = FakeDesk()
        let m = model(desk, [.text("hi", clip: false)])
        await m.load()
        await m.poll()
        desk.reply?.state = .failed("Studio refused it")
        await m.pick("studio")
        #expect(m.phase == .failed("Studio refused it"))
        desk.reply?.state = .sending(0.2)
        await m.retry()
        let sends = desk.asked.compactMap(\.send)
        #expect(sends.count == 2)
        #expect(sends[1].device == "studio")
        #expect(sends[1].id != sends[0].id)
        #expect(m.phase == .sending(0.2))
    }

    @Test func appGoneMidSendIsAFailure() async {
        let desk = FakeDesk()
        let m = model(desk, [.text("hi", clip: false)])
        await m.load()
        await m.poll()
        desk.reply?.state = .sending(nil)
        await m.pick("macbook")
        desk.reply = nil
        await m.poll()
        #expect(m.phase == .failed("Ferry quit before it was sent."))
    }

    @Test func nothingToSend() async {
        let m = model(FakeDesk(), [])
        await m.load()
        await m.poll()
        #expect(m.phase == .nothing)
        await m.pick("macbook")
        #expect(m.phase == .nothing)
    }

    @Test func closingBeforeASendRemovesTheCopies() async throws {
        let file = try copy("a.txt")
        let m = model(FakeDesk(), [.file(file, name: "a.txt", type: "text/plain", clip: false)])
        await m.load()
        m.discard()
        #expect(!FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path))
    }

    @Test func closingDuringASendLeavesTheCopiesToTheApp() async throws {
        let desk = FakeDesk()
        let file = try copy("a.txt")
        let m = model(desk, [.file(file, name: "a.txt", type: "text/plain", clip: false)])
        await m.load()
        await m.poll()
        desk.reply?.state = .sending(nil)
        await m.pick("macbook")
        m.discard()
        #expect(FileManager.default.fileExists(atPath: file.path))
    }
}

/// A listener on a thread of its own, with its run loop, as the app's is on the main one
final class PortThread: @unchecked Sendable {
    private let ready = DispatchSemaphore(value: 0)
    private var ok = false
    private var done = false
    private let lock = NSLock()

    init(name: String, answer: @escaping @Sendable (MacShare.Request) -> MacShare.Reply) {
        Thread { [self] in
            let port = MacSharePort(name: name, answer: answer)
            ok = port != nil
            ready.signal()
            while !lock.withLock({ done }) { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05)) }
            port?.stop()
        }.start()
    }

    func started() -> Bool {
        ready.wait()
        return ok
    }

    func stop() { lock.withLock { done = true } }
}
#endif
