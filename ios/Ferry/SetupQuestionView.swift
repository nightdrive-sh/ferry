import FerryKit
import SwiftUI

/// Setup's question before it connects to a computer that may not be the owner's, in the place of its buttons. Not an
/// alert: the whole name has room here, and another link can replace it without one sheet waiting for another.
struct SetupQuestionView: View {
    let question: SetupQuestion
    let host: String
    let connect: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            // The host in one piece with its question, so VoiceOver reads them together
            Text("\(Text(verb)) \(Text(host).font(.mono(.headline)))?")
                .font(.headline).foregroundStyle(Theme.accent).multilineTextAlignment(.center)
            Text(why).font(.subheadline).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
            Button(action: connect) {
                Text(button).font(.system(size: 17, weight: .semibold))
                    .frame(maxWidth: .infinity).frame(height: 54)
                    .foregroundStyle(Theme.onPrimary).background(Theme.primary, in: .capsule)
            }
            .buttonStyle(.plain)
            .padding(.top, 6)
            Button("Cancel", action: cancel)
                .font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.primary)
                .frame(height: 44)
        }
        .padding(.horizontal, 20)
    }

    private var verb: String { question == .otherTailnet ? "Add" : "Connect to" }

    private var button: String { question == .otherTailnet ? "Add" : "Connect" }

    private var why: String {
        switch question {
        case .otherTailnet: "It's on another tailnet than your computers."
        case .firstComputer: "What you send from Ferry will go to it. Connect only if it's your computer."
        }
    }
}
