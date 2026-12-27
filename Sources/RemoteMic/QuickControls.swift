import SwiftUI

final class QuickControls {
    static let keys: [RemoteButton] = [.up,.left,.ok,.right,.down]
    static let names = ["echo.quick.first","echo.quick.second","echo.quick.chord"]
    static let initial: [[ButtonAction]] = [
        [.chatPicker,.commandCopy,.openCommonPhrases,.commandPaste,.focusInput],
        [.scrollUp,.spaceLeft,.screenshot,.spaceRight,.scrollDown],
        [.chatPicker,.commandPreviousTab,.quickPanel,.commandNextTab,.focusInput]
    ]
    static func values(_ defaults: UserDefaults, _ page: Int) -> [String] {
        if let saved = defaults.stringArray(forKey: "echo.quick.\(page)"), saved.count == keys.count {
            return saved.map { [ButtonAction.previousChat.rawValue, ButtonAction.nextChat.rawValue].contains($0)
                ? ButtonAction.chatPicker.rawValue : $0 }
        }
        return initial[page].map(\.rawValue)
    }
    private var panel: NSPanel?
    private var owner: String?
    private var held = Set<String>()
    private var page = 0
    private var expire: DispatchWorkItem?
    private var run: ((String) -> Void)?
    private var values = [String]()
    private var turn: (() -> Void)?

    func consume(_ source: String, _ button: RemoteButton) { held.insert(source + "/" + button.rawValue) }
    func claims(_ source: String, _ button: RemoteButton) -> Bool {
        held.contains(source + "/" + button.rawValue) ||
        (owner == source && (Self.keys.contains(button) || button == .back || (page != 2 && button == .menu)))
    }
    func handle(_ source: String, _ button: RemoteButton, _ phase: RemoteButtonPhase) -> Bool {
        let key = source + "/" + button.rawValue
        if phase == .release { return held.remove(key) != nil }
        guard claims(source,button) else { return false }
        if !held.insert(key).inserted { return true }
        if button == .menu { turn?(); return true }
        let call = run
        let value = Self.keys.firstIndex(of: button).map { values[$0] }
        close()
        if let value, value != ButtonAction.disabled.rawValue { call?(value) }
        return true
    }
    func dismiss() { close() }
    func reset() { close(); held.removeAll() }
    private func close() {
        expire?.cancel()
        panel?.orderOut(nil)
        panel = nil
        owner = nil
        run = nil
        turn = nil
    }
    func open(_ source: String, chord: Bool, library: LocalCombinationActions, locale: LocalizationStore,
              execute: @escaping (String) -> Void, second: Bool = false) {
        close()
        owner = source
        page = chord ? 2 : (second ? 1 : 0)
        values = Self.values(library.defaults,page)
        run = execute
        turn = { [weak self] in
            self?.open(source,chord: false,library: library,locale: locale,execute: execute,second: !second)
        }
        let timeout = DispatchWorkItem { [weak self] in self?.close() }
        expire = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + (chord ? 2 : 12), execute: timeout)
        if chord { return }
        let window = NSPanel(contentRect: NSRect(x: 0,y: 0,width: 480,height: 230),
                             styleMask: [.borderless,.nonactivatingPanel], backing: .buffered, defer: false)
        window.level = .floating
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hidesOnDeactivate = false
        window.ignoresMouseEvents = true
        let labels = values.map { key in
            ButtonAction(rawValue: key)?.displayName(using: locale) ??
            library.workflows.first(where: { $0.id.uuidString == key })?.name ?? locale.text("echo.quick.removed")
        }
        func cell(_ i: Int) -> some View {
            Text(["↑","←","OK","→","↓"][i] + "  " + labels[i]).font(.headline)
                .lineLimit(1).frame(width: 136,height: 38).background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
        }
        window.contentView = NSHostingView(rootView: VStack(spacing: 10) {
            cell(0)
            HStack { cell(1); cell(2); cell(3) }
            cell(4)
            Text(locale.text(Self.names[page]) + locale.text("echo.quick.legend")).foregroundStyle(.secondary)
        }.frame(width: 480,height: 230).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22)))
        panel = window
        window.center()
        window.orderFrontRegardless()
    }
}

struct QuickEditor: View {
    @ObservedObject var library: LocalCombinationActions
    let locale: LocalizationStore
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0
    @State private var revision = 0
    var body: some View {
        VStack(alignment: .leading,spacing: 16) {
            Text("echo.quick.title").font(.title2.bold())
            Picker("",selection: $page) {
                ForEach(0..<3,id: \.self) { i in Text(locale.text(QuickControls.names[i])).tag(i) }
            }.labelsHidden().pickerStyle(.segmented)
            Text(locale.text(page == 2 ? "echo.quick.hints" : "echo.quick.help")).foregroundStyle(.secondary)
            ForEach(0..<5,id: \.self) { i in
                Picker(QuickControls.keys[i].displayName(using: locale),selection: Binding(get: {
                    QuickControls.values(library.defaults,page)[i]
                },set: { key in
                    var items = QuickControls.values(library.defaults,page)
                    items[i] = key
                    library.defaults.set(items, forKey: "echo.quick.\(page)")
                    revision += 1
                })) {
                    ForEach(ButtonAction.allCases.filter {
                        ![.previousChat,.nextChat,.combinationAction,.customShortcut,.openCustomApplication,.chordPrefix,.toggleLongRecording,
                           .mouseMoveUp,.mouseMoveDown,.mouseMoveLeft,.mouseMoveRight].contains($0)
                    }) { item in Text(item.displayName(using: locale)).tag(item.rawValue) }
                    Divider()
                    ForEach(library.workflows) { Text($0.name).tag($0.id.uuidString) }
                }
            }.id(revision)
            HStack { Spacer(); Button("echo.done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding(24).frame(width: 460)
    }
}
