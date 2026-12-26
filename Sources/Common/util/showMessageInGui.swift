import Foundation

// todo refactor. showMessageInGui in common code looks weird
func showMessageInGui(filenameIfConsoleApp: String, title: String, message: String) {
    let titleAndMessage = "##### \(title) #####\n\n" + message
    if isCli {
        print(titleAndMessage)
    } else if let file = writeReport(titleAndMessage, filenameIfConsoleApp) {
        file.absoluteURL.open(with: URL(filePath: "/System/Applications/Utilities/Console.app"))
    }
}

/// Of the user, unlike /tmp: another user can have made a folder there before, and reads what is written into it
let reportFolder = URL.cachesDirectory.appending(path: aeroSpaceAppId, directoryHint: .isDirectory)

/// MarSpace is about to end when it writes one: a report that can't be written must not be the next reason to end, the windows aren't back on the screen yet
///
/// - Returns: nil if there is none. The text is on the standard error output then
func writeReport(_ text: String, _ name: String, in folder: URL = reportFolder) -> URL? {
    do {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(component: name)
        try (text + "\n").write(to: file, atomically: true, encoding: .utf8)
        return file
    } catch {
        eprint("\(text)\n\nIt isn't written into a file: \(error.localizedDescription)")
        return nil
    }
}
