import Common

/// What a number of the settings can be: a static value next to its field in ``Settings``. The control offers these values, and
/// ``Settings/compile(keyForCharacter:)`` keeps a saved one within them, without changing what is saved. They are the choice that
/// the window of MarSpace offers, not what the engine could do: where one has another reason, it's at the field
struct SettingLimits: Sendable {
    enum Unit: String {
        case percent = "%"
        case points = "pt"
        case milliseconds = "ms"
    }

    let range: ClosedRange<Int>
    let unit: Unit
    /// The control offers the multiples of it
    let step: Int

    init(_ range: ClosedRange<Int>, _ unit: Unit, step: Int = 1) {
        self.range = range
        self.unit = unit
        self.step = step
    }
}
