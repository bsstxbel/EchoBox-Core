import AppKit
import SceneKit
import SwiftUI

enum RemoteMappingSide: Equatable {
    case left
    case right
}

private struct MappingActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Highlight(configuration: configuration)
    }

    private struct Highlight: View {
        let configuration: ButtonStyle.Configuration
        @State private var hovered = false

        var body: some View {
            configuration.label
                .contentShape(Rectangle())
                .background(Color.primary.opacity(configuration.isPressed ? 0.12 : hovered ? 0.065 : 0),
                            in: RoundedRectangle(cornerRadius: 5))
                .onHover { hovered = $0 }
        }
    }
}

struct RemoteMappingPlacement: Identifiable {
    let button: RemoteButton
    let side: RemoteMappingSide
    let anchor: UnitPoint
    let targetY: CGFloat

    var id: RemoteButton { button }
}

enum RemoteMappingLayout {
    static let canvasHeight: CGFloat = 570
    static let cardHeight: CGFloat = 66

    static func summaryTriggers(configured: (ButtonTrigger) -> Bool) -> [ButtonTrigger] {
        ButtonTrigger.allCases.filter { $0 == .singleClick || configured($0) }
    }
    static let remoteSize = CGSize(width: 251, height: 510)
    static let arrowCardGap: CGFloat = 7

    static func anchor(_ x: CGFloat, _ y: CGFloat) -> UnitPoint {
        let scale = remoteSize.height / RC003Model.viewportHeight
        return UnitPoint(x: 0.5 + x * scale / remoteSize.width, y: 0.5 - y * scale / remoteSize.height)
    }

    static let buttonPlacements: [RemoteMappingPlacement] = [
        RemoteMappingPlacement(button: .power, side: .left, anchor: anchor(-9.15, 61.2), targetY: 0.08),
        RemoteMappingPlacement(button: .up, side: .left, anchor: anchor(0, 50.5), targetY: 0.23),
        RemoteMappingPlacement(button: .left, side: .left, anchor: anchor(-11, 39.5), targetY: 0.38),
        RemoteMappingPlacement(button: .back, side: .left, anchor: anchor(-7.2, 18), targetY: 0.53),
        RemoteMappingPlacement(button: .home, side: .left, anchor: anchor(-7.2, 4.8), targetY: 0.68),
        RemoteMappingPlacement(button: .menu, side: .left, anchor: anchor(-7.2, -8.4), targetY: 0.83),
        RemoteMappingPlacement(button: .right, side: .right, anchor: anchor(11, 39.5), targetY: 0.215),
        RemoteMappingPlacement(button: .ok, side: .right, anchor: anchor(0, 39.5), targetY: 0.36),
        RemoteMappingPlacement(button: .down, side: .right, anchor: anchor(0, 28.5), targetY: 0.505),
        RemoteMappingPlacement(button: .volumeUp, side: .right, anchor: anchor(7.2, 18), targetY: 0.65),
        RemoteMappingPlacement(button: .volumeDown, side: .right, anchor: anchor(7.2, 4.8), targetY: 0.795),
        RemoteMappingPlacement(button: .tv, side: .right, anchor: anchor(7.2, -8.4), targetY: 0.94),
    ]

    static let voiceAnchor = anchor(9.15, 61.2)
    static let voiceTargetY: CGFloat = 0.07

    static func remotePoint(for anchor: UnitPoint, canvasWidth: CGFloat, rotation: simd_quatf) -> CGPoint {
        let scale = remoteSize.height / RC003Model.viewportHeight
        let position = SIMD3<Float>(Float((anchor.x - 0.5) * remoteSize.width),
                                    Float((0.5 - anchor.y) * remoteSize.height), Float(5.53 * scale))
        let projected = rotation.act(position)
        return CGPoint(x: canvasWidth / 2 + CGFloat(projected.x), y: canvasHeight / 2 - CGFloat(projected.y))
    }

    static func cardEdgePoint(
        side: RemoteMappingSide,
        targetY: CGFloat,
        canvasWidth: CGFloat,
        cardWidth: CGFloat
    ) -> CGPoint {
        CGPoint(
            x: side == .left ? cardWidth : canvasWidth - cardWidth,
            y: canvasHeight * targetY
        )
    }

