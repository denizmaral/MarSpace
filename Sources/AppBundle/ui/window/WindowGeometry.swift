import SwiftUI

/// Where the parts of the window stand
struct WindowGeometry: Equatable {
    let size: CGSize

    static let bar: CGFloat = 52
    /// What stands beside a workspace once one is close to it
    static let column: CGFloat = 340
    /// The widest that a list gets
    static let page: CGFloat = 720
    static let margin: CGFloat = 40
    private static let overTheMap: CGFloat = 14
    private static let underTheMap: CGFloat = 34

    var map: CGRect {
        CGRect(
            x: Self.margin, y: Self.bar + Self.overTheMap,
            width: size.width - 2 * Self.margin, height: size.height - Self.bar - Self.overTheMap - Self.underTheMap,
        )
    }

    /// The screen of a workspace from close by: beside its column, both in the middle of the window. nil: the monitor has no size yet
    func closeUp(of monitor: MonitorPicture) -> CGRect? {
        guard monitor.size.width > 0, monitor.size.height > 0 else { return nil }
        let aspect = monitor.size.width / monitor.size.height
        let room = CGSize(width: size.width - 3 * Self.margin - Self.column, height: size.height - Self.bar - 2 * Self.margin)
        let width = min(room.width, room.height * aspect)
        let height = width / aspect
        return CGRect(x: (size.width - width - Self.margin - Self.column) / 2, y: Self.bar + (size.height - Self.bar - height) / 2, width: width, height: height)
    }
}

extension View {
    /// What may be higher than the window: a list, or what stands beside something
    func scrollsAsColumn(width: CGFloat = WindowGeometry.column, top: CGFloat = 0, bottom: CGFloat) -> some View {
        ScrollView { frame(width: width, alignment: .leading).padding(.top, top).padding(.bottom, bottom) }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: width)
    }

    /// A column that scrolls, and fades out before it's under the bar
    func scrollsUnderTheBar(width: CGFloat) -> some View {
        scrollsAsColumn(width: width, top: WindowGeometry.bar + 28, bottom: 72).mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: UnitPoint(x: 0.5, y: 0.55), endPoint: .bottom).frame(height: WindowGeometry.bar + 14)
                Color.black
            }
        }
    }
}
