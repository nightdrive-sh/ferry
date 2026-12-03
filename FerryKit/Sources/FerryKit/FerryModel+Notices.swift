import Foundation

/// A tapped notification: Ferry opens at its item, and a text comes back to be copied (docs/protocol.md ›
/// Notifications, › Codes and passwords).
extension FerryModel {
    /// Finds the notification's item and highlights it; a text comes back to be copied, from the notification when it
    /// carried the whole text, otherwise from the computer. machine is nil (or no longer in the list) when the
    /// notification came through an address the app no longer remembers (it was reinstalled, or its state reset): the
    /// item is then looked for by its id on every computer.
    ///
    /// A text the notification carried whole shows at once, before any computer answers (task 1802): opened from a
    /// notification, the phone's Tailscale is often still waking, and the code took seconds to appear. Only the
    /// notification's computer is asked then, not every one: a refresh waits for the slowest, and one that sleeps
    /// takes the request's whole timeout, twice with refreshWaking's second try.
    public func openNotice(machine: URL?, id: String?, kind: Item.Kind?, text: String?) async -> NoticeResult {
        guard let id else { return .shown }
        let known = machine.flatMap { m in list.machines.contains { $0.url == m } ? m : nil }
        // Only what a computer said counts: a row shown from the notification doesn't say the item is still in the box
        func find() -> Received? {
            received.first { r in
                r.item.id == id && (machine == nil || r.machine == machine) && !noticed.contains { $0.id == r.id }
            }
        }
        if find() == nil {
            if let known, kind == .text, let text { show(id: id, text: text, from: known) }
            await refreshWaking(known.map { [$0] })
        }
        let found = find()
        if let found {
            highlighted = found.id
        } else if !received.contains(where: { $0.id == highlighted }) {
            highlighted = nil   // the row shown from the notification went: its computer no longer has the item
        }
        // A code or a password leaves the box once copied: the computer hears of it after the copy, not before. One
        // that left already (15 minutes, or copied) isn't copied from its notification (docs/protocol.md › Codes and
        // passwords).
        if kind == .text, let text, !Secret.looksLike(text) || found != nil {
            if let found { Task { await copied(found) } }
            return .copy(text)
        }
        if let found, found.item.kind == .text {
            Task { await copied(found) }
            return .copy(found.item.text ?? "")
        }
        if found != nil { return .shown }
        if let machine, status[machine]?.reachable == false { return .unreachable(name: name(of: machine)) }
        return .gone
    }

    public func clearHighlight() { highlighted = nil }

    /// The notification's text as a row of its own, highlighted, until its computer's box replaces it. It has the time
    /// of the tap: the notification doesn't carry the item's.
    private func show(id: String, text: String, from machine: URL) {
        let r = Received(item: Item(id: id, to: .phone, kind: .text, time: now(), text: text), machine: machine,
                         machineName: name(of: machine))
        noticed.removeAll { $0.id == r.id }
        noticed.append(r)
        rebuild()
        highlighted = r.id
    }
}
