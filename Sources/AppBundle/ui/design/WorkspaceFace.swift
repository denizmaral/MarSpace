import SwiftUI

/// The name of a workspace on a small tile, where an app has its icon
struct WorkspaceFace: View {
    let name: String
    static let size: CGFloat = 24

    var body: some View {
        Text(name).font(.caption13.weight(.semibold)).foregroundStyle(.text).lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 3)
            .frame(width: Self.size, height: Self.size)
            .background(.line, in: .rect(cornerRadius: Corner.face, style: .continuous)) // Not a well: it also stands on one, in a chosen row
    }
}
