import Common
import Foundation
import Security

public enum CodeIdentityError: Error, Equatable, CustomStringConvertible {
    /// Not there, not code, or not signed
    case unreadable(path: String, status: OSStatus)
    /// Signed, but not by the identity that is required. It tells nothing about whether the code was changed after that: macOS can
    /// answer this for a damaged app too. Only a check against its own identity tells that
    case requirementFailed(path: String)
    /// Not signed, or changed after it was signed
    case invalid(path: String, status: OSStatus)

    public var description: String {
        switch self {
            case .unreadable(let path, let status): "can't read the signature of \(path): \(message(status))"
            case .requirementFailed(let path): "\(path) doesn't satisfy the requirement: \(message(errSecCSReqFailed))"
            case .invalid(let path, let status): "the signature of \(path) doesn't hold: \(message(status))"
        }
    }

    private func message(_ status: OSStatus) -> String {
        "\(SecCopyErrorMessageString(status, nil) as String? ?? "unknown error") (\(status))"
    }
}

/// Which code may replace which: the designated requirement of a signed app. macOS keys the permission to control the
/// windows to it, and only the holder of the signing key can satisfy it
public struct CodeIdentity {
    private let requirement: SecRequirement

    /// Signed with a Developer ID Application certificate, of any team: Apple's extensions of the intermediate and of
    /// the certificate say it, not its name
    public static func developerIDApplication() -> CodeIdentity {
        CodeIdentity(constant: "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists "
            + "and certificate leaf[field.1.2.840.113635.100.6.1.13] exists")
    }

    private init(constant: String) {
        var requirement: SecRequirement?
        let status = unsafe SecRequirementCreateWithString(constant as CFString, [], &requirement)
        check(status == errSecSuccess, "Invalid requirement: \(constant)")
        self.requirement = requirement.orDie()
    }

    /// The identity that an app requires of what replaces it
    public init(of app: URL) throws(CodeIdentityError) {
        let code = try Self.staticCode(app)
        var requirement: SecRequirement?
        let status = unsafe SecCodeCopyDesignatedRequirement(code, [], &requirement)
        guard status == errSecSuccess, let requirement else { throw .unreadable(path: app.path, status: status) }
        self.requirement = requirement
    }

    /// The code at the url (an app bundle, a binary or a disk image) is signed as required and wasn't changed since
    public func verify(_ url: URL) throws(CodeIdentityError) {
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
        let status = SecStaticCodeCheckValidity(try Self.staticCode(url), flags, requirement)
        switch status {
            case errSecSuccess: return
            case errSecCSReqFailed: throw .requirementFailed(path: url.path)
            default: throw .invalid(path: url.path, status: status)
        }
    }

    private static func staticCode(_ url: URL) throws(CodeIdentityError) -> SecStaticCode {
        var code: SecStaticCode?
        let status = unsafe SecStaticCodeCreateWithPath(url as CFURL, [], &code)
        guard status == errSecSuccess, let code else { throw .unreadable(path: url.path, status: status) }
        return code
    }
}
