import FerryKit
import Foundation
import Synchronization
import Testing
@testable import FerryServer

/// Where a push subscription may point (docs/protocol.md › Notifications), as linux/tests/test_push.py's Endpoints
@Suite struct PushServicesTests {
    @Test func theBrowsersAndTheRelay() {
        for endpoint in ["https://push.nightdrive.sh/push/x", "https://web.push.apple.com/QGx",
                         "https://fcm.googleapis.com/fcm/send/abc", "https://android.googleapis.com/gcm/send/abc",
                         "https://updates.push.services.mozilla.com/wpush/v2/a",
                         "https://wns2-par02p.notify.windows.com/w/?token=a", "https://WEB.PUSH.APPLE.COM/x",
                         "https://web.push.apple.com:443/x"] {
            #expect(PushServices.allows(endpoint), "\(endpoint)")
        }
    }

    @Test func nothingElse() {
        for endpoint in ["http://web.push.apple.com/x", "https://web.push.apple.com:8443/x",
                         "https://user@web.push.apple.com/x", "https://user:pw@web.push.apple.com/x",
                         "https://web.push.apple.com.evil.example/x", "https://evilpush.nightdrive.sh/x",
                         "https://push.services.mozilla.com.example/x", "https://notify.windows.com/x",
                         "https://web.push.apple.com:port/x", "https:///x", "", "https://192.168.1.1/x",
                         "https://127.0.0.1:8080/", "https://router.local/admin",
                         "https://nightdrive.tail1234.ts.net/ferry/api/clear", "push.nightdrive.sh/push/x"] {
            #expect(!PushServices.allows(endpoint), "\(endpoint)")
        }
    }

    /// A push service answers a push itself, so a redirect is no service's answer: the 3xx is what the post gets
    @Test func aRedirectIsntFollowed() async throws {
        let asked = Mutex<[String]>([])
        let s = HTTPServer(port: 0, key: nil) { req in
            asked.withLock { $0.append(req.path) }
            _ = try? await req.body.collect(limit: 1 << 16)
            return HTTPResponse(status: 302, headers: [("Location", "/elsewhere")])
        }
        let port = try await s.start()
        defer { Task { await s.stop() } }
        var req = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/push")!, timeoutInterval: 5)
        req.httpMethod = "POST"
        req.httpBody = Data("x".utf8)
        let (status, _) = try await URLSessionOutbound().push(req)
        #expect(status == 302)
        #expect(asked.withLock { $0 } == ["/push"])
    }
}
