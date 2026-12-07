import FerryKit
import SwiftUI

/// T: a text or link typed here. It waits for Copy on the computer, so it doesn't replace what was just copied there.
/// The computer is picked in the title: with the keyboard up the sheet covers the bar's chip, and closing the sheet to
/// reach it lost the text (#2222). The text is the bar's draft: a swipe down keeps it for the next Aa, Cancel throws it
/// away on purpose, Send empties it.
struct ComposeSheet: View {
    @Bindable var model: FerryModel
    @Binding var text: String
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var many: Bool { model.list.machines.count > 1 }

    var body: some View {
        NavigationStack {
            TextField("Text or link", text: $text, axis: .vertical)
                .font(.mono(.body))
                .foregroundStyle(Theme.text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .lineLimit(3...10)
                .focused($focused)
                .accessibilityIdentifier("composeText")
                .padding(14)
                .background(Theme.card, in: .rect(cornerRadius: 14))
                .padding(.horizontal, 16)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(Theme.background)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", role: .cancel) {
                            text = ""
                            dismiss()
                        }
                    }
                    ToolbarItem(placement: .principal) { title }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Send", systemImage: "paperplane") {
                            let t = text
                            text = ""
                            dismiss()
                            Task { await model.send(.text(t, clip: false)) }
                        }
                        .disabled(empty)
                    }
                }
        }
        .presentationDetents([.medium])
        .onAppear { focused = true }
    }

    /// "Send to X", and with more than one computer a menu of them, the same as the bar's chip
    @ViewBuilder private var title: some View {
        let label = Text("Send to \(model.name(of: model.target))").font(.headline).foregroundStyle(Theme.text)
        if many {
            Menu { MachineMenuItems(model: model) } label: {
                HStack(spacing: 5) {
                    label
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.dim)
                }
            }
            // As the chip: a new menu for each computer, so the closing menu doesn't morph into the old width
            .id(model.target)
            .accessibilityLabel("Send to \(model.name(of: model.target)), change computer")
            .accessibilityIdentifier("composeTarget")
        } else {
            label
        }
    }
}
