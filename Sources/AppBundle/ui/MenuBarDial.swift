import AppKit
import SwiftUI

/// The focused workspace in the middle of a dial, two neighbors of the strip on each side. It turns to the next one: the tile stays, and
/// the names that pass it are cut out of it. If each name is a letter from A to Z or a digit, it's always equally wide, so nothing next to it
/// in the menu bar moves. Wider names get the room that the widest one in the strip needs
@MainActor
struct WorkspaceDial: View {
    let state: MenuBarState
    let from: MenuBarState?
    let progress: Double
    let color: Color

    /// The neighbors on each side
    nonisolated private static let reach = 2

    /// The look of a name by its distance from the middle: in the middle, a neighbor, the last one, gone
    private struct Look {
        let fontSize: CGFloat
        let opacity: CGFloat
    }

    private static let looks = [
        Look(fontSize: NameTile.fontSize, opacity: 1), Look(fontSize: 21, opacity: 0.65), Look(fontSize: 18, opacity: 0.3), Look(fontSize: 18, opacity: 0),
    ]

    /// Between two names
    private static let gap: CGFloat = 6

    /// Without the gap. In the middle the name is on the tile
    private static func width(_ name: String, at distance: Int) -> CGFloat {
        distance == 0 ? NameTile.width(name) : textWidth(name, size: looks[distance].fontSize, weight: .semibold)
    }

    /// The widest letter or digit at each distance
    private static let widestLetters: [CGFloat] = looks.indices.map { distance in
        "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".lazy.map { width(String($0), at: distance) }.max() ?? 0
    }

    /// Where the places are. Each one has room for the widest letter and for the widest name of the strip, whichever of them is there
    private struct Places {
        /// From the middle of the dial to the middle of each look's place
        let distances: [CGFloat]
        let widths: [CGFloat]

        @MainActor
        init(_ strip: [WorkspacePicture]) {
            widths = looks.indices.map { distance in
                if distance > reach { return 0 }
                return strip.lazy.map { WorkspaceDial.width($0.name, at: distance) }.reduce(widestLetters[distance], max) + gap
            }
            var distances: [CGFloat] = [0]
            for index in widths.indices.dropFirst() { distances.append(distances[index - 1] + (widths[index - 1] + widths[index]) / 2) }
            self.distances = distances
        }

        var width: CGFloat { widths[0] + 2 * widths.dropFirst().reduce(0, +) }

        /// - Parameter step: how many workspaces it is away from the middle, negative on the left
        func x(_ step: CGFloat) -> CGFloat { width / 2 + (step < 0 ? -1 : 1) * WorkspaceDial.between(distances, abs(step)) }
    }

    /// - Parameter step: between two of the values while the dial turns. Beyond the last one: the last one
    nonisolated private static func between(_ values: [CGFloat], _ step: CGFloat) -> CGFloat {
        let index = min(Int(step), values.count - 1)
        return lerp(values[index], values[min(index + 1, values.count - 1)], min(1, step - CGFloat(index)))
    }

    /// The five places as far as they have a workspace (see ``MenuBarItemContent/workspaceSlots(_:_:)``)
    static func slots(_ strip: [WorkspacePicture]) -> [WorkspaceSlot] {
        guard let focused = strip.firstIndex(where: \.isFocused) else { return [] }
        let places = Places(strip)
        return (-reach ... reach).compactMap { step in
            guard strip.indices.contains(focused + step) else { return nil }
            let (x, half) = (places.x(CGFloat(step)), places.widths[abs(step)] / 2)
            return WorkspaceSlot(name: strip[focused + step].name, minX: x - half, maxX: x + half)
        }
    }

    private struct Name {
        let name: String
        let step: CGFloat
        let opacity: CGFloat
    }

    /// A workspace that comes or goes with the change is where it would be among the others
    private func names(_ t: CGFloat) -> [Name] {
        let (old, new) = ((from ?? state).strip, state.strip)
        let entries = stripEntries(from: old, to: new)
        let (oldIndices, newIndices) = (old.firstIndexByName, new.firstIndexByName)
        let oldFocus = (index: old.firstIndex(where: \.isFocused) ?? 0, entry: entries.firstIndex { $0.from?.isFocused == true } ?? 0)
        let newFocus = (index: new.firstIndex(where: \.isFocused) ?? 0, entry: entries.firstIndex { $0.to?.isFocused == true } ?? 0)
        return entries.enumerated().map { index, entry in
            let oldStep = entry.from.flatMap { oldIndices[$0.name] }.map { $0 - oldFocus.index } ?? index - oldFocus.entry
            let newStep = entry.to.flatMap { newIndices[$0.name] }.map { $0 - newFocus.index } ?? index - newFocus.entry
            return Name(
                name: entry.name,
                step: lerp(CGFloat(oldStep), CGFloat(newStep), t),
                opacity: lerp(entry.from == nil ? 0 : 1, entry.to == nil ? 0 : 1, t),
            )
        }
    }

    var body: some View {
        let t = CGFloat(progress)
        let (old, new) = (Places((from ?? state).strip), Places(state.strip))
        let width = lerp(old.width, new.width, t)
        let tileWidth = lerp(NameTile.width((from ?? state).focusedWorkspace?.name ?? ""), NameTile.width(state.focusedWorkspace?.name ?? ""), t)
        let midY = MenuBarItemContent.height / 2
        let tile = NameTile.path(CGRect(x: (width - tileWidth) / 2, y: midY - NameTile.height / 2, width: tileWidth, height: NameTile.height))
        let names = names(t).filter { abs($0.step) < CGFloat(Self.looks.count - 1) }.map { name in
            let distance = abs(name.step)
            return (
                text: Text(name.name).font(.system(size: Self.between(Self.looks.map(\.fontSize), distance), weight: distance < 0.5 ? .bold : .semibold, design: .rounded)),
                at: CGPoint(x: lerp(old.x(name.step), new.x(name.step), t), y: midY),
                opacity: name.opacity * Self.between(Self.looks.map(\.opacity), distance),
            )
        }
        return Canvas { context, _ in
            var outside = context
            outside.clip(to: tile, options: .inverse)
            for name in names {
                outside.opacity = name.opacity
                outside.draw(name.text.foregroundStyle(color), at: name.at, anchor: .center)
            }
            context.drawLayer { layer in
                layer.fill(tile, with: .color(color))
                layer.clip(to: tile)
                layer.blendMode = .destinationOut
                for name in names {
                    layer.opacity = name.opacity
                    layer.draw(name.text.foregroundStyle(.black), at: name.at, anchor: .center)
                }
            }
        }
        .frame(width: width, height: MenuBarItemContent.height)
    }
}
