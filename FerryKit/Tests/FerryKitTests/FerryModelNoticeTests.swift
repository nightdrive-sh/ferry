import Foundation
import Testing
@testable import FerryKit

/// A tapped notification (FerryModel+Notices) and codes and passwords (docs/protocol.md › Codes and passwords).
@MainActor @Suite struct FerryModelNoticeTests {
    @Test func openNoticeCopiesWholeText() async throws {
        let fake = FakeBackend()
        await fake.set(mac, name: "MacBook", idle: 0, items: [makeItem("t1", text: "Milk, coffee", time: 100)])
        await fake.set(nd, name: "Nightdrive", idle: 0)
        let m = try model(fake)
        #expect(await m.openNotice(machine: mac, id: "t1", kind: .text, text: "Milk, coffee") == .copy("Milk, coffee"))
        #expect(m.highlighted == mac.absoluteString + "#t1")
    }

    // MARK: Codes and passwords (docs/protocol.md › Codes and passwords)

    @Test func aCopiedCodeLeavesTheBox() async throws {
        let fake = FakeBackend()
        let now = t0.timeIntervalSince1970
        await fake.set(mac, name: "MacBook", idle: 0, items: [makeItem("c", text: "801566", time: now),
                                                             makeItem("t", text: "Milk, coffee", time: now - 1)])
        await fake.set(nd, name: "Nightdrive", idle: 0)
        let m = try model(fake)
        await m.refresh()
        #expect(m.received.map(\.item.isSecret) == [true, false])
        await m.copied(m.received[1])
        #expect(!(await fake.calls).contains("remove t \(mac.host()!)"))   // another text stays
        await m.copied(m.received[0])
        #expect(await fake.calls.contains("remove c \(mac.host()!)"))
        #expect(m.received.map(\.item.id) == ["t"])
    }

    @Test func aCodeCopiedFromItsNotificationLeavesTheBox() async throws {
        let fake = FakeBackend()
        await fake.set(mac, name: "MacBook", idle: 0, items: [makeItem("c", text: "801566", time: t0.timeIntervalSince1970)])
        await fake.set(nd, name: "Nightdrive", idle: 0)
        let m = try model(fake)
        await m.refresh()
        await fake.setSlowRemove(.seconds(30))   // the copy doesn't wait for the computer to hear of it
        let start = ContinuousClock.now
        #expect(await m.openNotice(machine: mac, id: "c", kind: .text, text: "801566") == .copy("801566"))
        #expect(ContinuousClock.now - start < .seconds(5))
        for _ in 0..<100 where !(await fake.calls.contains("remove c \(mac.host()!)")) { try await Task.sleep(for: .milliseconds(20)) }
        #expect(await fake.calls.contains("remove c \(mac.host()!)"))
        #expect(m.received.isEmpty)
    }

    @Test func aCodeThatLeftTheBoxIsntCopiedFromItsNotification() async throws {   // 15 minutes later, or copied
        let fake = FakeBackend()
        await fake.set(mac, name: "MacBook", idle: 0)
        await fake.set(nd, name: "Nightdrive", idle: 0)
        let m = try model(fake)
        #expect(await m.openNotice(machine: mac, id: "c", kind: .text, text: "801566") == .gone)
        // Another text still copies from its notification, also when the computer can't say
        #expect(await m.openNotice(machine: mac, id: "t", kind: .text, text: "Milk, coffee") == .copy("Milk, coffee"))
    }

    @Test func aCodeLeavesTheListAfterFifteenMinutes() async throws {   // also while its computer sleeps
        let fake = FakeBackend()
        let clock = TestClock()
        let now = t0.timeIntervalSince1970
        await fake.set(mac, name: "MacBook", idle: 0, items: [makeItem("c", text: "801566", time: now),
                                                             makeItem("t", text: "Milk, coffee", time: now)])
        await fake.set(nd, name: "Nightdrive", idle: 0)
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let m = try model(fake, defaults: defaults, clock: clock)
        await m.refresh()
        #expect(m.received.count == 2)
        await fake.setDown([mac, nd])
        clock.advance(15 * 60 + 1)
        await m.refresh()
        #expect(m.received.map(\.item.id) == ["t"])
        #expect(try model(fake, defaults: defaults, clock: clock).received.map(\.item.id) == ["t"])   // nor kept
    }

    @Test func openNoticeFetchesLongText() async throws {   // the payload had no room for it
        let long = String(repeating: "ä", count: 2000)
        let fake = FakeBackend()
        await fake.set(mac, name: "MacBook", idle: 0, items: [makeItem("t1", text: long, time: 100)])
        await fake.set(nd, name: "Nightdrive", idle: 0)
        let m = try model(fake)
        #expect(await m.openNotice(machine: mac, id: "t1", kind: .text, text: nil) == .copy(long))
    }

