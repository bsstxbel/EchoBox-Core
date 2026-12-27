import SwiftUI

/// Shared by navigation and the account entry so multi-line labels keep the same alignment.
struct SettingsSidebarRow: View {
    let title: Text
    let systemImage: String
    var showsUpdateBadge = false

    var isSelected = false
    @State private var hovered = false

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                .frame(width: 18, height: 18)
                .accessibilityHidden(true)
            title
                .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                .multilineTextAlignment(.leading)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if showsUpdateBadge {
                Circle()
                    .fill(Color.red)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, showsUpdateBadge ? 7 : 9)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
        .contentShape(Rectangle())
        .background(hovered && !isSelected ? Color.primary.opacity(0.05) : .clear,
                    in: RoundedRectangle(cornerRadius: 7))
        .onHover { hovered = $0 }
    }
}

private extension SettingsSection {
    var compactTitleKey: String? {
        switch self {
        case .voiceInput: "voice"
        case .connection: "connect"
        case .applications: "focus"
        case .macros: "actions"
        case .buttonProfiles: "profiles"
        case .commonPhrases: "phrases"
        case .transcripts: "history"
        case .statistics: "me"
        default: nil
        }
    }
}

private func navigationBlue(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? Color(red: 0.47, green: 0.72, blue: 0.98)
                    : Color(red: 0.12, green: 0.37, blue: 0.68)
}

struct RemoteNavigationIcon: View {
    let section: SettingsSection
    let selected: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let dark = scheme == .dark
        let stronger = contrast == .increased
        let graphite = dark ? Color(red: 0.83, green: 0.86, blue: 0.89)
                            : Color(red: 0.27, green: 0.31, blue: 0.35)
        let ink: Color = selected ? navigationBlue(scheme) : (stronger ? .primary : graphite)
        let accent = selected ? ink : ink.opacity(stronger ? 1 : 0.82)
        let inset: Color = Color(nsColor: .windowBackgroundColor)
        let ring = inset

