import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Stores local mapping overrides separately from the device's normal bindings.
final class LocalButtonProfiles: ObservableObject {
    struct Scheme: Codable, Equatable, Identifiable {
        let id: UUID
        let device: UUID?
        var name: String
        var applicationID: String?
        var applicationIDs: [String]? = nil
        var bindings: [UnifiedButtonBinding]
        var holdModes: [String: String]

        var matchedApplications: [String] {
            get { applicationIDs ?? applicationID.map { [$0] } ?? [] }
            set {
                applicationIDs = Array(Set(newValue)).sorted()
                applicationID = nil
            }
        }

        mutating func set(_ action: ConfiguredButtonAction?, for button: RemoteButton, trigger: ButtonTrigger) {
            bindings.removeAll { $0.button == button && $0.trigger == trigger }
            if let action {
                bindings.append(UnifiedButtonBinding(
                    remoteProfileID: device, button: button, trigger: trigger, configured: action
                ))
            }
        }

        func binding(for button: RemoteButton, trigger: ButtonTrigger) -> ConfiguredButtonAction? {
            bindings.first { $0.button == button && $0.trigger == trigger }?.configured
        }
    }

    private struct Transfer: Codable {
        let format: String
        let version: Int
        let profiles: [Scheme]
        var workflows: [LocalCombinationActions.Workflow]? = nil
    }

    weak var actions: LocalCombinationActions?
    weak var host: AppSettings?

    private struct State: Codable {
        var schemes: [Scheme] = []
        var manual: [String: UUID] = [:]
        var autoSwitch = true
    }

    private static let preferencesKey = "localButtonProfiles.v1"
    @Published private var state: State
    private let defaults: UserDefaults
    private let frontmostApplicationID: () -> String?
    private var didChange: ((UUID?) -> Void)?

    init(
        defaults: UserDefaults,
        frontmostApplicationID: @escaping () -> String? = {
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        }
    ) {
        self.defaults = defaults
        self.frontmostApplicationID = frontmostApplicationID
        state = defaults.data(forKey: Self.preferencesKey)
            .flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
    }

    var autoSwitch: Bool {
        get { state.autoSwitch }
        set {
            guard newValue != state.autoSwitch else { return }
            state.autoSwitch = newValue
            persist(device: nil)
        }
    }

    var allSchemes: [Scheme] { state.schemes }

    func schemes(for device: UUID?) -> [Scheme] {
        state.schemes.filter { $0.device == device }
    }

    func manualSelection(for device: UUID?) -> UUID? {
        state.manual[deviceKey(device)]
    }

    @Published private var locks = [String: UUID]()
    func locked(_ device: UUID?) -> Bool { locks[deviceKey(device)] != nil }
    func lock(_ scheme: Scheme?, device: UUID?) {
        locks[deviceKey(device)] = scheme?.id
        didChange?(device)
    }

    func activeScheme(for device: UUID?, applicationID: String?) -> Scheme? {
        let candidates = schemes(for: device)
        if let id = locks[deviceKey(device)], let pinned = candidates.first(where: { $0.id == id }) { return pinned }
        if state.autoSwitch, let applicationID,
           let match = candidates.first(where: { $0.matchedApplications.contains(applicationID) }) {
            return match
        }
        guard let selection = manualSelection(for: device) else { return nil }
        return candidates.first { $0.id == selection }
    }

    @Published private(set) var previewApp: NSRunningApplication?
    private var activation: NSObjectProtocol?

    func trackExternalApp() {
        guard activation == nil else { return }
        let workspace = NSWorkspace.shared
        remember(workspace.frontmostApplication)
        activation = workspace.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            self?.remember(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
        }
    }

    deinit {
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
    }

