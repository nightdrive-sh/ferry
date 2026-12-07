import Foundation
import Testing
@testable import FerryKit

/// FerryModel.setUp: a computer given by QR code, link or name, asked before it is kept.
@MainActor @Suite struct FerryModelSetupTests {
    @Test func setUpRequiresPing() async throws {
        let fake = FakeBackend()
        await fake.set(nd, name: "Nightdrive", idle: 0)
        await fake.setFound([MachineInfo(url: nd, name: "Nightdrive", isSelf: true), MachineInfo(url: mac, name: "MacBook")])
        await fake.set(mac, name: "MacBook", idle: 50)
        let m = try model(fake, machines: [])
        #expect(!m.isSetUp)
        await fake.setDown([nd])
        await #expect(throws: FerryError.self) { try await m.setUp(nd) }
        #expect(m.list.machines.isEmpty)
        await fake.setDown([])
        try await m.setUp(URL(string: "https://nightdrive.tail1.ts.net/ferry")!)
        #expect(m.isSetUp)
        #expect(m.list.setup?.url == nd)
        #expect(m.list.machines.count == 2)                        // MacBook found through Nightdrive
    }

    @Test func setUpRefusesAServerOffTheTailnet() async throws {   // FER-07: not even asked
        let fake = FakeBackend()
        let evil = URL(string: "https://muu.example/ferry/")!
        await fake.set(evil, name: "MacBook", idle: 0)
        let m = try model(fake, machines: [])
        await #expect(throws: FerryError.notTailnet(host: "muu.example")) { try await m.setUp(evil) }
        #expect(m.list.machines.isEmpty)
        #expect(await fake.calls.isEmpty)
    }

    @Test func aComputerCantBringInAnotherTailnets() async throws {
        let fake = FakeBackend()
        await fake.set(nd, name: "Nightdrive", idle: 0)
        await fake.set(mac, name: "MacBook", idle: 50)
        await fake.setFound([MachineInfo(url: nd, name: "Nightdrive", isSelf: true), MachineInfo(url: mac, name: "MacBook"),
                             MachineInfo(url: evil, name: "Mini")])
        let m = try model(fake, machines: [])
        try await m.setUp(nd)
        #expect(m.list.machines.map(\.url) == [nd, mac])
        #expect(await !fake.calls.contains { $0.contains("evil") })
    }

    // A computer just set up answers once tailscaled has its HTTPS certificate, about 37 s after it is published: until
    // then every try runs out of time, and setup keeps asking for as long as it is patient
    @Test func setUpWaitsForAComputerGettingItsCertificate() async throws {
        let fake = FakeBackend()
        await fake.set(mini, name: "Mini", idle: nil)
        await fake.setSilent(mini, times: 2)
        let m = try model(fake, machines: [])
        var waits = 0
        try await m.setUp(mini, patience: .seconds(5), retryAfter: .milliseconds(10)) { waits += 1 }
        #expect(m.isSetUp)
        #expect(m.list.setup?.url == mini)
        #expect(waits == 1)                                        // said once, when the first try ran out of time
        #expect(await fake.calls.filter { $0.hasPrefix("ping") }.count == 3)
    }

    @Test func setUpWithoutPatienceTriesOnce() async throws {   // the mock's own setup, the demo
        let fake = FakeBackend()
        await fake.set(mini, name: "Mini", idle: nil)
        await fake.setSilent(mini, times: 1)
        let m = try model(fake, machines: [])
        await #expect(throws: FerryError.unreachable(machine: "mini", timedOut: true)) { try await m.setUp(mini) }
        #expect(!m.isSetUp)
        #expect(await fake.calls.filter { $0.hasPrefix("ping") }.count == 1)
    }

    @Test func setUpDoesntWaitForAnAnswerThatIsNo() async throws {   // no such name, nothing listening: said at once
        let fake = FakeBackend()
        await fake.setDown([mini])
        let m = try model(fake, machines: [])
        var waits = 0
        await #expect(throws: FerryError.unreachable(machine: "mini")) {
            try await m.setUp(mini, patience: .seconds(5), retryAfter: .milliseconds(10)) { waits += 1 }
        }
        #expect(waits == 0)
        #expect(await fake.calls.filter { $0.hasPrefix("ping") }.count == 1)
    }

    @Test func setUpGivesUpAfterItsPatience() async throws {
        let fake = FakeBackend()
        await fake.setSilent(mini, times: .max)
        let m = try model(fake, machines: [])
        // Its time moves only when setup sleeps: on a busy CI runner the first try alone outlasted a real clock's
        // patience, and setup gave up after one ping.
        let clock = StepClock()
        let start = clock.now
        await #expect(throws: FerryError.unreachable(machine: "mini", timedOut: true)) {
            try await m.setUp(mini, patience: .milliseconds(500), retryAfter: .milliseconds(10), clock: clock)
        }
        // Asked at 0, 10, … 490 ms: one more wait would end past its patience
        #expect(await fake.calls.filter { $0.hasPrefix("ping") }.count == 50)
        #expect(start.duration(to: clock.now) == .milliseconds(490))
        #expect(!m.isSetUp)
    }

    @Test func cancellingTheWaitAddsNothing() async throws {   // the Cancel button under "Waiting for …"
        let fake = FakeBackend()
        await fake.set(mini, name: "Mini", idle: nil)
        await fake.setSilent(mini, times: .max)
        let m = try model(fake, machines: [])
        let setUp = Task { try await m.setUp(mini, patience: .seconds(30), retryAfter: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(60))
        setUp.cancel()
        await #expect(throws: CancellationError.self) { try await setUp.value }
        #expect(!m.isSetUp)
    }

    @Test func addingAComputerKeepsTheSetupOne() async throws {   // Settings › Add a Computer
        let fake = FakeBackend()
        await fake.set(nd, name: "Nightdrive", idle: nil)
        await fake.set(mini, name: "Mini", idle: nil)
        let m = try model(fake, machines: [(nd, "Nightdrive")])
        try await m.setUp(mini, asSetup: false)
        #expect(m.list.machines.count == 2)
        #expect(m.list.setup?.url == nd)
    }
}
