import Foundation
import Testing
@testable import RemoteMic

@MainActor
struct LocalRemoteFeatureTests {
    @Test func exampleProfilesImportAndRoundTrip() throws {
        let examples = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("examples")
        let defaults = try #require(TestUserDefaults(suiteName: UUID().uuidString))
        let profiles = LocalButtonProfiles(defaults: defaults)
        let device = UUID()
        let samples: [(String, String?, [(RemoteButton, ButtonTrigger, ButtonAction)])] = [
            ("quick-copy", nil, [(.ok, .singleClick, .returnKey), (.ok, .longPress, .commandCopy)]),
            ("reading", "com.apple.Preview", [
                (.up, .singleClick, .pageUp), (.down, .singleClick, .pageDown),
                (.up, .longPress, .scrollToTop), (.down, .longPress, .scrollToBottom),
            ]),
            ("browser-tabs", "com.apple.Safari", [
                (.left, .singleClick, .commandPreviousTab), (.right, .singleClick, .commandNextTab),
                (.menu, .singleClick, .commandFind),
            ]),
        ]
        for (name, applicationID, expected) in samples {
            let data = try Data(contentsOf: examples.appendingPathComponent(name + ".json"))
            let imported = try profiles.importProfiles(data, for: device)
            #expect(imported.count == 1)
            let scheme = try #require(imported.first)
            #expect(scheme.device == device)
            #expect(scheme.bindings.count == expected.count)
            #expect(scheme.matchedApplications == (applicationID.map { [$0] } ?? []))
            if applicationID == nil { profiles.select(scheme.id, for: device) }
            #expect(profiles.activeScheme(for: device, applicationID: applicationID)?.id == scheme.id)
            for (button, trigger, action) in expected {
                #expect(scheme.binding(for: button, trigger: trigger)?.action == action)
            }
            let exported = try profiles.encodedProfiles(imported)
            let restored = try #require(try profiles.importProfiles(exported, for: UUID()).first)
            #expect(restored.holdModes == scheme.holdModes)
            #expect(restored.matchedApplications == scheme.matchedApplications)
            for (button, trigger, action) in expected {
                #expect(restored.binding(for: button, trigger: trigger)?.action == action)
            }
        }
    }

    @Test func scanExitIsDistinctFromFailure() {
        for key in ["cancelled", "waiting", "not_found"] {
            let state = BluetoothBridgeState.failed(LocalizedMessage("connection.history.status." + key))
            #expect(BridgeAppModel.publicBluetoothConnectionState(state).result == "stopped")
        }
        let failure = BluetoothBridgeState.failed(LocalizedMessage("connection.error.voice_service_missing"))
        #expect(BridgeAppModel.publicBluetoothConnectionState(failure).reason == "bridge_failed")
    }

    @Test func holdConflictsAndPortableLimits() throws {
        let defaults = try #require(TestUserDefaults(suiteName: UUID().uuidString))
        let settings = AppSettings(defaults: defaults)
        let profiles = LocalButtonProfiles(defaults: defaults)
        profiles.host = settings
        var s = profiles.baseSnapshot(name: "test", device: settings.selectedRemoteProfileID, settings: settings, buttons: [.up])
        s.set(.init(action: .arrowUp, shortcut: nil), for: .up, trigger: .singleClick)
        s.set(.init(action: .commandCopy, shortcut: nil), for: .up, trigger: .longPress)
        s.holdModes["up"] = "repeatSingle"
        #expect(profiles.holdConflict(s, .up))
        s.holdModes["up"] = "once"
        #expect(!profiles.holdConflict(s, .up))
        s.matchedApplications = (0...50).map { "test.\($0)" }
        #expect(throws: AppConfigurationError.self) { try profiles.encodedProfiles([s]) }
    }

    @Test func supportedBluetoothIdentity() {
        #expect(RC003ConnectionPolicy.matchesModelNumber(" rc003 "))
        #expect(RC003ConnectionPolicy.matchesModelNumber("RC003-MS"))
        #expect(!RC003ConnectionPolicy.matchesModelNumber("RC001"))
        #expect(!RC003ConnectionPolicy.matchesModelNumber("RC0030"))
        #expect(!RC003ConnectionPolicy.matchesModelNumber("Unknown RC003"))
    }

    @Test func phraseLibraryRoundTripsWithoutExternalStorage() throws {
        let domain = "LocalRemoteFeatureTests." + UUID().uuidString
        let defaults = try #require(TestUserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        var phrases = Array(repeating: LocalCommonPhrases.Phrase(), count: LocalCommonPhrases.keys.count)
        phrases[0] = .init(title: "常用", text: "测试内容")
        let library = LocalCommonPhrases(defaults: defaults)
        try library.save(phrases)
        var invalid = phrases
        invalid[1].text = String(repeating: "语", count: 16_001)
        #expect(throws: AppConfigurationError.self) { try library.save(invalid) }
        #expect(library.phrases == phrases)
        #expect(LocalCommonPhrases(defaults: defaults).phrases == phrases)
        let encoded = try #require(try library.encoded())
        #expect(try LocalCommonPhrases.decode(encoded) == phrases)
    }

