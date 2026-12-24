import Common
import SwiftUI

/// The field and what it finds. The arrow keys choose, ↩ or a click opens
struct SearchView: View {
    @Bindable var model: SearchModel
    let prompt: String
    @FocusState private var isTyping: Bool
    static let width: CGFloat = 600

    var body: some View {
        let found = model.found
        let chosen = model.chosen(of: found)?.target
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").font(.search).foregroundStyle(.faint).accessibilityHidden(true)
                TextField("Search", text: $model.query, prompt: Text(prompt).foregroundStyle(.faint))
                    .textFieldStyle(.plain).labelsHidden().font(.search).foregroundStyle(.text)
                    .focused($isTyping)
                    .onSubmit(model.openChosen)
                    .onKeyPress(.downArrow) { step(1) }
                    .onKeyPress(.upArrow) { step(-1) }
                    .onKeyPress(.tab) { step(1) }
            }
            .padding(.horizontal, 20)
            .frame(height: 60)
            if !found.isEmpty || !model.query.isEmpty { Rectangle().fill(.line).frame(height: PaneLine.height) }
            if found.isEmpty, !model.query.isEmpty {
                Text("Nothing has “\(model.query)” in it").font(.body14).foregroundStyle(.quiet).lineLimit(1).frame(height: 56)
            }
            VStack(spacing: 2) {
                ForEach(found) { entry in
                    SearchRow(entry: entry, isChosen: entry.target == chosen, choose: { model.choose(entry) }, open: { model.open(entry) })
                }
            }
            .padding(found.isEmpty ? 0 : 8)
        }
        .frame(width: Self.width)
        .floats(RoundedRectangle(cornerRadius: Corner.dialog, style: .continuous), shadow: 40)
        .onAppear { isTyping = true }
    }

    private func step(_ by: Int) -> KeyPress.Result {
        model.step(by)
        return .handled
    }
}

private struct SearchRow: View {
    let entry: Search.Entry
    let isChosen: Bool
    let choose: () -> Void
    let open: () -> Void
    private static let face: CGFloat = 24

    var body: some View {
        HStack(spacing: 12) {
            face.frame(width: Self.face, height: Self.face).accessibilityHidden(true)
            Text(entry.title).font(.body14).foregroundStyle(.text).layoutPriority(1)
            Text(entry.subtitle).font(.body14).foregroundStyle(.quiet)
            Spacer(minLength: 12)
            if case .window = entry.target {
                WorkspaceFace(name: entry.place).accessibilityLabel("Workspace \(entry.place)")
            } else {
                Text(entry.place).font(.caption13).foregroundStyle(.faint)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background { RoundedRectangle(cornerRadius: Corner.highlight, style: .continuous).fill(.well).opacity(isChosen ? 1 : 0) }
        .contentShape(.rect)
        .onContinuousHover { phase in if case .active = phase, !isChosen { choose() } }
        .onTapGesture(perform: open)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, open)
    }

    @ViewBuilder
    private var face: some View {
        switch entry.face {
            case .app(let url):
                if let icon = AppIconCache.bitmap(url, side: Int(Self.face * 2)) { Image(decorative: icon, scale: 2) }
            case .workspace(let name): WorkspaceFace(name: name)
            case .symbol(let name): Image(systemName: name).font(.subtitle).foregroundStyle(.quiet)
        }
    }
}
