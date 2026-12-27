import AppKit
import SwiftUI

/// Local five-key phrase library. No account, network service, or capture history.
@MainActor
final class LocalCommonPhrases: ObservableObject {
    struct Phrase: Codable, Equatable {
        var title = ""
        var text = ""
    }

    static let keys: [RemoteButton] = [.up, .left, .ok, .right, .down]
    private static let preferencesKey = "localCommonPhrases.v1"
    @Published private(set) var phrases: [Phrase]
    struct Group: Codable, Identifiable {
        var id = UUID()
        var name: String
        var slots = Array(repeating: Phrase(), count: 5)
    }
    private static let groupKey = "echo.phraseGroups"
    @Published private(set) var groups = [Group]()
    @Published private(set) var index = 0
    private func commitGroups() {
        guard let data = try? JSONEncoder().encode(groups) else { return }
        defaults.set(data, forKey: Self.groupKey)
        defaults.set(index, forKey: "echo.phraseIndex")
    }
    func choose(_ n: Int) {
        guard groups.indices.contains(n) else { return }
        close()
        index = n
        phrases = groups[n].slots
        commitGroups()
    }
    func addGroup() {
        groups.append(Group(name: String(format: LocalizationStore.currentText("echo.phrases.number", defaults: defaults), groups.count + 1)))
        choose(groups.count - 1)
    }
    func rename(_ name: String) {
        groups[index].name = String(name.prefix(40))
        commitGroups()
    }
    func removeGroup() {
        guard index > 0 else { return }
        groups.remove(at: index)
        choose(0)
    }
    func next() {
        choose((index + 1) % groups.count)
        NoticeCenter.shared.show(Notice(tier: .tip, title: LocalizationStore.currentText("common_phrases.title", defaults: defaults) + " · " + groups[index].name))
    }
    private let defaults: UserDefaults
    private var panel: NSPanel?
    private var source: String?
    private var destination: VoiceInputDestinationSnapshot?
    private var heldSelections = Set<String>()
    private var dismiss: DispatchWorkItem?
    private var restoreClipboard: DispatchWorkItem?
    private var clipboardSnapshot: [NSPasteboardItem] = []
    private var clipboardCount: Int?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        phrases = defaults.data(forKey: Self.preferencesKey)
            .flatMap { try? Self.decode($0) } ?? Array(repeating: Phrase(), count: Self.keys.count)
        groups = defaults.data(forKey: Self.groupKey).flatMap { try? JSONDecoder().decode([Group].self, from: $0) } ?? []
        if groups.isEmpty || groups.contains(where: { $0.slots.count != 5 }) {
            groups = [Group(name: LocalizationStore.currentText("echo.phrases.default", defaults: defaults), slots: phrases)]
        }
        let n = defaults.integer(forKey: "echo.phraseIndex")
        index = groups.indices.contains(n) ? n : 0
        phrases = groups[index].slots
    }

    func encoded() throws -> Data? {
        guard phrases.contains(where: { !$0.title.isEmpty || !$0.text.isEmpty }) else { return nil }
        return try JSONEncoder().encode(phrases)
    }

    static func decode(_ data: Data) throws -> [Phrase] {
        let decoded = try JSONDecoder().decode([Phrase].self, from: data)
        guard decoded.count == keys.count,
              decoded.allSatisfy({ $0.title.count <= 80 && $0.text.count <= 16_000 }) else {
            throw AppConfigurationError.invalidValues
        }
        return decoded
    }

    struct Backup: Codable {
        let groups: [Group]
        let index: Int
        let pages: [[String]]
    }

    func snapshot() throws -> Data {
        try JSONEncoder().encode(Backup(groups: groups, index: index,
            pages: (0..<3).map { QuickControls.values(defaults,$0) }))
    }

    static func validatedBackup(_ data: Data) throws -> Backup? {
        if let first = data.first(where: { ![9,10,13,32].contains($0) }), first == 91 {
            _ = try decode(data)
            return nil
        }
        let backup = try JSONDecoder().decode(Backup.self, from: data)
        guard backup.groups.indices.contains(backup.index), backup.groups.count <= 100,
              Set(backup.groups.map(\.id)).count == backup.groups.count,
              backup.pages.count == 3, backup.pages.allSatisfy({ page in
                  page.count == 5 && page.allSatisfy { UUID(uuidString:$0) != nil || ButtonAction(rawValue:$0) != nil }
              }) else { throw AppConfigurationError.invalidValues }
        for group in backup.groups {
            guard group.name.count <= 40 else { throw AppConfigurationError.invalidValues }
            _ = try decode(JSONEncoder().encode(group.slots))
        }
        return backup
    }

    func restore(_ data: Data) throws {
        if let backup = try Self.validatedBackup(data) {
            close()
            groups = backup.groups
            choose(backup.index)
            for (page,items) in backup.pages.enumerated() { defaults.set(items,forKey:"echo.quick.\(page)") }
            defaults.set(try JSONEncoder().encode(groups[0].slots), forKey: Self.preferencesKey)
        } else {
            let original = try Self.decode(data)
            choose(0)
            try save(original)
        }
    }

    func save(_ updated: [Phrase]) throws {
        let data = try JSONEncoder().encode(updated)
        _ = try Self.decode(data)
        groups[index].slots = updated
        commitGroups()
        if index == 0 { defaults.set(data, forKey: Self.preferencesKey) }
        phrases = updated
    }

    @discardableResult
    func show(source: String, preview: Bool = false) -> Bool {
        if panel != nil {
            close()
            return true
        }
        let target = preview ? nil : VoiceInputDestinationSnapshot.system()
        if !preview, target?.isSafeEditableDestination != true {
            NoticeCenter.shared.show(Notice(tier: .error, title: Self.message(
                "请选择要输入常用语的文本框。", "Place the cursor in an editable text field."
            )))
            return true
        }

        let window = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 430, height: 240),
            styleMask: [.titled, .closable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.title = Self.message("常用语", "Common Phrases") + " · " + groups[index].name
        window.level = .floating
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.standardWindowButton(.closeButton)?.isHidden = true
        window.contentView = NSHostingView(rootView: VStack(alignment: .leading, spacing: 12) {
            ForEach(Self.keys.indices, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(Self.keyLabel(Self.keys[index]))
                        .frame(width: 30, alignment: .center)
                        .fontWeight(.semibold)
                    let phrase = self.phrases[index]
                    Text(phrase.title.isEmpty ? (
                        phrase.text.isEmpty ? Self.message("未设置", "Unassigned") : phrase.text
                    ) : phrase.title)
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
            Divider()
            HStack {
                Text(Self.message("按对应键插入，按返回键关闭", "Press a listed key to insert. Press Back to close."))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(Self.message("关闭", "Close")) { [weak self] in self?.close() }
            }
            .font(.callout)
        }
        .padding(18))
        self.source = preview ? nil : source
        destination = target
        panel = window
        window.center()
        window.orderFrontRegardless()

        let work = DispatchWorkItem { [weak self] in self?.close() }
        dismiss = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: work)
        return true
    }

    func claims(button: String, source: String) -> Bool {
        let selection = source + "/" + button
        return heldSelections.contains(selection) || (
            self.source == source && (button == RemoteButton.back.rawValue ||
                Self.keys.contains { $0.rawValue == button })
        )
    }

    func handle(button: String, phase: String, source: String) -> Bool {
        let selection = source + "/" + button
        if phase == "release" { return heldSelections.remove(selection) != nil }
        guard phase == "press", claims(button: button, source: source) else { return false }
        guard heldSelections.insert(selection).inserted else { return true }
        if let index = Self.keys.firstIndex(where: { $0.rawValue == button }),
           let destination {
            guard !phrases[index].text.isEmpty else {
                NoticeCenter.shared.show(Notice(tier: .error, title: Self.message("此键还没有常用语。", "No phrase assigned to this key.")))
                return true
            }
            let current = VoiceInputDestinationSnapshot.system()
            if current.isSafeEditableDestination && current.focusIdentity == destination.focusIdentity {
                paste(phrases[index].text)
            } else {
                NoticeCenter.shared.show(Notice(tier: .error, title: Self.message(
                    "输入焦点已变化，常用语未插入。", "The text field changed. The phrase was not inserted."
                )))
            }
        }
        close()
        return true
    }

    func reset(source: String) {
        heldSelections = Set(heldSelections.filter { !$0.hasPrefix(source + "/") })
        if source == self.source { close() }
    }

    func close() {
        dismiss?.cancel()
        dismiss = nil
        panel?.close()
        panel = nil
        source = nil
        destination = nil
    }

    private func pasteFailure() {
        NoticeCenter.shared.show(Notice(tier: .error, title: Self.message(
            "未能发送常用语，请检查剪贴板和辅助功能权限。", "Could not send the phrase. Check the clipboard and Accessibility.")))
    }

    private func paste(_ text: String) {
        let pasteboard = NSPasteboard.general
        if clipboardCount != pasteboard.changeCount {
            let originalCount = pasteboard.changeCount
            let items = pasteboard.pasteboardItems ?? []
            let copies = items.compactMap { item -> NSPasteboardItem? in
                let copy = NSPasteboardItem()
                for type in item.types {
                    guard let data = item.data(forType: type), copy.setData(data, forType: type) else {
                        return nil
                    }
                }
                return copy
            }
            guard copies.count == items.count, pasteboard.changeCount == originalCount else {
                pasteFailure()
                return
            }
            clipboardSnapshot = copies
        }
        restoreClipboard?.cancel()
        pasteboard.clearContents()
        let wrote = pasteboard.setString(text, forType: .string)
        let count = pasteboard.changeCount
        clipboardCount = count
        let sent = wrote && KeyboardInjector.send(.commandPaste)
        if !sent { pasteFailure() }
        let restore = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if pasteboard.changeCount == count {
                pasteboard.clearContents()
                if !self.clipboardSnapshot.isEmpty && !pasteboard.writeObjects(self.clipboardSnapshot) {
                    NoticeCenter.shared.show(Notice(tier: .error, title: Self.message(
                        "未能恢复原剪贴板内容。", "Could not restore the clipboard.")))
                }
            }
            self.clipboardCount = nil
            self.clipboardSnapshot = []
            self.restoreClipboard = nil
        }
        restoreClipboard = restore
        if sent { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: restore) }
        else { restore.perform() }
    }

    static func keyLabel(_ key: RemoteButton) -> String {
        switch key {
        case .up: "↑"
        case .left: "←"
        case .right: "→"
        case .down: "↓"
        default: "OK"
        }
    }

    static func message(_ chinese: String, _ english: String) -> String {
        let language = UserDefaults.standard.string(forKey: "applicationLanguage")
        if language == "en" { return english }
        if language == "zh-Hans" { return chinese }
        return Locale.current.language.languageCode?.identifier == "zh" ? chinese : english
    }
}

