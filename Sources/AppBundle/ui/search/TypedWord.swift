/// A word as it was typed, slips of the fingers included: a letter that is wrong, missing or too many, or two that are swapped
struct TypedWord {
    /// What the other word is a part of, the best first
    enum Part: Comparable {
        /// Two or three words that name a thing: an app, a setting
        case name
        /// The names of what is around it: its workspace, its heading
        case place
        /// The title of a window, the note of a setting
        case sentence
    }

    /// How much of the other word was typed, the best first
    enum Extent: Comparable { case wholeWord, beginning }

    private let letters: [Unicode.Scalar]

    init(_ word: String) { letters = Array(word.unicodeScalars) }

    // The numbers behind both: `dev-docs/window-architecture.md`, "The search"

    /// With fewer letters, a slip leaves a single right one. With three it's often a guess, but otherwise the list is empty, and it's the owner's choice
    private static let fewestLettersWithASlip = 3
    /// A longer word may have one for each so many letters. With one for each three, a word of six letters fits eight times as often by chance
    private static let lettersForEachSlip = 4

    var slipsAllowed: Int {
        guard letters.count >= Self.fewestLettersWithASlip, letters.contains(where: \.properties.isAlphabetic) else { return 0 } // Another number is another thing
        return max(1, letters.count / Self.lettersForEachSlip)
    }

    typealias Match = (slips: Int, extent: Extent)

    /// nil: the other word doesn't begin with this one, not with so many slips either.
    ///
    /// The table of the edit distance ("optimal string alignment"), with a row for each letter of the other word: `row[n]` is the number of
    /// slips between that word so far and the first `n` letters that were typed. So the last cells of the rows are the distances to the
    /// beginnings of the word. A row whose cells are all over the limit ends it: for most words the second or the third one
    func match(_ word: Substring, slips limit: Int) -> Match? {
        // A word with too few letters can't be it. It has at least as many bytes, and those needn't be counted
        guard word.utf8.count >= letters.count - limit else { return nil }
        var row = Array(0 ... letters.count) // Nothing is read yet
        var (previous, beforePrevious) = (row, row)
        var fewest = letters.count
        var previousLetter: Unicode.Scalar? = nil
        for (index, letter) in word.unicodeScalars.enumerated() {
            (beforePrevious, previous, row) = (previous, row, beforePrevious)
            row[0] = index + 1
            var fewestOfTheRow = row[0]
            for (column, typed) in letters.enumerated() {
                var slips = min(previous[column] + (typed == letter ? 0 : 1), previous[column + 1] + 1, row[column] + 1)
                if column > 0, typed == previousLetter, letters[column - 1] == letter {
                    slips = min(slips, beforePrevious[column - 1] + 1)
                }
                row[column + 1] = slips
                fewestOfTheRow = min(fewestOfTheRow, slips)
            }
            if fewestOfTheRow > limit { break }
            fewest = min(fewest, row[letters.count])
            previousLetter = letter
        }
        if fewest > limit { return nil }
        return (slips: fewest, extent: row[letters.count] == fewest ? .wholeWord : .beginning)
    }
}

/// A typed word that begins nothing, while one search looks for it among the words of all entries. The commands have the same few words again and
/// again: each is compared once
struct MistypedWord {
    let typed: TypedWord
    private var known: [Substring: TypedWord.Match?] = [:]

    init(_ typed: TypedWord) { self.typed = typed }

    /// The closest of the words that this one begins, with no more slips than it may have
    mutating func closest(of words: [Substring]) -> TypedWord.Match? {
        let limit = typed.slipsAllowed
        var closest: TypedWord.Match? = nil
        for word in words {
            let match: TypedWord.Match?
            if let before = known[word] {
                match = before
            } else {
                match = typed.match(word, slips: limit)
                known.updateValue(match, forKey: word)
            }
            if let match, closest.map({ match < $0 }) ?? true { closest = match }
        }
        return closest
    }
}
