import FerryKit
import SwiftUI

/// Where a send goes, above Send Clipboard: the computer in use. With more than one, a tap opens iOS's own menu for
/// another, for one send; a hand pick is outlined until that send.
struct MachineChip: View {
    @Bindable var model: FerryModel

    private var many: Bool { model.list.machines.count > 1 }

    var body: some View {
        if many {
            Menu { MachineMenuItems(model: model) } label: { chip }
            // A new menu for each computer: the closing menu morphs back into the label at its old width, and a longer
            // name was cut off at both ends (glass gone) until that finished
            .id(model.target)
            .accessibilityLabel("Send to \(model.name(of: model.target)), change computer")
        } else {
            chip.accessibilityLabel("Sends to \(model.name(of: model.target))")
        }
    }

    private var chip: some View {
        HStack(spacing: 7) {
            Circle().fill(model.target.flatMap { model.status[$0] }?.reachable == false ? Theme.away : Theme.online)
                .frame(width: 8, height: 8)
            Text(model.name(of: model.target)).font(.mono(.subheadline, weight: .medium)).foregroundStyle(Theme.text)
            if many {
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.dim)
            }
        }
        .padding(.horizontal, 13)
        .frame(height: 34)
        .glassEffect(.regular.interactive(), in: .capsule)
        .contentShape(.capsule)
        .overlay {
            if model.manual != nil { Capsule().strokeBorder(Theme.primary, lineWidth: 1.5) }
        }
    }
}

/// The computers to send to, as menu items: the bar's chip and the text sheet's title share them. A pick is the
/// hand pick for one send, as the chip's outline shows.
struct MachineMenuItems: View {
    @Bindable var model: FerryModel

    var body: some View {
        Section("Send to") {
            ForEach(TargetRule.order(model.list.machines, status: model.status), id: \.url) { m in
                // A menu item reads its label as icon, title and subtitle
                // One that is asleep can be picked too: the send waits on the phone until it is back
                Button { model.manual = m.url } label: {
                    if m.url == model.target { Image(systemName: "checkmark") }
                    Text(m.name)
                    Text(model.status[m.url]?.reachable == false ? "can't reach · it waits"
                         : TargetRule.usedLabel(model.status[m.url]))
                }
            }
        }
    }
}
