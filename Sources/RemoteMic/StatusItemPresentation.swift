import AppKit
import Combine
import SayAllMacRemoteCore

enum VoiceSessionWarningLevel: String, Equatable {
    case none
    case warning
    case critical

    static func resolve(elapsed: TimeInterval, model: XiaomiRemoteModel, options: VoiceIconOptions = .init()) -> Self {
        guard model == .rc001 || model == .rc003 else { return .none }
        if elapsed >= Double(options.red) { return .critical }
        if elapsed >= Double(options.yellow) { return .warning }
        return .none
    }
}

/// Presentation only: a connection is not proof that audio or input permissions are ready.
enum StatusItemPresentation: String, Equatable {
    case disconnected
    case connected
    case streaming
    case streamingWarning = "streaming_warning"
    case streamingCritical = "streaming_critical"

    var descriptionKey: String {
        switch self {
        case .streamingWarning, .streamingCritical:
            return "status_item.state.streaming"
        default:
            return "status_item.state.\(rawValue)"
        }
    }

    static func resolve(
        physicalConnected: Bool,
        phoneConnected: Bool,
        watchConnected: Bool,
        webState: WebRemoteSessionState,
        isStreaming: Bool,
        voiceWarningLevel: VoiceSessionWarningLevel = .none
    ) -> Self {
        if isStreaming {
            switch voiceWarningLevel {
            case .none: return .streaming
            case .warning: return .streamingWarning
            case .critical: return .streamingCritical
            }
        }
        if physicalConnected || phoneConnected || watchConnected { return .connected }
        if case .connected = webState { return .connected }
        return .disconnected
    }

    static func publisher(
        physicalConnected: AnyPublisher<Bool, Never>,
        phoneConnected: AnyPublisher<Bool, Never>,
        watchConnected: AnyPublisher<Bool, Never>,
        webState: AnyPublisher<WebRemoteSessionState, Never>,
        isStreaming: AnyPublisher<Bool, Never>,
        voiceWarningLevel: AnyPublisher<VoiceSessionWarningLevel, Never>? = nil
    ) -> AnyPublisher<Self, Never> {
        let warning = voiceWarningLevel ?? Just(VoiceSessionWarningLevel.none).eraseToAnyPublisher()
        return Publishers.CombineLatest4(
            physicalConnected, phoneConnected, watchConnected, webState
        )
        .combineLatest(isStreaming, warning)
        .map { connections, streaming, warningLevel in
            resolve(
                physicalConnected: connections.0,
                phoneConnected: connections.1,
                watchConnected: connections.2,
                webState: connections.3,
                isStreaming: streaming,
                voiceWarningLevel: warningLevel
            )
        }
        .removeDuplicates()
        .eraseToAnyPublisher()
    }

    /// macOS 27 leaves status item tooltips on screen after the pointer leaves.
    /// Do not install a visible tooltip on affected systems; keep the accessibility label.
    static func supportsHoverTooltip(
        on version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) -> Bool {
        version.majorVersion < 27
    }

    @MainActor
    func apply(
        to button: NSStatusBarButton,
        description: String,
        options: VoiceIconOptions = .init(), level: Int? = nil, seconds: Int = 0, peaks: [CGFloat] = [],
        showsHoverTooltip: Bool = StatusItemPresentation.supportsHoverTooltip()
    ) {
        if RC003ConnectionPolicy.isRestrictedBuild {
            button.image = icon(options: options, level: level, seconds: seconds, peaks: peaks)
        } else {
            button.image = legacyImage(description: description)
        }
        button.title = button.image == nil ? description : ""
        button.contentTintColor = nil
        button.appearsDisabled = self == .disconnected
        button.toolTip = showsHoverTooltip ? description : nil
        button.setAccessibilityLabel(description)
    }

