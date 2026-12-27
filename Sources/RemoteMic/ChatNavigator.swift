import AppKit

enum ChatNavigator {
    struct Row {
        let frame: CGRect
        let selected: Bool
        let list: Int
    }

    static func adjacent(_ rows: [Row], delta: Int) -> Int? {
        let selected = rows.indices.filter { rows[$0].selected }
        guard selected.count == 1, let i = selected.first, delta == 1 || delta == -1 else { return nil }
        let current = rows[i]
        let peers = rows.indices.filter {
            rows[$0].list == current.list &&
            abs(rows[$0].frame.minX - current.frame.minX) < 6 &&
            abs(rows[$0].frame.width - current.frame.width) < 12 &&
            abs(rows[$0].frame.height - current.frame.height) < 10
        }.sorted { rows[$0].frame.minY < rows[$1].frame.minY }
        guard let pos = peers.firstIndex(of: i), peers.indices.contains(pos + delta) else { return nil }
        let target = peers[pos + delta]
        return abs(rows[target].frame.minY - current.frame.minY) >= 12 ? target : nil
    }

    struct Target {
        let frame: CGRect
        let valid: () -> Bool
        let press: () -> Bool
    }
    struct List {
        let items: [Target]
        let initial: Int
    }
    struct Failure: Error { let message: String }

    static func scan(_ pid: pid_t, _ id: String) -> Result<List,Failure> {
        guard ["com.openai.codex","com.openai.chat"].contains(id) else { return .failure(Failure(message: LocalizationStore.currentText("echo.chat.switch"))) }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        func attr(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(e, key as CFString, &value)
            return value
        }
        func rect(_ e: AXUIElement) -> CGRect? {
            guard let p = attr(e,"AXPosition"), let s = attr(e,"AXSize"),
                  CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
            var point = CGPoint.zero, size = CGSize.zero
            guard AXValueGetValue(p as! AXValue, .cgPoint, &point),
                  AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
            return CGRect(origin: point, size: size)
        }
        guard let w = attr(app,"AXFocusedWindow"), CFGetTypeID(w) == AXUIElementGetTypeID() else { return .failure(Failure(message: LocalizationStore.currentText("echo.chat.access"))) }
        let win = w as! AXUIElement
        guard let bounds = rect(win) else { return .failure(Failure(message: LocalizationStore.currentText("echo.chat.window"))) }
        var nodes = [(win,0,0)], rows = [Row](), targets = [AXUIElement]()
        var index = 0
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while index < nodes.count && index < 1200 && ContinuousClock.now < deadline {
            let (node,depth,parent) = nodes[index]
            index += 1
            let role = attr(node,"AXRole") as? String ?? ""
            if ["AXStaticText","AXTable","AXTextArea","AXTextField","AXToolbar"].contains(role) { continue }
            let list = ["AXList","AXOutline"].contains(role) ? index : parent
            if ["AXGroup","AXList","AXScrollArea"].contains(role), let f = rect(node),
               f.minX > bounds.minX + min(430, bounds.width * 0.42) { continue }
            if list != 0 && ["AXButton","AXRow","AXLink"].contains(role),
               let f = rect(node), f.width >= 110, f.width < bounds.width * 0.55,
               f.minX < bounds.minX + bounds.width * 0.3, (18...90).contains(f.height),
               attr(node,"AXEnabled") as? Bool != false {
                let current = attr(node,"AXARIACurrent") as? String
                let selected = current == "page" || current == "true" || attr(node,"AXSelected") as? Bool == true
                rows.append(Row(frame: f, selected: selected, list: list))
                targets.append(node)
                continue
            }
            if depth < 38, let children = attr(node,"AXChildren") as? [AXUIElement] {
                nodes += children.prefix(160).map { ($0,depth+1,list) }
            }
        }
        let current = rows.indices.filter { rows[$0].selected }
        guard current.count == 1, let first = current.first else {
            return .failure(Failure(message: LocalizationStore.currentText("echo.chat.select")))
        }
        let base = rows[first]
        let peers = rows.indices.filter {
            rows[$0].list == base.list && bounds.contains(rows[$0].frame) &&
            abs(rows[$0].frame.minX - base.frame.minX) < 6 &&
            abs(rows[$0].frame.width - base.frame.width) < 12 &&
            abs(rows[$0].frame.height - base.frame.height) < 10
        }.sorted { rows[$0].frame.minY < rows[$1].frame.minY }
        guard let initial = peers.firstIndex(of: first),
              zip(peers,peers.dropFirst()).allSatisfy({ rows[$1].frame.minY - rows[$0].frame.minY >= 12 }) else {
            return .failure(Failure(message: LocalizationStore.currentText("echo.chat.scroll")))
        }
        let original = targets[first]
        let items = peers.map { i -> Target in
            let node = targets[i], frame = rows[i].frame
            func valid() -> Bool {
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                      let active = attr(app,"AXFocusedWindow"), CFEqual(active,win),
                      rect(node) == frame, attr(node,"AXEnabled") as? Bool != false else { return false }
                let current = attr(original,"AXARIACurrent") as? String
                return current == "page" || current == "true" || attr(original,"AXSelected") as? Bool == true
            }
            return Target(frame: frame, valid: valid, press: {
                guard valid() else { return false }
                if AXUIElementPerformAction(node,"AXPress" as CFString) == .success { return true }
                guard attr(node,"AXRole") as? String == "AXRow" else { return false }
                return AXUIElementSetAttributeValue(node,"AXSelected" as CFString,kCFBooleanTrue) == .success
            })
        }
        return .success(List(items: items, initial: initial))
    }
}

