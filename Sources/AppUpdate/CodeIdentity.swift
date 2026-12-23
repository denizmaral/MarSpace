import Foundation
import Security

public enum CodeIdentityError: Error, Equatable, CustomStringConvertible {
    /// Not there, not code, or not signed
    case unreadable(path: String, status: OSStatus)
    /// Signed by another identity, or changed after it was signed
    case notSatisfied(path: String, status: OSStatus)

    public var description: String {
        switch self {
            case .unreadable(let path, let status): "can't read the signature of \(path): \(message(status))"
            case .notSatisfied(let path, let status): "\(path) doesn't satisfy the requirement: \(message(status))"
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
        guard status == errSecSuccess else { throw .notSatisfied(path: url.path, status: status) }
    }

    private static func staticCode(_ url: URL) throws(CodeIdentityError) -> SecStaticCode {
        var code: SecStaticCode?
        let status = unsafe SecStaticCodeCreateWithPath(url as CFURL, [], &code)
        guard status == errSecSuccess, let code else { throw .unreadable(path: url.path, status: status) }
        return code
    }
}
