import Common
import Darwin
import Foundation

let cliClientVersionAndHash: String = "\(aeroSpaceAppVersion) \(gitHash)"

func hasStdin() -> Bool {
    isatty(STDIN_FILENO) != 1
}

extension String {
    /// What the server answered, for the output with the descriptor. A script gets it as it is
    func readable(on descriptor: Int32) -> String { isatty(descriptor) == 1 ? withVisibleControlCharacters : self }
}
