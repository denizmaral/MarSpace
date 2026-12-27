import Foundation

struct AlertNotShown: LocalizedError {
    /// macOS gives a number and no reason
    let status: Int32
    var errorDescription: String? { "macOS shows no alert (\(status))" }
}

/// The bits of the answer that say which button was clicked: CFUserNotification.h has the numbers 0 to 3 for them, and other flags above
private let clickedButton: CFOptionFlags = 0b11

/// An alert of a process that is no app, so it can't show one of AppKit. It waits for the click
///
/// - Parameter offer: a button for what can be done, beside "Not Now". nil: only "OK"
/// - Returns: whether the user took the offer
@MainActor
@discardableResult
func alertWithoutApp(_ title: String, _ text: String, offer: String? = nil) throws(AlertNotShown) -> Bool {
    let icon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
    var answer: CFOptionFlags = 0
    let notNow = offer == nil ? nil : "Not Now"
    // No time after which it goes by itself. macOS has an "OK" of its own, which it translates
    let status = unsafe CFUserNotificationDisplayAlert(
        0, kCFUserNotificationNoteAlertLevel, icon as CFURL?, nil, nil, title as CFString, text as CFString, offer as CFString?, notNow as CFString?, nil, &answer,
    )
    if status != 0 { throw AlertNotShown(status: status) }
    return offer != nil && answer & clickedButton == kCFUserNotificationDefaultResponse
}
