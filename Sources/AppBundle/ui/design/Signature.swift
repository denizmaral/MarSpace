import Common
import SwiftUI

/// Who made it, which version it is, and what it's based on
struct Signature: View {
    var body: some View {
        VStack(spacing: 4) {
            Text("Made with ❤️ in 🇨🇭 by Deniz Maral").foregroundStyle(.quiet)
            Text("v\(aeroSpaceAppVersion)").foregroundStyle(.faint)
            Link("Based on AeroSpace (MIT)", destination: URL(string: "https://github.com/nikitabobko/AeroSpace").orDie()).foregroundStyle(.faint)
        }
        .font(.micro)
        .frame(maxWidth: .infinity)
    }
}
