import Foundation

/// Where a push subscription may point: the push services browsers subscribe with, and Ferry's relay
/// (docs/protocol.md › Notifications, linux/ferry/endpoints.py).
///
/// An api/subscribe's endpoint is where this computer later POSTs, so any https address would let whatever can
/// subscribe here have the computer post to an address of its choosing, one on its own network included. Only these
/// hosts are taken, on https's own port, and a push service's redirect isn't followed (`Outbound.push`).
enum PushServices {
    /// A host, or with a leading dot every host under that domain (Firefox's and Edge's endpoints are on numbered hosts)
    static let hosts = [
        "push.nightdrive.sh",            // Ferry's relay: the iPhone app's subscriptions (relay/README.md)
        "web.push.apple.com",            // Safari, and a page added to an iPhone's Home Screen
        "fcm.googleapis.com",            // Chrome, Android's browsers
        "android.googleapis.com",        // Chrome's older endpoints, still answered
        ".push.services.mozilla.com",    // Firefox (updates.push.services.mozilla.com)
        ".notify.windows.com",           // Edge (wns2-….notify.windows.com)
    ]

    /// Whether endpoint is a push service's address this computer will post to. Read as `URL` reads it, since that is
    /// what the push is posted to.
    static func allows(_ endpoint: String) -> Bool {
        guard let url = URL(string: endpoint), url.scheme == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443,
              let host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty else { return false }
        return hosts.contains { host == $0 || ($0.hasPrefix(".") && host.hasSuffix($0)) }
    }
}
