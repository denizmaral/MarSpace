import SwiftUI

/// A box of rows (``paneRow()``) with hairlines between them. The one kind of box there is
struct Pane<Content: View>: View {
    var title: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                Text(title).font(.subtitle).foregroundStyle(.text).padding(.horizontal, 4).accessibilityAddTraits(.isHeader)
            }
            Group(subviews: content) { rows in
                VStack(spacing: 0) {
                    ForEach(rows) { row in
                        if row.id != rows.first?.id { Rectangle().fill(.line).frame(height: 1).padding(.leading, 16) }
                        row
                    }
                }
                .background(.pane, in: .rect(cornerRadius: Corner.pane, style: .continuous))
            }
        }
    }
}

extension View {
    func paneRow() -> some View {
        padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
    }
}

/// What it is on the left, its control on the right
struct LabeledRow<Trail: View>: View {
    let title: String
    @ViewBuilder let trail: Trail

    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(.body14).foregroundStyle(.text)
            Spacer(minLength: 12)
            trail
        }
        .paneRow()
    }
}

/// Words with a ground that travels to the chosen one
struct Segmented<Value: Hashable>: View {
    let title: String
    let options: [(value: Value, label: String)]
    @Binding var selection: Value
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let isSelected = option.value == selection
                Button { Motion.surface.run { selection = option.value } } label: {
                    Text(option.label)
                        .font(.caption13.weight(.medium))
                        .foregroundStyle(isSelected ? .text : .quiet)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                        .background {
                            if isSelected {
                                Capsule().fill(.chosen).shadow(color: .black.opacity(0.12), radius: 1.5, y: 0.5).matchedGeometryEffect(id: "ground", in: namespace)
                            }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(.well, in: .capsule)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// The one main button of a page
struct MainButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.body14.weight(.semibold)).foregroundStyle(.onAccent).lineLimit(1).padding(.horizontal, 18).frame(height: 36).background(.accent, in: .capsule)
        }
        .buttonStyle(Pressed())
    }
}

/// What is pressed gives way a little
struct Pressed: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.96 : 1).animation(Motion.press.allowed, value: configuration.isPressed)
    }
}

/// The mark of MarSpace: three tiles as it splits them
struct Mark: View {
    var body: some View {
        HStack(spacing: 2) {
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
            VStack(spacing: 2) {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                RoundedRectangle(cornerRadius: 2.5, style: .continuous).opacity(0.45)
            }
        }
        .foregroundStyle(.text)
        .frame(width: 20, height: 16)
        .accessibilityHidden(true)
    }
}