        Canvas { context, size in
            context.scaleBy(x: size.width / 24, y: size.height / 24)
            func stroke(_ path: Path, _ color: Color, _ width: CGFloat = 2) {
                context.stroke(path, with: .color(color), style: StrokeStyle(
                    lineWidth: width + (stronger ? 0.25 : 0), lineCap: .round, lineJoin: .round))
            }
            func line(_ x: CGFloat, _ y: CGFloat, _ u: CGFloat, _ v: CGFloat,
                      _ color: Color, _ width: CGFloat = 2) {
                stroke(Path { p in
                    p.move(to: CGPoint(x: x, y: y))
                    p.addLine(to: CGPoint(x: u, y: v))
                }, color, width)
            }
            func dot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: Color) {
                let rect = CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius)
                context.fill(Path(ellipseIn: rect), with: .color(color))
            }
            func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
                     _ radius: CGFloat, _ color: Color) {
                let rect = CGRect(x: x, y: y, width: w, height: h)
                context.fill(Path(roundedRect: rect, cornerRadius: radius), with: .color(color))
            }
            func wave(_ x: CGFloat, _ y: CGFloat, heights: [CGFloat]) {
                for (i, height) in heights.enumerated() {
                    let center = x + CGFloat(i) * 3.3
                    line(center, y - height / 2, center, y + height / 2, accent, 2.05)
                }
            }

            switch section {
            case .mapping:
                box(6, 1, 12, 22, 3.4, ink)
                dot(12, 7.8, 4.1, ring)
                dot(12, 7.8, 1.75, ink)
                dot(9.6, 14.8, 1.15, inset)
                dot(9.6, 18.5, 1.15, inset)
                line(14.4, 14.8, 14.4, 18.5, inset, 2.3)
            case .applications:
                for x: CGFloat in [3, 21] {
                    for y: CGFloat in [3, 21] {
                        stroke(Path { p in
                            p.move(to: CGPoint(x: x == 3 ? 8 : 16, y: y))
                            p.addArc(tangent1End: CGPoint(x: x, y: y),
                                     tangent2End: CGPoint(x: x, y: 12), radius: 2.4)
                            p.addLine(to: CGPoint(x: x, y: y == 3 ? 8 : 16))
                        }, ink)
                    }
                }
                var pointer = Path()
                pointer.addLines([CGPoint(x: 7.5, y: 7.3), CGPoint(x: 18, y: 11.4),
                                  CGPoint(x: 13.3, y: 13.2), CGPoint(x: 11.4, y: 18)])
                pointer.closeSubpath()
                context.fill(pointer, with: .color(accent))
                stroke(pointer, accent, 1.25)
            case .macros:
                stroke(Path { p in
                    p.move(to: CGPoint(x: 7, y: 6))
                    p.addArc(tangent1End: CGPoint(x: 18, y: 6),
                             tangent2End: CGPoint(x: 18, y: 17), radius: 3)
                    p.addLine(to: CGPoint(x: 18, y: 17))
                    p.move(to: CGPoint(x: 6, y: 8))
                    p.addArc(tangent1End: CGPoint(x: 6, y: 18),
                             tangent2End: CGPoint(x: 12, y: 18), radius: 3)
                    p.addLine(to: CGPoint(x: 11, y: 18))
                    p.move(to: CGPoint(x: 9.2, y: 15.9))
                    p.addLine(to: CGPoint(x: 11.3, y: 18))
                    p.addLine(to: CGPoint(x: 9.2, y: 20.1))
                }, ink)
                box(2, 2, 8, 8, 2.6, ink)
                box(14, 14, 8, 8, 2.6, accent)
            case .buttonProfiles:
                box(2.5, 7, 15, 13.5, 3, ink.opacity(0.13))
                stroke(Path { p in
                    p.move(to: CGPoint(x: 2.5, y: 9))
                    p.addArc(tangent1End: CGPoint(x: 2.5, y: 20.5),
                             tangent2End: CGPoint(x: 16, y: 20.5), radius: 2.7)
                    p.addLine(to: CGPoint(x: 16, y: 20.5))
                }, accent, 2.4)
                box(6, 3, 16, 13.5, 3, ink)
                for x: CGFloat in [10, 14, 18] { dot(x, 7.5, 1.12, inset) }
                line(12, 11.8, 16, 11.8, inset, 2.1)
            case .commonPhrases:
                let bubble = Path { p in
                    p.move(to: CGPoint(x: 7, y: 18))
                    let corners = [CGPoint(x: 2, y: 18), CGPoint(x: 2, y: 3),
                                   CGPoint(x: 22, y: 3), CGPoint(x: 22, y: 18), CGPoint(x: 12, y: 18)]
                    for (corner, next) in zip(corners, corners.dropFirst()) {
                        p.addArc(tangent1End: corner, tangent2End: next, radius: 4)
                    }
                    p.addLine(to: CGPoint(x: 12, y: 18))
                    p.addLine(to: CGPoint(x: 7, y: 21.5))
                    p.closeSubpath()
                }
                context.fill(bubble, with: .color(ink.opacity(0.12)))
                stroke(bubble, ink)
                wave(7.05, 10.5, heights: [2, 7, 4, 1.5])
            case .voiceInput:
                wave(2.1, 12, heights: [3, 9, 16, 21, 11, 15, 5])
            case .connection:
                box(8.5, 1, 7, 14.2, 3.5, ink)
                stroke(Path { p in
                    p.addArc(center: CGPoint(x: 12, y: 12), radius: 6.4,
                             startAngle: .zero, endAngle: .degrees(180), clockwise: false)
                }, ink)
                line(12, 18.4, 12, 22, ink)
                for x: CGFloat in [3.7, 20.3] {
                    stroke(Path { p in
                        p.move(to: CGPoint(x: x, y: 4.5))
                        p.addQuadCurve(to: CGPoint(x: x, y: 11.5),
                                       control: CGPoint(x: x < 12 ? 1.1 : 22.9, y: 8))
                    }, accent, 2.25)
                }
            case .transcripts:
                stroke(Path { p in
                    p.addArc(center: CGPoint(x: 12, y: 12), radius: 9.3,
                             startAngle: .degrees(205), endAngle: .degrees(520), clockwise: false)
                    p.move(to: CGPoint(x: 3.6, y: 3.6))
                    p.addLine(to: CGPoint(x: 3.6, y: 8.1))
                    p.addLine(to: CGPoint(x: 8.1, y: 8.1))
                }, ink)
                wave(7.6, 12.6, heights: [1.6, 6.4, 4, 1.6])
            case .about:
                for y: CGFloat in [7, 17] {
                    let x: CGFloat = y == 7 ? 8 : 16
                    line(3, y, 21, y, ink, 2.4)
                    dot(x, y, 3.7, y == 7 ? accent : ink)
                    dot(x, y, 1.35, inset)
                }
            case .statistics:
                stroke(Path(ellipseIn: CGRect(x: 2.3, y: 2.3, width: 19.4, height: 19.4)), ink)
                dot(12, 8.8, 3.3, accent)
                context.fill(Path { p in
                    p.move(to: CGPoint(x: 5.6, y: 18.6))
                    p.addCurve(to: CGPoint(x: 18.4, y: 18.6), control1: CGPoint(x: 6, y: 11.6),
                               control2: CGPoint(x: 18, y: 11.6))
                    p.addQuadCurve(to: CGPoint(x: 5.6, y: 18.6), control: CGPoint(x: 12, y: 24))
                }, with: .color(ink))
            default:
                context.draw(Image(systemName: section.systemImage), at: CGPoint(x: 12, y: 12))
            }
        }
        .accessibilityHidden(true)
    }
}

struct RemoteNavigationRow: View {
    let section: SettingsSection
    let title: String
    let selected: Bool
    let badge: Bool
    let localize: (String) -> String
    @Environment(\.colorScheme) private var scheme
    @State private var hovered = false

    var body: some View {
        let short = section.compactTitleKey.map { localize("local.sidebar." + $0) } ?? title
        VStack(spacing: 3) {
            RemoteNavigationIcon(section: section, selected: selected)
                .frame(width: 23, height: 23)
            Text(short)
                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? navigationBlue(scheme) : Color.primary.opacity(0.82))
                .lineLimit(1)
        }
        .frame(width: 64, height: 52)
        .contentShape(Rectangle())
        .background(selected ? navigationBlue(scheme).opacity(scheme == .dark ? 0.14 : 0.10) : Color.primary.opacity(hovered ? 0.05 : 0),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(alignment: .leading) {
            if selected {
                Capsule().fill(navigationBlue(scheme).opacity(0.8))
                    .frame(width: 2, height: 18).padding(.leading, 3)
            }
        }
        .overlay(alignment: .topTrailing) {
            if badge {
                Circle().fill(.red).frame(width: 7, height: 7)
                    .overlay(Circle().stroke(selected ? Color.white : Color.clear, lineWidth: 1))
                    .padding(.top, 7).padding(.trailing, 9)
            }
        }
        .onHover { hovered = $0 }
        .accessibilityElement(children: .ignore).accessibilityLabel(Text(title)).help(title)
    }
}
