import AppKit
import SayAllMCPKit
import Testing
@testable import RemoteMic

@MainActor struct EchoControlsTests {
    @Test func libraryBatchMarksAndCountersSurviveRestart() throws {
        let domain = UUID().uuidString
        let defaults = try #require(TestUserDefaults(suiteName:domain))
        defer { defaults.removePersistentDomain(forName:domain) }
        let settings = AppSettings(defaults:defaults)
        let first = UUID(), second = UUID(), scheme = UUID()
        settings.markEcho([first,second],favorite:true,category:" 学习 ",tag:"重点")
        settings.markEcho([second],favorite:false,tag:"")
        let stats = settings.keyInsights
        stats.tick(scheme)
        stats.record(.up,.doubleClick,.init(action:.commandCopy,shortcut:nil),scheme:scheme)
        stats.record(.up,.longPress,.init(action:.commandPaste,shortcut:nil),scheme:nil)
        let next = AppSettings(defaults:defaults)
        #expect(next.echoMarks[first] == EchoMark(favorite:true,category:"学习",tag:"重点"))
        #expect(next.echoMarks[second] == EchoMark(category:"学习"))
        next.markEcho([second],category:"")
        #expect(next.echoMarks[second] == nil)
        #expect(next.keyInsights.counts.seconds[scheme.uuidString] == 30)
        #expect(next.keyInsights.total(.doubleClick) == 1)
        #expect(next.keyInsights.total(.singleClick) == 0)
        #expect(next.keyInsights.counts.schemes["base"] == 1)
        #expect(next.keyInsights.counts.actions["commandCopy"] == 1)
    }

    @Test func listBoundsAndAmbiguity() {
        let items = (0...3).map {
            ChatNavigator.Row(frame: CGRect(x: 10,y: 30 * $0,width: 200,height: 30),selected: $0 == 1,list: $0 == 0 ? 0 : 1)
        }
        #expect(ChatNavigator.adjacent(items,delta: -1) == nil)
        #expect(ChatNavigator.adjacent(items,delta: 1) == 2)
        #expect(ChatNavigator.adjacent(items + [items[1]],delta: 1) == nil)
        #expect(ChatNavigator.adjacent([],delta: 1) == nil)
    }

    @Test func onlyOKOpensHighlightedConversation() {
        let picker = ChatSelection()
        var opened = [Int]()
        var highlights = [Int]()
        picker.draw = { highlights.append(Int($0.minY)) }
        let list = ChatNavigator.List(items: (0..<4).map { i in
            ChatNavigator.Target(frame:CGRect(x:0,y:i*30,width:234,height:30),valid:{ true },
                                 press:{ opened.append(i); return true })
        }, initial:1)
        func tap(_ key: RemoteButton) {
            #expect(picker.handle("a",key,.press))
            #expect(picker.handle("a",key,.release))
        }
        picker.begin("a")
        tap(.down)
        picker.load(list)
        #expect(!picker.claims("b",.down))
        tap(.down)
        tap(.up)
        #expect(highlights == [30,60,90,60])
        #expect(opened.isEmpty)
        tap(.ok)
        #expect(opened == [2])
        #expect(!picker.handle("a",.down,.press))
        picker.begin("a")
        picker.load(list)
        tap(.up)
        tap(.back)
        #expect(!picker.claims("a",.ok))
        #expect(opened == [2])
        picker.begin("a")
        tap(.back)
        picker.load(list)
        #expect(!picker.claims("a",.up))
        #expect(opened == [2])
    }

    @Test func chatPickerIsOneAction() {
        let options = ButtonAction.pickerActions(installedBundleIdentifiers:[],current:.previousChat,
                                                 experimentalContinuousRecordingEnabled:false)
        #expect(options.contains(.chatPicker))
        #expect(!options.contains(.previousChat) && !options.contains(.nextChat))
    }

