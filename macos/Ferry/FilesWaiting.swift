import FerryServer
import SwiftUI

/// Files dropped on Ferry's Dock icon, waiting in its window: a tile per device, and a click sends them there. One
/// click more than a drop on the menu bar icon, because the Dock takes a drop only on the icon itself, not on its
/// menu's items.
struct FilesWaiting: View {
    @Bindable var model: MenuModel
    let height: CGFloat

    @State private var hovered: String?

    private var files: [URL] { model.filesWaiting }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: files.count == 1 ? "doc" : "doc.on.doc").foregroundStyle(Theme.dim)
                Text(files.count == 1 ? files[0].lastPathComponent : String(localized: "\(files.count) files"))
                    .font(.mono(.footnote)).foregroundStyle(Theme.text)
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Cancel") { model.filesWaiting = [] }
                    .buttonStyle(.plain).foregroundStyle(Theme.dim).controlSize(.small)
            }
            .padding(.horizontal, 8)
            if model.devices.isEmpty {
                Text("No devices to send to yet: add one with Add Device.")
                    .font(.callout).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: height)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        ForEach(model.devicesOnlineFirst) { device in tile(device) }
                    }
                    .padding(2)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: height)
            }
        }
    }

    private func tile(_ device: Device) -> some View {
        let open = model.takesFiles(device)
        return Button {
            send(to: device)
        } label: {
            DeviceTile(device: device, highlighted: open && hovered == device.id, open: open)
                .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(!open)
        .onHover { hovered = $0 ? device.id : (hovered == device.id ? nil : hovered) }
        .accessibilityLabel("Send to \(device.name)")
    }

    /// The send bar shows how it goes, as for a drop on a tile
    private func send(to device: Device) {
        let urls = files
        model.filesWaiting = []
        Task { await model.send(.files(urls), to: device) }
    }
}
