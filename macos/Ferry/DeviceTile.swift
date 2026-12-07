import FerryServer
import SwiftUI

/// A device's tile: what a drag is dropped on (DropTiles) and what files waiting in Ferry's window are sent to with a
/// click (FilesWaiting).
struct DeviceTile: View {
    let device: Device
    /// Outlined: the drag is over it, or the pointer
    let highlighted: Bool
    /// Takes files now (`MenuModel.takesFiles`); dimmed when not
    let open: Bool

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: device.kind.symbol)
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(Theme.accent)
            Text(device.name).font(.mono(.subheadline, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 96)
        .background(Theme.tile, in: .rect(cornerRadius: 12))
        .overlay {
            if highlighted { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.primary, lineWidth: 2) }
        }
        .opacity(open ? 1 : 0.4)
    }
}

extension Device.Kind {
    var symbol: String {
        switch self {
        case .computer: "desktopcomputer"
        case .phone: "iphone"
        case .tablet: "ipad"
        }
    }
}

extension MenuModel {
    /// The devices as the tiles and the Dock menu list them: online first, the order within each the device list's
    var devicesOnlineFirst: [Device] {
        devices.filter(\.online) + devices.filter { !$0.online }
    }

    /// A computer has to answer now; a phone takes what waits in the box when it wakes. One send at a time.
    func takesFiles(_ device: Device) -> Bool {
        (device.kind != .computer || device.online) && !isSending
    }
}
