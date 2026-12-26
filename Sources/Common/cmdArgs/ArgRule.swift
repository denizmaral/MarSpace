/// What the arguments of a command need of each other. Checked once all of them are read (`parseSpecificCmdArgs`)
enum ArgRule: Equatable, Sendable {
    /// - Parameter agentsMean: what is given for an agent that gives none of them. nil: it's refused like everybody else
    case atLeastOne([ArgName], agentsMean: Given? = nil)
    case atMostOne([ArgName])
    /// The first one can't do without the second one
    case needs(Given, Given)
    case excludes(Given, Given)
    /// Nothing else goes with it, also no argument that the command gets later
    /// - Parameter hint: what to write instead
    case alone(ArgName, except: [ArgName] = [], hint: String? = nil)
    /// With the first one, the second one has only one value
    case single(ArgName, ArgName)

    /// An argument, or some values of it
    struct Given: Equatable, Sendable {
        let name: ArgName
        /// As the user writes them, and only these: another spelling (`ArgValue.word`) isn't recognized. nil: whatever the value is
        let words: [String]?
    }

    static func needs(_ name: ArgName, _ other: ArgName) -> Self { .needs(.any(name), .any(other)) }
    /// Nothing but these values of the other one
    static func needs<Value: RawRepresentable<String>>(_ name: ArgName, _ other: ArgName, in values: [Value]) -> Self { .needs(.any(name), .init(other, values)) }
    static func excludes<Value: RawRepresentable<String>>(_ name: ArgName, _ other: ArgName, in values: [Value]) -> Self { .excludes(.any(name), .init(other, values)) }
}

extension ArgRule.Given {
    init<Value: RawRepresentable<String>>(_ name: ArgName, _ values: [Value]) { self.init(name: name, words: values.map(\.rawValue)) }
    static func any(_ name: ArgName) -> Self { .init(name: name, words: nil) }
}

/// The words that the user gave for each argument, a flag has none
typealias GivenArgs = [ArgName: [String]]

extension ArgRule {
    /// - Parameters:
    ///   - declared: all arguments of the command. The texts name them in this order
    ///   - label: how the texts call an argument
    /// - Returns: nil if the arguments keep to the rule
    func violation(by given: GivenArgs, declared: [ArgName], label: (ArgName) -> String) -> String? {
        func text(_ argument: Given) -> String {
            guard let words = argument.words else { return label(argument.name) }
            let values = words.singleOrNil() ?? words.joinedCliArgs
            return argument.name.rawValue.isCliDashFlag ? "\(argument.name.rawValue) \(values)" : values
        }
        switch self {
            case .atLeastOne(let names, _):
                return names.contains { given[$0] != nil } ? nil : "One of these arguments is mandatory: \(names.map(label).joined(separator: ", "))"
            case .atMostOne(let names):
                let conflicting = names.filter { given[$0] != nil }
                return conflicting.count <= 1 ? nil : "Conflicting arguments: \(conflicting.map(label).joined(separator: ", "))"
            case .needs(let argument, let other):
                guard argument.isAmong(given), !other.areAll(of: given) else { return nil }
                return "\(text(argument)) requires \(text(other))"
            case .excludes(let argument, let other):
                return argument.isAmong(given) && other.isAmong(given) ? "\(text(argument)) is incompatible with \(text(other))" : nil
            case .alone(let name, let exceptions, let hint):
                guard given[name] != nil else { return nil }
                let conflicting = declared.filter { given[$0] != nil && $0 != name && !exceptions.contains($0) }
                return conflicting.isEmpty ? nil : "\(label(name)) is incompatible with \(conflicting.map(label).joined(separator: ", "))" + (hint.map { ".\n\($0)" } ?? "")
            case .single(let name, let other):
                return given[name] == nil || (given[other]?.count ?? 0) <= 1 ? nil : "\(label(name)) allows only one value of \(label(other))"
        }
    }
}

extension ArgRule.Given {
    fileprivate func isAmong(_ given: GivenArgs) -> Bool {
        guard let givenWords = given[name] else { return false }
        return words.map { !Set($0).isDisjoint(with: givenWords) } ?? true
    }

    fileprivate func areAll(of given: GivenArgs) -> Bool {
        guard let givenWords = given[name] else { return false }
        return words.map { Set($0).isSuperset(of: givenWords) } ?? true
    }
}
