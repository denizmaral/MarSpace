import SwiftUI

/// How everything is: a light and a word. A click tells more
struct HealthButton: View {
    let title: String
    let isOn: Bool
    let hasTrouble: Bool
    let isOpen: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                Circle().fill(light).frame(width: 8, height: 8)
                Text(title).font(.body14.weight(.medium)).foregroundStyle(.text)
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background { Capsule().fill(.well).opacity(isOpen ? 1 : 0) }
            .contentShape(.capsule)
        }
        .buttonStyle(Pressed())
        .accessibilityHint("Shows what was checked")
    }

    private var light: Ink {
        if hasTrouble { return .waiting }
        return isOn ? .good : .faint
    }
}