    @Test func automaticProfilesTakePriorityWithoutChangingBaseBindings() throws {
        let domain = "LocalRemoteFeatureTests." + UUID().uuidString
        let defaults = try #require(TestUserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let settings = AppSettings(defaults: defaults)
        let device = settings.selectedRemoteProfileID
        let original = settings.configuredBaseAction(for: .up, trigger: .singleClick)
        let profiles = LocalButtonProfiles(defaults: defaults, frontmostApplicationID: { "test.app" })
        let manual = try #require(profiles.makeScheme(
            name: "手动", device: device, settings: settings, buttons: [.up]
        ))
        var automatic = try #require(profiles.makeScheme(
            name: "应用", device: device, settings: settings, buttons: [.up]
        ))
        automatic.applicationID = "test.app"
        automatic.bindings[0].configured = ConfiguredButtonAction(action: .openCommonPhrases, shortcut: nil)
        profiles.update(automatic)
        profiles.select(manual.id, for: device)
        profiles.attach(to: settings) { _ in }
        settings.customMappingEnabled = true
        #expect(profiles.activeScheme(for: device, applicationID: "test.app")?.id == automatic.id)
        #expect(settings.configuredAction(for: .up, trigger: .singleClick).action == .openCommonPhrases)
        #expect(settings.configuredBaseAction(for: .up, trigger: .singleClick) == original)
        #expect(profiles.manualSelection(for: device) == manual.id)
        var transferred = manual
        transferred.matchedApplications = ["test.app"]
        #expect(profiles.conflicts(transferred) == [automatic.name])
        #expect(profiles.conflicts(automatic).isEmpty)
        automatic.set(nil, for: .up, trigger: .singleClick)
        automatic.holdModes[RemoteButton.up.rawValue] = RemoteButtonHoldMode.once.rawValue
        profiles.update(automatic)
        #expect(settings.configuredAction(for: .up, trigger: .singleClick) == original)
        #expect(profiles.activeScheme(for: device, applicationID: "test.app")?.holdModes["up"] == "once")
        profiles.update(transferred)
        #expect(profiles.stored(transferred))
        #expect(profiles.activeScheme(for: device, applicationID: "test.app")?.id == manual.id)
        #expect(profiles.conflicts(transferred).isEmpty)
        profiles.autoSwitch = false
        #expect(settings.configuredAction(for: .up, trigger: .singleClick) == original)
    }

    @Test func portableWorkflowConflictAndCompleteRestore() throws {
        let domain = "LocalRemoteFeatureTests." + UUID().uuidString
        let defaults = try #require(TestUserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let library = LocalButtonProfiles(defaults: defaults)
        let actions = LocalCombinationActions(defaults: defaults)
        library.actions = actions
        actions.profiles = library
        let original = LocalCombinationActions.Workflow(name: "sample", steps: [.init(action: .focusInput)])
        try actions.replaceWorkflows([original])
        let device = UUID()
        var scheme = try #require(library.makeScheme(name: "test", device: device,
            settings: AppSettings(defaults: defaults), buttons: [.ok], copyBase: false))
        scheme.set(ConfiguredButtonAction(action: .combinationAction, shortcut: nil,
            macroID: original.id.uuidString), for: .ok, trigger: .singleClick)
        library.update(scheme)
        library.select(scheme.id, for: device)
        let archive = try actions.archiveData()
        let portable = try library.encodedProfiles([scheme])
        var changed = original
        changed.name = "changed"
        try actions.replaceWorkflows([changed])
        let copy = try #require(library.importProfiles(portable, for: device).first)
        #expect(actions.workflows.count == 2)
        #expect(actions.workflows.first == changed)
        #expect(copy.binding(for: .ok, trigger: .singleClick)?.macroID == actions.workflows.last?.id.uuidString)
        try actions.restoreArchive(archive)
        #expect(library.allSchemes == [scheme])
        #expect(library.manualSelection(for: device) == scheme.id)
        #expect(actions.workflows == [original])
    }

    @Test func portableProfilesKeepBindingsAndClearConflictingAppRules() throws {
        let domain = "LocalRemoteFeatureTests." + UUID().uuidString
        let defaults = try #require(TestUserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let settings = AppSettings(defaults: defaults)
        let library = LocalButtonProfiles(defaults: defaults)
        let device = UUID()
        var profile = try #require(library.makeScheme(
            name: "便携", device: device, settings: settings, buttons: [.ok], copyBase: false
        ))
        profile.matchedApplications = ["test.app"]
        profile.set(.disabled, for: .ok, trigger: .singleClick)
        library.update(profile)
        library.select(profile.id, for: device)
        library.autoSwitch = false
        let snapshot = try library.snapshot()
        library.select(nil, for: device)
        library.autoSwitch = true
        try library.restore(snapshot)
        #expect(!library.autoSwitch)
        #expect(library.manualSelection(for: device) == profile.id)
        #expect(throws: Error.self) { try library.restore(Data()) }
        #expect(library.manualSelection(for: device) == profile.id)
        library.select(nil, for: device)
        library.autoSwitch = true
        let data = try library.encodedProfiles([profile])
        let imported = try #require(library.importProfiles(data, for: device).first)
        #expect(imported.id != profile.id)
        #expect(imported.matchedApplications.isEmpty)
        #expect(imported.binding(for: .ok, trigger: .singleClick) == .disabled)
        #expect(imported.binding(for: .ok, trigger: .longPress) == nil)
        #expect(library.activeScheme(for: device, applicationID: "test.app")?.id == profile.id)
        #expect(library.manualSelection(for: device) == nil)
    }
}
