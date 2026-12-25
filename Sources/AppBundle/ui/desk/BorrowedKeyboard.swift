import Common
import Darwin

/// The keyboard while MarSpace has it for its windows. They hand it on to each other. When the last one closes, the window with the focus of MarSpace
/// gets it, as `RefreshSessionEvent.deskAction(keepsTheKeyboard:)` says. When an app gets it, the loan is over for all of them
@MainActor
final class BorrowedKeyboard {
    static let shared = BorrowedKeyboard()

    enum Borrower {
        case window, panel, search

        /// macOS goes back to the app before when it closes. The search opens over the app that is in front
        fileprivate var bringsMarSpaceToTheFront: Bool {
            switch self {
                case .window, .panel: true
                case .search: false
            }
        }
    }

    enum Closing {
        /// The user closed it, or went on from there
        case byTheUser
        /// It lost the keyboard. To an app, to another window of MarSpace, or to nobody: macOS says it within the same event, but later. A panel of
        /// another app that takes it while MarSpace stays the active app (Spotlight, a launcher) counts as nobody
        case withoutTheKeyboard
    }

    private struct Loan {
        /// The window that had the focus of MarSpace when the first one took the keyboard. macOS goes back to it on its own
        let focusBefore: OpaqueWindowId?
        var bringsMarSpaceToTheFront = false
    }

    /// nil: MarSpace hasn't borrowed it, or an app got it since
    private var loan: Loan? = nil
    /// Those that are open and had it during the loan. The last one has it, or gets it in a moment: macOS may take seconds to make MarSpace the active app
    private var borrowers: [Borrower] = []
    /// The app that had the keyboard before MarSpace
    private let appBefore: @MainActor () -> pid_t?

    init(appBefore: @escaping @MainActor () -> pid_t? = { RunningApps.frontmostHistory.app(before: myPid) }) { self.appBefore = appBefore }

    /// It opens, or gets the keyboard again. Before the one that it opens from closes
    func take(for borrower: Borrower) {
        var loan = loan ?? Loan(focusBefore: globalFocus.windowOrNil?.windowId)
        if borrower.bringsMarSpaceToTheFront { loan.bringsMarSpaceToTheFront = true }
        self.loan = loan
        borrowers.removeAll { $0 == borrower }
        borrowers.append(borrower)
    }

    /// The user is in another app. Which windows of MarSpace are still open doesn't matter: one that gets the keyboard again borrows it anew
    func loseToAnApp() { (loan, borrowers) = (nil, []) }

    /// - Returns: nil if it's decided already who gets the keyboard
    @discardableResult
    func giveBack(from borrower: Borrower, _ closing: Closing) -> Task<Void, Never>? {
        let isHandedOn = borrowers.last != borrower
        borrowers.removeAll { $0 == borrower }
        if isHandedOn { return nil }
        switch closing {
            case .byTheUser:
                payBack()
                return nil
            case .withoutTheKeyboard:
                return Task.startUnstructured { @MainActor in
                    // MarSpace may never have been the active app: then the one that is in front has it
                    if MarSpaceInFront.now.isInFront { self.payBack() } else { self.loseToAnApp() }
                }
        }
    }

    private func payBack() {
        guard borrowers.isEmpty, let loan else { return } // The window of MarSpace under it gets it from macOS, or an app has it
        self.loan = nil
        switch globalFocus.asLeaf {
            // Another one got the focus meanwhile, e.g. since that one was dropped on another workspace: macOS would go there
            case .window(let focus): if focus.windowId != loan.focusBefore, !macosFocus.isUnderWay(focus.windowId) { focus.nativeFocus() }
            // The user stays there: that macOS goes back to that app isn't their choice, and the next session takes the keyboard again
            case .emptyWorkspace: if loan.bringsMarSpaceToTheFront, let pid = appBefore() { macosFocus.macosIsTold(of: nil, of: pid) }
        }
    }
}
