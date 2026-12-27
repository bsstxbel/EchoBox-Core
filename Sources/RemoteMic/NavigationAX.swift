import AppKit

// Frames stay in AX / Quartz coordinates until the overlay is drawn.
struct NavigationAX {
    struct Item {
        let node: AXUIElement
        let frame: CGRect
        let role: String
        let region: AXUIElement?
        let action: String
        var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
    }
    struct Snapshot {
        let window: AXUIElement
        let bounds: CGRect
        let layer: AXUIElement?
        let items: [Item]
    }
    let pid: pid_t
    let app: AXUIElement
    let codex: Bool
    init(_ pid: pid_t) {
        self.pid = pid
        codex = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier?.lowercased() == "com.openai.codex"
        app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.18)
    }
    func value(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        AXUIElementCopyAttributeValue(node, key as CFString, &result)
        return result
    }
    func element(_ node: AXUIElement, _ key: String) -> AXUIElement? {
        guard let v = value(node,key), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }
    func rect(_ p: CFTypeRef?, _ s: CFTypeRef?) -> CGRect? {
        var point = CGPoint.zero, size = CGSize.zero
        guard let p, let s, CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID(),
              AXValueGetValue(p as! AXValue,.cgPoint,&point), AXValueGetValue(s as! AXValue,.cgSize,&size),
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin:point,size:size)
    }
    func frame(_ node: AXUIElement) -> CGRect? { rect(value(node,"AXPosition"),value(node,"AXSize")) }

    func contains(_ root: AXUIElement, _ point: CGPoint) -> Bool {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app,Float(point.x),Float(point.y),&hit) == .success else { return false }
        for _ in 0..<40 {
            guard let node = hit else { break }
            if CFEqual(node,root) { return true }
            hit = element(node,"AXParent")
        }
        return false
    }

    // Read properties in a single IPC per node. Never read message text or field values.
    func scan() -> Snapshot? {
        guard let win = element(app,"AXFocusedWindow"), let bounds = frame(win) else { return nil }
        let keys = ["AXRole","AXSubrole","AXPosition","AXSize","AXEnabled","AXChildren","AXVisibleChildren","AXModal"] as CFArray
        let deadline = ProcessInfo.processInfo.systemUptime + 1.25
        var count = 0, items = [Item](), top: AXUIElement?
        var webDepth: Int?
        var regions = [AXUIElement]()
        let layers = ["AXMenu","AXSheet","AXPopover","AXDialog","AXDrawer"]
        let roots = [element(app,"AXFocusedUIElement"),element(app,"AXShownMenuUIElement")]
        var start = win
        for root in roots {
            var cursor = root
            for _ in 0..<40 {
                guard let node = cursor, !CFEqual(node,win) else { break }
                if layers.contains(value(node,"AXRole") as? String ?? "") {
                    start = node
                    break
                }
                cursor = element(node,"AXParent")
            }
        }
        func visit(_ node: AXUIElement, _ clip: CGRect, _ depth: Int, _ parentLayer: AXUIElement?) {
            guard depth < 65, count < 3200, ProcessInfo.processInfo.systemUptime < deadline else { return }
            count += 1
            var raw: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(node,keys,[],&raw) == .success,
                  let a = raw as? [AnyObject], a.count == 8, let role = a[0] as? String else { return }
            if ["AXStaticText","AXScrollBar","AXSplitter","AXMenuBar"].contains(role) { return }
            let sub = a[1] as? String ?? ""
            let box = rect(a[2],a[3])
            if role == "AXWebArea" && codex { webDepth = depth }
            // Codex mounts its composer popovers as siblings of the full-size web app.
            let portal = webDepth.map { depth == $0 + 2 } == true && role == "AXGroup" &&
                box.map { $0.width >= 60 && $0.height >= 40 && ($0.width < bounds.width - 10 || $0.height < bounds.height - 10) } == true
            let overlay = portal || layers.contains(role) || ["AXDialog","AXSystemDialog","AXPopover","AXApplicationAlertDialog"].contains(sub) || (a[7] as? Bool == true && role != "AXWindow")
            var layer = parentLayer
            var visible = clip
            if overlay, let box {
                top = node
                layer = node
                items.removeAll()
                visible = box
            }
            let pane = codex && role == "AXGroup" && box.map {
                $0.height > bounds.height * 0.85 && $0.width > 150 && $0.width < bounds.width * 0.95
            } == true && !overlay && layer == nil
            let scroll = pane || ["AXScrollArea","AXList","AXOutline","AXTable","AXWebArea"].contains(role)
            if scroll, let box {
                visible = visible.intersection(box)
                if visible.isEmpty { return }
                regions.append(node)
            }
            defer { if scroll && box != nil { regions.removeLast() } }
            if let box, box.intersects(visible), a[4] as? Bool != false,
               top == layer, role != "AXWindow", !scroll, !overlay {
                let f = box.intersection(visible)
                var names: CFArray?
                AXUIElementCopyActionNames(node,&names)
                let actions = names as? [String] ?? []
                let action: String?
                if role == "AXGroup" && (f.height < 8 || f.width < 8 || f.height > 65 && (a[5] as? [AXUIElement] ?? []).count > 1) { action = nil }
                else if actions.contains("AXPress") { action = "AXPress" }
                else if ["AXTextField","AXTextArea","AXComboBox","AXSearchField"].contains(role) { action = "focus" }
                else if role == "AXRow" || role == "AXCell" && actions.contains("AXPick") { action = "select" }
                else if ["AXPopUpButton","AXMenuButton"].contains(role) && actions.contains("AXShowMenu") { action = "AXShowMenu" }
                else { action = nil }
                if let action, f.width >= 4, f.height >= 4 {
                    items.append(Item(node:node,frame:f,role:role,region:layer ?? regions.last,action:action))
                    if !["AXRow","AXCell","AXGroup"].contains(role) { return }
                }
            }
            let children = (a[6] as? [AXUIElement]).flatMap { $0.isEmpty ? nil : $0 } ?? a[5] as? [AXUIElement] ?? []
            for child in children {
                visit(child,visible,depth+1,layer)
                if top != layer && !(codex && depth == (webDepth ?? -3) + 1) { break }
            }
        }
        visit(start,bounds,0,nil)
        var unique = Set<String>()
        var filtered = items.filter {
            ProcessInfo.processInfo.systemUptime < deadline && contains($0.node,$0.center) &&
                unique.insert(NSStringFromRect($0.frame.integral)).inserted
        }
        // Chromium sometimes gives both a wrapping group and its child a press action.
        let controls = filtered.filter { $0.role != "AXGroup" }
        filtered.removeAll { group in
            group.role == "AXGroup" && controls.contains { group.frame.contains($0.frame) }
        }
        // Codex exposes messages as nested lists. Group them with the composer in
        // the same column, without swallowing the sidebar or the right-hand pane.
        if codex, top == nil, let editor = filtered.last(where: {
            $0.role == "AXTextArea" && $0.center.y > bounds.midY && $0.frame.width >= 80
        }), let region = editor.region, let column = frame(region), column.width < bounds.width * 0.96 {
            filtered = filtered.map { item in
                guard column.contains(item.center) else { return item }
                return Item(node:item.node,frame:item.frame,role:item.role,region:region,action:item.action)
            }
        }
        return Snapshot(window:win,bounds:bounds,layer:top,items:filtered)
    }

    func activate(_ item: Item, window: AXUIElement) -> Bool {
        guard element(app,"AXFocusedWindow") == window, let box = frame(item.node),
              box.contains(item.center), value(item.node,"AXEnabled") as? Bool != false,
              contains(item.node,item.center) else { return false }
        switch item.action {
        case "focus": return AXUIElementSetAttributeValue(item.node,"AXFocused" as CFString,kCFBooleanTrue) == .success
        case "select": return AXUIElementSetAttributeValue(item.node,"AXSelected" as CFString,kCFBooleanTrue) == .success
        default: return AXUIElementPerformAction(item.node,item.action as CFString) == .success
        }
    }
}
