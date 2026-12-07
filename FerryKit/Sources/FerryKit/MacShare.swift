import Foundation

/// Ferry's Share extension on the Mac (Share › Ferry) and the app that sends for it. The extension is sandboxed and
/// can't run the server, which is what knows how to send (a phone's send waits in its box, a sleeping computer's in
/// its outbox), so it shows the app's devices and asks the app to send: over a Mach port named in their App Group
/// (MacSharePort), the IPC a sandboxed extension may use. Files go as copies in the group's container, which the app
/// sends from and then removes (MacShareDesk).
public enum MacShare {
    /// The Mac's App Group: team-prefixed, which a Developer ID app may use without a provisioning profile (iOS's
    /// `group.fi.feature.ferry` would need one)
    public static let appGroup = "279G2UNHPN.fi.feature.ferry"
    /// A sandboxed process may only look up ports named under its App Group
    public static let portName = appGroup + ".share"
    /// The folder in the group's container the extension copies files into
    public static let folderName = "Share"

    /// The share folder in the group's container, nil where the process isn't in the group
    public static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?.appending(path: folderName)
    }

    /// A device as the extension shows it: the app's device list (FerryServer's Device), without what it doesn't need
    public struct Device: Codable, Sendable, Equatable, Identifiable {
        public enum Kind: String, Codable, Sendable { case computer, phone, tablet }
        /// The short tailnet name
        public var id: String
        public var name: String
        public var kind: Kind
        public var online: Bool

        public init(id: String, name: String, kind: Kind, online: Bool) {
            self.id = id
            self.name = name
            self.kind = kind
            self.online = online
        }
    }

    /// How a send goes, as the popover's own sends do (MenuModel's SendState)
    public enum State: Codable, Sendable, Equatable {
        /// The fraction sent, nil while unknown
        case sending(Double?)
        /// To the device of this name
        case sent(String)
        /// For the computer of this name, which is asleep or off: it goes when that one is back
        case waiting(String)
        /// Why not
        case failed(String)
    }

    /// One share to one device: its texts first, then its files
    public struct Send: Codable, Sendable, Equatable {
        /// Made by the extension, so asking again (after a timeout) doesn't send twice
        public var id: String
        public var device: String
        public var texts: [String]
        /// Paths of the copies in the share folder
        public var files: [String]

        public init(id: String, device: String, texts: [String], files: [String]) {
            self.id = id
            self.device = device
            self.texts = texts
            self.files = files
        }
    }

    /// Every ask gets the devices back; with `send` it starts that send, with `follow` it hears how that one goes
    public struct Request: Codable, Sendable, Equatable {
        public var send: Send?
        public var follow: String?

        public init(send: Send? = nil, follow: String? = nil) {
            self.send = send
            self.follow = follow
        }
    }

    public struct Reply: Codable, Sendable, Equatable {
        /// nil until the app has asked the server
        public var devices: [Device]?
        /// The send started or followed; nil when the app knows no such send
        public var state: State?
        /// Another send is going (the popover's, or another share's)
        public var busy: Bool

        public init(devices: [Device]?, state: State?, busy: Bool) {
            self.devices = devices
            self.state = state
            self.busy = busy
        }
    }
}
