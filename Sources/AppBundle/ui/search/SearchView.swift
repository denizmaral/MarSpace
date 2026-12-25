import Common
import SwiftUI

/// The field and what it finds. The arrow keys choose, ↩ or a click opens
struct SearchView: View {
    @Bindable var model: SearchModel
    @FocusState private var isTyping: Bool
    /// The rows also move under a mouse that lies still: that chooses nothing
    @State private var mouse = NSEvent.mouseLocation
    static let width: CGFloat = 600
    /// With as many rows as it shows at once
    static let greatestHeight = fieldHeight + PaneLine.height + highestList
    private static let fieldHeight: CGFloat = 60
    private static let space: CGFloat = 2
    private static let edge: CGFloat = 8
    /// With it the search fits into the smallest window of MarSpace (`WindowPagesTest`)
    private static let highestList: CGFloat = 440

    var body: some View {
        let found = model.found
        ScrollViewReader { list in
            VStack(spacing: 0) {
                field(list)
                if !found.isEmpty || !model.query.isEmpty { Rectangle().fill(.line).frame(height: PaneLine.height) }
                if found.isEmpty, !model.query.isEmpty {
                    Text("Nothing has “\(model.query)” in it").font(.body14).foregroundStyle(.quiet).lineLimit(1).frame(height: 56)
                }
                if !found.isEmpty { rows(found) }
            }
            .onAppear {
                isTyping = true
                scroll(list, to: model.chosen(of: found))
            }
            .onChange(of: model.query) { scroll(list, to: model.chosen(of: found)) }
        }
        .frame(width: Self.width)
        .floats(RoundedRectangle(cornerRadius: Corner.dialog, style: .continuous), .dialog)
    }

    private func field(_ list: ScrollViewProxy) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").font(.search).foregroundStyle(.faint).accessibilityHidden(true)
            TextField("Search", text: $model.query, prompt: Text(model.scope.prompt).foregroundStyle(.faint))
                .textFieldStyle(.plain).labelsHidden().font(.search).foregroundStyle(.text)
                .focused($isTyping)
                .onSubmit(model.openChosen)
                .onKeyPress(.downArrow) { step(1, list) }
                .onKeyPress(.upArrow) { step(-1, list) }
                .onKeyPress(.tab) { step(1, list) }
        }
        .padding(.horizontal, 20)
        .frame(height: Self.fieldHeight)
    }

    private func rows(_ found: [Search.Entry]) -> some View {
        let chosen = model.chosen(of: found)?.target
        let (height, isAll) = Self.height(of: found)
        return ScrollView {
            LazyVStack(spacing: Self.space) {
                ForEach(found) { entry in
                    VStack(spacing: 0) {
                        if let section = entry.section { SearchHeading(title: section) }
                        SearchRow(entry: entry, isChosen: entry.target == chosen, point: { point(at: entry) }, open: { model.open(entry) })
                    }
                }
            }
            .padding(Self.edge)
        }
        .scrollDisabled(isAll)
        .frame(height: height)
        .clipShape(.rect(cornerRadii: .init(bottomLeading: Corner.dialog, bottomTrailing: Corner.dialog), style: .continuous))
    }

    /// So many windows leave the first command in sight, or half of it: one sees that there is more
    static let windowsAboveTheCommands = Int((highestList - edge - 2 * SearchHeading.height - SearchRow.height / 2) / (SearchRow.height + space))

    /// If not all of it fits, it ends in the middle of a row: one sees that it goes on
    static func height(of found: [Search.Entry]) -> (CGFloat, isAll: Bool) {
        var (bottom, cut) = (edge, edge)
        for entry in found {
            if entry.section != nil { bottom += SearchHeading.height }
            let middle = bottom + SearchRow.height / 2
            if middle <= highestList { cut = middle }
            bottom += SearchRow.height + space
        }
        let all = bottom - space + edge
        return all <= highestList ? (all, true) : (cut, false)
    }

    private func point(at entry: Search.Entry) {
        let now = NSEvent.mouseLocation
        if now == mouse { return }
        mouse = now
        model.choose(entry)
    }

    private func step(_ by: Int, _ list: ScrollViewProxy) -> KeyPress.Result {
        scroll(list, to: model.step(by))
        return .handled
    }

    /// The chosen one is in sight. The mouse is where it was
    private func scroll(_ list: ScrollViewProxy, to chosen: Search.Entry?) {
        mouse = NSEvent.mouseLocation
        if let chosen { list.scrollTo(chosen.id) }
    }
}

/// Over the first row of a section
private struct SearchHeading: View {
    let title: String
    static let height: CGFloat = 34

    var body: some View {
        Text(title).font(.caption13.weight(.medium)).foregroundStyle(.faint).lineLimit(1)
            .padding(.horizontal, 12).padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .bottomLeading)
            .frame(height: Self.height, alignment: .bottom)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct SearchRow: View {
    let entry: Search.Entry
    let isChosen: Bool
    /// The mouse is over it
    let point: () -> Void
    let open: () -> Void
    static let height: CGFloat = 42

    var body: some View {
        HStack(spacing: 12) {
            face.frame(width: WorkspaceFace.size, height: WorkspaceFace.size).accessibilityHidden(true)
            Text(entry.title).font(.body14).foregroundStyle(.text).layoutPriority(1)
            Text(entry.subtitle).font(.body14).foregroundStyle(.quiet)
            Spacer(minLength: 12)
            if case .window = entry.target {
                WorkspaceFace(name: entry.place).accessibilityLabel("Workspace \(entry.place)")
            } else {
                if !entry.place.isEmpty { Text(entry.place).font(.caption13).foregroundStyle(.faint) }
                if !entry.keys.isEmpty { Text(entry.keys).font(.caption13).foregroundStyle(.quiet).layoutPriority(1) }
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: Self.height)
        .background { RoundedRectangle(cornerRadius: Corner.highlight, style: .continuous).fill(.well).opacity(isChosen ? 1 : 0) }
        .contentShape(.rect)
        .onContinuousHover { phase in if case .active = phase, !isChosen { point() } }
        .onTapGesture(perform: open)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, open)
    }

    @ViewBuilder
    private var face: some View {
        switch entry.face {
            case .app(let url):
                if let icon = AppIconCache.bitmap(url, side: Int(WorkspaceFace.size * 2)) { Image(decorative: icon, scale: 2) }
            case .workspace(let name): WorkspaceFace(name: name)
            case .symbol(let name): Image(systemName: name).font(.subtitle).foregroundStyle(.quiet)
        }
    }
}
