import Foundation

struct AlertNotShown: LocalizedError {
    /// macOS gives a number and no reason
    let status: Int32
    var errorDescription: String? { "macOS shows no alert (\(status))" }
}

/// An alert of a process that is no app, so it can't show one of AppKit. It waits for the click
@MainActor
func alertWithoutApp(_ title: String, _ text: String) throws(AlertNotShown) {
    let icon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
    var answer: CFOptionFlags = 0
    // No time after which it goes by itself, and "OK", which macOS translates
    let status = unsafe CFUserNotificationDisplayAlert(
        0, kCFUserNotificationNoteAlertLevel, icon as CFURL?, nil, nil, title as CFString, text as CFString, nil, nil, nil, &answer,
    )
    if status != 0 { throw AlertNotShown(status: status) }
}
