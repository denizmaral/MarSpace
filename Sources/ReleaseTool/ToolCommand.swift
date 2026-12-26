let usageText = """
    USAGE, in the root of the repository:
      swift run -c release ReleaseTool build [--codesign-identity <id>] [--build-version <version>]
      swift run -c release ReleaseTool publish --notes <file> --codesign-identity <id> (--notary-profile <name> | --not-notarized)
                                               [--dry-run | --prerelease] [--accept-changed-signing-identity]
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
                let notarization: Notarization = switch (values[.notaryProfile], values[.notNotarized]) {
                    case (let profile?, nil): .byApple(profile: profile)
                    case (nil, _?): .without
                    default: throw .usage("publish needs either --notary-profile or --not-notarized")
                }
                let publication: Publication = switch (values[.dryRun], values[.prerelease]) {
                    case (nil, nil): .create
                    case (_?, nil): .dryRun
                    case (nil, _?): .prerelease
                    case (_?, _?): throw .usage("--dry-run publishes nothing, also no prerelease")
                }
                self = .publish(PublishOptions(
                    notes: notes,
                    codesignIdentity: identity,
                    notarization: notarization,
                    publication: publication,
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
        case notNotarized = "--not-notarized"
        case dryRun = "--dry-run"
        case prerelease = "--prerelease"
        case acceptChangedSigningIdentity = "--accept-changed-signing-identity"

        var commands: [String] {
            switch self {
                case .codesignIdentity: ["build", "publish"]
                case .buildVersion: ["build"]
                case .notes, .notaryProfile, .notNotarized, .dryRun, .prerelease, .acceptChangedSigningIdentity: ["publish"]
            }
        }

        var hasValue: Bool {
            switch self {
                case .codesignIdentity, .buildVersion, .notes, .notaryProfile: true
                case .notNotarized, .dryRun, .prerelease, .acceptChangedSigningIdentity: false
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
    var notarization: Notarization
    var publication: Publication
    var signingIdentityChange: SigningIdentityChange
}

/// Whether Apple notarizes the release, and what that asks of its signature
enum Notarization: Equatable {
    /// - Parameter profile: the name under which `notarytool store-credentials` put the credentials into the keychain
    case byApple(profile: String)
    /// For an identity that Apple notarizes nothing of, "Apple Development": macOS blocks the first launch after a download. It waives
    /// the Developer ID certificate and the notarization, nothing else that publish checks
    case without

    var signing: Signing {
        switch self {
            case .byApple: .release
            case .without: .local // As `build` signs, which is how such an app is tried before
        }
    }
}

enum Publication: Equatable {
    case create
    /// On GitHub, but no installed MarSpace is offered it (`ReleaseFeed.latest`): to try the update to the file itself. `gh release edit` makes
    /// it the latest release
    case prerelease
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

    var description: String {
        switch self {
            case .usage(let reason): "\(reason)\n\(usageText)"
            case .notTheRepository(let path): "\(path) isn't the root of the MarSpace repository"
            case .commandFailed(let command, let status): "'\(command)' ended with status \(status)"
            case .dirtyTree(let changes): "there are uncommitted files:\n\(changes)"
            case .invalidBuild(let reason): "the build isn't as it should be: \(reason)"
            case .refused(let reason): "not published: \(reason)"
            case .notNotarized(let reason): "not published, Apple didn't notarize the disk image: \(reason)"
        }
    }
}
