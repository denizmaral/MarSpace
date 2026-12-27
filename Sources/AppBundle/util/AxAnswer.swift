import ApplicationServices
import Synchronization

/// What an app says to one question of the accessibility API. An error is not an empty answer: a busy app that isn't reached hasn't closed its windows
enum AxAnswer<T> {
    case value(T)
    /// The app has answered, and there is no value: the element doesn't have it, or it's of another type. Every error that isn't one of the others is this too: an app
    /// that always answers one attribute with `failure` doesn't hang
    case noValue
    /// The app has answered: a window that was closed
    case gone
    /// Nothing is known
    case noAnswer(NoAnswer)

    /// The one place that knows what the errors mean. Measured on macOS 27.2 on 2026-12-27: every read of a closed window is `invalidUIElement` (its window id is
    /// `illegalArgument`), a stopped app is `cannotComplete` after 1.5 s, a killed one at once
    init(_ error: AXError, _ value: () -> T?) {
        self = switch error {
            case .success: value().map(AxAnswer.value) ?? .noValue
            case .invalidUIElement: .gone
            case .cannotComplete: .noAnswer(.notReached)
            case .apiDisabled: .noAnswer(.notAllowed)
            default: .noValue
        }
    }

    /// The same without the value of `other`
    init(_ other: AxAnswer<some Any>) {
        self = switch other {
            case .value, .noValue: .noValue
            case .gone: .gone
            case .noAnswer(let reason): .noAnswer(reason)
        }
    }

    /// For who does the same with every answer that isn't one
    var value: T? { if case .value(let value) = self { value } else { nil } }

    /// What goes on being true without an answer: `known`, what MarSpace knew before. Only then: an app that has answered that there is nothing isn't contradicted
    func value(orKnown known: () -> T?) -> T? {
        switch self {
            case .value(let value): value
            case .noAnswer: known()
            case .noValue, .gone: nil
        }
    }
}

extension AxAnswer: Sendable where T: Sendable {}

/// Why nothing is known. Thrown where the whole question of a session depends on it: ``AppAnswers`` goes on with what is known then. It leaves a job on the thread of an
/// app as a value (``ofJob(_:)``)
enum NoAnswer: Error {
    /// The app hangs, is busy, or is ending
    case notReached
    /// MarSpace hasn't the permission. As the header says it, not seen yet
    case notAllowed
}

extension NoAnswer {
    /// A job that can't be canceled mustn't throw (`Thread.runInLoop`)
    static func ofJob<T>(_ job: () throws -> T) throws -> Result<T, NoAnswer> {
        do { return .success(try job()) } catch let reason as NoAnswer { return .failure(reason) }
    }
}

/// The questions of one job that got no answer, whoever asked them: a heuristic asks for many attributes, also of a button that the window hands out, and the getter of the
/// windows of an app asks every one for its id. All of them take it for "no value"
final class NoAnswers: Sendable {
    @TaskLocal fileprivate static var job: NoAnswers? = nil
    private let first = Mutex<NoAnswer?>(nil)

    /// What `job` found out. Nothing, if one of its questions had no answer: it can have drawn the wrong conclusion
    static func none<T>(in job: () throws -> T) rethrows -> Result<T, NoAnswer> {
        let noAnswers = NoAnswers()
        let result = try $job.withValue(noAnswers) { try job() }
        return noAnswers.first.withLock { $0 }.map { .failure($0) } ?? .success(result)
    }

    /// Every answer that is read passes here
    /// - Parameter question: the names of the attributes. For the log: the first one without an answer ends what the whole job is about, so an app that never answers one of them can be told from one that hangs
    static func note<T>(_ answer: AxAnswer<T>, to question: @autoclosure () -> String) -> AxAnswer<T> {
        if case .noAnswer(let reason) = answer {
            AxStats.record(.noAnswer)
            let isFirst = job?.first.withLock { first in
                defer { first = first ?? reason }
                return first == nil
            }
            if isFirst == true {
                let question = question()
                perfLogger.notice("no answer (\(String(describing: reason), privacy: .public)) to \(question, privacy: .public)")
            }
        }
        return answer
    }
}
