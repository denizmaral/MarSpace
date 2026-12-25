import SwiftUI

/// What the user does so that MarSpace may move windows, and the button that leads there
struct PermissionSteps: View {
    let procedure: WindowControlPermission.Procedure
    let request: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(procedure.steps.enumerated()), id: \.offset) { index, step in Text("\(index + 1). \(step)").note() }
            switch procedure {
                case .dialog: MainButton(title: "Give Permission", action: request)
                case .list:
                    MainButton(title: "Open System Settings", action: request)
                    Text("Is it in the list already, for some apps only? The button removes it, so that you can add it again.").note()
            }
        }
    }
}
