#if os(macOS)
import CoreFoundation
import Foundation

/// The Mach port the app answers the Share extension on (MacShare), JSON both ways. A CFMessagePort because a
/// sandboxed extension may look up a port named under its App Group, and because each ask is answered at once: the
/// app answers from what it has and starts what takes longer (MacShareDesk), and the extension asks again.
public final class MacSharePort: @unchecked Sendable {
    private var port: CFMessagePort?
    private var source: CFRunLoopSource?
    private let answer: (MacShare.Request) -> MacShare.Reply

    /// Listens on `name` on the current thread's run loop (the main one, in the app); nil when the name is taken,
    /// e.g. by another copy of Ferry
    public init?(name: String = MacShare.portName, answer: @escaping (MacShare.Request) -> MacShare.Reply) {
        self.answer = answer
        var context = CFMessagePortContext(version: 0, info: nil, retain: nil, release: nil, copyDescription: nil)
        // Unretained: the port is invalidated in stop() or deinit, before self is gone
        context.info = Unmanaged.passUnretained(self).toOpaque()
        let callback: CFMessagePortCallBack = { _, _, data, info in
            guard let info else { return nil }
            let me = Unmanaged<MacSharePort>.fromOpaque(info).takeUnretainedValue()
            // Retained: CFMessagePort releases the reply once it is sent
            return me.reply(to: data.map { $0 as Data }).map { Unmanaged.passRetained($0 as CFData) }
        }
        var shouldFree: DarwinBoolean = false
        // shouldFree is set when this process already listens on the name: CF hands back that port, wired to the
        // other listener
        guard let port = CFMessagePortCreateLocal(nil, name as CFString, callback, &context, &shouldFree),
              !shouldFree.boolValue else { return nil }
        self.port = port
        source = CFMessagePortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
    }

    deinit { stop() }

    public func stop() {
        if let source { CFRunLoopSourceInvalidate(source) }
        if let port { CFMessagePortInvalidate(port) }
        source = nil
        port = nil
    }

    private func reply(to data: Data?) -> Data? {
        guard let data, let request = try? JSONDecoder().decode(MacShare.Request.self, from: data) else { return nil }
        return try? JSONEncoder().encode(answer(request))
    }

    /// One ask, from the extension; nil when no app listens (Ferry isn't running) or it didn't answer in time. Blocks
    /// the calling thread, so it isn't asked on the main one.
    public static func ask(_ request: MacShare.Request, name: String = MacShare.portName,
                           timeout: TimeInterval = 3) -> MacShare.Reply? {
        guard let remote = CFMessagePortCreateRemote(nil, name as CFString) else { return nil }
        defer { CFMessagePortInvalidate(remote) }
        guard let data = try? JSONEncoder().encode(request) else { return nil }
        var out: Unmanaged<CFData>?
        let status = CFMessagePortSendRequest(remote, 0, data as CFData, timeout, timeout,
                                              CFRunLoopMode.defaultMode.rawValue, &out)
        guard status == kCFMessagePortSuccess, let reply = out?.takeRetainedValue() else { return nil }
        return try? JSONDecoder().decode(MacShare.Reply.self, from: reply as Data)
    }
}
#endif
