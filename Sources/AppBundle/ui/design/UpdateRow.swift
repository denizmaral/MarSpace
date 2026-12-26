import AppUpdate
import Common
import SwiftUI

/// How far MarSpace is with a new version, and the button for the next step
struct UpdateRow: View {
    @Environment(UpdateController.self) private var updates

    var body: some View {
        let words = UpdateWords(updates.state, updates.support, updates.wait)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    RowTitle(title: words.title, note: words.note)
                    if let link = words.link { Link(link.title, destination: link.page).font(.caption13) }
                }
                Spacer(minLength: 0)
                switch words.step {
                    case .checkNow: QuietButton(title: "Check Now", symbol: "arrow.clockwise", action: updates.checkNow)
                    case .install: MainButton(title: "Update and Restart", action: updates.install).fixedSize()
                    case .restart: MainButton(title: "Restart", action: updates.restart).fixedSize()
                    case nil: EmptyView()
                }
            }
            if case .downloading(_, let progress) = updates.state {
                ProgressView(value: progress).progressViewStyle(.linear).labelsHidden()
            }
        }
        .animation(Motion.surface.allowed, value: words)
    }
}

struct ReleaseLink: Equatable {
    let title: String
    let page: URL
}

/// What the row says
struct UpdateWords: Equatable {
    enum Step { case checkNow, install, restart }

    let title: String
    var note: String? = nil
    var link: ReleaseLink? = nil
    var step: Step? = nil

    init(_ state: UpdateState, _ support: UpdateSupport, _ wait: InstallWait?, now: Date = .now) {
        guard let current = support.current else {
            title = "This build doesn't check for new versions"
            return
        }
        let itself = "\(aeroSpaceAppName) \(current)"
        switch state {
            case .idle(let last):
                step = .checkNow
                switch last {
                    case .never: title = itself
                    case .upToDate(let date): (title, note) = ("\(itself) is up to date", "Checked \(Self.ago(date, now))")
                    case .failed(let error, let date):
                        (title, note) = (itself, "The last check failed \(Self.ago(date, now)): \(error)")
                        if case .noAsset = error { link = ReleaseLink(title: "See the Release", page: ReleaseFeed.page) }
                    case .needsNewerMacOS(let version, let macOS): (title, note) = ("\(aeroSpaceAppName) \(version) needs macOS \(macOS)", "You have \(current), which goes on working")
                }
            case .checking: title = "Checking for a new version…"
            case .available(let release):
                (title, link) = ("\(aeroSpaceAppName) \(release.version) is available", ReleaseLink(title: "What's New", page: release.page))
                switch support {
                    case .installs: (note, step) = ("You have \(current)", .install)
                    case .byHand(let reason, _): note = reason.message
                    case .developmentBuild: break
                }
            case .downloading(let release, _): title = "Downloading \(aeroSpaceAppName) \(release.version)"
            case .ready(let update):
                (title, step) = ("\(aeroSpaceAppName) \(update.version) is ready", .restart)
                note = switch wait {
                    case .fullscreenSpace: "Not while a window is in macOS fullscreen: leave it, then restart"
                    case nil: "The windows stay where they are"
                }
            case .installing(let update): title = "\(aeroSpaceAppName) comes back as \(update.version)"
            case .failed(let failure, let version):
                (title, step, link) = ("\(aeroSpaceAppName) \(version) wasn't installed", .checkNow, ReleaseLink(title: "Download It Yourself", page: ReleaseFeed.page))
                note = "\(Self.reason(failure)). You still have \(current)"
        }
    }

    /// In the words of the user. The log has what macOS said
    private static func reason(_ failure: UpdateFailure) -> String {
        switch failure {
            case .install(.download): "The download failed"
            case .install(.wrongSigner): "It isn't signed like the version that you have"
            case .install(.otherVersion): "The download has another version"
            case .install(.needsNewerMacOS(let version)): "It needs macOS \(version)"
            case .install(.staging): "It couldn't be unpacked"
            case .install(.gone), .install(.swap), .cameBack: "It couldn't take the place of the old one"
        }
    }

    private static func ago(_ date: Date, _ now: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "en") // As the words around it
        formatter.dateTimeStyle = .named
        return formatter.localizedString(for: date, relativeTo: now)
    }
}
