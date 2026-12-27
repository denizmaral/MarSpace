import ApplicationServices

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
}

/// Why nothing is known
enum NoAnswer: Error {
    /// The app hangs, is busy, or is ending
    case notReached
    /// MarSpace hasn't the permission. As the header says it, not seen yet
    case notAllowed
}
