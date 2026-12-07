import FerryKit
import os
import SwiftUI

/// Ferry in the Share menu: what is being sent, a tile per device as the popover's DropTiles has them, and how the
/// send goes. A click on a tile sends there; the sheet closes by itself a moment after it went.
struct ShareSheet: View {
    @Bindable var model: MacShareModel
    let close: () -> Void
    let openFerry: () -> Void

    /// The share sheet takes the extension's size once, so it doesn't change with what it shows
    static let size = CGSize(width: 380, height: 352)
    /// How long "Sent to …" stays before the sheet closes, as on iOS
    static let sentHold: Duration = .seconds(2)

    @State private var hovered: String?
    private let log = Logger(subsystem: "fi.feature.ferry.mac.share", category: "share")

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch model.phase {
            case .sent(let to): done("checkmark.circle.fill", "Sent to \(to)")
            case .waiting(let to): done("clock.fill", "Waiting for \(to)", note: "It goes when \(to) is back.")
            default:
                header
                content.frame(maxHeight: .infinity)
                footer
            }
        }
        .padding(16)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Theme.background)
        .onChange(of: "\(model.phase), \(model.devices?.count ?? -1) devices", initial: true) { _, seen in
            // Whether the sandboxed extension reached the app, and how its send went: Console's only view of it
            log.notice("\(seen, privacy: .public)")
        }
        .task(id: model.phase) {
            switch model.phase {
            case .sent, .waiting: break
            default: return
            }
            try? await Task.sleep(for: Self.sentHold)
            if !Task.isCancelled { close() }
        }
    }

    private var header: some View {
        HStack(spacing: 11) {
            Image(systemName: model.sendsFiles ? "doc" : "text.alignleft")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Theme.accent)
                .frame(width: 36, height: 36)
                .background(Theme.tile, in: .rect(cornerRadius: 9))
            Text(model.summary ?? (model.payloads == nil ? "Preparing…" : ""))
                .font(.mono(.body))
                .foregroundStyle(model.summary == nil ? Theme.dim : Theme.text)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .noApp:
            message("Ferry isn't running.") {
                Button("Open Ferry", action: openFerry)
            }
        case .nothing:
            message("Nothing Ferry can send.") { EmptyView() }
        default:
            if let devices = model.devices {
                if devices.isEmpty {
                    message("No devices to send to yet: add one in Ferry with Add Device.") { EmptyView() }
                } else {
                    tiles(devices)
                }
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func tiles(_ devices: [MacShare.Device]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Send to").textCase(.uppercase).font(.system(size: 11, weight: .semibold)).tracking(1)
                .foregroundStyle(Theme.primary)
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(devices) { device in tile(device) }
                }
                .padding(2)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func tile(_ device: MacShare.Device) -> some View {
        let lit = model.canPick && hovered == device.id || model.picked == device.id && isSending
        return Button {
            Task { await model.pick(device.id) }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol(device.kind))
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(Theme.accent)
                Text(device.name).font(.mono(.subheadline, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                // A computer that sleeps gets it when it is back (the outbox); a phone always takes it (the box)
                if device.kind == .computer && !device.online {
                    Text("Asleep").font(.system(size: 10)).foregroundStyle(Theme.dim)
                }
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 84)
            .background(Theme.tile, in: .rect(cornerRadius: 12))
            .overlay {
                if lit { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.primary, lineWidth: 2) }
            }
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(!model.canPick)
        .opacity(device.kind == .computer && !device.online ? 0.6 : 1)
        .onHover { inside in hovered = inside ? device.id : (hovered == device.id ? nil : hovered) }
        .accessibilityLabel("Send to \(device.name)")
    }

    private var footer: some View {
        HStack(spacing: 10) {
            switch model.phase {
            case .sending(let p):
                Text("Sending…").font(.callout).foregroundStyle(Theme.text)
                if let p { ProgressView(value: p).tint(Theme.primary) } else { ProgressView().controlSize(.small) }
            case .failed(let why):
                Text(why).font(.callout).foregroundStyle(Theme.away).lineLimit(2)
                Spacer(minLength: 0)
                Button("Try Again") { Task { await model.retry() } }
            default:
                Spacer(minLength: 0)
            }
            // During a send the sheet may go: Ferry carries on with it
            Button(isSending ? "Close" : "Cancel", action: close).keyboardShortcut(.cancelAction)
        }
    }

    private var isSending: Bool {
        if case .sending = model.phase { return true }
        return false
    }

    /// The whole sheet turns into the confirmation, as on iOS
    private func done(_ symbol: String, _ title: LocalizedStringKey, note: LocalizedStringKey? = nil) -> some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 44, weight: .medium))
                .foregroundStyle(Theme.primary)
                .accessibilityHidden(true)
            Text(title).font(.system(.title3, weight: .semibold)).foregroundStyle(Theme.text)
            if let note { Text(note).font(.callout).foregroundStyle(Theme.dim) }
            if let summary = model.summary {
                Text(summary).font(.mono(.footnote)).foregroundStyle(Theme.dim).lineLimit(2).multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func message<Action: View>(_ text: String, @ViewBuilder action: () -> Action) -> some View {
        VStack(spacing: 12) {
            Text(text).font(.callout).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
            action()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func symbol(_ kind: MacShare.Device.Kind) -> String {
        switch kind {
        case .computer: "desktopcomputer"
        case .phone: "iphone"
        case .tablet: "ipad"
        }
    }
}