    static func cardWidth(for canvasWidth: CGFloat) -> CGFloat {
        min(300, max(104, (canvasWidth - 232) / 2))
    }

    static func connectionControlPoints(
        start: CGPoint,
        end: CGPoint,
        side: RemoteMappingSide
    ) -> (start: CGPoint, end: CGPoint) {
        let direction: CGFloat = side == .left ? -1 : 1
        let distance = min(70, max(34, abs(end.x - start.x) * 0.58))
        let endpointDistance = min(42, max(24, distance * 0.6))
        return (
            CGPoint(x: start.x + direction * distance, y: start.y),
            CGPoint(x: end.x - direction * endpointDistance, y: end.y)
        )
    }

    static func arrowTip(cardEdge: CGPoint, side: RemoteMappingSide) -> CGPoint {
        let direction: CGFloat = side == .left ? -1 : 1
        return CGPoint(
            x: cardEdge.x - direction * arrowCardGap,
            y: cardEdge.y
        )
    }
}

/// 卡片动作的来源。只有继承项在窄卡片上加链接图标；显式动作的来源
/// 在编辑区和悬停帮助里完整呈现，避免图标占用动作名宽度。
enum RemoteMappingActionSource {
    case base
    case inherited
    case explicit
    case unavailable
}

enum RC003Hit: Hashable {
    case button(RemoteButton)
    case voice

    // A click always starts in the resting orthographic view. Convert points to model mm.
    static func resolve(_ point: CGPoint, reserved: Set<RemoteButton>) -> Self? {
        let size = RemoteMappingLayout.remoteSize
        let mm = RC003Model.viewportHeight / size.height
        let x = (point.x - size.width / 2) * mm
        let y = (size.height / 2 - point.y) * mm
        let ringY = y - 39.5
        let radius = hypot(x, ringY)
        let key: RemoteButton
        if hypot(x - 9.15, y - 61.2) <= 4.1 { return .voice }
        if hypot(x + 9.15, y - 61.2) <= 4.1 {
            key = .power
        } else if radius <= 7.5 {
            key = .ok
        } else if radius <= 14.52 {
            key = abs(x) > abs(ringY) ? (x > 0 ? .right : .left) : (ringY > 0 ? .up : .down)
        } else if hypot(x - 7.2, max(0, abs(y - 11.4) - 6.6)) <= 5.87 {
            key = y >= 11.4 ? .volumeUp : .volumeDown
        } else if hypot(x + 7.2, y - 18) <= 5.87 {
            key = .back
        } else if hypot(x + 7.2, y - 4.8) <= 5.87 {
            key = .home
        } else if hypot(x + 7.2, y + 8.4) <= 5.87 {
            key = .menu
        } else if hypot(x - 7.2, y + 8.4) <= 5.87 {
            key = .tv
        } else {
            return nil
        }
        return reserved.contains(key) ? nil : .button(key)
    }

    static func presses(_ buttons: Set<RemoteButton>, voice: Bool, mouse: Self?) -> [String: CGFloat] {
        var keys = buttons
        if case .button(let button) = mouse { keys.insert(button) }
        var result: [String: CGFloat] = [:]
        if voice || mouse == .voice { result["voice"] = 0 }
        for key in keys {
            switch key {
            case .up, .down:
                result["ring", default: 0] += key == .up ? -RC003Model.ringTilt : RC003Model.ringTilt
            case .left, .right:
                result["ring", default: 0] += 0
                result["ringY", default: 0] += key == .left ? -RC003Model.ringTilt : RC003Model.ringTilt
            case .volumeUp, .volumeDown:
                result["volume", default: 0] += key == .volumeUp ? -0.034 : 0.034
            default: result[key.rawValue] = 0
            }
        }
        return result
    }
}

struct RC003Gesture {
    var drag: CGSize = .zero
    var hit: RC003Hit?
    var rotating = false

    mutating func update(start: CGPoint, translation: CGSize, reserved: Set<RemoteButton>) {
        rotating = rotating || hypot(translation.width, translation.height) >= 3
        drag = rotating ? translation : .zero
        hit = rotating ? nil : RC003Hit.resolve(start, reserved: reserved)
    }
}

struct RemoteMappingCanvas: View {
    @EnvironmentObject private var localization: LocalizationStore