    private func remember(_ app: NSRunningApplication?) {
        guard let app else { return }
        if app.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            objectWillChange.send()
            return
        }
        guard app.activationPolicy == .regular else { return }
        previewApp = app
    }

    func previewID(for device: UUID?) -> UUID? {
        activeScheme(for: device, applicationID: previewApp?.bundleIdentifier)?.id
    }

    func holdConflict(_ scheme: Scheme, _ button: RemoteButton) -> Bool {
        guard let host else { return false }
        let timing = host.buttonInteractionSettings(profileID: scheme.device)
        guard let mode = scheme.holdModes[button.rawValue].flatMap(RemoteButtonHoldMode.init(rawValue:))
                ?? timing.mode(for: button), mode != .once else { return false }
        func action(_ trigger: ButtonTrigger) -> ConfiguredButtonAction {
            scheme.binding(for: button, trigger: trigger)
                ?? host.configuredBaseAction(for: button, trigger: trigger, profileID: scheme.device)
        }
        var snapshot = RemoteButtonInteractionSnapshot(settings: timing, mode: mode,
            single: action(.singleClick), double: action(.doubleClick), long: action(.longPress))
        snapshot.allowsKeyHold = button.allowsKeyHold
        snapshot.holdableSingle = snapshot.single
        snapshot.holdableLong = snapshot.long
        return !snapshot.blockers(for: mode).isEmpty
    }

    func status(_ settings: AppSettings, _ localization: LocalizationStore) -> String {
        guard settings.customMappingEnabled else { return localization.text("rc.mapping.off") }
        let device = settings.selectedRemoteProfileID
        let app = previewApp
        let scheme = activeScheme(for: device, applicationID: app?.bundleIdentifier)
        if locked(device), let scheme { return "🔒 " + scheme.name }
        if autoSwitch, let app, let identifier = app.bundleIdentifier, let scheme,
           scheme.matchedApplications.contains(identifier) {
            let preview = app.isActive ? "" : localization.text("rc.preview") + " · "
            let overridden = manualSelection(for: device).map { $0 != scheme.id } ?? false
            return preview + (overridden ? localization.text("echo.override") : localization.text("rc.automatic")) + " · " + (app.localizedName ?? identifier) + " · " + scheme.name
        }
        if let scheme { return localization.text("rc.manual") + " · " + scheme.name }
        return localization.text("local_features.base_profile")
    }

    func stored(_ scheme: Scheme) -> Bool {
        guard let data = defaults.data(forKey: Self.preferencesKey),
              let state = try? JSONDecoder().decode(State.self, from: data) else { return false }
        return state.schemes.contains(scheme)
    }

    func conflicts(_ draft: Scheme) -> [String] {
        schemes(for: draft.device).filter {
            $0.id != draft.id && !Set($0.matchedApplications).isDisjoint(with: draft.matchedApplications)
        }.map(\.name)
    }

    func select(_ id: UUID?, for device: UUID?) {
        guard id == nil || schemes(for: device).contains(where: { $0.id == id }) else { return }
        state.manual[deviceKey(device)] = id
        persist(device: device)
    }

    func makeScheme(
        name: String,
        device: UUID?,
        settings: AppSettings,
        buttons: [RemoteButton],
        copyBase: Bool = true
    ) -> Scheme? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 80 else { return nil }
        let scheme = copyBase
            ? baseSnapshot(name: name, device: device, settings: settings, buttons: buttons)
            : Scheme(id: UUID(), device: device, name: name, applicationID: nil, bindings: [], holdModes: [:])
        state.schemes.append(scheme)
        persist(device: device)
        return scheme
    }

    func baseSnapshot(
        name: String, device: UUID?, settings: AppSettings, buttons: [RemoteButton]
    ) -> Scheme {
        let interactions = settings.buttonInteractionSettings(profileID: device)
        let holdModes = Dictionary(uniqueKeysWithValues: buttons.compactMap { button in
            interactions.mode(for: button).map { (button.rawValue, $0.rawValue) }
        })
        return Scheme(
            id: UUID(), device: device, name: name, applicationID: nil,
            bindings: buttons.flatMap { button in
                ButtonTrigger.allCases.map { trigger in
                    UnifiedButtonBinding(
                        remoteProfileID: device, button: button, trigger: trigger,
                        configured: settings.configuredBaseAction(for: button, trigger: trigger, profileID: device)
                    )
                }
            },
            holdModes: holdModes
        )
    }

    func update(_ scheme: Scheme) {
        guard let index = state.schemes.firstIndex(where: { $0.id == scheme.id }),
              !scheme.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              validPortableScheme(scheme) else { return }
        // Each application can select one scheme for a given remote.
        let claimed = Set(scheme.matchedApplications)
        for other in state.schemes.indices where other != index && state.schemes[other].device == scheme.device {
            let previous = state.schemes[other].matchedApplications
            let remaining = previous.filter { !claimed.contains($0) }
            if remaining != previous { state.schemes[other].matchedApplications = remaining }
        }
        state.schemes[index] = scheme
        persist(device: scheme.device)
    }

    func duplicate(_ scheme: Scheme, name: String) -> Scheme {
        let copy = movedScheme(scheme, to: scheme.device, name: name, matching: [])
        state.schemes.append(copy)
        persist(device: copy.device)
        return copy
    }

    func removeMacroReferences(to id: String) {
        var updated = state
        for index in updated.schemes.indices {
            updated.schemes[index].bindings.removeAll {
                $0.configured.action == .combinationAction && $0.configured.macroID == id
            }
        }
        guard updated.schemes != state.schemes else { return }
        state = updated
        persist(device: nil)
    }

    func snapshot() throws -> Data {
        try JSONEncoder().encode(state)
    }

    private func checkedState(_ data: Data) throws -> State {
        let candidate = try JSONDecoder().decode(State.self, from: data)
        var claimed = Set<String>()
        guard Set(candidate.schemes.map(\.id)).count == candidate.schemes.count,
              candidate.schemes.allSatisfy(validPortableScheme),
              candidate.manual.allSatisfy({ key, id in
                candidate.schemes.contains { $0.id == id && deviceKey($0.device) == key }
              }) else { throw AppConfigurationError.invalidValues }
        for item in candidate.schemes {
            for app in item.matchedApplications {
                guard claimed.insert(deviceKey(item.device) + "/" + app).inserted else {
                    throw AppConfigurationError.invalidValues
                }
            }
        }
        return candidate
    }

    func inspect(_ data: Data) throws -> [Scheme] { try checkedState(data).schemes }

    func restore(_ data: Data) throws {
        state = try checkedState(data)
        locks.removeAll()
        persist(device: nil)
    }

    private func referenced(_ schemes: [Scheme]) -> Set<UUID> {
        Set(schemes.flatMap(\.bindings).compactMap {
            $0.configured.action == .combinationAction ? $0.configured.macroID.flatMap(UUID.init(uuidString:)) : nil
        })
    }

    func encodedProfiles(_ schemes: [Scheme]) throws -> Data {
        guard (1...100).contains(schemes.count), schemes.allSatisfy(validPortableScheme) else {
            throw AppConfigurationError.invalidValues
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let ids = referenced(schemes)
        let dependencies = actions?.workflows.filter { ids.contains($0.id) } ?? []
        let data = try encoder.encode(Transfer(format: "xiaomi-rc003-button-profiles", version: 1,
            profiles: schemes, workflows: dependencies.isEmpty ? nil : dependencies))
        guard data.count <= 2_000_000 else { throw AppConfigurationError.invalidValues }
        return data
    }

    private func decodedTransfer(_ data: Data) throws -> Transfer {
        guard data.count <= 2_000_000 else { throw AppConfigurationError.invalidValues }
        let transfer = try JSONDecoder().decode(Transfer.self, from: data)
        guard transfer.format == "xiaomi-rc003-button-profiles", transfer.version == 1,
              (1...100).contains(transfer.profiles.count),
              transfer.profiles.allSatisfy(validPortableScheme) else {
            throw AppConfigurationError.invalidValues
        }
        let deps = transfer.workflows ?? []
        let ids = referenced(transfer.profiles)
        guard Set(deps.map(\.id)).count == deps.count,
              deps.allSatisfy({ $0.isValid && ids.contains($0.id) }) else {
            throw AppConfigurationError.invalidValues
        }
        return transfer
    }

    @MainActor func confirmImport(_ data: Data, for device: UUID?, localization: LocalizationStore) throws -> [Scheme] {
        let transfer = try decodedTransfer(data)
        let bundled = transfer.workflows ?? []
        let known = Set((actions?.workflows ?? []).map(\.id) + bundled.map(\.id))
        let missing = referenced(transfer.profiles).subtracting(known).count
        let apps = Set(transfer.profiles.flatMap(\.bindings).compactMap { $0.configured.applicationProfileID })
        let absent = apps.filter { host?.customApplicationProfile(id: $0) == nil }.count
        let conflicts = Set(schemes(for: device).flatMap(\.matchedApplications))
            .intersection(transfer.profiles.flatMap(\.matchedApplications)).count
        let alert = NSAlert()
        alert.messageText = localization.text("echo.import")
        alert.informativeText = String(format: localization.text("echo.import.summary"),
            transfer.profiles.count, bundled.count, missing, absent, conflicts)
        if transfer.profiles.contains(where: { source in
            let candidate = movedScheme(source, to: device, name: source.name, matching: [])
            return RemoteButton.xiaomiCases.contains { holdConflict(candidate, $0) }
        }) { alert.informativeText += "\n" + localization.text("echo.hold_conflict") }
        alert.addButton(withTitle: localization.text("configuration.import.prompt"))
        alert.addButton(withTitle: localization.text("local_features.cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return [] }
        return try importProfiles(data, for: device)
    }

    @discardableResult
    func importProfiles(_ data: Data, for device: UUID?) throws -> [Scheme] {
        let transfer = try decodedTransfer(data)
        var remap = [UUID: UUID]()
        if let deps = transfer.workflows, !deps.isEmpty {
            guard let actions else { throw AppConfigurationError.invalidValues }
            var combined = actions.workflows
            for var item in deps {
                if let existing = combined.first(where: { $0.id == item.id }) {
                    if item == existing { continue }
                    let original = item.id
                    item.id = UUID()
                    remap[original] = item.id
                    item.name = String(item.name.prefix(72)) + " (2)"
                }
                combined.append(item)
            }
            try actions.replaceWorkflows(combined)
        }
        var allocated = Set(schemes(for: device).flatMap(\.matchedApplications))
        let imported = transfer.profiles.map { scheme in
            let matching = scheme.matchedApplications.filter { allocated.insert($0).inserted }
            var copy = movedScheme(scheme, to: device, name: scheme.name, matching: matching)
            for index in copy.bindings.indices {
                if let old = copy.bindings[index].configured.macroID.flatMap(UUID.init(uuidString:)),
                   let new = remap[old] { copy.bindings[index].configured.macroID = new.uuidString }
            }
            return copy
        }
        state.schemes.append(contentsOf: imported)
        persist(device: device)
        return imported
    }

    private func validPortableScheme(_ scheme: Scheme) -> Bool {
        let name = scheme.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let buttons = Set(RemoteButton.xiaomiCases)
        let slots = scheme.bindings.map { $0.button.rawValue + "/" + $0.trigger.rawValue }
        return !name.isEmpty && name.count <= 80
            && scheme.bindings.count == Set(slots).count
            && scheme.bindings.allSatisfy {
                guard buttons.contains($0.button) else { return false }
                guard $0.configured.action == .combinationAction else { return true }
                return $0.configured.macroID.flatMap(UUID.init(uuidString:)) != nil
            }
            && scheme.matchedApplications.count <= 50
            && scheme.matchedApplications.allSatisfy { !$0.isEmpty && $0.count <= 255 }
            && scheme.holdModes.allSatisfy { button, mode in
                guard let button = RemoteButton(rawValue: button), buttons.contains(button),
                      let hold = RemoteButtonHoldMode(rawValue: mode) else { return false }
                return !hold.isHoldDown || button.allowsKeyHold
            }
    }

    private func movedScheme(
        _ original: Scheme,
        to device: UUID?,
        name: String,
        matching: [String]
    ) -> Scheme {
        Scheme(
            id: UUID(), device: device, name: name,
            applicationID: nil, applicationIDs: matching,
            bindings: original.bindings.map { binding in
                var binding = binding
                binding.remoteProfileID = device
                return binding
            },
            holdModes: original.holdModes
        )
    }

    func remove(_ scheme: Scheme) {
        if locks[deviceKey(scheme.device)] == scheme.id { locks.removeValue(forKey: deviceKey(scheme.device)) }
        state.schemes.removeAll { $0.id == scheme.id }
        let key = deviceKey(scheme.device)
        if state.manual[key] == scheme.id { state.manual.removeValue(forKey: key) }
        persist(device: scheme.device)
    }

    func attach(to settings: AppSettings, onChange: @escaping (UUID?) -> Void) {
        host = settings
        trackExternalApp()
        didChange = onChange
        let existingBindings = settings.configuredActionOverride
        settings.configuredActionOverride = { [weak self, weak settings] device, button, trigger in
            guard let self, settings?.customMappingEnabled == true else {
                return existingBindings?(device, button, trigger)
            }
            return self.activeScheme(for: device, applicationID: self.frontmostApplicationID())?
                .binding(for: button, trigger: trigger) ?? existingBindings?(device, button, trigger)
        }
        let existingHoldModes = settings.interactionModeOverride
        settings.interactionModeOverride = { [weak self, weak settings] device, button in
            guard let self, settings?.customMappingEnabled == true else {
                return existingHoldModes?(device, button)
            }
            return self.activeScheme(for: device, applicationID: self.frontmostApplicationID())?
                .holdModes[button.rawValue] ?? existingHoldModes?(device, button)
        }
    }

    private func deviceKey(_ device: UUID?) -> String { device?.uuidString ?? "global" }

    private func persist(device: UUID?) {
        if let data = try? JSONEncoder().encode(state) { defaults.set(data, forKey: Self.preferencesKey) }
        didChange?(device)
    }
}

struct LocalButtonProfilesView: View {
    @ObservedObject var library: LocalButtonProfiles
    @ObservedObject var settings: AppSettings
    @ObservedObject var localization: LocalizationStore
    @Binding var startsWithBaseCopy: Bool
    let macroActions: [ButtonLibraryAction]
    let pickCustomApplication: () -> UUID?

    @State private var search = ""
    @State private var selectedID: UUID?
    @State private var editingScheme: LocalButtonProfiles.Scheme?
    @State private var showNew = false
    @State private var newName = ""
    @State private var copyBase = false
    @State private var useAfterCreating = false
    @State private var showDelete = false
    @State private var importError = false
    private var device: UUID? { settings.selectedRemoteProfileID }
    private var buttons: [RemoteButton] { RemoteButton.xiaomiCases }
    private var schemes: [LocalButtonProfiles.Scheme] { library.schemes(for: device) }
    private var selected: LocalButtonProfiles.Scheme? { schemes.first { $0.id == selectedID } }
    private var filtered: [LocalButtonProfiles.Scheme] {
        let needle = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return needle.isEmpty ? schemes : schemes.filter {
            $0.name.localizedCaseInsensitiveContains(needle) ||
                $0.matchedApplications.contains { $0.localizedCaseInsensitiveContains(needle) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("local_features.profiles").font(.system(size: 24, weight: .semibold))
                Spacer()
                Button {
                    newName = ""
                    copyBase = false
                    useAfterCreating = false
                    showNew = true
                } label: { Label("local_profiles.new", systemImage: "plus") }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("n", modifiers: .command)
                Button(localization.text(library.locked(device) ? "echo.profile.unlock" : "echo.profile.lock")) {
                    library.lock(library.locked(device) ? nil : selected, device: device)
                }.disabled(!library.locked(device) && selected == nil)
                .help("echo.profile.lock_help")
                Button("local_profiles.import", action: importFile)
                Button("local_profiles.export", action: exportFile)
            }
            Divider()
            HSplitView {
                profileList.frame(minWidth: 172, idealWidth: 215, maxWidth: 285)
                detail.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .padding(.bottom, 20)
        .onAppear {
            if startsWithBaseCopy {
                startsWithBaseCopy = false
                newName = ""
                copyBase = true
                useAfterCreating = false
                showNew = true
            }
        }
        .compatibilityOnChange(of: device) { _ in
            selectedID = nil
            editingScheme = nil
        }
        .sheet(isPresented: $showNew, content: newProfileSheet)
        .sheet(item: $editingScheme) { scheme in
            LocalButtonProfileEditor(
                draft: scheme, library: library, localization: localization, macroActions: macroActions,
                pickCustomApplication: pickCustomApplication, conflicts: library.conflicts, save: library.update
            )
        }
        .confirmationDialog("local_features.delete_profile", isPresented: $showDelete) {
            Button("local_features.delete_profile", role: .destructive) {
                if let selected { library.remove(selected) }
                selectedID = nil
            }
        }
        .alert("local_profiles.transfer_failed", isPresented: $importError) {
            Button("local_features.cancel", role: .cancel) {}
        } message: {
            Text("local_profiles.transfer_detail")
        }
    }

    private var profileList: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("local_profiles.search", text: $search)
                .textFieldStyle(.roundedBorder)
            ScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    profileRow(id: nil, name: localization.text("local_features.base_profile"))
                    ForEach(filtered) { scheme in
                        profileRow(id: scheme.id, name: scheme.name)
                    }
                    if filtered.isEmpty && !search.isEmpty {
                        Text("local_profiles.no_results").foregroundStyle(.secondary).padding(9)
                    }
                }
            }
            Divider()
            Toggle("local_features.auto_switch", isOn: Binding(
                get: { library.autoSwitch }, set: { library.autoSwitch = $0 }
            ))
            .toggleStyle(.switch)
            if settings.customMappingEnabled {
                Text(library.status(settings, localization)).font(.callout).foregroundStyle(.secondary)
            } else {
                Text("local_features.mapping_off").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.trailing, 12)
        .padding(.bottom, 8)
    }

    private func profileRow(id: UUID?, name: String) -> some View {
        Button {
            selectedID = id
        } label: {
            HStack {
                Image(systemName: id == nil ? "keyboard" : "square.stack")
                    .accessibilityHidden(true)
                Text(name).lineLimit(1)
                Spacer(minLength: 3)
                if settings.customMappingEnabled && library.previewID(for: device) == id {
                    Image(systemName: "bolt.fill").foregroundStyle(Color.accentColor)
                        .help(library.status(settings, localization))
                }
                if library.manualSelection(for: device) == id {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.accentColor)
                        .accessibilityLabel(Text("local_profiles.applied"))
                }
            }
            .padding(8)
            .background(selectedID == id ? Color.accentColor.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selectedID == id ? .isSelected : [])
    }

    private var detail: some View {
        let scheme = selected
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(scheme?.name ?? localization.text("local_features.base_profile"))
                    .font(.title3.weight(.semibold))
                Spacer()
                Button("local_profiles.apply") { library.select(scheme?.id, for: device) }
                    .disabled(library.manualSelection(for: device) == scheme?.id)
                if let scheme {
                    Button("local_features.edit_profile") {
                        editingScheme = scheme
                    }
                    Menu {
                        Button("local_profiles.duplicate") {
                            let copy = library.duplicate(scheme, name: String((
                                scheme.name + " " + localization.text("local_profiles.copy_suffix")
                            ).prefix(80)))
                            selectedID = copy.id
                        }
                        Button("local_features.delete_profile", role: .destructive) { showDelete = true }
                    } label: { Label("local_profiles.actions", systemImage: "ellipsis.circle") }
                    .fixedSize()
                }
            }
            if let scheme, !scheme.matchedApplications.isEmpty {
                LabeledContent("local_features.profile_application", value: scheme.matchedApplications.joined(separator: " · "))
                    .font(.callout)
            }
            Text(scheme == nil ? "local_profiles.base_detail" : "local_profiles.inheritance_detail")
                .font(.callout).foregroundStyle(.secondary)
            Table(buttons) {
                TableColumn("local_profiles.button") { key in
                    Text(key.displayName(using: localization))
                }.width(min: 72, ideal: 88)
                TableColumn("local_profiles.single") { key in
                    Text(actionSummary(scheme, key, .singleClick))
                }
                TableColumn("local_profiles.double") { key in
                    Text(actionSummary(scheme, key, .doubleClick))
                }
                TableColumn("local_profiles.long") { key in
                    Text(actionSummary(scheme, key, .longPress))
                }
                TableColumn("local_profiles.hold") { key in
                    let mode = scheme?.holdModes[key.rawValue].flatMap(RemoteButtonHoldMode.init(rawValue:))
                        ?? settings.buttonInteractionSettings(profileID: device).mode(for: key) ?? .once
                    if let scheme, library.holdConflict(scheme, key) {
                        Label("echo.once", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                            .help(localization.text("echo.hold_conflict"))
                    } else { Text(localization.text(mode.localizationKey)) }
                }
            }
        }
        .padding(.leading, 12)
    }

    private func actionSummary(_ scheme: LocalButtonProfiles.Scheme?, _ key: RemoteButton, _ trigger: ButtonTrigger) -> String {
        let configured = scheme?.binding(for: key, trigger: trigger)
            ?? settings.configuredBaseAction(for: key, trigger: trigger, profileID: device)
        if configured.action == .combinationAction {
            return ProfileMacroTitle.resolve(macroID: configured.macroID, library: macroActions,
                unavailable: localization.text("button_mapping.macro_unavailable"))
        }
        if let shortcut = configured.shortcut, configured.action == .customShortcut {
            return shortcut.keyLabel.isEmpty ? configured.action.displayName(using: localization) : shortcut.keyLabel
        }
        if configured.action == .openCustomApplication,
           let application = settings.customApplicationProfile(id: configured.applicationProfileID) {
            return application.displayName
        }
        return configured.action.displayName(using: localization)
    }

    private func newProfileSheet() -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("local_profiles.new").font(.title2.bold())
            TextField("local_features.profile_name", text: $newName).textFieldStyle(.roundedBorder)
            Toggle("local_profiles.copy_base", isOn: $copyBase)
            Toggle("local_profiles.use_now", isOn: $useAfterCreating)
            HStack {
                Spacer()
                Button("local_features.cancel") { showNew = false }.keyboardShortcut(.cancelAction)
                Button("local_profiles.create") {
                    guard let new = library.makeScheme(
                        name: newName, device: device, settings: settings, buttons: buttons, copyBase: copyBase
                    ) else { return }
                    if useAfterCreating { library.select(new.id, for: device) }
                    selectedID = new.id
                    showNew = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!validName(newName))
            }
        }
        .padding(22)
        .frame(width: 420)
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        let device = device
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard (1...2_000_000).contains(size) else { throw AppConfigurationError.invalidValues }
                if let first = try library.confirmImport(Data(contentsOf: url), for: device, localization: localization).first {
                    selectedID = first.id
                    search = ""
                }
            } catch {
                importError = true
            }
        }
    }

    private func exportFile() {
        let profiles = selected.map { [$0] } ?? [library.baseSnapshot(
            name: localization.text("local_features.base_profile"),
            device: device,
            settings: settings,
            buttons: buttons
        )]
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = selected.map { $0.name.replacingOccurrences(of: "/", with: "-") }
            ?? localization.text("local_features.profiles")
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try library.encodedProfiles(profiles).write(to: url, options: .atomic)
            } catch {
                importError = true
            }
        }
    }
}

