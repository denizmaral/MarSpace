import Common

extension ListCmdArgs {
    /// - Parameter objects: only made if more than their number is printed. nil: an error that was reported
    @MainActor
    func print(count: Int, _ io: CmdIo, _ objects: () async -> [AeroObj]?) async -> BinaryExitCode {
        if outputOnlyCount { return .succ(io.out("\(count)")) }
        guard let objects = await objects() else { return .fail }
        if json {
            return switch objects.formatToJson(format, ignoreRightPaddingVar: _format.isEmpty, missingValuesAreNull: commonState.missingValuesAreNull) {
                case .success(let json): .succ(io.out(json))
                case .failure(let message): .fail(io.err(message))
            }
        }
        return switch objects.format(format) {
            case .success(let lines): .succ(io.out(lines))
            case .failure(let errors): .fail(io.err(errors.map(\.description).joinErrors()))
        }
    }
}
