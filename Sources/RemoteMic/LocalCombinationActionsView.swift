import SwiftUI
import UniformTypeIdentifiers

struct LocalCombinationActionsView: View {
    @ObservedObject var library: LocalCombinationActions
    @ObservedObject var localization: LocalizationStore
    @ObservedObject var settings: AppSettings
    @State private var bindingWorkflow: LocalCombinationActions.Workflow?
    @State private var key: RemoteButton = .ok
    @State private var gesture: ButtonTrigger = .singleClick
    @State private var scope: UUID?
    @State private var bindingDevice: UUID?
    @State private var bindFailed = false
    @State private var receipt = ""

    private func usage(_ workflow: LocalCombinationActions.Workflow) -> [String] {
        let id = workflow.id.uuidString
        let device = settings.selectedRemoteProfileID
        var output = [String]()
        func append(_ title: String, _ button: RemoteButton, _ trigger: ButtonTrigger, _ value: ConfiguredButtonAction) {
            guard value.action == .combinationAction && value.macroID == id else { return }
            output.append([title, button.displayName(using: localization), trigger.displayName(using: localization)].joined(separator: " · "))
        }
        let base = localization.text("local_features.base_profile")
        for button in RemoteButton.xiaomiCases {
            for trigger in ButtonTrigger.allCases {
                append(base, button, trigger, settings.configuredBaseAction(for: button, trigger: trigger, profileID: device))
            }
        }
        for profile in settings.remoteDeviceProfiles where profile.id != device {
            for button in RemoteButton.xiaomiCases {
                for trigger in ButtonTrigger.allCases {
                    append(base + " · " + String(profile.id.uuidString.prefix(4)), button, trigger,
                        settings.configuredBaseAction(for: button, trigger: trigger, profileID: profile.id))
                }
            }
        }
        for item in library.profiles?.allSchemes ?? [] {
            for entry in item.bindings { append(item.name, entry.button, entry.trigger, entry.configured) }
        }
        return output
    }

    private func bindingSheet(_ workflow: LocalCombinationActions.Workflow) -> some View {
        let schemes = library.profiles?.schemes(for: bindingDevice) ?? []
        let profile = schemes.first { $0.id == scope }
        let previous = profile?.binding(for: key, trigger: gesture)
            ?? settings.configuredBaseAction(for: key, trigger: gesture, profileID: bindingDevice)
        let title = library.workflows.first { $0.id.uuidString == previous.macroID && previous.action == .combinationAction }?.name
            ?? previous.action.displayName(using: localization)
        return VStack(alignment: .leading, spacing: 16) {
            Text(workflow.name).font(.title2.bold())
            Form {
                Picker("echo.scope", selection: $scope) {
                    Text("local_features.base_profile").tag(UUID?.none)
                    ForEach(schemes) { Text($0.name).tag(Optional($0.id)) }
                }
                Picker("local_profiles.button", selection: $key) {
                    ForEach(RemoteButton.xiaomiCases) { Text($0.displayName(using: localization)).tag($0) }
                }
                Picker("echo.trigger", selection: $gesture) {
                    ForEach(ButtonTrigger.allCases) { Text($0.displayName(using: localization)).tag($0) }
                }.pickerStyle(.segmented)
                LabeledContent("echo.replaces", value: title)
            }
            if !settings.customMappingEnabled { Text("local_features.mapping_off").foregroundStyle(.secondary) }
            if bindFailed { Text("echo.bind.failed").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("local_features.cancel") { bindingWorkflow = nil }.keyboardShortcut(.cancelAction)
                Button("echo.bind.confirm") {
                    let action = ConfiguredButtonAction(action: .combinationAction, shortcut: nil, macroID: workflow.id.uuidString)
                    if var profile, let profiles = library.profiles {
                        profile.set(action, for: key, trigger: gesture)
                        profiles.update(profile)
                        bindFailed = !profiles.stored(profile)
                    } else if scope == nil {
                        bindFailed = !settings.writeBaseBinding(action, for: key, trigger: gesture, profileID: bindingDevice)
                    } else { bindFailed = true }
                    if !bindFailed {
                        receipt = workflow.id.uuidString
                        bindingWorkflow = nil
                    }
                }.keyboardShortcut(.defaultAction)
                .disabled(settings.selectedRemoteProfileID != bindingDevice || (scope != nil && profile == nil) ||
                    (settings.experimentalContinuousRecordingEnabled && key == .power && gesture == .singleClick))
            }
        }.padding(22).frame(width: 430)
    }