    @Binding var selectedButton: RemoteButton
    let activeButtons: Set<RemoteButton>
    var voicePressed = false
    @State private var hoverKey: RemoteButton?
    @State private var hoverVoice = false
    @State private var modelHover: RC003Hit?
    var voiceLabel = "Fn"
    @GestureState private var pointer = RC003Gesture()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var rotation: simd_quatf { Self.rotation(for: pointer.drag) }

    static func rotation(for drag: CGSize) -> simd_quatf {
        let yaw = Float(min(0.568, max(-0.568, drag.width / 280)))
        let pitch = Float(min(0.28, max(-0.28, drag.height / 620)))
        return simd_quatf(angle: pitch, axis: [1, 0, 0]) * simd_quatf(angle: yaw, axis: [0, 1, 0])
    }
    let actionSummary: (RemoteButton, ButtonTrigger) -> String
    let holdSummary: (RemoteButton) -> String
    /// 悬停时显示的完整形态（例如 `⌘ Command + ⇧ Shift + H`）；卡片正文用 `actionSummary`。
    var actionDetail: ((RemoteButton, ButtonTrigger) -> String)? = nil
    /// 方案编辑时的动作来源；继承项在窄卡片上用链接图标标记。
    var actionSource: ((RemoteButton, ButtonTrigger) -> RemoteMappingActionSource)? = nil
    /// 已配置动作的文字使用系统主题色；未配置的“无动作”保持次要文字色。
    var actionConfigured: ((RemoteButton, ButtonTrigger) -> Bool)? = nil
    let voiceSelected: Bool
    let onModelSelection: (RC003Hit) -> Void
    let onEdit: (RemoteButton, ButtonTrigger) -> Void
    let onEditHold: (RemoteButton) -> Void
    var onVoiceSettings: () -> Void = {}
    /// 方案作用域只覆盖 10 个普通按键；不在范围内的按键置灰且不可点。
    var reservedButtons: Set<RemoteButton> = []

