import Foundation

/// An alert of a process that is no app, so it can't show one of AppKit. It waits for the click
@MainActor
func alertWithoutApp(_ title: String, _ text: String) {
    let icon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
    var answer: CFOptionFlags = 0
    // No time after which it goes by itself, and "OK", which macOS translates
    unsafe CFUserNotificationDisplayAlert(0, kCFUserNotificationNoteAlertLevel, icon as CFURL?, nil, nil, title as CFString, text as CFString, nil, nil, nil, &answer)
}