private struct LocalButtonProfileEditor: View {
    @Environment(\.dismiss) private var dismiss
    let library: LocalButtonProfiles
    @State private var draft: LocalButtonProfiles.Scheme
    @ObservedObject var localization: LocalizationStore
    let macroActions: [ButtonLibraryAction]
    let pickCustomApplication: () -> UUID?
    let conflicts: (LocalButtonProfiles.Scheme) -> [String]
    @State private var confirmMove = false
    let save: (LocalButtonProfiles.Scheme) -> Void

    @State private var button: RemoteButton = .up
    @State private var shortcutTarget: ShortcutTarget?

    private struct ShortcutTarget: Identifiable {
        let button: RemoteButton
        let trigger: ButtonTrigger
        let previous: CustomKeyboardShortcut?
        var id: String { button.rawValue + "/" + trigger.rawValue }
    }

    init(
        draft: LocalButtonProfiles.Scheme,
        library: LocalButtonProfiles,
        localization: LocalizationStore,
        macroActions: [ButtonLibraryAction],
        pickCustomApplication: @escaping () -> UUID?,
        conflicts: @escaping (LocalButtonProfiles.Scheme) -> [String],
        save: @escaping (LocalButtonProfiles.Scheme) -> Void
    ) {
        self.library = library
        _draft = State(initialValue: draft)
        self.localization = localization
        self.macroActions = macroActions
        self.pickCustomApplication = pickCustomApplication
        self.conflicts = conflicts
        self.save = save
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("local_features.edit_profile").font(.title2.bold())
            Form {
                TextField("local_features.profile_name", text: $draft.name)
                LabeledContent("local_features.profile_application") {
                    HStack {
                        if !draft.matchedApplications.isEmpty {
                            Menu(String(format: localization.text("echo.remove_app"), draft.matchedApplications.count)) {
                                ForEach(draft.matchedApplications, id: \.self) { id in
                                    Button(id) { draft.matchedApplications.removeAll { $0 == id } }
                                }
                            }
                        }
                        Button("local_features.choose_application", action: chooseApplication)
                        if !draft.matchedApplications.isEmpty {
                            Button("local_features.clear_application") { draft.matchedApplications = [] }
                        }
                    }
                }
                Picker("local_profiles.button", selection: $button) {
                    ForEach(RemoteButton.xiaomiCases) { key in
                        Text(key.displayName(using: localization)).tag(key)
                    }
                }
                Section("local_profiles.actions") {
                    ForEach(ButtonTrigger.allCases) { trigger in
                        actionEditor(for: button, trigger: trigger)
                    }
                    Picker("local_profiles.hold", selection: Binding(
                        get: { draft.holdModes[button.rawValue] ?? "" },
                        set: { draft.holdModes[button.rawValue] = $0.isEmpty ? nil : $0 }
                    )) {
                        Text("local_profiles.inherit").tag("")
                        ForEach(RemoteButtonHoldMode.allCases.filter { !$0.isHoldDown || button.allowsKeyHold }) { mode in
                            Text(localization.text(mode.localizationKey)).tag(mode.rawValue)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            if let first = conflictingKeys.first {
                Button {
                    button = first
                } label: {
                    Text(first.displayName(using: localization) + " · " + localization.text("echo.hold_conflict"))
                        .font(.callout).foregroundStyle(.orange)
                }.buttonStyle(.plain)
            }
            HStack {
                Spacer()
                Button("local_features.cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("local_features.save_profile") {
                    if conflicts(draft).isEmpty { save(draft); dismiss() }
                    else { confirmMove = true }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!validName(draft.name) || !conflictingKeys.isEmpty)
            }
        }
        .padding(22)
        .frame(minWidth: 560, minHeight: 520)
        .alert("rc.move", isPresented: $confirmMove) {
            Button("local_features.cancel", role: .cancel) {}
            Button("local_features.save_profile") { save(draft); dismiss() }
        } message: { Text(localization.text("rc.move.from") + conflicts(draft).joined(separator: " · ")) }
        .sheet(item: $shortcutTarget) { target in
            VStack(alignment: .trailing) {
                KeyboardShortcutPicker(shortcut: target.previous) { shortcut in
                    draft.set(
                        ConfiguredButtonAction(action: .customShortcut, shortcut: shortcut),
                        for: target.button, trigger: target.trigger
                    )
                    shortcutTarget = nil
                }
                .environmentObject(localization)
                Button("local_features.cancel") { shortcutTarget = nil }
            }
            .padding(20)
        }
    }

    private var conflictingKeys: [RemoteButton] {
        RemoteButton.xiaomiCases.filter { library.holdConflict(draft, $0) }
    }

    private func actionEditor(for key: RemoteButton, trigger: ButtonTrigger) -> some View {
        let current = draft.binding(for: key, trigger: trigger)
        return HStack {
            Picker(trigger.displayName(using: localization), selection: Binding<String>(
                get: {
                    if current?.action == .combinationAction, let id = current?.macroID {
                        return "macro:" + id
                    }
                    return current?.action.rawValue ?? ""
                },
                set: { value in
                    if value.hasPrefix("macro:") {
                        let id = String(value.dropFirst(6))
                        draft.set(.init(action: .combinationAction, shortcut: nil, macroID: id), for: key, trigger: trigger)
                        return
                    }
                    let action = ButtonAction(rawValue: value)
                    if action == .customShortcut {
                        shortcutTarget = ShortcutTarget(button: key, trigger: trigger, previous: current?.shortcut)
                    } else if action == .openCustomApplication {
                        if let id = pickCustomApplication() {
                            draft.set(ConfiguredButtonAction(
                                action: .openCustomApplication, shortcut: nil, applicationProfileID: id
                            ), for: key, trigger: trigger)
                        }
                    } else {
                        draft.set(action.map { ConfiguredButtonAction(action: $0, shortcut: nil) }, for: key, trigger: trigger)
                    }
                }
            )) {
                Text("local_profiles.inherit").tag("")
                ForEach(profileActions(current: current?.action ?? .disabled), id: \.self) { action in
                    Text(action.displayName(using: localization)).tag(action.rawValue)
                }
                ForEach(macroActions) { action in
                    Label(action.name, systemImage: "square.stack.3d.up").tag("macro:" + action.id)
                }
                if current?.action == .combinationAction, let id = current?.macroID,
                   !macroActions.contains(where: { $0.id == id }) {
                    Text("button_mapping.macro_unavailable").tag("macro:" + id)
                }
            }
            if current?.action == .customShortcut {
                Button("local_profiles.record") {
                    shortcutTarget = ShortcutTarget(button: key, trigger: trigger, previous: current?.shortcut)
                }
            }
        }
    }

    private func profileActions(current: ButtonAction) -> [ButtonAction] {
        ButtonAction.pickerActions(
            installedBundleIdentifiers: Set(PresetApplication.allCases.compactMap { app in
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleIdentifier) == nil
                    ? nil : app.bundleIdentifier
            }),
            current: current,
            experimentalContinuousRecordingEnabled: AppSettings.continuousRecordingExperimentAvailable
        ).filter {
            $0 != .combinationAction && ($0 == current || $0 != .openRemoteMic)
        }
    }

    private func chooseApplication() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.begin { response in
            guard response == .OK else { return }
            let additions = panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
            let merged = Set(draft.matchedApplications + additions)
            guard merged.count <= 50 else {
                let alert = NSAlert()
                alert.messageText = localization.text("echo.app_limit")
                alert.runModal()
                return
            }
            draft.matchedApplications = Array(merged)
        }
    }

}

private func validName(_ value: String) -> Bool {
    !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.count <= 80
}
