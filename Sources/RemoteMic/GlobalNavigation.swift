import AppKit

/// A single remote owns the session. Only the AX snapshot walk runs off the main queue.
final class GlobalNavigation {
    typealias Item = NavigationAX.Item
    static let directions: [RemoteButton] = [.up,.down,.left,.right]
    private let reader = DispatchQueue(label:"EchoBox.navigation.scan",qos:.userInitiated)
    private lazy var motion = MousePointerMotionController()
    private var ax: NavigationAX?
    private(set) var snapshot: NavigationAX.Snapshot?
    private(set) var current: Item?
    private(set) var pointer = false
    private var history = [(AXUIElement?,Item?)]()
    private var held = Set<String>()
    private var owner: String?
    private var generation = 0
    private var reading = false
    private var missingWindow = false
    private var timer: Timer?
    private var repeatTimer: Timer?
    private var longPress: DispatchWorkItem?
    private var down: RemoteButton?
    private var pendingClick: AXUIElement?
    private var startedPointer = false
    private var pausedUntil: TimeInterval = 0
    private var scrollKey: RemoteButton?
    private var emptyAnchor: Item?
    private var panels = [NSPanel]()
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var busy: Bool { now < pausedUntil }
    private func tip(_ message: String) {
        DispatchQueue.main.async { NoticeCenter.shared.show(Notice(tier:.tip,title:message)) }
    }

