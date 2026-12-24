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

    /// One of four letters may be a slip. With three letters and a slip only two right ones are left, and they fit something that nobody meant
    /// most of the time: `dev-docs/window-architecture.md`, "The search", has the numbers
    private static let lettersForASlip = 4
    /// A sentence has more words that fit by chance than a name. A letter more makes up for it
    private static let furtherLettersInASentence = 1

    func slipsAllowed(in part: Part) -> Int {
        guard letters.contains(where: \.properties.isAlphabetic) else { return 0 } // Another number is another thing
        return (part == .sentence ? letters.count - Self.furtherLettersInASentence : letters.count) / Self.lettersForASlip
    }

    /// The closest of the words that this one begins with at most so many slips.
    ///
    /// The table of the edit distance ("optimal string alignment"), with a row for each letter of the other word: `row[n]` is the number of
    /// slips between that word so far and the first `n` letters that were typed. So the last cells of the rows are the distances to the
    /// beginnings of the word. A row whose cells are all over the limit ends it: for most words the second or the third one
    func closest(of words: [Substring], slips limit: Int) -> (slips: Int, extent: Extent)? {
        let nothingRead = Array(0 ... letters.count)
        var (row, previous, beforePrevious) = (nothingRead, nothingRead, nothingRead)
        var closest: (slips: Int, extent: Extent)? = nil
        // A word with too few letters can't be it. It has at least as many bytes, and those needn't be counted
        for word in words where word.utf8.count >= letters.count - limit {
            row = nothingRead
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
            if fewest > limit { continue }
            let match = (slips: fewest, extent: row[letters.count] == fewest ? Extent.wholeWord : .beginning)
            if closest.map({ match < $0 }) ?? true { closest = match }
        }
        return closest
    }
}
