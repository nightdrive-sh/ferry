import Foundation
import Testing
@testable import FerryKit

let mac = URL(string: "https://macbook.tail1.ts.net/ferry/")!
let nd = URL(string: "https://nightdrive.tail1.ts.net/ferry/")!
let mini = URL(string: "https://mini.tail1.ts.net/ferry/")!
/// Another tailnet's computer, which Funnel could put on the internet
let evil = URL(string: "https://evil.tail9999.ts.net/ferry/")!
let t0 = Date(timeIntervalSince1970: 1_800_000_000)

/// Nightdrive set up first, then MacBook and Mini found.
func three() -> MachineList {
    var l = MachineList()
    l.add(nd, name: "Nightdrive", at: t0, asSetup: true)
    l.merge([MachineInfo(url: mac, name: "MacBook"), MachineInfo(url: mini, name: "Mini")], from: nd, at: t0)
    return l
}

@Suite struct MachinesTests {
    @Test func trailingSlashIsOneMachine() {   // Review Focus 2
        var l = MachineList()
        l.add(URL(string: "https://NightDrive.tail1.ts.net/ferry")!, name: "Nightdrive", at: t0, asSetup: true)
        l.merge([MachineInfo(url: nd, name: "Nightdrive", isSelf: true)], from: nd, at: t0)
        #expect(l.machines.count == 1)
        #expect(l.machines[0].url == nd)
    }

    @Test func normalized() {
        #expect(MachineList.normalized(URL(string: "https://NightDrive.tail1.ts.net/ferry")!) == nd)
        #expect(MachineList.normalized(URL(string: "https://nightdrive.tail1.ts.net/ferry//")!) == nd)
        #expect(MachineList.normalized(URL(string: "http://127.0.0.1:47271/ferry")!) == URL(string: "http://127.0.0.1:47271/ferry/")!)
    }

    @Test func mergeUpdatesNameAndSeen() {
        var l = three()
        l.merge([MachineInfo(url: mac, name: "MacBook Pro")], from: nd, at: t0 + 60)
        let m = l.machines.first { $0.url == mac }
        #expect(m?.name == "MacBook Pro")
        #expect(m?.lastSeen == t0 + 60)
        #expect(l.machines.first { $0.url == nd }?.lastSeen == t0)   // not in the answer: unchanged
    }

    @Test func mergeAddsNew() {
        var l = three()
        l.merge([MachineInfo(url: URL(string: "https://office.tail1.ts.net/ferry/")!, name: "Office PC")], from: nd, at: t0)
        #expect(l.machines.count == 4)
        #expect(l.machines.filter(\.isSetup).count == 1)
    }

    @Test func mergeDropsAddressesOffTheTailnet() {   // FER-07: api/machines can't add any server it names
        var l = three()
        l.merge([MachineInfo(url: URL(string: "https://muu.example/ferry/")!, name: "MacBook Air"),
                 MachineInfo(url: URL(string: "http://office.tail1.ts.net/ferry/")!, name: "Office PC"),
                 MachineInfo(url: URL(string: "https://office.tail1.ts.net.evil.example/ferry/")!, name: "Office"),
                 MachineInfo(url: URL(string: "https://studio.tail1.ts.net/ferry/")!, name: "Studio")], from: nd, at: t0)
        #expect(l.machines.map(\.name) == ["Nightdrive", "MacBook", "Mini", "Studio"])
    }

    @Test func mergeDropsAnotherTailnetsComputers() {   // Funnel: a ts.net name may be anyone's
        var l = three()
        l.merge([MachineInfo(url: evil, name: "MacBook"),
                 MachineInfo(url: URL(string: "https://Studio.TAIL1.ts.net/ferry/")!, name: "Studio")], from: nd, at: t0)
        #expect(l.machines.map(\.name) == ["Nightdrive", "MacBook", "Mini", "Studio"])
        #expect(!l.machines.contains { $0.url == evil })
    }

    @Test func mergeKeepsTheMockAndTheDemo() {
        var l = MachineList()
        l.merge([MachineInfo(url: URL(string: "http://127.0.0.1:47272/ferry/")!, name: "Nightdrive")],
                from: URL(string: "http://127.0.0.1:47271/ferry/")!, at: t0)
        l.merge([MachineInfo(url: DemoBackend.desktop, name: "Desktop")], from: DemoBackend.macBook, at: t0)
        #expect(l.machines.count == 2)
    }

    @Test func aComputerOnTheSameTailnetIsAddedWithoutAsking() {
        let office = URL(string: "https://Office.Tail1.ts.net/ferry/")!
        #expect(three().question(for: office, opened: true) == nil)
        #expect(three().question(for: office, opened: false) == nil)
        #expect(three().question(for: nd, opened: true) == nil)   // known already
    }

    @Test func aComputerOnAnotherTailnetIsAskedAbout() {   // however it was given
        #expect(three().question(for: evil, opened: true) == .otherTailnet)
        #expect(three().question(for: evil, opened: false) == .otherTailnet)
        // The owner's tailnet as a machine's name on another one
        #expect(three().question(for: URL(string: "https://tail1.tail9999.ts.net/ferry/")!, opened: true) == .otherTailnet)
    }

