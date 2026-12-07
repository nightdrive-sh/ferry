import AppKit
import FerryKit
import FerryServer
import QuickLook
import SwiftUI

/// The popover: Received, then the device and the bar that sends to it.
struct MenuView: View {
    @Bindable var model: MenuModel

    static let width: CGFloat = 360
    static let rowHeight: CGFloat = 50
    static let listHeight: CGFloat = 420

    @State private var confirmingClear = false
    @State private var preview: URL?
    /// The drag is over the popover, or over its device tiles' drop area (which has it then, not the popover)
    @State private var overPopover = false
    @State private var overTiles = false
    @State private var overTile: String?

    private var dragging: Bool {
        model.draggingOverIcon || overPopover || overTiles || showTiles
    }

    #if DEBUG
    private let showTiles = UserDefaults.standard.bool(forKey: "showDropTiles")
    #else
    private let showTiles = false
    #endif

    /// The list's height, which the tiles keep so the popover doesn't jump while a drag comes and goes
    private var listHeight: CGFloat {
        let rows = CGFloat(model.received.count + model.waiting.count) * (Self.rowHeight + 2)
        let heading: CGFloat = model.waiting.isEmpty || model.received.isEmpty ? 0 : Self.headingHeight
        return min(rows + heading, Self.listHeight)
    }

    /// RECEIVED under the sends that wait
    static let headingHeight: CGFloat = 34

    var body: some View {
        VStack(spacing: 8) {
            if model.page == .addDevice {
                addDevice
            } else {
                main
            }
        }
        .padding(12)
        .frame(width: Self.width)
        .quickLookPreview($preview)
        // Only to know a drag is over the popover: it never takes the drop, the tiles' drop area does (TileDropArea)
        .onDrop(of: DroppedFiles.contentTypes, isTargeted: $overPopover) { _ in false }
    }

    @ViewBuilder private var main: some View {
            header
            if SetupStep.needed(model) {
                SetupStep(model: model)
            } else if dragging {
                DropTiles(model: model, targeted: $overTile, inside: $overTiles, height: max(listHeight, 200))
            } else if !model.filesWaiting.isEmpty {
                FilesWaiting(model: model, height: max(listHeight, 200))
            } else {
                NotificationsLine(model: model)
                received
            }
            // Under a step too, disabled, so the popover doesn't jump in size when the step clears
            SendBar(model: model)
                .padding(.top, 6)
                .disabled(SetupStep.needed(model))
    }

    @ViewBuilder private var addDevice: some View {
        HStack {
            Button {
                model.page = .main
            } label: {
                Label("Received", systemImage: "chevron.left")
            }
            .buttonStyle(.plain).foregroundStyle(Theme.accent)
            Spacer()
            Text("ADD DEVICE").font(.mono(.caption, weight: .bold)).tracking(1.5).foregroundStyle(Theme.primary)
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        AddDeviceView(model: model)
    }

    private var more: some View {
        Menu {
            Button("Add Device…") { model.page = .addDevice }
            Button("Settings…") { SettingsWindow.show(model: model) }
                .keyboardShortcut(",")
            Button("Check for Updates…") {
                model.closePopover()
                Updates.shared.checkForUpdates()
            }
            Divider()
            Button("Quit Ferry") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(Theme.dim)
        .accessibilityLabel("More")
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            // The sends that wait come first and name the list; the received ones get a heading of their own below
            Text(SetupStep.needed(model) ? "FERRY" : dragging ? "DROP TO SEND" : !model.filesWaiting.isEmpty ? "SEND TO"
                    : model.waiting.isEmpty ? "RECEIVED" : "WAITING")
                .font(.mono(.caption, weight: .bold)).tracking(1.5)
                .foregroundStyle(Theme.primary)
            Spacer()
            if dragging || SetupStep.needed(model) || !model.filesWaiting.isEmpty {
                EmptyView()
            } else if confirmingClear {
                Text("Clear ^[\(model.received.count) item](inflect: true)?").font(.callout).foregroundStyle(Theme.text)
                    .lineLimit(1).fixedSize()
                Button("Cancel") { confirmingClear = false }
                Button("Clear", role: .destructive) {
                    confirmingClear = false
                    Task { await model.clear() }
                }
            } else if !model.received.isEmpty && model.waiting.isEmpty {
                clearButton
            }
            // The question needs the row's width; the menu is back once it is answered
            if !confirmingClear { more }
        }
        .controlSize(.small)
        .padding(.horizontal, 8)
        .frame(height: 24)
        // A question left unanswered goes away by itself
        .task(id: confirmingClear) {
            guard confirmingClear else { return }
            try? await Task.sleep(for: .seconds(5))
            confirmingClear = false
        }
    }

    /// Received's Clear: it asks in the header, where the question has room
    private var clearButton: some View {
        Button("Clear") { confirmingClear = true }
            .buttonStyle(.plain).foregroundStyle(Theme.dim).controlSize(.small)
    }

    // MARK: Received

    @ViewBuilder private var received: some View {
        if model.received.isEmpty && model.waiting.isEmpty {
            VStack(spacing: 4) {
                Text("Things your devices send appear here.")
                Text("On your iPhone, Send Clipboard sends what you copied to this Mac.")
            }
            .font(.callout).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
        } else {
            TimelineView(.everyMinute) { context in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(model.waiting) { send in
                            WaitingRow(send: send, now: context.date) { Task { await model.cancel(send) } }
                        }
                        if !model.waiting.isEmpty && !model.received.isEmpty {
                            HStack {
                                Text("RECEIVED").font(.mono(.caption, weight: .bold)).tracking(1.5)
                                    .foregroundStyle(Theme.primary)
                                Spacer()
                                if !confirmingClear { clearButton }
                            }
                            .padding(.horizontal, 8)
                            .frame(height: Self.headingHeight, alignment: .bottom)
                        }
                        ForEach(model.received, id: \.id) { item in
                            ReceivedRow(item: item, now: context.date, thumbnail: model.thumbnail(for: item)) { action in
                                act(action, on: item)
                            }
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                // The list grows with its rows, up to a height, and then scrolls
                .frame(height: listHeight)
            }
        }
    }

    private func act(_ action: RowAction, on item: BoxItem) {
        switch action {
        case .copy:
            model.copy(item)
        case .openLink:
            if let url = WebLink.url(in: item.text ?? "") { NSWorkspace.shared.open(url) }
        case .open:
            if let file = model.file(of: item) { NSWorkspace.shared.open(file) }
        case .showInFinder:
            if let file = model.file(of: item) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
        case .quickLook:
            preview = model.file(of: item)
        case .remove:
            Task { await model.remove(item) }
        case .gone:
            Task { await model.refresh() }
        }
    }
}