    @Test func privacyBlocksExistingGrantAndExpires() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let store = SayAllMCPAuthorizationStore(accessRoot: path)
        let reader = SayAllMCPAuthorizationStore(accessRoot: path)
        try store.setEnabled(true)
        let auth = try store.createAuthorization(displayName:"Fixture")
        try store.setPrivacy(until:.distantFuture)
        #expect(reader.privacyActive)
        #expect(throws: SayAllMCPAccessDeniedError.self) {
            try reader.requireAuthorized(clientId:auth.clientId.uuidString, token:auth.token)
        }
        try store.setPrivacy(until:.distantPast)
        #expect(!reader.privacyActive)
        try reader.requireAuthorized(clientId:auth.clientId.uuidString, token:auth.token)
    }

    @Test func groupsAndBackup() throws {
        let domain = UUID().uuidString
        let defaults = try #require(TestUserDefaults(suiteName:domain))
        defer { defaults.removePersistentDomain(forName:domain) }
        let lib = LocalCommonPhrases(defaults:defaults)
        let legacy = try JSONEncoder().encode(lib.phrases)
        lib.addGroup()
        lib.rename("学习")
        var slots = lib.phrases
        slots[0].text = "测试"
        try lib.save(slots)
        let backup = try lib.snapshot()
        lib.removeGroup()
        try lib.restore(backup)
        #expect(lib.index == 1 && lib.groups.count == 2)
        #expect(LocalCommonPhrases(defaults:defaults).phrases == slots)
        try lib.restore(legacy)
        #expect(lib.groups[1].slots == slots && lib.phrases[0].text.isEmpty)
    }

    @Test func quickKeysAndDeviceIsolation() throws {
        let domain = UUID().uuidString
        let defaults = try #require(TestUserDefaults(suiteName:domain))
        defer { defaults.removePersistentDomain(forName:domain) }
        let controls = QuickControls()
        let library = LocalCombinationActions(defaults:defaults)
        let settings = AppSettings(defaults:defaults)
        var sent = [String]()
        controls.open("a",chord:true,library:library,locale:LocalizationStore(settings:settings)) { sent.append($0) }
        #expect(!controls.handle("b",.up,.press))
        #expect(controls.handle("a",.up,.press))
        #expect(controls.handle("a",.up,.press))
        #expect(controls.handle("a",.up,.release))
        #expect(sent == [ButtonAction.chatPicker.rawValue])
        #expect(!controls.claims("a",.up))
    }

    @Test func lockSurvivesApplicationChangeOnly() throws {
        let domain = UUID().uuidString
        let defaults = try #require(TestUserDefaults(suiteName:domain))
        defer { defaults.removePersistentDomain(forName:domain) }
        let settings = AppSettings(defaults:defaults)
        let lib = LocalButtonProfiles(defaults:defaults)
        let pinned = try #require(lib.makeScheme(name:"A",device:nil,settings:settings,buttons:[.up]))
        var auto = try #require(lib.makeScheme(name:"B",device:nil,settings:settings,buttons:[.up]))
        auto.applicationID = "example.app"
        lib.update(auto)
        lib.autoSwitch = true
        lib.lock(pinned,device:nil)
        #expect(lib.activeScheme(for:nil,applicationID:"example.app")?.id == pinned.id)
        #expect(!LocalButtonProfiles(defaults:defaults).locked(nil))
        lib.lock(nil,device:nil)
        #expect(lib.activeScheme(for:nil,applicationID:"example.app")?.id == auto.id)
    }

    @Test func voiceRequiresSafeDestinationAndLastStep() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(TestUserDefaults(suiteName:domain))
        defer { defaults.removePersistentDomain(forName:domain) }
        var ready = false
        var calls = 0
        let library = LocalCombinationActions(defaults:defaults,driver:.init(frontmost:{ 123456 },open:{ _ in 123456 },
            sendShortcut:{ _ in },focusInput:{ ready = true },wait:{ _ in }))
        library.editable = { ready }
        library.voice = { calls += 1; return true }
        var task = LocalCombinationActions.Workflow(name:"test",steps:[.init(action:.voiceSession)])
        #expect(library.save(task))
        #expect(library.run(id:task.id))
        while library.runningID != nil { await Task.yield() }
        #expect(calls == 1)
        task.steps.append(.init(action:.requireEditable))
        #expect(!library.save(task))
        task.steps.reverse()
        ready = false
        #expect(library.save(task))
        #expect(library.run(id:task.id))
        while library.runningID != nil { await Task.yield() }
        #expect(calls == 1)
    }
}