    @Test func aTailnetOnceAcceptedIsntAskedAboutAgain() {
        var l = three()
        l.add(evil, name: "Work", at: t0, asSetup: false)
        #expect(l.question(for: URL(string: "https://other.tail9999.ts.net/ferry/")!, opened: true) == nil)
    }

    @Test func theFirstComputerIsAskedAboutOnlyFromALinkOpenedOutside() {
        #expect(MachineList().question(for: nd, opened: true) == .firstComputer)
        #expect(MachineList().question(for: nd, opened: false) == nil)
    }

    @Test func forgetStaleAfterSevenDays() {
        var l = three()
        l.markSeen(nd, at: t0 + 86400)                         // seen 6 days before `now`
        l.forgetStale(now: t0 + 7 * 86400 + 1)
        #expect(l.machines.map(\.url) == [nd])                 // MacBook and Mini: 7 days and 1 s
    }

    @Test func forgetSetupPromotesAnother() {
        var l = three()
        l.markSeen(mini, at: t0 + 100)
        l.forget(nd)
        #expect(l.machines.count == 2)
        #expect(l.setup?.url == mini)                          // the one seen most recently
    }

    @Test func makeSetup() {
        var l = three()
        l.makeSetup(mac)
        #expect(l.setup?.url == mac)
        #expect(l.machines.filter(\.isSetup).count == 1)
    }

    @Test func orderByIdle() {
        let s: [URL: MachineStatus] = [mac: .init(reachable: true, idle: 0), nd: .init(reachable: true, idle: 1200),
                                       mini: .init(reachable: true, idle: nil)]
        #expect(TargetRule.order(three().machines, status: s).map(\.name) == ["MacBook", "Nightdrive", "Mini"])
    }

    @Test func tieGoesToSetup() {
        let s: [URL: MachineStatus] = [mac: .init(reachable: true, idle: nil), nd: .init(reachable: true, idle: nil)]
        #expect(TargetRule.order(three().machines, status: s).first?.url == nd)
    }

    @Test func unreachableSkipped() {
        let s: [URL: MachineStatus] = [mac: .init(reachable: false, idle: 0), nd: .init(reachable: true, idle: 1200)]
        #expect(TargetRule.target(three().machines, status: s, manual: nil) == nd)
    }

    @Test func notAskedYetCountsAsReachable() {   // right after launch, before the first poll
        #expect(TargetRule.target(three().machines, status: [:], manual: nil) == nd)
    }

    @Test func manualWins() {
        let s: [URL: MachineStatus] = [mac: .init(reachable: true, idle: 0), mini: .init(reachable: true, idle: 9999)]
        #expect(TargetRule.target(three().machines, status: s, manual: mini) == mini)
    }

    @Test func manualAsleepHolds() {   // a send to it waits for it (SendQueue), rather than going elsewhere
        let s: [URL: MachineStatus] = [mac: .init(reachable: true, idle: 0), mini: .init(reachable: false, idle: nil)]
        #expect(TargetRule.target(three().machines, status: s, manual: mini) == mini)
    }

    @Test func manualForgottenFallsBack() {
        let gone = URL(string: "https://gone.tail1.ts.net/ferry/")!
        #expect(TargetRule.target(three().machines, status: [mac: .init(reachable: true, idle: 0)], manual: gone) == mac)
    }

    @Test func allUnreachableFallsToSetup() {
        let s: [URL: MachineStatus] = [mac: .init(reachable: false), nd: .init(reachable: false), mini: .init(reachable: false)]
        #expect(TargetRule.target(three().machines, status: s, manual: nil) == nd)
    }

    @Test func noMachinesNoTarget() {
        #expect(TargetRule.target([], status: [:], manual: nil) == nil)
    }

    @Test func usedLabels() {
        #expect(TargetRule.usedLabel(.init(reachable: true, idle: 0)) == "in use")
        #expect(TargetRule.usedLabel(.init(reachable: true, idle: 1200)) == "used 20 min ago")
        #expect(TargetRule.usedLabel(.init(reachable: true, idle: 3 * 86400)) == "used 3 d ago")
        #expect(TargetRule.usedLabel(.init(reachable: false, idle: 0)) == "can't reach")
        #expect(TargetRule.usedLabel(.init(reachable: true, idle: nil)) == "")
        #expect(TargetRule.usedLabel(nil) == "")
    }

    @Test func storeRoundTrip() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let store = MachineStore(defaults: defaults)
        #expect(store.load() == MachineList())
        store.save(three())
        #expect(store.load() == three())
    }

    @Test func deviceNames() {
        #expect(MachineList.device(nd) == "nightdrive")
        #expect(MachineList.device(URL(string: "https://MacBook.tail1.ts.net/ferry/")!) == "macbook")
        #expect(MachineList.device(URL(string: "http://127.0.0.1:47271/ferry/")!) == nil)   // the mock computers
    }

    @Test func forgetDevices() {
        var l = three()
        l.forget(devices: ["nightdrive", "mini", "nobody"])
        #expect(l.machines.map(\.url) == [mac])
        #expect(l.setup?.url == mac)
    }
}
