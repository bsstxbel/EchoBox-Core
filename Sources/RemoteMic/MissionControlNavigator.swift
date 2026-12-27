import AppKit
import ApplicationServices

/// Only armed by the Mission Control action. AX coordinates and CGEvent locations
/// share the same top-left origin, including displays with negative coordinates.
final class MissionControlNavigator {
    struct Window {
        let frame: CGRect
        let press: () -> Bool
        var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
    }

    private let windows: () -> [Window]
    private let pointer: () -> CGPoint
    private let hover: (CGPoint) -> Bool
    var onFailure: ((String) -> Void)?
    private var poll: DispatchWorkItem?
    private var pending: [RemoteButton] = []
    private var selected: CGPoint?
    private var deadline: TimeInterval = 0
    private(set) var active = false

    init(windows: @escaping () -> [Window] = MissionControlNavigator.readWindows,
         pointer: @escaping () -> CGPoint = { CGEvent(source: nil)?.location ?? .zero },
         hover: @escaping (CGPoint) -> Bool = KeyboardInjector.postMouseMoved) {
        self.windows = windows
        self.pointer = pointer
        self.hover = hover
    }

    func triggered() {
        if active { stop("toggle"); return }
        active = true
        deadline = ProcessInfo.processInfo.systemUptime + 1.5
        schedule(after: 0.36)
    }

    func claims(_ button: RemoteButton) -> Bool {
        active && (button.isDirectional || button == .ok)
    }

    func handle(_ button: RemoteButton) -> Bool {
        guard claims(button) else { return false }
        if selected == nil {
            if pending.last != .ok {
                if button == .ok && pending.count == 16 { pending.removeLast() }
                if pending.count < 16 { pending.append(button) }
            }
            return true
        }
        let items = windows()
        guard !items.isEmpty else { stop("closed"); return false }
        apply([button], to: items)
        return true
    }

    private func schedule(after delay: TimeInterval) {
        let task = DispatchWorkItem { [weak self] in self?.refresh() }
        poll = task
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: task)
    }

    func refresh(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        poll?.cancel()
        guard active else { return }
        let items = windows()
        if items.isEmpty {
            if selected == nil && now < deadline {
                schedule(after: 0.1)
            } else {
                stop(selected == nil ? "unavailable" : "closed")
            }
            return
        }
        if selected == nil {
            let commands = pending
            pending.removeAll()
            apply(commands, to: items)
        }
        if active { schedule(after: 0.35) }
    }

    private func apply(_ commands: [RemoteButton], to items: [Window]) {
        let cursor = pointer()
        let point = items.contains(where: { $0.frame.contains(cursor) }) ? cursor : (selected ?? cursor)
        var index = items.firstIndex { $0.frame.contains(point) } ?? items.indices.min {
            hypot(items[$0].center.x - point.x, items[$0].center.y - point.y)
                < hypot(items[$1].center.x - point.x, items[$1].center.y - point.y)
        }!
        for command in commands {
            if command == .ok {
                // Do not activate an unrelated window if the selected tile disappeared.
                if selected != nil && !items.contains(where: { $0.frame.contains(point) }) { break }
                if items[index].press() { stop("confirmed") }
                else {
                    AppLogger.shared.write("MISSION CONTROL result=press_failed")
                    onFailure?("press_failed")
                }
                return
            }
            index = Self.neighbor(in: items.map(\.frame), from: index, direction: command)
        }
        let center = items[index].center
        guard hover(center) else { stop("hover_failed"); return }
        selected = center
    }

    private func stop(_ reason: String) {
        poll?.cancel()
        poll = nil
        active = false
        if reason == "unavailable" || reason == "hover_failed" { onFailure?(reason) }
        selected = nil
        pending.removeAll()
        AppLogger.shared.write("MISSION CONTROL result=\(reason)")
    }

    static func neighbor(in frames: [CGRect], from index: Int, direction: RemoteButton) -> Int {
        let origin = frames[index]
        let horizontal = direction == .left || direction == .right
        let sign: CGFloat = direction == .left || direction == .up ? -1 : 1
        var best = index
        var score = CGFloat.infinity
        for (i, frame) in frames.enumerated() where i != index {
            let dx = frame.midX - origin.midX
            let dy = frame.midY - origin.midY
            let forward = sign * (horizontal ? dx : dy)
            let cross = abs(horizontal ? dy : dx)
            // Prefer aligned neighbors. Ignore slight offsets in the same row/column.
            guard forward > 0, forward >= cross * 0.75 else { continue }
            let cost = hypot(forward, cross) + cross
            if cost < score { best = i; score = cost }
        }
        if best == index {
            // A vertically offset secondary display may have no tile in the primary cone.
            for (i, frame) in frames.enumerated() where i != index {
                let forward = sign * (horizontal ? frame.midX - origin.midX : frame.midY - origin.midY)
                let cross = abs(horizontal ? frame.midY - origin.midY : frame.midX - origin.midX)
                let gap = horizontal ? max(origin.minX - frame.maxX, frame.minX - origin.maxX)
                    : max(origin.minY - frame.maxY, frame.minY - origin.maxY)
                guard forward > 0, gap > 0 else { continue }
                let cost = hypot(forward, cross) + cross
                if cost < score { best = i; score = cost }
            }
        }
        return best
    }

    private static func readWindows() -> [Window] {
        func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(element, key as CFString, &value)
            return value
        }
        func children(_ element: AXUIElement) -> [AXUIElement] {
            attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
        }
        func identifier(_ element: AXUIElement) -> String {
            attribute(element, kAXIdentifierAttribute) as? String ?? ""
        }
        func tile(_ element: AXUIElement) -> Window? {
            guard attribute(element, kAXRoleAttribute) as? String == kAXButtonRole,
                  let p = attribute(element, kAXPositionAttribute),
                  let s = attribute(element, kAXSizeAttribute),
                  CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID()
            else { return nil }
            var point = CGPoint.zero
            var size = CGSize.zero
            guard AXValueGetValue(p as! AXValue, .cgPoint, &point),
                  AXValueGetValue(s as! AXValue, .cgSize, &size),
                  size.width > 0, size.height > 0 else { return nil }
            return Window(frame: CGRect(origin: point, size: size)) {
                AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
            }
        }
        // Newer systems expose buttons directly on mc.display. Older Dock
        // versions put them under mc.windows. Never descend into the Spaces bar.
        for bundle in ["com.apple.WindowManager", "com.apple.dock"] {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { continue }
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.1)
            var result: [Window] = []
            func collect(_ element: AXUIElement, depth: Int) {
                guard depth < 5 else { return }
                switch identifier(element) {
                case "mc.display", "mc.windows":
                    for child in children(element) {
                        if let window = tile(child) { result.append(window) }
                        else { collect(child, depth: depth + 1) }
                    }
                case "mc", "mc.group", "mc.displays":
                    children(element).forEach { collect($0, depth: depth + 1) }
                default: break
                }
            }
            children(root).forEach { collect($0, depth: 0) }
            if !result.isEmpty { return result }
        }
        return []
    }
}
