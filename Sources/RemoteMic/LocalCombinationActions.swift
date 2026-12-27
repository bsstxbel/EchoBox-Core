import AppKit
import Combine

/// Workflows are owned by the local build. Their identifiers are also used by button mappings.
final class LocalCombinationActions: ObservableObject {
    enum Action: Codable, Equatable {
        case openApplication(bundleID: String, name: String)
        case shortcut(CustomKeyboardShortcut)
        case focusInput
        case waitEditable, requireEditable, voiceSession, retryFocus
        case wait(milliseconds: Int)

        var logKind: String {
            switch self {
            case .openApplication: "open_application"
            case .shortcut: "shortcut"
            case .waitEditable: "wait_editable"
            case .requireEditable: "require_editable"
            case .voiceSession: "voice_session"
            case .retryFocus: "retry_focus"
            case .focusInput: "focus_input"
            case .wait: "wait"
            }
        }

        var isValid: Bool {
            switch self {
            case let .openApplication(bundleID, name):
                !bundleID.isEmpty && bundleID.count <= 255 && !name.isEmpty && name.count <= 255
            case let .shortcut(shortcut):
                shortcut.keyCode <= 127 && shortcut.keyLabel.count <= 64
            case .focusInput, .waitEditable, .requireEditable, .voiceSession, .retryFocus:
                true
            case let .wait(milliseconds):
                (100...30_000).contains(milliseconds)
            }
        }
    }

    struct Step: Codable, Equatable, Identifiable {
        var id = UUID()
        var action: Action
    }

    struct Workflow: Codable, Equatable, Identifiable {
        var id = UUID()
        var name = ""
        var steps: [Step] = []

        var isValid: Bool {
            let length = name.trimmingCharacters(in: .whitespacesAndNewlines).count
            if let voice = steps.firstIndex(where: { $0.action == .voiceSession }), voice != steps.count - 1 { return false }
            return (1...80).contains(length) && (1...40).contains(steps.count)
                && Set(steps.map(\.id)).count == steps.count && steps.allSatisfy { $0.action.isValid }
        }
    }

    enum Failure: String, Error {
        case permissionDenied, missingDependency, timedOut, targetChanged, stepFailed

        var localizationKey: String {
            switch self {
            case .permissionDenied: "local_macros.error.permission_denied"
            case .missingDependency: "local_macros.error.missing_dependency"
            case .timedOut: "local_macros.error.timed_out"
            case .targetChanged: "local_macros.error.target_changed"
            case .stepFailed: "local_macros.error.step_failed"
            }
        }

        var terminal: String { self == .targetChanged ? "stepFailed" : rawValue }
    }

    enum Result: Equatable {
        case completed
        case cancelled
        case failed(step: Int, reason: Failure)
    }

    /// The production driver uses the existing accessibility and shortcut paths.
    struct Driver {
        var frontmost: @MainActor () -> pid_t?
        var open: @MainActor (String) async throws -> pid_t
        var sendShortcut: @MainActor (CustomKeyboardShortcut) throws -> Void
        var focusInput: @MainActor () async throws -> Void
        var wait: @MainActor (Int) async throws -> Void

        static var system: Self {
            Self(
                frontmost: { NSWorkspace.shared.frontmostApplication?.processIdentifier },
                open: openApplication,
                sendShortcut: { shortcut in
                    guard KeyboardInjector.isAccessibilityTrusted else { throw Failure.permissionDenied }
                    guard KeyboardInjector.send(.customShortcut, shortcut: shortcut) else { throw Failure.stepFailed }
                },
                focusInput: {
                    guard KeyboardInjector.isAccessibilityTrusted else { throw Failure.permissionDenied }
                    guard try await KeyboardInjector.focusFrontmostComposerForMacro() else { throw Failure.stepFailed }
                },
                wait: { try await Task.sleep(for: .milliseconds($0)) }
            )
        }

