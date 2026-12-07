import FerryServer
import SwiftUI

/// While files are dragged over the popover: a tile per device, and dropping on one sends there without changing the
/// device picked. The tiles only draw: one drop area over them all takes the drag (TileDropArea).
struct DropTiles: View {
    @Bindable var model: MenuModel
    /// Which tile the drag is over
    @Binding var targeted: String?
    /// The drag is over the tiles, so the popover keeps showing them while the area has it
    @Binding var inside: Bool
    let height: CGFloat

    @State private var frames: [String: CGRect] = [:]
    private nonisolated static let space = "dropTiles"

    private var devices: [Device] { model.devicesOnlineFirst }

    var body: some View {
        if devices.isEmpty {
            Text("No devices to send to yet: add one with Add Device.")
                .font(.callout).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: height)
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(devices) { device in tile(device) }
                }
                .padding(2)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: height)
            .coordinateSpace(.named(Self.space))
            .overlay {
                TileDropArea(frames: frames, open: { id in devices.first { $0.id == id }.map(open) ?? false },
                             targeted: $targeted, inside: $inside) { id, dropped in
                    guard let device = devices.first(where: { $0.id == id }) else { return }
                    Task {
                        let urls = await dropped.files()
                        if !urls.isEmpty { await model.send(.files(urls), to: device) }
                    }
                }
            }
        }
    }

    private func open(_ device: Device) -> Bool { model.takesFiles(device) }

    private func tile(_ device: Device) -> some View {
        DeviceTile(device: device, highlighted: targeted == device.id, open: open(device))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Drop here to send to \(device.name)")
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frames[device.id] = $0 }
    }
}