    func toggle(_ source: String) {
        if owner != nil { close(); return }
        guard AXIsProcessTrusted() else { tip(LocalizationStore.currentText("echo.navigation.permission")); return }
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        let client = NavigationAX(app.processIdentifier)
        if client.codex {
            AXUIElementSetAttributeValue(client.app,"AXManualAccessibility" as CFString,kCFBooleanTrue)
        }
        owner = source
        ax = client
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval:0.48,repeats:true) { [weak self] _ in self?.refresh() }
    }

    private func refresh() {
        guard let ax else { return }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == ax.pid else { close(); return }
        guard !reading, !busy else { return }
        reading = true
        let token = generation
        reader.async { [weak self] in
            let result = ax.scan()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token else { return }
                self.reading = false
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == ax.pid else { self.close(); return }
                if let result { self.missingWindow = false; self.update(result) }
                else {
                    self.hide()
                    if !self.missingWindow && self.snapshot == nil { self.tip(LocalizationStore.currentText("echo.navigation.window")) }
                    self.missingWindow = true
                }
            }
        }
    }

    static func nearest(_ items: [Item], to previous: Item) -> Item? {
        if let same = items.first(where:{ $0.node == previous.node }) { return same }
        let peers = items.filter { $0.region == previous.region }
        func distance(_ target: Item) -> CGFloat {
            hypot(target.center.x - previous.center.x,target.center.y - previous.center.y)
        }
        return peers.min { distance($0) < distance($1) }
    }

    private func update(_ next: NavigationAX.Snapshot) {
        let old = snapshot
        let changed = old?.layer != next.layer || old?.window != next.window
        var anchor = current ?? emptyAnchor
        if changed {
            stopMovement()
            pendingClick = nil
            if next.layer == nil && old?.layer == nil { history.removeAll() }
            if let index = history.lastIndex(where:{ $0.0 == (next.layer ?? next.window) }) {
                anchor = history[index].1
                history.removeSubrange(index...)
            } else {
                if let old, next.layer != nil {
                    history.append((old.layer ?? old.window,current))
                    if history.count > 16 { history.removeFirst() }
                }
                anchor = nil
            }
            if !next.items.isEmpty { pointer = false }
        }
        snapshot = next
        if let anchor {
            current = Self.nearest(next.items,to:anchor) ?? (changed ? next.items.first : nil)
        } else if next.layer != nil {
            current = next.items.first
        } else {
            let point = CGEvent(source:nil)?.location ?? .zero
            current = next.items.first { $0.frame.contains(point) } ??
                next.items.last { $0.role == "AXTextArea" } ?? next.items.first
        }
        // Keep the region even across several pages containing only plain text.
        emptyAnchor = current == nil && !changed ? anchor : nil
        if let key = scrollKey, !changed, let item = current, let target = neighbor(item,key) {
            current = target
        }
        scrollKey = nil
        if old == nil && current == nil { tip(LocalizationStore.currentText("echo.navigation.target")) }
        display()
    }

    private func neighbor(_ origin: Item, _ key: RemoteButton) -> Item? {
        guard let snapshot else { return nil }
        return Self.destination(snapshot.items, from:origin, direction:key)
    }

    static func destination(_ all: [Item], from origin: Item, direction key: RemoteButton) -> Item? {
        // Keep vertical movement inside the scroll pane, even if the window's close
        // button is the next geometrical neighbor. Left/right can leave the pane.
        let vertical = key == .up || key == .down
        let items = vertical && origin.region != nil ? all.filter { $0.region == origin.region } : all
        guard let index = items.firstIndex(where: { $0.node == origin.node }) else { return nil }
        let n = MissionControlNavigator.neighbor(in:items.map { $0.frame },from:index,direction:key)
        return n == index ? nil : items[n]
    }

    func claims(_ source: String, _ key: RemoteButton) -> Bool {
        held.contains(source + "/" + key.rawValue) ||
            (owner == source && (Self.directions.contains(key) || key == .ok || key == .back))
    }
    func handle(_ source: String, _ key: RemoteButton, _ phase: RemoteButtonPhase) -> Bool {
        let id = source + "/" + key.rawValue
        if phase == .release {
            guard held.remove(id) != nil else { return false }
            if owner == source {
                if down == key { stopMovement() }
                if key == .ok {
                    longPress?.cancel()
                    longPress = nil
                    if !startedPointer { confirm() }
                    pendingClick = nil
                }
            }
            return true
        }
        guard owner == source else { return false }
        guard claims(source,key) else {
            if key != .volumeDown && key != .volumeUp && key != .mute { close() }
            return false
        }
        guard held.insert(id).inserted else { return true }
        guard active else { close(); return true }
        stopMovement()
        switch key {
        case .back:
            cancelConfirmation()
            back()
        case .ok:
            startedPointer = false
            pendingClick = current?.node
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.active, self.held.contains(id) else { return }
                self.startedPointer = true
                if !self.pointer {
                    self.pointer = true
                    self.hide()
                    if let point = self.current?.center { _ = KeyboardInjector.postMouseMoved(to:point) }
                    self.tip(LocalizationStore.currentText("echo.navigation.pointer"))
                }
            }
            longPress = work
            DispatchQueue.main.asyncAfter(deadline:.now()+0.48,execute:work)
        default:
            cancelConfirmation()
            down = key
            if pointer, let direction = MouseMoveDirection(rawValue:key.rawValue) {
                motion.begin(button:key,direction:direction,distance:24)
            } else {
                step(key)
                let timer = Timer(timeInterval:0.15,repeats:true) { [weak self] _ in
                    guard let self, self.down == key else { return }
                    self.step(key)
                }
                timer.fireDate = Date(timeIntervalSinceNow:0.38)
                RunLoop.main.add(timer,forMode:.common)
                repeatTimer = timer
            }
        }
        return true
    }

    private var active: Bool {
        guard let ax else { return false }
        return NSWorkspace.shared.frontmostApplication?.processIdentifier == ax.pid
    }
    private func cancelConfirmation() {
        longPress?.cancel()
        longPress = nil
        pendingClick = nil
        startedPointer = true
    }
    private func stopMovement() {
        repeatTimer?.invalidate()
        repeatTimer = nil
        if pointer && down != nil { motion.stopAll(reason:"navigation") }
        down = nil
    }
    private func rescan(after delay: TimeInterval) {
        // Drop any pre-click scan so an obsolete layer cannot reappear.
        generation &+= 1
        reading = false
        let token = generation
        pausedUntil = now + delay
        DispatchQueue.main.asyncAfter(deadline:.now()+delay) { [weak self] in
            if self?.generation == token { self?.refresh() }
        }
    }
    private func confirm() {
        guard active, !busy, let ax else { return }
        if pointer {
            _ = KeyboardInjector.postLeftClick()
        } else {
            guard !missingWindow, let item = current, item.node == pendingClick, let snapshot,
                  ax.activate(item,window:snapshot.window) else {
                refresh()
                return
            }
        }
        rescan(after:0.13)
    }

    private func back() {
        if pointer { pointer = false; display(); refresh(); return }
        guard snapshot?.layer != nil || !history.isEmpty else { close(); return }
        guard !busy, let ax, let snapshot, ax.element(ax.app,"AXFocusedWindow") == snapshot.window else { return }
        for state in [true,false] { _ = KeyboardInjector.postKeyState(code:53,isDown:state,flags:[]) }
        rescan(after:0.13)
    }

    private func step(_ key: RemoteButton) {
        guard active else { close(); return }
        guard !missingWindow, !busy, scrollKey == nil, let item = current ?? emptyAnchor, let ax else { return }
        if let target = neighbor(item,key) {
            current = target
            display()
            return
        }
        guard key == .up || key == .down, let region = item.region ?? snapshot?.layer,
              let snapshot, ax.element(ax.app,"AXFocusedWindow") == snapshot.window,
              let frame = ax.frame(region) else { return }
        var point = item.center
        if ax.codex, snapshot.layer == nil,
           let editor = snapshot.items.last(where:{ $0.role == "AXTextArea" && $0.region == region }),
           let body = ScrollRegionInjector.conversationPoint(window:snapshot.bounds,editor:editor.frame,
                                                             learned:nil,chatApp:true) {
            point = body
        }
        guard frame.contains(point), ax.contains(region,point),
              let event = CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:1,
                                  wheel1:Int32(min(240,frame.height * 0.42)) * (key == .up ? 1 : -1),
                                  wheel2:0,wheel3:0) else { return }
        event.location = point
        event.post(tap:.cghidEventTap)
        scrollKey = key
        rescan(after:0.09)
    }

    private func hide() { panels.forEach { $0.orderOut(nil) } }

    private func display() {
        guard let item = current, !pointer else { hide(); return }
        var frames = [item.frame]
        for key in Self.directions {
            if let rect = neighbor(item,key)?.frame, !frames.contains(rect) { frames.append(rect) }
        }
        while panels.count < frames.count {
            let panel = NSPanel(contentRect:.zero,styleMask:[.nonactivatingPanel,.borderless],backing:.buffered,defer:false)
            panel.isOpaque = false
            panel.hasShadow = false
            panel.backgroundColor = .clear
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            panel.level = .popUpMenu
            panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
            let main = panels.isEmpty
            let view = NSView()
            view.wantsLayer = true
            view.layer?.cornerRadius = 7
            view.layer?.borderWidth = main ? 3 : 1.5
            view.layer?.borderColor = NSColor.systemBlue.withAlphaComponent(main ? 1 : 0.46).cgColor
            view.layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(main ? 0.10 : 0.025).cgColor
            panel.contentView = view
            panels.append(panel)
        }
        for (i,panel) in panels.enumerated() {
            guard frames.indices.contains(i) else { panel.orderOut(nil); continue }
            let f = frames[i].insetBy(dx:-2,dy:-2)
            let rect = CGRect(x:f.minX,y:(NSScreen.screens.first?.frame.maxY ?? 0)-f.maxY,width:f.width,height:f.height)
            if panel.frame != rect {
                if i == 0 && panel.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0.075
                        panel.animator().setFrame(rect,display:true)
                    }
                } else { panel.setFrame(rect,display:true) }
            }
            if !panel.isVisible { panel.orderFrontRegardless() }
        }
    }

    func reset(_ source: String) {
        if owner == source { close() }
        held = held.filter { !$0.hasPrefix(source + "/") }
    }
    func close() {
        guard owner != nil else { return }
        generation &+= 1
        owner = nil
        cancelConfirmation()
        stopMovement()
        timer?.invalidate()
        timer = nil
        ax = nil
        reading = false
        missingWindow = false
        pausedUntil = 0
        pointer = false
        history.removeAll()
        scrollKey = nil
        current = nil
        emptyAnchor = nil
        snapshot = nil
        hide()
    }
}
