/// What the words of a value are, for those who write or look for one: agents, and whoever asks for the workspaces that are named
public indirect enum ValueForm: Equatable, Sendable {
    case text
    /// nil: every number that fits
    case integer(ClosedRange<Int>?)
    case workspaceName
    /// One of the words, else another form
    case oneOf([String], orElse: ValueForm? = nil)
    case list(of: ValueForm)
    /// `set 40`
    case word(String, followedBy: ValueForm)

    /// The names of workspaces in the words of such a value
    func workspaceNames(in words: [String]) -> [String] {
        switch self {
            case .text, .integer: []
            case .workspaceName: words
            case .oneOf(let known, let other): other?.workspaceNames(in: words.filter { !known.contains($0) }) ?? []
            case .list(let element): words.flatMap { element.workspaceNames(in: [$0]) }
            case .word(_, let value): value.workspaceNames(in: Array(words.dropFirst()))
        }
    }
}

/// A kind of value: how it's read, and what the user can write
struct ArgValue<Value>: Sendable {
    let form: ValueForm
    /// What the user can write, each of the words, or a placeholder in angle brackets
    let forms: [String]
    /// What the placeholder doesn't say
    var hint: String? = nil
    /// `-50` isn't a flag here
    var mayBeNegativeNumber: Bool = false
    /// Whether the word belongs to this value. It decides between the alternatives of a position, `read` says what is wrong with the word
    var takes: @Sendable (String) -> Bool = { _ in true }
    /// From the first word on: there is at least one
    let read: @Sendable (StrArrSlice) -> ParsedCliArgs<Value>

    var placeholder: String { forms.singleOrNil() ?? forms.joinedCliArgs }

    func map<Result>(_ transform: @escaping @Sendable (Value) -> Result) -> ArgValue<Result> {
        .init(form: form, forms: forms, hint: hint, mayBeNegativeNumber: mayBeNegativeNumber, takes: takes) { [read] in read($0).map(transform) }
    }
}

extension ArgValue {
    static func oneWord(_ placeholder: String, as form: ValueForm = .text, _ parse: @escaping @Sendable (String) -> ResOrStr<Value>) -> Self {
        .init(form: form, forms: [placeholder]) { .init(parse($0[0]), advanceBy: 1) }
    }

    /// All words up to the next flag, also if one of them is wrong: the ones behind it are no other arguments. At least one
    static func list<Element>(of element: ArgValue<Element>, distinct: Bool = false) -> Self where Value == [Element], Element: Equatable & Sendable {
        .init(form: .list(of: element.form), forms: [element.placeholder + "..."]) { words in
            let words = words.upToTheNextFlag
            var values: [Element] = []
            for word in words {
                switch element.read([word]).value {
                    case .success(let value) where distinct && values.contains(value): return .fail("Duplicate \(word.singleQuoted)", advanceBy: words.count)
                    case .success(let value): values.append(value)
                    case .failure(let message): return .fail(message, advanceBy: words.count)
                }
            }
            return .succ(values, advanceBy: words.count)
        }
    }

    /// All words to the end, flags too
    static func rest<Element>(of element: ArgValue<Element>) -> Self where Value == [Element] {
        .init(form: .list(of: element.form), forms: [element.placeholder + "..."]) { words in
            .init(words.toArray().mapAllOrFailure { element.read([$0]).value }, advanceBy: words.count)
        }
    }

    /// One of the words, else another value
    static func oneOf(_ words: KeyValuePairs<String, Value>, orElse other: Self) -> Self where Value: Sendable {
        let forms = other.forms + words.map(\.key)
        let value: @Sendable (String) -> Value? = { word in words.first { $0.key == word }?.value }
        return .init(form: .oneOf(words.map(\.key), orElse: other.form), forms: forms, hint: other.hint, mayBeNegativeNumber: other.mayBeNegativeNumber, takes: { value($0) != nil || other.takes($0) }) { given in
            if let value = value(given[0]) { return .succ(value, advanceBy: 1) }
            let read = other.read(given)
            return .init(read.value.mapError { $0 + possibleValues(forms.joinedCliArgs) }, advanceBy: read.advanceBy)
        }
    }