    @Test func openNoticeLongTextUnreachable() async throws {   // Review Focus 5: never the cut preview
        let fake = FakeBackend()
        await fake.set(mac, name: "MacBook", idle: 0)
        await fake.set(nd, name: "Nightdrive", idle: 0)
        await fake.setDown([mac])
        let m = try model(fake)
        #expect(await m.openNotice(machine: mac, id: "t1", kind: .text, text: nil) == .unreachable(name: "MacBook"))
        #expect(m.highlighted == nil)
    }

    @Test func openNoticeGone() async throws {
        let fake = FakeBackend()
        await fake.set(mac, name: "MacBook", idle: 0)
        await fake.set(nd, name: "Nightdrive", idle: 0)
        let m = try model(fake)
        #expect(await m.openNotice(machine: mac, id: "t1", kind: .text, text: nil) == .gone)
        #expect(await m.openNotice(machine: mac, id: "f1", kind: .file, text: nil) == .gone)
    }

    @Test func openNoticeFile() async throws {
        let file = try JSONDecoder().decode(Item.self, from: Data(#"{"id":"f1","to":"phone","kind":"file","time":100,"name":"a.png","size":3,"type":"image/png"}"#.utf8))
        let fake = FakeBackend()
        await fake.set(mac, name: "MacBook", idle: 0, items: [file])
        await fake.set(nd, name: "Nightdrive", idle: 0)
        let m = try model(fake)
        #expect(await m.openNotice(machine: mac, id: "f1", kind: .file, text: nil) == .shown)
        #expect(m.highlighted == mac.absoluteString + "#f1")
    }

    @Test func openNoticeFromAnUnknownAddressFindsTheItem() async throws {   // an address the app no longer remembers
        let fake = FakeBackend()
        await fake.set(mac, name: "MacBook", idle: 0, items: [makeItem("t1", text: "Milk, coffee", time: 100)])
        await fake.set(nd, name: "Nightdrive", idle: 0)
        let m = try model(fake)
        #expect(await m.openNotice(machine: nil, id: "t1", kind: .text, text: "Milk, coffee") == .copy("Milk, coffee"))
        #expect(m.highlighted == mac.absoluteString + "#t1")
        #expect(await m.openNotice(machine: nil, id: "t1", kind: .text, text: nil) == .copy("Milk, coffee"))
        #expect(await m.openNotice(machine: nil, id: "nope", kind: .text, text: nil) == .gone)
    }

    @Test func openNoticeWithoutItem() async throws {   // a test notification
        let fake = FakeBackend()
        await fake.set(mac, name: "MacBook", idle: 0)
        await fake.set(nd, name: "Nightdrive", idle: 0)
        let m = try model(fake)
        #expect(await m.openNotice(machine: mac, id: nil, kind: nil, text: nil) == .shown)
        #expect(m.highlighted == nil)
    }

    @Test func aTappedLongTextWaitsForTheComputerToWake() async throws {
        let long = String(repeating: "x", count: 3000)
        let fake = FakeBackend()
        await fake.set(mac, name: "MacBook", idle: 0, items: [makeItem("t1", text: long, time: 100)])
        await fake.set(nd, name: "Nightdrive", idle: 0)
        await fake.setDownOnce([mac])
        let m = try model(fake)
        #expect(await m.openNotice(machine: mac, id: "t1", kind: .text, text: nil) == .copy(long))
    }

    // MARK: Shown at once (task 1802: a code opened from its notification showed only seconds later)

    @Test func aTappedTextShowsBeforeItsComputerAnswers() async throws {
        let fake = FakeBackend()
        await fake.set(mac, name: "MacBook", idle: 0, items: [makeItem("c", text: "801566", time: 100)])
        await fake.set(nd, name: "Nightdrive", idle: 0)
        await fake.setSlow(mac, .seconds(30))   // the phone's Tailscale waking, or a slow path
        let m = try model(fake)
        let opening = Task { await m.openNotice(machine: mac, id: "c", kind: .text, text: "801566") }
        // Long before the computer answers: the row is there and highlighted, from what the notification carried
        #expect(await eventually(within: .milliseconds(500)) { !m.received.isEmpty })
        #expect(m.received.map(\.item.id) == ["c"])
        #expect(m.received.first?.item.text == "801566")
        #expect(m.received.first?.machineName == "MacBook")
        #expect(m.highlighted == mac.absoluteString + "#c")
        opening.cancel()
        _ = await opening.value
    }

    @Test func aTappedNoticeAsksOnlyItsComputer() async throws {   // not every computer, waiting for the slowest
        let fake = FakeBackend()
        await fake.set(mac, name: "MacBook", idle: 0, items: [makeItem("c", text: "801566", time: t0.timeIntervalSince1970)])
        await fake.set(nd, name: "Nightdrive", idle: 0)
        await fake.setSlow(nd, .seconds(30))   // asleep: its request would run out of time
        let m = try model(fake)
        let start = ContinuousClock.now
        #expect(await m.openNotice(machine: mac, id: "c", kind: .text, text: "801566") == .copy("801566"))
        #expect(ContinuousClock.now - start < .seconds(5))
        #expect(!(await fake.calls).contains("items \(nd.host()!)"))
    }

    @Test func aNoticeFromAnAddressNoLongerKnownAsksEveryComputer() async throws {
        let fake = FakeBackend()
        await fake.set(mac, name: "MacBook", idle: 0, items: [makeItem("t1", text: "Milk, coffee", time: 100)])
        await fake.set(nd, name: "Nightdrive", idle: 0)
        let m = try model(fake)
        let gone = try #require(URL(string: "https://old.tail1234.ts.net/ferry/"))
        #expect(await m.openNotice(machine: gone, id: "t1", kind: .text, text: nil) == .gone)   // not the old one's
        #expect(await fake.calls.contains("items \(nd.host()!)"))
        #expect(m.received.map(\.item.id) == ["t1"])
        #expect(m.highlighted == nil)
    }

    @Test func aRowFromANoticeGoesWhenItsComputerHasntTheItem() async throws {   // copied elsewhere meanwhile
        let fake = FakeBackend()
        await fake.set(mac, name: "MacBook", idle: 0)
        await fake.set(nd, name: "Nightdrive", idle: 0)
        let m = try model(fake)
        #expect(await m.openNotice(machine: mac, id: "c", kind: .text, text: "801566") == .gone)
        #expect(m.received.isEmpty)
        #expect(m.highlighted == nil)
    }

    @Test func aRowFromANoticeBecomesTheComputersOwn() async throws {
        let fake = FakeBackend()
        let now = t0.timeIntervalSince1970
        await fake.set(mac, name: "MacBook", idle: 0, items: [makeItem("c", text: "801566", time: now - 10),
                                                             makeItem("t", text: "Milk, coffee", time: now - 20)])
        await fake.set(nd, name: "Nightdrive", idle: 0)
        let m = try model(fake)
        #expect(await m.openNotice(machine: mac, id: "t", kind: .text, text: "Milk, coffee") == .copy("Milk, coffee"))
        #expect(m.received.map(\.item.id) == ["c", "t"])   // once, with the computer's time
        #expect(m.received.last?.item.time == Date(timeIntervalSince1970: now - 20))
    }

    @Test func aCodeWhoseComputerSleepsShowsButIsntCopied() async throws {   // only the box says it is still there
        let fake = FakeBackend()
        await fake.set(mac, name: "MacBook", idle: 0)
        await fake.set(nd, name: "Nightdrive", idle: 0)
        await fake.setDown([mac])
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let m = try model(fake, defaults: defaults)
        #expect(await m.openNotice(machine: mac, id: "c", kind: .text, text: "801566") == .unreachable(name: "MacBook"))
        #expect(m.received.map(\.item.id) == ["c"])
        #expect(m.highlighted == mac.absoluteString + "#c")
        #expect(try model(fake, defaults: defaults).received.isEmpty)   // not kept: only a computer's answer is
        await fake.setDown([])
        await m.refresh()
        #expect(m.received.isEmpty)   // the computer has no such item
    }

    @Test func aLongTextOrAFileShowsOnlyFromTheBox() async throws {   // the notification has no whole text to show
        let fake = FakeBackend()
        await fake.set(mac, name: "MacBook", idle: 0)
        await fake.set(nd, name: "Nightdrive", idle: 0)
        await fake.setDown([mac])
        let m = try model(fake)
        _ = await m.openNotice(machine: mac, id: "t1", kind: .text, text: nil)
        _ = await m.openNotice(machine: mac, id: "f1", kind: .file, text: nil)
        #expect(m.received.isEmpty)
    }

    @Test func clearingTakesARowFromANotice() async throws {
        let fake = FakeBackend()
        await fake.set(mac, name: "MacBook", idle: 0)
        await fake.set(nd, name: "Nightdrive", idle: 0)
        await fake.setDown([mac])
        let m = try model(fake)
        _ = await m.openNotice(machine: mac, id: "t", kind: .text, text: "Milk, coffee")
        await m.clearReceived()
        #expect(m.received.isEmpty)
    }
}
