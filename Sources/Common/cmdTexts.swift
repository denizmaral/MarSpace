/// What the page of a command says about it (`docs/marspace-*.adoc`)
struct CmdTexts: Sendable {
    let purpose: String
    /// What only agents have to be told
    let forAgents: String?
    /// The descriptions of the flags
    let flags: [String: String]
}

/// The purpose of each command of the CLI
public let cmdPurposes: [(command: String, purpose: String)] = cmdTextsGenerated
    .filter { subcommandParsers[$0.key] != nil }
    .map { ($0.key, $0.value.purpose) }
    .sorted { $0.0 < $1.0 }
