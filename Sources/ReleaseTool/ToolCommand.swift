let usageText = """
    USAGE, in the root of the repository:
      swift run -c release ReleaseTool build [--codesign-identity <id>] [--build-version <version>]
      swift run -c release ReleaseTool publish --notes <file> --codesign-identity <id> --notary-profile <name>
                                               [--dry-run] [--accept-changed-signing-identity]
    """

enum ToolCommand: Equatable {
    case build(BuildOptions)
    case publish(PublishOptions)

    init(_ arguments: [String]) throws(ReleaseError) {
        var flags = arguments.dropFirst()
        var values: [Flag: String] = [:]
        while let argument = flags.popFirst() {
            guard let flag = Flag(rawValue: argument), flag.commands.contains(arguments.first ?? "") else {
                throw .usage("unknown argument '\(argument)'")
            }
            if flag.hasValue {
                guard let value = flags.popFirst(), !value.hasPrefix("--") else { throw .usage("\(argument) needs a value") }
                values[flag] = value
            } else {
                values[flag] = ""
            }
        }
        switch arguments.first {
            case "build":
                self = .build(BuildOptions(
                    codesignIdentity: values[.codesignIdentity] ?? BuildOptions.defaultCodesignIdentity,
                    version: values[.buildVersion],
                ))
            case "publish":
                guard let notes = values[.notes] else { throw .usage("publish needs --notes") }
                // No default: the certificate that build uses by default is self-signed, no update could be signed by it
                guard let identity = values[.codesignIdentity] else { throw .usage("publish needs --codesign-identity") }
                // The name under which `notarytool store-credentials` put the credentials into the keychain
                guard let profile = values[.notaryProfile] else { throw .usage("publish needs --notary-profile") }
                self = .publish(PublishOptions(
                    notes: notes,
                    codesignIdentity: identity,
                    notaryProfile: profile,
                    publication: values[.dryRun] != nil ? .dryRun : .create,
                    signingIdentityChange: values[.acceptChangedSigningIdentity] != nil ? .accept : .refuse,
                ))
            default:
                throw .usage("expected 'build' or 'publish'")
        }
    }

    private enum Flag: String {
        case codesignIdentity = "--codesign-identity"
        case buildVersion = "--build-version"
        case notes = "--notes"
        case notaryProfile = "--notary-profile"
        case dryRun = "--dry-run"
        case acceptChangedSigningIdentity = "--accept-changed-signing-identity"

        var commands: [String] {
            switch self {
                case .codesignIdentity: ["build", "publish"]
                case .buildVersion: ["build"]
                case .notes, .notaryProfile, .dryRun, .acceptChangedSigningIdentity: ["publish"]
            }
        }

        var hasValue: Bool {
            switch self {
                case .codesignIdentity, .buildVersion, .notes, .notaryProfile: true
                case .dryRun, .acceptChangedSigningIdentity: false
            }
        }
    }
}

struct BuildOptions: Equatable {
    static let defaultCodesignIdentity = "aerospace-codesign-certificate"

    var codesignIdentity: String
    /// nil: the version of xcode/project.yml
    var version: String?
}

struct PublishOptions: Equatable {
    var notes: String
    var codesignIdentity: String
    var notaryProfile: String
    var publication: Publication
    var signingIdentityChange: SigningIdentityChange
}

enum Publication: Equatable {
    case create
    /// Everything but the release on GitHub
    case dryRun
}

/// What publish does with a build that the latest release wouldn't accept as its update
enum SigningIdentityChange: Equatable {
    case refuse
    case accept
}

enum ReleaseError: Error, CustomStringConvertible {
    case usage(String)
    case notTheRepository(String)
    case commandFailed(command: String, status: Int32)
    case dirtyTree(String)
    case invalidBuild(String)
    case refused(String)
    case notNotarized(String)
    case download(String)

    var description: String {
        switch self {
            case .usage(let reason): "\(reason)\n\(usageText)"
            case .notTheRepository(let path): "\(path) isn't the root of the MarSpace repository"
            case .commandFailed(let command, let status): "'\(command)' ended with status \(status)"
            case .dirtyTree(let changes): "there are uncommitted files:\n\(changes)"
            case .invalidBuild(let reason): "the build isn't as it should be: \(reason)"
            case .refused(let reason): "not published: \(reason)"
            case .notNotarized(let reason): "not published, Apple didn't notarize the disk image: \(reason)"
            case .download(let reason): "can't download the latest release: \(reason)"
        }
    }
}