final class ChatSelection {
    private var owner: String?
    private var generation = 0
    private var held = Set<String>()
    private var list: ChatNavigator.List?
    private var cursor = 0
    private var pending = [RemoteButton]()
    private var timeout: DispatchWorkItem?
    private var panel: NSPanel?
    private var check: Timer?
    private let queue = DispatchQueue(label: "echo.sidebar.scan")
    var draw: ((CGRect) -> Void)?
    private func tip(_ text: String) {
        DispatchQueue.main.async { NoticeCenter.shared.show(Notice(tier: .tip, title: text)) }
    }

    func toggle(_ source: String) {
        if owner != nil { close(); return }
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        let pid = app.processIdentifier, id = app.bundleIdentifier?.lowercased() ?? ""
        begin(source)
        let token = generation
        queue.async { [weak self] in
            let result = ChatNavigator.scan(pid,id)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token else { return }
                switch result {
                case .success(let rows): self.load(rows)
                case .failure(let failure): self.close(); self.tip(failure.message)
                }
            }
        }
    }

    func begin(_ source: String) {
        close()
        owner = source
        renew()
    }
    func load(_ rows: ChatNavigator.List) {
        guard owner != nil, rows.items.indices.contains(rows.initial) else { close(); return }
        list = rows
        cursor = rows.initial
        highlight()
        let inputs = pending
        pending.removeAll()
        for key in inputs where owner != nil { apply(key) }
        if owner != nil && draw == nil {
            check = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak self] timer in
                guard let self, let list = self.list else { timer.invalidate(); return }
                if !list.items[self.cursor].valid() { self.close() }
            }
        }
    }

    func claims(_ source: String, _ key: RemoteButton) -> Bool {
        held.contains(source + "/" + key.rawValue) ||
        (owner == source && [.up,.down,.ok,.back].contains(key))
    }
    func handle(_ source: String, _ key: RemoteButton, _ phase: RemoteButtonPhase) -> Bool {
        let id = source + "/" + key.rawValue
        if phase == .release { return held.remove(id) != nil }
        guard claims(source,key) else {
            if owner == source { close() }
            return false
        }
        guard held.insert(id).inserted else { return true }
        if key == .back { close(); return true }
        renew()
        if list == nil {
            if key == .ok { return true }
            if pending.count < 20 { pending.append(key) }
        } else { apply(key) }
        return true
    }

    private func apply(_ key: RemoteButton) {
        guard let list else { return }
        if key == .ok {
            let target = list.items[cursor]
            close()
            if !target.press() { tip(LocalizationStore.currentText("echo.chat.retry")) }
            return
        }
        let next = cursor + (key == .up ? -1 : 1)
        guard list.items.indices.contains(next) else { NSSound.beep(); return }
        cursor = next
        highlight()
    }

    private func highlight() {
        guard let list else { return }
        let item = list.items[cursor]
        guard item.valid() else { close(); return }
        if let draw { draw(item.frame); return }
        let f = item.frame
        let y = (NSScreen.screens.first?.frame.maxY ?? 0) - f.maxY
        let frame = CGRect(x:f.minX,y:y,width:f.width,height:f.height)
        let window = panel ?? NSPanel(contentRect: frame, styleMask: [.borderless,.nonactivatingPanel],
                                       backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        window.level = .floating
        window.setFrame(frame,display:true)
        let view = NSView(frame:CGRect(origin:.zero,size:frame.size))
        view.wantsLayer = true
        view.layer?.cornerRadius = 8
        view.layer?.borderColor = NSColor.systemBlue.cgColor
        view.layer?.borderWidth = 2.5
        view.layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.16).cgColor
        window.contentView = view
        panel = window
        window.orderFrontRegardless()
    }

    private func renew() {
        timeout?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.close() }
        timeout = task
        DispatchQueue.main.asyncAfter(deadline:.now() + 30,execute:task)
    }

    func reset(_ source: String) {
        if owner == source { close() }
        held = held.filter { !$0.hasPrefix(source + "/") }
    }
    func close() {
        generation &+= 1
        owner = nil
        pending.removeAll()
        check?.invalidate()
        check = nil
        timeout?.cancel()
        panel?.orderOut(nil)
        panel = nil
        list = nil
    }
}
