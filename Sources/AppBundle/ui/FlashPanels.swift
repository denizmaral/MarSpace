/// Panels that are shown for a moment and fade out. The next flash uses them again, also while they still fade
@MainActor
final class FlashPanels<Panel: AnyObject> {
    private(set) var panels: [Panel] = []
    private let make: () -> Panel
    private let remove: (Panel) -> Void
    private let fadeOut: (_ panels: [Panel], _ completion: @escaping @MainActor () -> Void) -> Void
    /// The number of the newest flash: the panels are its
    private var newest: UInt = 0

    init(
        make: @escaping () -> Panel,
        remove: @escaping (Panel) -> Void,
        fadeOut: @escaping (_ panels: [Panel], _ completion: @escaping @MainActor () -> Void) -> Void,
    ) {
        self.make = make
        self.remove = remove
        self.fadeOut = fadeOut
    }

    /// A panel for each of the items, until it has faded out
    func flash<Item>(_ items: [Item], show: (Panel, Item) -> Void) {
        newest &+= 1 // Before anything is done to a panel
        let flash = newest
        while panels.count < items.count { panels.append(make()) }
        let shown = Array(panels.prefix(items.count))
        for (panel, item) in zip(shown, items) { show(panel, item) }
        panels.dropFirst(items.count).forEach(remove)
        fadeOut(shown) { [weak self] in
            // A fade that a newer flash replaces is completed too, by macOS right when that one begins
            guard let self, flash == newest else { return }
            shown.forEach(remove)
        }
    }
}