    /// A word that needs a value, e.g. `set 40`
    static func word(_ word: String, followedBy value: Self) -> Self {
        .init(form: .word(word, followedBy: value.form), forms: ["\(word) \(value.placeholder)"], takes: { $0 == word }) { words in
            guard words.count > 1 else { return .fail("\(word.singleQuoted) must be followed by \(value.placeholder)", advanceBy: 1) }
            let read = value.read(words.slice(1...).orDie())
            return .init(read.value, advanceBy: read.advanceBy + 1)
        }
    }
}

extension ArgValue where Value: CaseIterable & RawRepresentable & Sendable & Equatable, Value.RawValue == String {
    /// - Parameters:
    ///   - words: those that can be written here
    ///   - otherSpellings: still read, but not offered. A rule that names the word doesn't recognize them (`ArgRule.Given`)
    static func word(_: Value.Type, _ words: [Value] = Array(Value.allCases), otherSpellings: [String: Value] = [:]) -> Self {
        let parse: @Sendable (String) -> Value? = { word in words.first { $0.rawValue == word } ?? otherSpellings[word] }
        let forms = words.map(\.rawValue)
        return .init(form: .oneOf(forms), forms: forms, takes: { parse($0) != nil }) { .init(parse($0[0]).toResult(cantParse($0[0], possibleValues: forms.joinedCliArgs)), advanceBy: 1) }
    }
}

extension ArgValue where Value: FixedWidthInteger & Sendable {
    static func integer(_ placeholder: String, _ range: ClosedRange<Value> = .min ... .max) -> Self {
        // Of a kind that is larger than `Int`, or whose limits nobody declared, the parser says what fits
        let limits = range == .min ... .max ? nil : Int(exactly: range.lowerBound).flatMap { lower in Int(exactly: range.upperBound).map { lower ... $0 } }
        return .oneWord(placeholder, as: .integer(limits)) { word in
            guard let number = Value(word) else { return .failure("Can't convert \(word.singleQuoted) to \(placeholder)") }
            return range.contains(number) ? .success(number) : .failure("\(number) must be in range from \(range.lowerBound) to \(range.upperBound)")
        }
    }
}

extension ArgValue<String> {
    static func text(_ placeholder: String) -> Self { .oneWord(placeholder, Result.success) }
}

extension ArgValue<OpaqueWindowId> {
    static var windowId: Self { ArgValue<UInt64>.integer("<window-id>").map(OpaqueWindowId.init) }
}

extension ArgValue<WorkspaceName> {
    static var workspaceName: Self { .oneWord("<workspace-name>", as: .workspaceName, WorkspaceName.parse) }
}

extension ArgValue<[InterToken<InterVar>]> {
    static func interpolatedText(_ placeholder: String) -> Self {
        .oneWord(placeholder) { $0.interpolationTokens(interpolationChar: "%", ofInterVarType: InterVar.self) }
    }
}

extension String {
    public var isCliDashFlag: Bool { self != "--" && self != "-" && starts(with: "-") }

    var isNegativeNumber: Bool { first == "-" && dropFirst().first?.isNumber == true }
}

extension StrArrSlice {
    var upToTheNextFlag: StrArrSlice { slice(0 ..< (firstIndex(where: \.isCliDashFlag) ?? count)).orDie() }
}

func cantParse(_ word: String, possibleValues: String) -> String { "Can't parse \(word.singleQuoted)." + Common.possibleValues(possibleValues) }

private func possibleValues(_ values: String) -> String { "\nPossible values: \(values)" }

// todo reuse in config
public func parseEnum<T: RawRepresentable>(_ raw: String, _ _: T.Type) -> ResOrStr<T> where T.RawValue == String, T: CaseIterable {
    T(rawValue: raw).toResult(cantParse(raw, possibleValues: T.unionLiteral))
}
