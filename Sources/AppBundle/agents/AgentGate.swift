import Common

/// Everything between the request of an agent and its answer
func answer(to request: AgentRequest) async -> ServerAnswer {
    let log = AgentCallLog(cpuLimit: cpuLimit)
    var answer: ServerAnswer
    switch await AgentGate.decide(request.args) {
        case .run(let command, let token):
            answer = await run(command, .defaultEnv, stdin: "", token)
            answer.agent = .done
        case .refused(let reason):
            answer = .refusal(reason)
            answer.agent = .refused
    }
    log.end(
        request.args.first.flatMap(AgentCall.of(command:))?.command, client: request.client,
        "outcome=\(answer.agent?.rawValue ?? "none") exit=\(answer.exitCode) bytes=\(answer.stdout.utf8.count)",
    )
    return answer
}

/// So a call has to cost more than the measurement itself varies: a list of 40 windows took 3.2 to 10.5 ms, the highest in the first call of the app, in 12 series of
/// `./measure-mcp.sh` (macOS 27.2.1, 2026-12-27), so the highest plus the distance to the lowest. It's the time of the whole process, whatever else it does meanwhile
private let cpuLimit: Duration = .milliseconds(18)

/// The one place that decides whether an agent's call runs. It depends on nothing that the client did or left out: every process of the user can send a request
@MainActor
enum AgentGate {
    enum Decision {
        case run(any Command, RunSessionGuard)
        case refused(_ reason: String)
    }

    static func decide(_ args: [String]) -> Decision {
        let name = args.first ?? ""
        guard let call = AgentCall.of(command: name) else { return .refused("There is no command \(name.singleQuoted)") }
        if let refusal = refusal(of: call.command) { return .refused(refusal) }
        guard let token = RunSessionGuard.isServerEnabled else { return .refused(serverIsDisabled) }
        let parsed: any CmdArgs
        switch call.parse(Array(args.dropFirst())) {
            case .cmd(let args): parsed = args
            case .help(let help): return .refused(help)
            case .failure(let failure): return .refused(failure.msg)
        }
        // A command makes the workspace that it names. And its name gets into the scripts of the user, as the value of a variable (`CmdEnv.asMap`)
        if let unknown = parsed.workspaceNames.first(where: { Workspace.existing(byName: $0) == nil }) {
            return .refused("There is no workspace \(unknown.singleQuoted)")
        }
        return switch parsed.toCommand() {
            case .cmd(let command): .run(command, token)
            case .help(let help): .refused(help)
            case .failure(let failure): .refused(failure.msg)
        }
    }

    private static func refusal(of command: CmdKind) -> String? {
        let use = command.agentUse
        if case .never(let reason) = use { return "Agents can't use \(command.rawValue): \(reason)" }
        if !AgentAccess.canAllow(use) { return "This version of \(aeroSpaceAppName) doesn't let agents use \(command.rawValue)" }
        if config.agentAccess.allows(use) { return nil }
        let setting = SettingItem.agents
        return "The user doesn't let agents use \(command.rawValue). The setting is in the window of \(aeroSpaceAppName): " +
            "\(setting.section.place.title) > \(setting.title)"
    }
}
