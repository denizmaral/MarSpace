import Common

struct EchoCommand: Command {
    let args: EchoCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false
    /*conforms*/ let isReadOnly = true

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        // Plain text asks for nothing: a script can print it also when the window or the workspace of its environment is gone
        let asksForTheTarget = args.args.val.joined().contains { if case .interVar(.formatVar) = $0 { true } else { false } }
        guard let target = asksForTheTarget ? args.resolveTargetOrReportError(env, io, isReadOnly: isReadOnly) : globalFocus else { return .fail }
        var obj = [AeroObj]()
        if let window = target.windowOrNil {
            guard let a: WindowWithPrefetchedTitle = try? await .resolveWindow(window, for: args.args.val.flatMap { $0 }, .nonCancellable) else { return .fail(io.err(bugPrompt())) }
            obj.append(AeroObj.window(a))
        } else {
            obj.append(AeroObj.workspace(target.workspace))
        }
        for argWithInterVars in args.args.val {
            guard let strs = obj.format(argWithInterVars).getOrNil(onFailure: { errs in
                for err in errs {
                    switch err {
                        case .unknownInterpolationVariable: io.err(noWindowIsFocused)
                        case .notPossible, .nullParent,
                             .rightPaddingCannotBeExpanded, .windowParentIllegalRelation: io.err(err.description)
                    }
                }
            }) else { return .fail }
            for str in strs {
                switch args.isStderr {
                    case true: io.err(str)
                    case false: io.out(str)
                }
            }
        }
        return .succ
    }
}
