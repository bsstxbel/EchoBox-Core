import AppKit
import Testing
@testable import RemoteMic

@MainActor
struct LocalCombinationActionsTests {
    private typealias Library = LocalCombinationActions

    @Test func runsInOrderAndReloadsTheSavedWorkflow() async throws {
        let domain = "LocalCombinationActionsTests." + UUID().uuidString
        let defaults = try #require(TestUserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        var steps: [String] = []
        var frontmost: pid_t = 12_345
        let driver = Library.Driver(
            frontmost: { frontmost },
            open: { id in
                steps.append("open:\(id)")
                frontmost = 12_346
                return frontmost
            },
            sendShortcut: { steps.append("key:\($0.keyCode)") },
            focusInput: { steps.append("focus") },
            wait: { steps.append("wait:\($0)") }
        )
        let workflow = Library.Workflow(name: " Editing ", steps: [
            .init(action: .openApplication(bundleID: "com.test.editor", name: "Editor")),
            .init(action: .wait(milliseconds: 200)),
            .init(action: .focusInput),
            .init(action: .shortcut(.init(keyCode: 8, modifierFlags: .command, keyLabel: "C"))),
        ])
        #expect(Library(defaults: defaults, driver: driver).save(workflow))
        let library = Library(defaults: defaults, driver: driver)
        #expect(library.workflows.first?.name == "Editing")
        #expect(library.workflows.first?.steps == workflow.steps)
        var events: [String] = []
        #expect(library.run(id: workflow.id) { _, _, result, _ in events.append(result) })
        #expect(!library.run(id: workflow.id))
        try await waitForCompletion(library)
        #expect(steps == ["open:com.test.editor", "wait:200", "focus", "key:8"])
        #expect(library.lastResult?.result == .completed)
        #expect(events == ["accepted", "completedWithUnknownResult"])
    }

    @Test func aForegroundChangeStopsBeforeSendingKeys() async throws {
        let domain = "LocalCombinationActionsTests." + UUID().uuidString
        let defaults = try #require(TestUserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        var currentApp: pid_t = 12_345
        var sent = 0
        let library = Library(defaults: defaults, driver: .init(
            frontmost: { currentApp },
            open: { _ in throw Library.Failure.missingDependency },
            sendShortcut: { _ in sent += 1 },
            focusInput: {},
            wait: { _ in currentApp += 1 }
        ))
        let workflow = Library.Workflow(name: "Focus guard", steps: [
            .init(action: .wait(milliseconds: 100)),
            .init(action: .shortcut(.init(keyCode: 8, modifierFlags: .command, keyLabel: "C"))),
        ])
        #expect(library.save(workflow))
        #expect(library.run(id: workflow.id))
        try await waitForCompletion(library)
        #expect(library.lastResult?.result == .failed(step: 2, reason: .targetChanged))
        #expect(sent == 0)
    }

    @Test func cancellingStopsTheSequenceAndClearsTheRunningState() async throws {
        let domain = "LocalCombinationActionsTests." + UUID().uuidString
        let defaults = try #require(TestUserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        var opened = false
        let library = Library(defaults: defaults, driver: .init(
            frontmost: { 12_345 }, open: { _ in opened = true; return 12_345 },
            sendShortcut: { _ in }, focusInput: {},
            wait: { try await Task.sleep(for: .milliseconds($0)) }
        ))
        let workflow = Library.Workflow(name: "Cancel", steps: [
            .init(action: .wait(milliseconds: 30_000)),
            .init(action: .openApplication(bundleID: "com.test.editor", name: "Editor")),
        ])
        #expect(library.save(workflow))
        #expect(library.run(id: workflow.id))
        library.cancel()
        try await waitForCompletion(library)
        #expect(library.lastResult?.result == .cancelled)
        #expect(library.runningID == nil)
        #expect(!opened)
    }

    @Test func profileBindingKeepsItsActionIDAndIsRemovedWhenTheActionIsDeleted() throws {
        let domain = "LocalCombinationActionsTests." + UUID().uuidString
        let defaults = try #require(TestUserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let settings = AppSettings(defaults: defaults)
        let profiles = LocalButtonProfiles(defaults: defaults)
        let integration = MacroFeatureIntegration()
        integration.configurePortableTransfer(settings: settings) { _ in }
        let library = if RC003ConnectionPolicy.isRestrictedBuild {
            try #require(integration.localLibrary)
        } else {
            Library(defaults: defaults)
        }
        let workflow = Library.Workflow(name: "Pause", steps: [.init(action: .wait(milliseconds: 200))])
        #expect(library.save(workflow))
        if RC003ConnectionPolicy.isRestrictedBuild {
            #expect(integration.isFeatureVisible)
            #expect(integration.macroName(id: workflow.id.uuidString) == workflow.name)
        }
        var scheme = try #require(profiles.makeScheme(
            name: "Editing", device: nil, settings: settings, buttons: [.up], copyBase: false
        ))
        let binding = ConfiguredButtonAction(action: .combinationAction, shortcut: nil, macroID: workflow.id.uuidString)
        scheme.set(binding, for: .up, trigger: .singleClick)
        profiles.update(scheme)
        let exported = try profiles.encodedProfiles([scheme])
        let imported = try #require(try profiles.importProfiles(exported, for: nil).first)
        #expect(imported.binding(for: .up, trigger: .singleClick) == binding)
        library.onRemove = { profiles.removeMacroReferences(to: $0) }
        library.remove(workflow)
        #expect(profiles.schemes(for: nil).allSatisfy { $0.binding(for: .up, trigger: .singleClick) == nil })
        #expect(Library(defaults: defaults).workflows.isEmpty)
    }

    @Test func completeBackupPreservesCommandsAndTheirBaseBinding() throws {
        guard RC003ConnectionPolicy.isRestrictedBuild else { return }
        let domain = "LocalCombinationActionsTests." + UUID().uuidString
        let defaults = try #require(TestUserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let settings = AppSettings(defaults: defaults)
        let integration = MacroFeatureIntegration()
        integration.configurePortableTransfer(settings: settings) { _ in }
        let library = try #require(integration.localLibrary)
        let workflow = Library.Workflow(name: "Backup", steps: [.init(action: .wait(milliseconds: 200))])
        #expect(library.save(workflow))
        settings.setBaseBinding(.init(action: .combinationAction, shortcut: nil, macroID: workflow.id.uuidString),
            for: .up, trigger: .doubleClick, profileID: nil)

        let data = try integration.exportedCompleteConfigurationData(settings: settings)
        let backup = try MacConfigurationBackup.decode(data, version: "1.0.0", supportsLocalFormat: true)
        try integration.validateConfigurationArchive(backup.components)

        library.remove(workflow)
        settings.removeMacroReferences(to: workflow.id.uuidString)
        let host = try settings.validatedCompleteConfigurationSnapshot(backup.host)
        #expect(try !integration.restoreConfigurationArchive(backup.components, hostAfter: host))
        try settings.applyPortableLocalSnapshot(host)
        try library.restoreArchive(try #require(backup.components))

        #expect(library.workflows == [workflow])
        #expect(settings.configuredBaseAction(for: .up, trigger: .doubleClick, profileID: nil).macroID == workflow.id.uuidString)
        #expect(throws: (any Error).self) {
            try library.restoreArchive(Data(#"{"format":"xiaomi-rc003-combination-actions","version":99,"workflows":[]}"#.utf8))
        }
        #expect(library.workflows == [workflow])
    }

    private func waitForCompletion(_ library: Library) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while library.runningID != nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(library.runningID == nil)
    }
}