    @State private var selectedID: UUID?
    @State private var quickSettings = false
    @State private var search = ""
    @State private var editing: LocalCombinationActions.Workflow?
    @State private var deleting: LocalCombinationActions.Workflow?
    @FocusState private var searchFocused: Bool

    private var filtered: [LocalCombinationActions.Workflow] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return library.workflows.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
    }

    private var selected: LocalCombinationActions.Workflow? {
        filtered.first { $0.id == selectedID } ?? filtered.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("local_macros.title").font(.system(size: 24, weight: .semibold))
                Spacer()
                Button("echo.sequence.panels") { quickSettings = true }
                    .sheet(isPresented: $quickSettings) {
                        QuickEditor(library: library, locale: localization)
                    }
                Button {
                    editing = .init()
                } label: {
                    Label("local_macros.new", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("n", modifiers: .command)
            }

            Divider()
            HSplitView {
                workflowList
                    .frame(minWidth: 165, idealWidth: 210, maxWidth: 260)
                if let selected {
                    detail(selected)
                        .frame(minWidth: 350, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    Text(library.workflows.isEmpty ? "local_macros.empty" : "local_macros.no_results")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 350, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .padding(.bottom, 20)
        .sheet(item: $bindingWorkflow, content: bindingSheet)
        .sheet(item: $editing) { workflow in
            LocalCombinationActionEditor(workflow: workflow, localization: localization) { updated in
                guard library.save(updated) else { return }
                search = ""
                selectedID = updated.id
                editing = nil
            }
        }
        .alert("local_macros.delete_title", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { workflow in
            Button("local_macros.delete", role: .destructive) { library.remove(workflow) }
            Button("local_features.cancel", role: .cancel) {}
        } message: { workflow in
            Text(([localization.text("local_macros.delete_message")] + usage(workflow)).joined(separator: "\n"))

        }
    }

    private var workflowList: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(localization.text("button_mapping.search_macros"), text: $search)
                .textFieldStyle(.roundedBorder)
                .focused($searchFocused)
                .onAppear { SearchFieldRegistration.post(section: SettingsSection.macros.rawValue, isRegistered: true) }
                .onDisappear { SearchFieldRegistration.post(section: SettingsSection.macros.rawValue, isRegistered: false) }
                .onReceive(NotificationCenter.default.publisher(for: SearchFocusRequest.focusNotification)) { _ in
                    searchFocused = true
                }
            List(selection: $selectedID) {
                ForEach(filtered) { workflow in
                    Label(workflow.name, systemImage: "square.stack.3d.up")
                        .lineLimit(1)
                        .tag(workflow.id)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
        }
        .padding(.trailing, 10)
    }

    private func detail(_ workflow: LocalCombinationActions.Workflow) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(workflow.name).font(.title3.weight(.semibold))
            HStack {
                if library.runningID == workflow.id {
                    Button("local_macros.stop", action: library.cancel)
                } else {
                    Button {
                        library.run(id: workflow.id)
                    } label: {
                        Label("local_macros.run", systemImage: "play.fill")
                    }
                    .disabled(library.runningID != nil)
                }
                Button("local_macros.edit") { editing = workflow }
                Button("local_macros.bind") {
                    bindingDevice = settings.selectedRemoteProfileID
                    scope = nil
                    bindFailed = false
                    bindingWorkflow = workflow
                }
                Menu {
                    Button("local_macros.duplicate") {
                        var copy = workflow
                        copy.id = UUID()
                        let suffix = " " + localization.text("local_profiles.copy_suffix")
                        copy.name = String(workflow.name.prefix(max(0, 80 - suffix.count))) + suffix
                        if library.save(copy) {
                            search = ""
                            selectedID = copy.id
                        }
                    }
                    Button("local_macros.delete", role: .destructive) { deleting = workflow }
                        .disabled(library.runningID == workflow.id)
                } label: {
                    Label("local_profiles.actions", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
                }
                .accessibilityLabel(Text("local_profiles.actions"))
            }
            let bindings = usage(workflow)
            if !bindings.isEmpty {
                DisclosureGroup {
                    Text(bindings.joined(separator: "\n")).font(.callout).textSelection(.enabled)
                } label: {
                    Text(localization.text("echo.bound") + " · " + String(bindings.count))
                }
                if receipt == workflow.id.uuidString { Text("echo.bind.saved").foregroundStyle(.secondary) }
            }
            status(for: workflow)
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(Array(workflow.steps.enumerated()), id: \.element.id) { index, step in
                        HStack(spacing: 10) {
                            Text("\(index + 1)").monospacedDigit().foregroundStyle(.secondary)
                            Label(step.action.label(using: localization), systemImage: step.action.systemImage)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(10)
                        .overlay(alignment: .bottom) { Divider() }
                        .background(
                            library.runningID == workflow.id && library.runningStep == index + 1
                                ? Color.accentColor.opacity(0.12) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 8)
                        )
                    }
                }
            }
            if workflow.steps.contains(where: { step in
                switch step.action {
                case .shortcut, .focusInput, .retryFocus, .voiceSession, .waitEditable, .requireEditable: true
                case .wait, .openApplication: false
                }
            }) {
                Text("local_macros.run_help").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.leading, 14)
    }

    @ViewBuilder
    private func status(for workflow: LocalCombinationActions.Workflow) -> some View {
        if library.runningID == workflow.id {
            Label(String(format: localization.text("local_macros.running"),
                         library.runningStep ?? 1, workflow.steps.count), systemImage: "clock")
        } else if let completion = library.lastResult, completion.id == workflow.id {
            switch completion.result {
            case .completed:
                if workflow.steps.contains(where: { if case .shortcut = $0.action { return true }; return false }) {
                    Label("echo.sent", systemImage: "paperplane")
                } else {
                    Label("local_macros.completed", systemImage: "checkmark.circle")
                }
            case .cancelled:
                Label("local_macros.cancelled", systemImage: "stop.circle")
            case let .failed(step, reason):
                Label(String(format: localization.text("local_macros.failed"),
                             step, localization.text(reason.localizationKey)),
                      systemImage: "exclamationmark.circle")
                    .foregroundStyle(.orange)
            }
        }
    }
}

private struct LocalCombinationActionEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: LocalCombinationActions.Workflow
    @State private var shortcutTarget: ShortcutTarget?
    @State private var selectionError = false
    let localization: LocalizationStore
    let save: (LocalCombinationActions.Workflow) -> Void

    private struct ShortcutTarget: Identifiable {
        var id = UUID()
        var stepID: UUID?
        var shortcut: CustomKeyboardShortcut?
    }

    init(workflow: LocalCombinationActions.Workflow, localization: LocalizationStore,
         save: @escaping (LocalCombinationActions.Workflow) -> Void) {
        _draft = State(initialValue: workflow)
        self.localization = localization
        self.save = save
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("local_macros.editor").font(.title2.bold())
            Form {
                TextField("local_macros.name", text: $draft.name)
                Section("local_macros.steps") {
                    if draft.steps.isEmpty {
                        Text("local_macros.add_help").foregroundStyle(.secondary)
                    }
                    ForEach(draft.steps) { step in
                        stepRow(step)
                    }
                    Menu {
                        Button("local_macros.open_app") { chooseApplication() }
                        Button("local_macros.shortcut") { shortcutTarget = ShortcutTarget() }
                        Button("local_macros.focus_input") { add(.focusInput) }
                        Button("echo.sequence.wait") { add(.waitEditable) }
                        Button("echo.sequence.require") { add(.requireEditable) }
                        Button("echo.sequence.retry") { add(.retryFocus) }
                        Button("echo.sequence.voice") { add(.voiceSession) }
                        Button("local_macros.wait") { add(.wait(milliseconds: 500)) }
                    } label: {
                        Label("local_macros.add_step", systemImage: "plus")
                    }
                    .disabled(draft.steps.count >= 40)
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("local_features.cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("local_macros.save") { save(draft) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!draft.isValid)
            }
        }
        .padding(20)
        .frame(width: 590, height: 470)
        .sheet(item: $shortcutTarget) { target in
            VStack(alignment: .trailing, spacing: 12) {
                KeyboardShortcutPicker(shortcut: target.shortcut) { shortcut in
                    set(.shortcut(shortcut), for: target.stepID)
                    shortcutTarget = nil
                }
                .environmentObject(localization)
                Button("local_features.cancel") { shortcutTarget = nil }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)
            .frame(minWidth: 540)
        }
        .alert("local_macros.app_not_selected", isPresented: $selectionError) {
            Button("local_features.cancel", role: .cancel) {}
        }
    }

    private func stepRow(_ step: LocalCombinationActions.Step) -> some View {
        HStack {
            Label(step.action.label(using: localization), systemImage: step.action.systemImage)
            Spacer()
            switch step.action {
            case .openApplication:
                Button("local_macros.change") { chooseApplication(stepID: step.id) }
            case let .shortcut(shortcut):
                Button("local_macros.change") { shortcutTarget = ShortcutTarget(stepID: step.id, shortcut: shortcut) }
            case let .wait(milliseconds):
                Stepper(value: Binding(
                    get: { milliseconds }, set: { set(.wait(milliseconds: $0), for: step.id) }
                ), in: 100...30_000, step: 100) {
                    Text(String(format: localization.text("local_macros.milliseconds"), milliseconds))
                }
                .fixedSize()
            case .focusInput, .retryFocus, .voiceSession, .waitEditable, .requireEditable:
                EmptyView()
            }
            if let index = draft.steps.firstIndex(where: { $0.id == step.id }) {
                Button { draft.steps.swapAt(index, index - 1) } label: {
                    Label("local_macros.move_up", systemImage: "arrow.up").labelStyle(.iconOnly)
                }
                .disabled(index == 0)
                Button { draft.steps.swapAt(index, index + 1) } label: {
                    Label("local_macros.move_down", systemImage: "arrow.down").labelStyle(.iconOnly)
                }
                .disabled(index == draft.steps.count - 1)
                Button(role: .destructive) { draft.steps.removeAll { $0.id == step.id } } label: {
                    Label("local_macros.remove_step", systemImage: "minus.circle").labelStyle(.iconOnly)
                }
            }
        }
    }

    private func add(_ action: LocalCombinationActions.Action) {
        guard draft.steps.count < 40 else { return }
        draft.steps.append(.init(action: action))
    }

    private func set(_ action: LocalCombinationActions.Action, for id: UUID?) {
        guard let id else { add(action); return }
        guard let index = draft.steps.firstIndex(where: { $0.id == id }) else { return }
        draft.steps[index].action = action
    }

    private func chooseApplication(stepID: UUID? = nil) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.begin { response in
            guard response == .OK else { return }
            guard let url = panel.url, let bundle = Bundle(url: url), let identifier = bundle.bundleIdentifier,
                  identifier != Bundle.main.bundleIdentifier else {
                selectionError = true
                return
            }
            let displayName = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? url.deletingPathExtension().lastPathComponent
            set(.openApplication(bundleID: identifier, name: displayName), for: stepID)
        }
    }
}

private extension LocalCombinationActions.Action {
    var systemImage: String {
        switch self {
        case .openApplication: "app"
        case .shortcut: "command"
        case .voiceSession: "mic"
        case .requireEditable, .waitEditable: "checkmark.circle"
        case .retryFocus, .focusInput: "text.cursor"
        case .wait: "clock"
        }
    }

    func label(using localization: LocalizationStore) -> String {
        switch self {
        case let .openApplication(_, name):
            String(format: localization.text("local_macros.open_label"), name)
        case let .shortcut(shortcut):
            String(format: localization.text("local_macros.shortcut_label"), shortcut.displayName(using: localization))
        case .voiceSession: localization.text("echo.sequence.voice_label")
        case .retryFocus: localization.text("echo.sequence.retry")
        case .requireEditable: localization.text("echo.sequence.require")
        case .waitEditable: localization.text("echo.sequence.wait")
        case .focusInput:
            localization.text("local_macros.focus_input")
        case let .wait(milliseconds):
            String(format: localization.text("local_macros.wait_label"), milliseconds)
        }
    }
}