        @MainActor private static func openApplication(bundleID: String) async throws -> pid_t {
            let workspace = NSWorkspace.shared
            guard let url = workspace.urlForApplication(withBundleIdentifier: bundleID) else {
                throw Failure.missingDependency
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            var launch: Swift.Result<pid_t, Failure>?
            workspace.openApplication(at: url, configuration: configuration) { running, _ in
                let pid = running?.processIdentifier
                Task<Void, Never> { @MainActor in
                    launch = pid.map { .success($0) } ?? .failure(.stepFailed)
                }
            }

            let deadline = ContinuousClock.now.advanced(by: .seconds(8))
            repeat {
                try Task.checkCancellation()
                if let launch {
                    let pid = try launch.get()
                    if workspace.frontmostApplication?.processIdentifier == pid { return pid }
                }
                try await Task.sleep(for: .milliseconds(50))
            } while ContinuousClock.now < deadline
            throw Failure.timedOut
        }
    }

    private struct Archive: Codable {
        let format: String
        let version: Int
        let workflows: [Workflow]
        var profiles: Data? = nil
    }

    private static let archiveFormat = "xiaomi-rc003-combination-actions"
    private static let preferencesKey = "localCombinationActions.v1"
    @Published private(set) var workflows: [Workflow]
    @Published private(set) var runningID: UUID?
    @Published private(set) var runningStep: Int?
    @Published private(set) var lastResult: (id: UUID, result: Result)?
    var stopVoice: (() -> Bool)?
    var prepareVoice: (@MainActor () async -> Bool)?
    var voice: (() -> Bool)?
    var editable: () -> Bool = { VoiceInputDestinationSnapshot.system().isSafeEditableDestination }
    var onRemove: ((String) -> Void)?
    let defaults: UserDefaults
    private let driver: Driver
    private var runTask: Task<Void, Never>?

    init(defaults: UserDefaults, driver: Driver = .system) {
        self.defaults = defaults
        self.driver = driver
        workflows = defaults.data(forKey: Self.preferencesKey)
            .flatMap { try? JSONDecoder().decode([Workflow].self, from: $0) } ?? []
    }

    @discardableResult
    func save(_ workflow: Workflow) -> Bool {
        guard workflow.isValid else { return false }
        var updated = workflows
        var normalized = workflow
        normalized.name = workflow.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = updated.firstIndex(where: { $0.id == workflow.id }) {
            updated[index] = normalized
        } else {
            updated.append(normalized)
        }
        return persist(updated)
    }

    func remove(_ workflow: Workflow) {
        guard workflow.id != runningID, workflows.contains(where: { $0.id == workflow.id }),
              persist(workflows.filter { $0.id != workflow.id }) else { return }
        onRemove?(workflow.id.uuidString)
    }

    weak var profiles: LocalButtonProfiles?

    func replaceWorkflows(_ items: [Workflow]) throws {
        guard runTask == nil, items.allSatisfy(\.isValid), Set(items.map(\.id)).count == items.count,
              persist(items) else { throw AppConfigurationError.invalidValues }
    }

    static func profileSnapshot(_ data: Data) throws -> Data? {
        try JSONDecoder().decode(Archive.self, from: data).profiles
    }

    func archiveData() throws -> Data {
        try JSONEncoder().encode(Archive(format: Self.archiveFormat, version: 1, workflows: workflows, profiles: try profiles?.snapshot()))
    }

    static func decodeArchive(_ data: Data) throws -> [Workflow] {
        guard data.count <= MacConfigurationBackup.maximumBytes else {
            throw AppConfigurationError.invalidValues
        }
        let archive = try JSONDecoder().decode(Archive.self, from: data)
        guard archive.format == archiveFormat, archive.version == 1 else {
            throw AppConfigurationError.unsupportedVersion
        }
        guard Set(archive.workflows.map(\.id)).count == archive.workflows.count,
              archive.workflows.allSatisfy(\.isValid) else {
            throw AppConfigurationError.invalidValues
        }
        return archive.workflows
    }

    func restoreArchive(_ data: Data) throws {
        let items = try Self.decodeArchive(data)
        let snapshot = try Self.profileSnapshot(data)
        if let snapshot {
            guard let profiles else { throw AppConfigurationError.invalidValues }
            _ = try profiles.inspect(snapshot)
        }
        try replaceWorkflows(items)
        if let snapshot { try profiles?.restore(snapshot) }
    }

    private func persist(_ updated: [Workflow]) -> Bool {
        guard let data = try? JSONEncoder().encode(updated) else { return false }
        defaults.set(data, forKey: Self.preferencesKey)
        workflows = updated
        return true
    }

