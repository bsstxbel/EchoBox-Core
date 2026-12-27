import SwiftUI

/// Keeps every settings row icon in the same optical box and column.
struct SettingsRowIcon: View {
    let systemName: String

    var body: some View {
        Group {
            if systemName == "local.bluetooth" {
                Path { path in
                    path.move(to: CGPoint(x: 4, y: 4))
                    path.addLine(to: CGPoint(x: 14, y: 13.5))
                    path.addLine(to: CGPoint(x: 9, y: 17))
                    path.addLine(to: CGPoint(x: 9, y: 1))
                    path.addLine(to: CGPoint(x: 14, y: 4.5))
                    path.addLine(to: CGPoint(x: 4, y: 14))
                }
                .stroke(style: StrokeStyle(lineWidth: 1.55, lineCap: .round, lineJoin: .round))
            } else {
                Image(systemName: systemName).resizable().scaledToFit()
            }
        }
            .foregroundStyle(Color.accentColor)
            .frame(width: 18, height: 18)
            .frame(width: 34, height: 18)
    }
}

/// Centers the icon alongside the entire text block, including wrapped details.
struct SettingsRowHeader<Title: View, Detail: View>: View {
    let systemName: String
    let spacing: CGFloat
    let detailSpacing: CGFloat
    private let title: Title
    private let detail: Detail

    init(
        systemName: String,
        spacing: CGFloat = 14,
        detailSpacing: CGFloat = 2,
        @ViewBuilder title: () -> Title,
        @ViewBuilder detail: () -> Detail
    ) {
        self.systemName = systemName
        self.spacing = spacing
        self.detailSpacing = detailSpacing
        self.title = title()
        self.detail = detail()
    }

    var body: some View {
        HStack(alignment: .center, spacing: spacing) {
            SettingsRowIcon(systemName: systemName)
            VStack(alignment: .leading, spacing: detailSpacing) {
                title
                detail
            }
        }
    }
}