    private func legacyImage(description: String) -> NSImage? {
        let isStreaming = self == .streaming || self == .streamingWarning || self == .streamingCritical
        let resourceName = isStreaming ? "StatusIconActiveTemplate" : "StatusIconTemplate"
        let fallbackSymbol = isStreaming ? "mic.fill" : "dot.radiowaves.left.and.right"
        // Named images are shared. Keep localized descriptions local to this status item.
        let templateImage = (NSImage(named: NSImage.Name(resourceName))?.copy() as? NSImage)
            ?? NSImage(systemSymbolName: fallbackSymbol, accessibilityDescription: description)
        let image: NSImage?
        switch self {
        case .streamingWarning:
            image = Self.coloredImage(templateImage, color: .systemYellow)
        case .streamingCritical:
            image = Self.coloredImage(templateImage, color: .systemRed)
        default:
            image = templateImage
            image?.isTemplate = true
        }
        let iconSize: CGFloat = RC003ConnectionPolicy.isRestrictedBuild ? 22 : 18
        image?.size = NSSize(width: iconSize, height: iconSize)
        image?.accessibilityDescription = description
        return image
    }

    private static func coloredImage(_ source: NSImage?, color: NSColor) -> NSImage? {
        guard let source else { return nil }
        let image = NSImage(size: source.size)
        image.lockFocus()
        defer { image.unlockFocus() }
        let rect = NSRect(origin: .zero, size: source.size)
        source.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        color.set()
        rect.fill(using: .sourceIn)
        image.isTemplate = false
        return image
    }
}

@MainActor
enum StatusMenuBatterySection {
    static let itemIdentifier = NSUserInterfaceItemIdentifier("remoteBattery")

    static func update(
        in menu: NSMenu, before anchor: NSMenuItem,
        profiles: [RemoteDeviceProfile], connectedIDs: Set<UUID>,
        levels: [UUID: Int], powerStates: [UUID: RemotePowerState],
        localization: LocalizationStore
    ) {
        guard anchor.menu === menu else { return }
        let connected = profiles.filter { connectedIDs.contains($0.id) }
        let titles = connected.compactMap { profile -> String? in
            let level = levels[profile.id]
            let power = powerStates[profile.id]
            guard RemoteBatteryPresentationPolicy.shouldShowBattery(
                model: profile.model, level: level, powerState: power
            ) else { return nil }

            let value: String
            if let level {
                value = "\(level)%"
            } else if power == .charging {
                value = localization.text("remote.device.power.charging")
            } else if power == .externalPower {
                value = localization.text("remote.device.power.external")
            } else {
                value = localization.text("common.value.unknown")
            }
            if connected.count == 1 {
                return LocalizedMessage("menu.remote_battery", arguments: [value]).text(using: localization)
            }
            let name = RemoteDeviceNamePolicy.displayName(
                for: profile, among: profiles, defaultName: localization.text(profile.model.localizationKey)
            )
            return LocalizedMessage("menu.named_remote_battery", arguments: [name, value]).text(using: localization)
        }

        let items = menu.items.filter { $0.identifier == itemIdentifier }
        guard items.map(\.title) != titles else { return }
        items.forEach(menu.removeItem)
        let index = menu.index(of: anchor)
        for (offset, title) in titles.enumerated() {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.identifier = itemIdentifier
            item.isEnabled = false
            menu.insertItem(item, at: index + offset)
        }
    }
}

enum StatusMenuRepair {
    static func titleKey(for status: String) -> String? {
        switch status {
        case "button_mapping.permission.input_monitoring_required": "menu.allow_input"
        case "button_mapping.permission.accessibility_required", "button_mapping.permission.accessibility_expired":
            "menu.allow_accessibility"
        case "button_mapping.permission.system_expired": "button_mapping.permission_prompt.open"
        default: nil
        }
    }
}

enum VoiceIconStyle: String, Codable, CaseIterable {
    case wave, ring, seconds
}

struct VoiceIconOptions: Codable, Equatable {
    var style: VoiceIconStyle = .ring
    var battery = false
    var yellow = 53
    var red = 57

    var validated: Self {
        var result = self
        if style == .seconds { result.battery = true }
        result.red = min(59, max(2, red))
        result.yellow = min(result.red - 1, max(1, yellow))
        return result
    }
}

