import Common
import SwiftUI

/// How everything is, under its button in the bar: what is wrong first, each with the way there, then what was checked and is fine
struct HealthList: View {
    let health: Health
    let show: (SettingsPlace) -> Void
    @State private var isDrawn = false
    static let width: CGFloat = 340

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !health.isOn {
                row(.faint, "\(aeroSpaceAppName) is off: the windows stay where you put them")
                MainButton(title: "Turn On") { EnableCommand.start(.on) }.padding(.leading, Self.indent)
            }
            ForEach(Array(health.troubles.enumerated()), id: \.offset) { _, trouble in
                switch trouble {
                    case .settings(let problem, _):
                        Button { show(problem.place) } label: {
                            HStack(alignment: .firstTextBaseline) {
                                row(.waiting, trouble.message)
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right").font(.micro).foregroundStyle(.faint).accessibilityHidden(true)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(Pressed())
                    case .noPermission:
                        row(.waiting, trouble.message)
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(WindowControlPermission.shared.procedure.steps.enumerated()), id: \.offset) { index, step in Text("\(index + 1). \(step)").note() }
                            MainButton(title: "Open System Settings") { Task.startUnstructured { await WindowControlPermission.shared.request() } }
                        }
                        .padding(.leading, Self.indent)
                    case .settingsFile, .noAnswer: row(.waiting, trouble.message)
                }
            }
            ForEach(Array(health.facts.enumerated()), id: \.element) { index, fact in
                HStack(spacing: 10) {
                    CheckMark().trim(from: 0, to: isDrawn ? 1 : 0).stroke(.good, style: StrokeStyle(lineWidth: Line.strong, lineCap: .round, lineJoin: .round))
                        .frame(width: 12, height: 9)
                        .animation(Motion.surface.allowed?.delay(Motion.delay(ofRow: index)), value: isDrawn)
                        .accessibilityHidden(true)
                    Text(fact).font(.body14).foregroundStyle(.text)
                }
            }
        }
        .padding(18)
        .frame(width: Self.width, alignment: .leading)
        .floats(RoundedRectangle(cornerRadius: Corner.pane, style: .continuous), .popover)
        .onAppear { isDrawn = true }
    }

    /// The width of a mark and the space after it
    private static let indent: CGFloat = 22

    private func row(_ color: Ink, _ message: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle().fill(color).frame(width: 8, height: 8).frame(width: 12).accessibilityHidden(true)
            Text(message).font(.body14).foregroundStyle(.text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct CheckMark: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        }
    }
}

/// In the bar: a light and a word. A click opens the list
struct HealthButton: View {
    let health: Health
    let isOpen: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                Circle().fill(light).frame(width: 8, height: 8)
                Text(health.title).font(.body14.weight(.medium)).foregroundStyle(.text)
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background { Capsule().fill(.well).opacity(isOpen ? 1 : 0) }
            .contentShape(.capsule)
        }
        .buttonStyle(Pressed())
        .accessibilityHint("Shows what was checked")
    }

    private var light: Ink {
        if !health.troubles.isEmpty { return .waiting }
        return health.isOn ? .good : .faint
    }
}