struct LocalCommonPhrasesView: View {
    @ObservedObject var library: LocalCommonPhrases
    let onReturn: () -> Void
    @State private var draft: [LocalCommonPhrases.Phrase] = []
    @State private var previous: [LocalCommonPhrases.Phrase]?
    @State private var failed = false
    @State private var saved = false
    @State private var deleting = false
    @State private var restored = false

    private func persist() {
        guard draft != library.phrases else { failed = false; return }
        do {
            if !restored && previous == nil { previous = library.phrases }
            try library.save(draft)
            failed = false
            saved = true
        } catch { failed = true }
        restored = false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("common_phrases.title").font(.system(size: 24, weight: .semibold))
                Spacer()
                if failed {
                    Button("button_mapping.save.retry", action: persist).foregroundStyle(.red)
                } else if saved { Text("local_features.saved").foregroundStyle(.secondary) }
                Button("echo.undo") {
                    if let previous {
                        restored = true
                        draft = previous
                        self.previous = nil
                    }
                }.disabled(previous == nil)
                Button(action: onReturn) { Label("local_features.back", systemImage: "keyboard") }
                    .buttonStyle(.link)
            }
            HStack {
                Picker("echo.phrases.group", selection: Binding(get: { library.index }, set: { library.choose($0) })) {
                    ForEach(library.groups.indices, id: \.self) { i in Text(library.groups[i].name).tag(i) }
                }.frame(width: 180)
                TextField("echo.phrases.name", text: Binding(get: { library.groups[library.index].name }, set: library.rename))
                    .frame(maxWidth: 160)
                Button("echo.phrases.add") { library.addGroup() }.disabled(library.groups.count >= 100)
                Button("echo.phrases.remove") { deleting = true }.disabled(library.index == 0)
            }.disabled(failed)
            .alert("echo.phrases.confirm", isPresented: $deleting) {
                Button("common.action.cancel", role: .cancel) {}
                Button("common.action.delete", role: .destructive) { library.removeGroup() }
            }
            .compatibilityOnChange(of: library.index) { _ in
                draft = library.phrases
                previous = nil
                saved = false
            }
            Text("local_features.phrase_instructions").foregroundStyle(.secondary)
            Divider()
            if draft.count == 5 {
                Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                    GridRow { Color.clear.gridCellUnsizedAxes(.vertical); slot(0); Color.clear.gridCellUnsizedAxes(.vertical) }
                    GridRow { slot(1); slot(2); slot(3) }
                    GridRow { Color.clear.gridCellUnsizedAxes(.vertical); slot(4); Color.clear.gridCellUnsizedAxes(.vertical) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if failed { Text("echo.phrase.failure").foregroundStyle(.red) }
        }
        .padding(.horizontal, 22).padding(.top, 8).padding(.bottom, 18)
        .onAppear { draft = library.phrases }
        .compatibilityOnChange(of: draft) { _ in persist() }
        .onDisappear { persist() }
    }

    private func field(_ index: Int, _ key: WritableKeyPath<LocalCommonPhrases.Phrase, String>,
                       limit: Int) -> Binding<String> {
        Binding(get: { draft[index][keyPath: key] },
                set: { draft[index][keyPath: key] = $0 })
    }

    private func slot(_ index: Int) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(LocalCommonPhrases.keyLabel(LocalCommonPhrases.keys[index]))
                    .font(.headline).foregroundStyle(Color.accentColor)
                Spacer()
                if draft[index].title.count > 80 || draft[index].text.count > 16_000 {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                } else if draft[index].text.isEmpty { Text("echo.empty").font(.caption).foregroundStyle(.secondary) }
            }
            TextField("local_features.phrase_title", text: field(index, \.title, limit: 80))
                .font(.headline).textFieldStyle(.plain)
            Divider()
            TextField("local_features.phrase_text", text: field(index, \.text, limit: 16_000), axis: .vertical)
                .lineLimit(2...4).textFieldStyle(.plain)
            Spacer(minLength: 0)
        }
        .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.16)))
    }
}
