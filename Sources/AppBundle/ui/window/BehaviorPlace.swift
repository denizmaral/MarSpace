import SwiftUI

/// What MarSpace does by itself. All rows come from the catalog (``SettingItem``)
struct BehaviorPlace: View {
    let size: CGSize

    var body: some View {
        VStack(alignment: .leading, spacing: 36) {
            SettingSections(of: .behavior)
            Signature()
        }
        .scrollsUnderTheBar(width: min(size.width - 2 * WindowGeometry.margin, WindowGeometry.page))
        .scrollsToTheSetting(of: .behavior)
        .frame(width: size.width, height: size.height)
    }
}
