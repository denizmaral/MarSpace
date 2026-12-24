import SwiftUI

/// Where a new window goes, as pictures of it
struct PlacementChoices: View {
    @Binding var placement: NewWindowPlacement

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ForEach(NewWindowPlacement.allCases, id: \.self) { choice in
                PlacementPicture(placement: choice, isChosen: choice == placement) { Motion.surface.run { placement = choice } }
            }
        }
    }
}

/// Two windows and a new one. Under the mouse, the new one comes in again
private struct PlacementPicture: View {
    let placement: NewWindowPlacement
    let isChosen: Bool
    let choose: () -> Void
    @State private var hasNew = true
    @State private var plays = 0
    private static let corner: CGFloat = 13

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 12) {
                GeometryReader { geometry in
                    let windows = placement.example(in: geometry.size, hasNew: hasNew)
                    ZStack(alignment: .topLeading) {
                        window(windows.large, isNew: false)
                        window(windows.focused, isNew: false)
                        window(windows.new, isNew: true).scaleEffect(hasNew ? 1 : 0.7).opacity(hasNew ? 1 : 0)
                    }
                }
                .padding(8)
                .frame(height: 112)
                .background(.desktop, in: .rect(cornerRadius: Self.corner, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: Self.corner, style: .continuous).strokeBorder(isChosen ? .accent : .line, lineWidth: isChosen ? 2 : 1) }
                Text(placement.title).font(.caption13).foregroundStyle(isChosen ? .text : .quiet).multilineTextAlignment(.center)
            }
            .contentShape(.rect)
        }
        .buttonStyle(Pressed())
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .onPointer { inside in if inside { plays += 1 } }
        .task(id: plays) {
            guard plays > 0 else { return }
            hasNew = false
            try? await Task.sleep(for: .milliseconds(180)) // Long enough to see the two alone
            Motion.settle.run { hasNew = true }
        }
    }

    private func window(_ rect: CGRect, isNew: Bool) -> some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(isNew ? .accent : .windowFill)
            .strokeBorder(.windowEdge, lineWidth: isNew ? 0 : 0.75)
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
    }
}

extension NewWindowPlacement {
    /// The focused window is the small one on the right: so each placement does something else
    fileprivate func example(in size: CGSize, hasNew: Bool) -> (large: CGRect, focused: CGRect, new: CGRect) {
        let gap: CGFloat = 5
        func column(_ x: CGFloat, _ width: CGFloat) -> CGRect { CGRect(x: x, y: 0, width: max(width, 0), height: size.height) }
        func halves(_ rect: CGRect) -> (top: CGRect, bottom: CGRect) {
            let height = max((rect.height - gap) / 2, 0)
            return (CGRect(x: rect.minX, y: 0, width: rect.width, height: height), CGRect(x: rect.minX, y: height + gap, width: rect.width, height: height))
        }
        let large = (size.width - gap) * 0.6
        let (left, right) = (column(0, large), column(large + gap, size.width - large - gap))
        switch self {
            case .dwindle: return (left, hasNew ? halves(right).top : right, halves(right).bottom)
            case .balanced: return (hasNew ? halves(left).top : left, right, halves(left).bottom)
            case .i3:
                let third = (size.width - 2 * gap) / 3
                let new = column(2 * (third + gap), third)
                return hasNew ? (column(0, third), column(third + gap, third), new) : (left, right, new)
        }
    }
}
