public struct ConfigCmdArgs: CmdArgs, Equatable {
    /*conforms*/ public var commonState: CmdArgsCommonState
    init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .config,
        help: config_help_generated,
        arguments: [
            .flag(.json, \.json),
            .flag(.keys, \.keys),
            .flag(.majorKeys, \.majorKeys),
            .flag(.allKeys, \.allKeys),
            .flag(.configPath, \.configPath),
            .option(.get, \.keyNameToGet, .text("<name>")),
        ],
        rules: [
            .atLeastOne([.get, .majorKeys, .allKeys, .configPath]),
            .atMostOne([.get, .majorKeys, .allKeys, .configPath]),
            .needs(.keys, .get),
            .needs(.json, .get),
        ],
    )

    public var json: Bool = false
    public var majorKeys: Bool = false
    public var keys: Bool = false
    public var allKeys: Bool = false
    public var configPath: Bool = false
    public var keyNameToGet: String? = nil
}

extension ConfigCmdArgs {
    public enum Mode {
        case getKey(key: String), majorKeys, allKeys, configPath
    }

    public var mode: Mode {
        if let keyNameToGet { return .getKey(key: keyNameToGet) }
        if majorKeys { return .majorKeys }
        if allKeys { return .allKeys }
        if configPath { return .configPath }
        die("At least one mode must be specified")
    }
}
