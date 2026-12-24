import SwiftUI
import UniformTypeIdentifiers

/// Opens a menu with the apps that run, and the way to any other one
struct AppChoice<Label: View>: View {
    /// Nothing is chosen yet: "Any App" is a choice too
    let allowsAny: Bool
    /// The bundle id. nil: any app
    let choose: (String?) -> Void
    @ViewBuilder let label: Label
    @State private var isBrowsing = false

    var body: some View {
        Menu {
            ForEach(AppCatalog.runningApps, id: \.bundleId) { app in
                Button { choose(app.bundleId) } label: { SwiftUI.Label { Text(app.name) } icon: { Image(nsImage: app.icon) } }
            }
            Divider()
            Button("Other App…") { isBrowsing = true }
            if allowsAny { Button("Any App") { choose(nil) } }
        } label: { label }
            .menuStyle(.button).buttonStyle(.plain)
            .fileImporter(isPresented: $isBrowsing, allowedContentTypes: [.application]) { result in
                if case .success(let url) = result, let app = Bundle(url: url)?.bundleIdentifier { choose(app) }
            }
            .fileDialogDefaultDirectory(.applicationDirectory)
    }
}

/// The icon of an app, or what stands for any app, or for one that isn't on this Mac
struct AppFace: View {
    let bundleId: String?
    var size = WorkspaceFace.size

    var body: some View {
        Group {
            if let bundleId, let url = AppCatalog.url(of: bundleId), let icon = AppIconCache.bitmap(url, side: Int(size * 2)) {
                Image(decorative: icon, scale: 2)
            } else {
                Image(systemName: bundleId == nil ? "macwindow" : "app.dashed").font(.symbol(inPlaceOfAnIcon: size)).foregroundStyle(.quiet).accessibilityHidden(true)
            }
        }
        .frame(width: size, height: size)
    }
}

/// The row of a pane that adds one
struct AddRow: View {
    let title: String
    /// As wide as the icons over it
    var icon: CGFloat = ActionFace.size

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "plus").font(.caption13.weight(.semibold)).foregroundStyle(.faint).frame(width: icon).accessibilityHidden(true)
            Text(title).font(.body14).foregroundStyle(.quiet)
        }
        .paneRow()
        .contentShape(.rect)
    }
}