final class VoiceIconPreferences: ObservableObject {
    static let shared = VoiceIconPreferences()
    private let defaults: UserDefaults
    private let key = "rc003.voiceIcon"
    @Published private(set) var options: VoiceIconOptions

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        options = defaults.data(forKey: key).flatMap {
            try? JSONDecoder().decode(VoiceIconOptions.self, from: $0)
        }?.validated ?? VoiceIconOptions()
    }

    func set(_ value: VoiceIconOptions) {
        options = value.validated
        defaults.set(try? JSONEncoder().encode(options), forKey: key)
    }
}

extension StatusItemPresentation {
    var transmitting: Bool { self != .connected && self != .disconnected }

    @MainActor
    func icon(options: VoiceIconOptions, level: Int?, seconds: Int, peaks: [CGFloat]) -> NSImage {
        let wide = transmitting && options.style == .seconds
        let image = NSImage(size: NSSize(width: wide ? 36 : 22, height: 22))
        image.lockFocus()
        defer { image.unlockFocus() }
        let ink: NSColor = self == .streamingWarning ? .systemYellow :
            self == .streamingCritical ? .systemRed : .black
        ink.set()
        func stroke(_ p: NSBezierPath, _ width: CGFloat = 1.65) {
            p.lineWidth = width
            p.lineCapStyle = .round
            p.stroke()
        }
        func line(_ x: CGFloat, _ y: CGFloat, _ a: CGFloat, _ b: CGFloat, _ width: CGFloat = 1.65) {
            let p = NSBezierPath()
            p.move(to: .init(x: x, y: y))
            p.line(to: .init(x: a, y: b))
            stroke(p, width)
        }
        func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
            NSBezierPath(ovalIn: NSRect(x: x-r, y: y-r, width: 2*r, height: 2*r)).fill()
        }
        func text(_ value: String, center: CGFloat, size: CGFloat) {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold),
                .foregroundColor: ink
            ]
            let label = value as NSString
            let box = label.size(withAttributes: attributes)
            label.draw(at: CGPoint(x: center-box.width/2, y: 11-box.height/2), withAttributes: attributes)
        }
        if !transmitting && (options.battery || options.style == .seconds) {
            stroke(NSBezierPath(roundedRect: NSRect(x: 1.5, y: 6, width: 17, height: 10),
                                xRadius: 2.5, yRadius: 2.5), 1.4)
            line(20.5, 10, 20.5, 12)
            if self == .connected {
                if let level {
                    let width = 13 * CGFloat(min(100, max(0, level))) / 100
                    NSBezierPath(roundedRect: NSRect(x: 3.5, y: 8, width: width, height: 6),
                                 xRadius: 1, yRadius: 1).fill()
                } else {
                    text("?", center: 10, size: 9)
                }
            }
        } else {
            switch options.style {
            case .wave:
                for i in 0..<5 {
                    let x = CGFloat(i*4+3)
                    let h: CGFloat = transmitting ? 0.6 + 7.5 * (peaks.indices.contains(i) ? peaks[i] : 0)
                        : self == .connected ? [1, 2.5, 4, 2.5, 1][i] : 0.3
                    line(x, 11-h, x, 11+h, 2.2)
                }
            case .ring:
                ink.withAlphaComponent(0.32).set()
                stroke(NSBezierPath(ovalIn: NSRect(x: 2.5, y: 2.5, width: 17, height: 17)), 2)
                ink.set()
                if transmitting {
                    let arc = NSBezierPath()
                    arc.appendArc(withCenter: CGPoint(x: 11, y: 11), radius: 8.5, startAngle: 90,
                                  endAngle: 90 - CGFloat(min(seconds, 60))*6, clockwise: true)
                    stroke(arc, 2)
                }
                if self == .streamingWarning || self == .streamingCritical {
                    text(String(seconds), center: 11, size: seconds < 100 ? 9 : 7)
                } else if self != .disconnected {
                    dot(11, 11, transmitting ? 3 : 2)
                }
            case .seconds:
                dot(4, 11, 2.5)
                text("\(seconds)s", center: 21, size: seconds < 100 ? 12 : 10)
            }
        }
        if self == .disconnected { line(3, 19, 19, 3, 2) }
        image.isTemplate = self != .streamingWarning && self != .streamingCritical
        return image
    }
}
