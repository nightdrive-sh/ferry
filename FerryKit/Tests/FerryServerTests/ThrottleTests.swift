import Foundation
import Testing
@testable import FerryServer

/// Requests that aren't the owner's can't make the server run `tailscale status` again and again, and a connection
/// that stops sending doesn't stay open (FER-09, as linux/tests/test_throttle.py)
@Suite struct ThrottleTests {
    /// Tailscale's status that takes a moment, so requests asking at the same time overlap
    actor SlowTailscale: TailscaleCLI {
        private(set) var statusCalls = 0
        let data = try? Fixture.data("tailscale-status")

        func status() async throws -> Data {
            statusCalls += 1
            try await Task.sleep(for: .milliseconds(50))
            return data ?? Data()
        }

        func serveStatus() async throws -> Data { Data("{}".utf8) }
        func serve(on: Bool, target: String) async -> (ok: Bool, output: String) { (true, "") }
    }

    @Test func aStrangerLooksAgainAtMostEveryFiveSeconds() async {
        let cli = FakeTailscale()
        let clock = TestClock()
        let t = Tailnet(cli: cli, clock: clock.function)
        #expect(await t.allowed(login: "jari@example.com"))
        #expect(await !t.allowed(login: "someone@example.com"))
        #expect(await cli.statusCalls == 2)   // the owner may have just logged in
        for _ in 0..<10 {
            #expect(await !t.allowed(login: "someone@example.com"))
            #expect(await !t.forMe(host: "elsewhere.example.com"))
            #expect(await t.device(ip: "100.64.9.9") == "")
        }
        #expect(await cli.statusCalls == 2)
        clock.advance(Tailnet.forcedReload)
        #expect(await !t.allowed(login: "someone@example.com"))
        #expect(await cli.statusCalls == 3)
    }

    @Test func theOwnerWhoJustLoggedInIsLetInAfterTheWait() async {
        let cli = FakeTailscale()
        await cli.set(status: Data(#"{"BackendState":"NeedsLogin","Self":{"DNSName":"","UserID":0}}"#.utf8))
        let clock = TestClock()
        let t = Tailnet(cli: cli, clock: clock.function)
        #expect(await !t.allowed(login: "jari@example.com"))
        await cli.set(status: try? Fixture.data("tailscale-status"))
        #expect(await !t.allowed(login: "jari@example.com"))   // looked again a moment ago
        clock.advance(Tailnet.forcedReload)
        #expect(await t.allowed(login: "jari@example.com"))
    }

    @Test func requestsAtTheSameTimeShareOneLook() async {
        let cli = SlowTailscale()
        let t = Tailnet(cli: cli, clock: TestClock().function)
        await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<20 { group.addTask { await t.allowed(login: "someone@example.com") } }
            for await allowed in group { #expect(!allowed) }
        }
        #expect(await cli.statusCalls == 2)   // the first look, and one again for the stranger
    }

    @Test func aConnectionThatStopsSendingIsClosed() async throws {
        let s = HTTPServer(port: 0, key: nil, timeout: .milliseconds(300)) { _ in .text(200, "here") }
        let port = try await s.start()
        defer { Task { await s.stop() } }
        let start = ContinuousClock.now
        let a = try await RawClient.exchange(Data("GET / HTTP/1.1\r\nHost: x\r\n".utf8), port: port, wait: .seconds(5))
        #expect(a.closed)
        #expect(a.data.isEmpty)
        #expect(ContinuousClock.now - start < .seconds(3))
    }

    @Test func aBodyThatStopsComingIsGivenUpOn() async throws {
        let s = HTTPServer(port: 0, key: nil, timeout: .milliseconds(300)) { req in
            do { _ = try await req.body.collect(limit: 100); return .text(200, "read") } catch { return .text(400, "Bad request") }
        }
        let port = try await s.start()
        defer { Task { await s.stop() } }
        let a = try await RawClient.exchange(Data("POST /api/text HTTP/1.1\r\nHost: x\r\nContent-Length: 10\r\n\r\n012".utf8),
                                             port: port, wait: .seconds(5))
        #expect(a.closed)
    }

    @Test func aKeptAliveConnectionStaysOpenWithinTheTimeout() async throws {
        let s = HTTPServer(port: 0, key: nil, timeout: .seconds(2)) { .text(200, $0.path) }
        let port = try await s.start()
        defer { Task { await s.stop() } }
        let a = try await RawClient.exchange(Data("GET /a HTTP/1.1\r\nHost: x\r\n\r\n".utf8), port: port, wait: .milliseconds(800))
        #expect(String(decoding: a.data, as: UTF8.self).hasSuffix("/a"))
        #expect(!a.closed)
    }
}
