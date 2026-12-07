import Foundation
import Testing
@testable import FerryKit

@Suite struct SetupAddressTests {
    let full = URL(string: "https://nightdrive.tail1.ts.net/ferry/")!

    @Test func qrCodeURL() {
        #expect(SetupAddress.parse("https://nightdrive.tail1.ts.net/ferry/") == .url(full))
    }

    @Test func missingSlash() {
        #expect(SetupAddress.parse("https://nightdrive.tail1.ts.net/ferry") == .url(full))
    }

    @Test func hostOnly() {
        #expect(SetupAddress.parse("nightdrive.tail1.ts.net") == .url(full))
        #expect(SetupAddress.parse("  NightDrive.tail1.ts.net/ ") == .url(full))
    }

    @Test func httpBecomesHttps() {
        #expect(SetupAddress.parse("http://nightdrive.tail1.ts.net/ferry/") == .url(full))
    }

    @Test func bareName() {
        #expect(SetupAddress.parse(" nightdrive ") == .bareName("nightdrive"))
        #expect(SetupAddress.parse("office-pc") == .bareName("office-pc"))
    }

    @Test func mockKeepsItsSchemeAndPort() {   // the simulator's mock answers plain HTTP on localhost
        #expect(SetupAddress.parse("http://127.0.0.1:47271/ferry/") == .url(URL(string: "http://127.0.0.1:47271/ferry/")!))
    }

    @Test func addLink() {   // what Add Device's QR code holds since the nightdrive.sh page
        #expect(SetupAddress.parse("https://nightdrive.sh/ferry/add#https://nightdrive.tail1.ts.net/ferry/") == .url(full))
        #expect(SetupAddress.parse("https://nightdrive.sh/ferry/add/#https://nightdrive.tail1.ts.net/ferry/") == .url(full))
        #expect(SetupAddress.parse("https://NightDrive.sh/ferry/add#nightdrive.tail1.ts.net") == .url(full))
        #expect(SetupAddress.parse("https://nightdrive.sh/ferry/add#https%3A%2F%2Fnightdrive.tail1.ts.net%2Fferry%2F") == .url(full))
        #expect(SetupAddress.parse("https://nightdrive.sh/ferry/add#http://127.0.0.1:47271/ferry/")
            == .url(URL(string: "http://127.0.0.1:47271/ferry/")!))
    }

    @Test func addLinkWithoutAComputer() {
        #expect(SetupAddress.parse("https://nightdrive.sh/ferry/add") == .invalid)
        #expect(SetupAddress.parse("https://nightdrive.sh/ferry/add#") == .invalid)
        #expect(SetupAddress.parse("https://nightdrive.sh/ferry/add#https://nightdrive.sh/ferry/add") == .invalid)
        #expect(SetupAddress.parse("https://nightdrive.sh/ferry/add#not a host!") == .invalid)
    }

    @Test func linkForAComputer() {
        let link = SetupAddress.link(for: full)
        #expect(link.absoluteString == "https://nightdrive.sh/ferry/add#https://nightdrive.tail1.ts.net/ferry/")
        #expect(SetupAddress.parse(link.absoluteString) == .url(full))
        #expect(SetupAddress.isLink(link))
        #expect(!SetupAddress.isLink(full))
    }

    @Test func shortName() {   // "Waiting for nightdrive…" before the computer has said its own name
        #expect(SetupAddress.shortName(full) == "nightdrive")
        #expect(SetupAddress.shortName(URL(string: "http://127.0.0.1:47273/ferry/")!) == "127.0.0.1")
    }

    /// FER-07: a link or a typed address takes the app to a computer on the tailnet only, never to any HTTPS server a
    /// link names (it would get the clipboard, photos and files sent there).
    @Test func addLinkToAServerOffTheTailnetIsRefused() {
        #expect(SetupAddress.parse("https://nightdrive.sh/ferry/add#https://muu.example/ferry/") == .notTailnet("muu.example"))
        #expect(SetupAddress.parse("https://nightdrive.sh/ferry/add#nightdrive.tail1.ts.net.evil.example")
            == .notTailnet("nightdrive.tail1.ts.net.evil.example"))
        #expect(SetupAddress.parse("https://nightdrive.sh/ferry/add#http://192.168.1.20:47270/ferry/") == .notTailnet("192.168.1.20"))
    }

    @Test func typedAddressOffTheTailnetIsRefused() {
        #expect(SetupAddress.parse("example.com") == .notTailnet("example.com"))
        #expect(SetupAddress.parse("https://Evil.Example/ferry/") == .notTailnet("evil.example"))
        #expect(SetupAddress.parse("100.101.102.103") == .notTailnet("100.101.102.103"))
        #expect(SetupAddress.parse("ts.net") == .notTailnet("ts.net"))
        #expect(SetupAddress.parse("tail1.ts.net") == .notTailnet("tail1.ts.net"))   // a tailnet, not a machine on it
        #expect(SetupAddress.parse("nightdrivets.net") == .notTailnet("nightdrivets.net"))
    }

    @Test func onTheTailnet() {
        #expect(SetupAddress.isTailnet(full))
        #expect(SetupAddress.isTailnet(URL(string: "https://NightDrive.Tail1.TS.NET/ferry/")!))
        #expect(SetupAddress.isTailnet(URL(string: "http://127.0.0.1:47271/ferry/")!))   // the simulator's mock
        #expect(SetupAddress.isTailnet(URL(string: "http://localhost:47271/ferry/")!))
        #expect(!SetupAddress.isTailnet(URL(string: "http://nightdrive.tail1.ts.net/ferry/")!))   // tailscale serve is HTTPS
        #expect(!SetupAddress.isTailnet(URL(string: "https://muu.example/ferry/")!))
        #expect(!SetupAddress.isTailnet(URL(string: "https://tail1.ts.net/ferry/")!))
        #expect(!SetupAddress.isTailnet(URL(string: "https://nightdrive.tail1.ts.net.evil.example/ferry/")!))
        #expect(!SetupAddress.isTailnet(URL(string: "https://192.168.1.20/ferry/")!))
        #expect(!SetupAddress.isTailnet(URL(string: "file:///ferry/")!))
    }

    @Test func tailnet() {
        #expect(SetupAddress.tailnet(of: full) == "tail1.ts.net")
        #expect(SetupAddress.tailnet(of: URL(string: "https://NightDrive.Tail1.TS.net/ferry/")!) == "tail1.ts.net")
        #expect(SetupAddress.tailnet(of: DemoBackend.macBook) == "demo.invalid")
        #expect(SetupAddress.tailnet(of: URL(string: "http://127.0.0.1:47271/ferry/")!) == "127.0.0.1")
        #expect(SetupAddress.tailnet(of: URL(string: "http://localhost:47271/ferry/")!) == "localhost")
    }

    @Test func invalid() {
        #expect(SetupAddress.parse("not a host!") == .invalid)
        #expect(SetupAddress.parse("") == .invalid)
        #expect(SetupAddress.parse("   ") == .invalid)
        #expect(SetupAddress.parse("https://") == .invalid)
    }
}
