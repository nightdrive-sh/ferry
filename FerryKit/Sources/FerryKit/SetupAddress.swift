import Foundation

/// What setup is given, a scanned QR code or a typed name, turned into a computer's base URL.
public enum SetupAddress {
    public enum Parsed: Equatable, Sendable {
        case url(URL)
        /// A name without its tailnet ("nightdrive"): the app asks the resolver for the full one (MagicDNS).
        case bareName(String)
        /// An address, but not of a computer on a tailnet: refused, whoever's link it came in (FER-07).
        case notTailnet(String)
        case invalid
    }

    static let mount = "/ferry/"

    /// The page Add Device's QR code links to: with the app installed it is a universal link that opens the app, and
    /// without, the page says what is needed. The computer's address is in the fragment, so the site never receives it.
    public static let addPage = URL(string: "https://nightdrive.sh/ferry/add")!

    /// What Add Device's QR code holds for the computer at `base`.
    public static func link(for base: URL) -> URL {
        URL(string: addPage.absoluteString + "#" + base.absoluteString)!
    }

    /// The add page, with a computer in its fragment or not.
    public static func isLink(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), ["https", "http"].contains(url.scheme?.lowercased() ?? "") else { return false }
        return (host == addPage.host || host == "www." + addPage.host!)
            && url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == "ferry/add"
    }

    public static func parse(_ input: String) -> Parsed {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.contains(where: \.isWhitespace) else { return .invalid }
        // The add page's link (Add Device's QR code today); a bare address is what older computers show
        if let url = URL(string: s), isLink(url) {
            guard let fragment = URLComponents(string: s)?.fragment?.removingPercentEncoding, !fragment.isEmpty,
                  !(URL(string: fragment).map(isLink) ?? false)
            else { return .invalid }
            return parse(fragment)
        }
        if !s.contains("://") && !s.contains(".") && !s.contains("/") {
            return isLabel(s) ? .bareName(s) : .invalid
        }
        guard var c = URLComponents(string: s.contains("://") ? s : "https://" + s),
              let host = c.host?.lowercased(), !host.isEmpty, host.split(separator: ".").allSatisfy({ isLabel(String($0)) })
        else { return .invalid }
        c.host = host
        // tailscale serve is HTTPS only; plain HTTP stays only for this device itself, where the simulator's mock runs
        if c.scheme?.lowercased() != "http" || !isLocal(host) { c.scheme = "https" }
        let path = c.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        c.path = path.isEmpty ? mount : "/\(path)/"
        c.query = nil
        c.fragment = nil
        guard let url = c.url else { return .invalid }
        return isTailnet(url) ? .url(url) : .notTailnet(host)
    }

    /// Where the app may connect: a machine's MagicDNS name on a tailnet (`<machine>.<tailnet>.ts.net`, over HTTPS, as
    /// `tailscale serve` publishes Ferry), or this device itself, where the simulator's mock answers plain HTTP. A link
    /// anyone can send, or another computer's `api/machines`, must not take the clipboard, photos and files to any
    /// other server (FER-07).
    public static func isTailnet(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased(), let scheme = url.scheme?.lowercased() else { return false }
        if isLocal(host) { return scheme == "http" || scheme == "https" }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        return scheme == "https" && labels.count >= 4 && labels.suffix(2) == ["ts", "net"]
            && labels.allSatisfy { isLabel(String($0)) }
    }

    /// The tailnet an address is on (`tail1234.ts.net`), to tell the owner's from another's: Tailscale Funnel puts anyone's
    /// ts.net name on the internet, so the name alone doesn't say whose computer it is. The demo's computers are on one
    /// of their own, and a local address is its own (the UI tests' other tailnet is `localhost` beside `127.0.0.1`).
    static func tailnet(of url: URL) -> String? {
        guard let host = url.host()?.lowercased() else { return nil }
        if isLocal(host) { return host }
        return host.split(separator: ".").suffix(DemoBackend.isDemo(url) ? 2 : 3).joined(separator: ".")
    }

    private static func isLocal(_ host: String) -> Bool { host == "127.0.0.1" || host == "localhost" }

    /// What a computer is called before it has said its own name: its host's first label, or the whole address.
    public static func shortName(_ url: URL) -> String {
        guard let host = url.host() else { return url.absoluteString }
        return host.allSatisfy { $0.isNumber || $0 == "." } ? host : String(host.split(separator: ".").first ?? "")
    }

    private static func isLabel(_ s: String) -> Bool {
        !s.isEmpty && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }
}