    var body: some View {
        GeometryReader { geometry in
            let metrics = Metrics(width: geometry.size.width, rotation: rotation)
            ZStack {
                RC003SceneView(rotation: rotation, presses: RC003Hit.presses(
                    activeButtons, voice: voicePressed, mouse: pointer.hit
                ), animated: !reduceMotion)
                    .frame(
                        width: RemoteMappingLayout.remoteSize.width,
                        height: RemoteMappingLayout.remoteSize.height
                    )
                    .allowsHitTesting(false)
                    .overlay {
                        Color.clear.contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0)
                                .updating($pointer) { value, state, _ in
                                    state.update(start: value.startLocation, translation: value.translation,
                                                 reserved: reservedButtons)
                                }
                                .onEnded { value in
                                    guard !pointer.rotating,
                                          hypot(value.translation.width, value.translation.height) < 3,
                                          let hit = RC003Hit.resolve(value.startLocation, reserved: reservedButtons)
                                    else { return }
                                    onModelSelection(hit)
                                })
                            .onContinuousHover { phase in
                                if case .active(let point) = phase {
                                    modelHover = RC003Hit.resolve(point, reserved: reservedButtons)
                                } else { modelHover = nil }
                            }
                            .help("rc003.rotate")
                            .accessibilityLabel("rc003.rotate")
                    }
                    .position(x: metrics.remoteCenterX, y: RemoteMappingLayout.canvasHeight / 2)

                connectionLines(metrics: metrics)

                ForEach(RemoteMappingLayout.buttonPlacements) { placement in
                    mappingCard(placement.button)
                        .frame(width: metrics.cardWidth, height: metrics.cardHeight)
                        .position(
                            x: metrics.cardCenterX(for: placement.side),
                            y: RemoteMappingLayout.canvasHeight * placement.targetY
                        )
                }

                voiceCard
                    .frame(width: metrics.cardWidth, height: metrics.cardHeight)
                    .position(
                        x: metrics.cardCenterX(for: .right),
                        y: RemoteMappingLayout.canvasHeight * RemoteMappingLayout.voiceTargetY
                    )
            }
        }
        .frame(height: RemoteMappingLayout.canvasHeight)
    }

    private func connectionLines(metrics: Metrics) -> some View {
        Canvas { context, _ in
            for placement in RemoteMappingLayout.buttonPlacements {
                guard (!voiceSelected && selectedButton == placement.button)
                    || hoverKey == placement.button || modelHover == .button(placement.button) else { continue }
                drawConnection(
                    context: &context,
                    start: metrics.remotePoint(for: placement.anchor),
                    end: metrics.cardEdgePoint(side: placement.side, targetY: placement.targetY),
                    side: placement.side,
                    selected: !voiceSelected && selectedButton == placement.button
                )
            }
            guard voiceSelected || hoverVoice || modelHover == .voice else { return }
            drawConnection(
                context: &context,
                start: metrics.remotePoint(for: RemoteMappingLayout.voiceAnchor),
                end: metrics.cardEdgePoint(side: .right, targetY: RemoteMappingLayout.voiceTargetY),
                side: .right,
                selected: voiceSelected
            )
        }
        .allowsHitTesting(false)
    }

    private func drawConnection(
        context: inout GraphicsContext,
        start: CGPoint,
        end: CGPoint,
        side: RemoteMappingSide,
        selected: Bool
    ) {
        let arrowTip = RemoteMappingLayout.arrowTip(cardEdge: end, side: side)
        let controls = RemoteMappingLayout.connectionControlPoints(
            start: start,
            end: arrowTip,
            side: side
        )
        var path = Path()
        path.move(to: start)
        path.addCurve(to: arrowTip, control1: controls.start, control2: controls.end)

        let color = selected ? Color.accentColor : Color.secondary.opacity(0.42)
        context.stroke(
            path,
            with: .color(color),
            style: StrokeStyle(
                lineWidth: selected ? 1.6 : 1.0,
                lineCap: .round,
                lineJoin: .round
            )
        )
        let direction: CGFloat = side == .left ? -1 : 1
        var arrow = Path()
        arrow.move(to: arrowTip)
        arrow.addLine(to: CGPoint(x: arrowTip.x - direction * 6, y: arrowTip.y - 4))
        arrow.addLine(to: CGPoint(x: arrowTip.x - direction * 6, y: arrowTip.y + 4))
        arrow.closeSubpath()
        context.fill(arrow, with: .color(color))
    }

    /// 卡片正文是紧凑形态，完整形态只在悬停时出现。
    private func actionHelp(button: RemoteButton, trigger: ButtonTrigger) -> String {
        let prefix =
            "\(button.displayName(using: localization)) · \(trigger.displayName(using: localization))"
        guard let detail = actionDetail?(button, trigger), !detail.isEmpty else { return prefix }
        return "\(prefix) — \(detail)"
    }

    private func mappingCard(_ button: RemoteButton) -> some View {
        let selected = !voiceSelected && selectedButton == button
        let triggers = RemoteMappingLayout.summaryTriggers { actionConfigured?(button, $0) == true }
        let singleConfigured = actionConfigured?(button, .singleClick) == true
        let expanded = triggers.count > 1
        let hold = holdSummary(button)
        let hasHold = hold != localization.text("button_mapping.hold.entry")
        let details = triggers.map { actionHelp(button: button, trigger: $0) }
            + (hasHold ? [hold] : [])
        return Button {
            selectedButton = button
            onEdit(button, .singleClick)
        } label: {
            VStack(alignment: .leading, spacing: expanded ? 0 : 5) {
                HStack(spacing: 3) {
                    Label(button.displayName(using: localization).replacingOccurrences(of: " button", with: ""), systemImage: button.systemImage)
                        .font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 0)
                    if hasHold {
                        Image(systemName: "ellipsis.circle").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                ForEach(triggers) { trigger in
                    HStack(spacing: 3) {
                        if expanded {
                            Text(trigger.displayName(using: localization))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary).fixedSize()
                        }
                        if actionSource?(button, trigger) == .unavailable {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                .help("button_mapping.binding.unavailable_short")
                        } else if actionSource?(button, trigger) == .inherited {
                            Image(systemName: "link").font(.caption2).foregroundStyle(.secondary)
                        }
                        let configured = trigger != .singleClick || singleConfigured
                        Text(configured ? actionSummary(button, trigger) : "—")
                            .foregroundStyle(configured ? Color.accentColor : Color.secondary)
                    }
                    .font(.system(size: 12))
                }
            }
            .lineLimit(1).padding(.horizontal, expanded ? 5 : 9)
            .padding(.vertical, triggers.count == 3 ? 0 : expanded ? 6 : 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(selected ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(MappingActionStyle())
        .disabled(reservedButtons.contains(button))
        .onHover { inside in
            if inside { hoverKey = button } else if hoverKey == button { hoverKey = nil }
        }
        .help(details.joined(separator: "\n"))
    }

    private var voiceCard: some View {
        Button(action: onVoiceSettings) {
            VStack(alignment: .leading, spacing: 5) {
                Label("button_mapping.voice_button.title", systemImage: "mic.fill")
                    .font(.system(size: 13, weight: .semibold))
                Text(voiceLabel).font(.system(size: 12)).foregroundStyle(Color.accentColor)
            }
            .lineLimit(1).padding(9).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(voiceSelected ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(MappingActionStyle())
        .onHover { hoverVoice = $0 }
        .help("button_mapping.voice_button.detail")
    }

    private struct Metrics {
        let width: CGFloat
        let cardWidth: CGFloat
        let cardHeight = RemoteMappingLayout.cardHeight

        let rotation: simd_quatf

        init(width: CGFloat, rotation: simd_quatf) {
            self.rotation = rotation
            self.width = width
            cardWidth = RemoteMappingLayout.cardWidth(for: width)
        }

        var remoteCenterX: CGFloat { width / 2 }

        func cardCenterX(for side: RemoteMappingSide) -> CGFloat {
            side == .left ? cardWidth / 2 : width - cardWidth / 2
        }

        func cardEdgePoint(side: RemoteMappingSide, targetY: CGFloat) -> CGPoint {
            RemoteMappingLayout.cardEdgePoint(
                side: side,
                targetY: targetY,
                canvasWidth: width,
                cardWidth: cardWidth
            )
        }

        func remotePoint(for anchor: UnitPoint) -> CGPoint {
            RemoteMappingLayout.remotePoint(
                for: anchor,
                canvasWidth: width, rotation: rotation
            )
        }
    }
}

struct ConnectionRemoteModel: View {
    let activeButtons: Set<RemoteButton>
    let voicePressed: Bool
    @GestureState private var drag = CGSize.zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let size = CGSize(width: 104, height: 211)
        let scale = RemoteMappingLayout.remoteSize.height / size.height
        let rotation = RemoteMappingCanvas.rotation(for: CGSize(width: drag.width * scale,
                                                                height: drag.height * scale))
        RC003SceneView(rotation: rotation, presses: RC003Hit.presses(
            activeButtons, voice: voicePressed, mouse: nil
        ), animated: !reduceMotion, viewport: size)
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
        .overlay {
            Color.clear.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 3).updating($drag) { value, state, _ in
                    state = value.translation
                })
                .help("rc003.rotate")
                .accessibilityLabel("rc003.rotate")
        }
    }
}

private struct RC003SceneView: NSViewRepresentable {
    let rotation: simd_quatf
    let presses: [String: CGFloat]
    let animated: Bool
    var viewport = RemoteMappingLayout.remoteSize

    func makeCoordinator() -> RC003Model { RC003Model() }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        viewport
    }

    func makeNSView(context: Context) -> NSView {
        let model = context.coordinator
        // AppKit's cacheDisplay cannot capture a Metal layer. Render the same scene offscreen
        // only in the automated screenshot harness.
        if ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"] != nil,
           ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_INTERACTIVE"] != "1" {
            let view = NSImageView()
            view.imageScaling = .scaleProportionallyUpOrDown
            return view
        }
        let view = SCNView(frame: .zero)
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.scene = model.scene
        view.pointOfView = model.camera
        view.rendersContinuously = false
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        let model = context.coordinator
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        model.body.simdOrientation = rotation
        SCNTransaction.commit()
        model.updatePresses(presses, animated: animated && view is SCNView)
        if let imageView = view as? NSImageView, imageView.image == nil {
            let renderer = SCNRenderer(device: nil, options: nil)
            renderer.scene = model.scene
            renderer.pointOfView = model.camera
            let size = viewport
            let snapshot = renderer.snapshot(atTime: 0, with: CGSize(width: size.width * 3, height: size.height * 3),
                                             antialiasingMode: .multisampling4X)
            snapshot.size = size
            imageView.image = snapshot
        }
    }
}
