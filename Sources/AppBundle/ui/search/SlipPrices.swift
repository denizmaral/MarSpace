import CoreGraphics
import HotKey

/// How likely each slip of the fingers is, on the keyboard that is typed on: the letter beside the right one costs less than one far away.
///
/// The model is that of the owner's keyboard app: negative logarithms of probabilities, so that only how they compare matters. Its numbers are for a finger on a
/// phone, and are taken over as they are, but for ``spread``. What they do here: `dev-docs/window-architecture.md`, "The search"
struct SlipPrices {
    // Fitted there to typing errors that were made up, in three languages

    static let missing = 1.8
    /// A letter that nobody meant. On top comes how far it is from those beside it: a finger that touches two keys
    private static let tooMany = 2.5
    /// The most that a wrong letter costs: beyond the reach of a finger one key is as wrong as another
    private static let anyKey = 4.5

    // Not fitted there. 0.3 was compared with 1.0, which found less

    static let swapped = 0.3
    static let typedTwice = 1.2

    /// How far beside the middle of its key a finger lands, in widths of a letter (standard deviation). The app has another one for the height, in rows of a phone,
    /// which are higher than its keys are wide. Here a key is as high as it is wide
    private static let spread = 0.65

    private let middles: [Character: CGPoint]

    /// - Parameter typedBy: what a key types without modifiers
    init(_ keyboard: Keyboard, typedBy: (Key) -> Character?) {
        middles = Dictionary(
            keyboard.places.compactMap { place in typedBy(place.key).map { ($0, CGPoint(x: place.rect.midX, y: place.rect.midY)) } },
            uniquingKeysWith: { first, _ in first },
        )
    }

    @MainActor
    static var ofThisMac: Self { Self(.ofThisMac, typedBy: KeyLabels.character) }

    func wrong(_ typed: Character, insteadOf letter: Character) -> Double {
        guard let typed = middles[typed], let letter = middles[letter] else { return Self.anyKey }
        let (x, y) = ((typed.x - letter.x) / Self.spread, (typed.y - letter.y) / Self.spread)
        return min(Self.anyKey, (x * x + y * y) / 2)
    }

    /// If it's the letter at this index that is too many
    func tooMany(_ index: Int, of typed: [Character]) -> Double {
        let beside = [index - 1, index + 1].filter(typed.indices.contains).map { typed[$0] }
        if beside.contains(typed[index]) { return Self.typedTwice }
        return Self.tooMany + (beside.lazy.map { wrong(typed[index], insteadOf: $0) }.min() ?? Self.anyKey)
    }
}