    @discardableResult
    func run(id: UUID, event: ((String, String, String, Int) -> Void)? = nil) -> Bool {
        guard runTask == nil, let workflow = workflows.first(where: { $0.id == id }),
              workflow.isValid else { return false }
        if workflow.steps.last?.action == .voiceSession, stopVoice?() == true { return true }
        let operationID = UUID().uuidString
        let started = ContinuousClock.now
        runningID = id
        runningStep = nil
        lastResult = nil
        AppLogger.shared.write("LOCAL MACRO operation_id=\(operationID) phase=submitted result=accepted steps=\(workflow.steps.count)")
        event?(operationID, "submitted", "accepted", 0)
        runTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await self.perform(workflow, operationID: operationID)
            let elapsed = started.duration(to: .now).components
            let milliseconds = Int(elapsed.seconds * 1_000 + elapsed.attoseconds / 1_000_000_000_000_000)
            let terminal: String
            switch result {
            case .completed:
                terminal = workflow.steps.contains { if case .shortcut = $0.action { true } else { false } }
                    ? "completedWithUnknownResult" : "completed"
            case .cancelled: terminal = "cancelled"
            case let .failed(_, reason): terminal = reason.terminal
            }
            self.runTask = nil
            self.runningID = nil
            self.runningStep = nil
            self.lastResult = (id, result)
            AppLogger.shared.write("LOCAL MACRO operation_id=\(operationID) phase=completed result=\(terminal) elapsed_ms=\(milliseconds)")
            event?(operationID, "completed", terminal, milliseconds)
        }
        return true
    }

    func cancel() { runTask?.cancel() }

    @MainActor private func perform(_ workflow: Workflow, operationID: String) async -> Result {
        var target = driver.frontmost()
        for (index, step) in workflow.steps.enumerated() {
            runningStep = index + 1
            do {
                try Task.checkCancellation()
                switch step.action {
                case let .openApplication(bundleID, _):
                    target = try await driver.open(bundleID)
                case let .shortcut(shortcut):
                    try verifyTarget(target)
                    try driver.sendShortcut(shortcut)
                case .retryFocus, .voiceSession, .waitEditable, .requireEditable:
                    try verifyTarget(target)
                    for attempt in 0..<20 {
                        try Task.checkCancellation()
                        try verifyTarget(target)
                        if step.action == .retryFocus || (step.action == .voiceSession && (attempt == 0 || !editable())) {
                            do { try await driver.focusInput() }
                            catch Failure.stepFailed {
                                if attempt >= 2 { throw Failure.stepFailed }
                                try await driver.wait(200)
                                continue
                            }
                        }
                        try verifyTarget(target)
                        if editable() { break }
                        if step.action == .requireEditable { throw Failure.stepFailed }
                        if attempt == 19 { throw Failure.timedOut }
                        try await driver.wait(200)
                    }
                    try Task.checkCancellation()
                    try verifyTarget(target)
                    guard editable() else { throw Failure.targetChanged }
                    if step.action == .voiceSession {
                        if let prepareVoice, !(await prepareVoice()) { throw Failure.stepFailed }
                        try Task.checkCancellation()
                        try verifyTarget(target)
                        guard editable(), voice?() == true else { throw Failure.stepFailed }
                    }
                case .focusInput:
                    try verifyTarget(target)
                    try await driver.focusInput()
                    try verifyTarget(target)
                case let .wait(milliseconds):
                    try await driver.wait(milliseconds)
                }
                try Task.checkCancellation()
            } catch is CancellationError {
                return .cancelled
            } catch {
                let reason = error as? Failure ?? .stepFailed
                AppLogger.shared.write("LOCAL MACRO operation_id=\(operationID) phase=step_failed step=\(index + 1) kind=\(step.action.logKind) reason=\(reason.rawValue)")
                return .failed(step: index + 1, reason: reason)
            }
        }
        return .completed
    }

    @MainActor private func verifyTarget(_ target: pid_t?) throws {
        guard let target, target != ProcessInfo.processInfo.processIdentifier,
              driver.frontmost() == target else {
            throw Failure.targetChanged
        }
    }
}
