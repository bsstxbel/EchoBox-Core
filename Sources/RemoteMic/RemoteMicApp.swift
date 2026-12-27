import AppKit
import Combine
import CoreBluetooth
import Darwin
#if !SAYALL_RC003_ONLY
import Sparkle
#endif
import SwiftUI

struct UpdateFeedSelection {
    let stableFeedURLString: String?

    init(stableFeedURLString: String?) {
        self.stableFeedURLString = stableFeedURLString
    }

    func feedURLString(checksForPreReleaseUpdates: Bool) -> String? {
        guard let stableFeedURL else { return nil }
        return checksForPreReleaseUpdates
            ? preReleaseFeedURL?.absoluteString
            : stableFeedURL.absoluteString
    }

    var appcastAssetName: String {
        guard let name = stableFeedURL?.lastPathComponent
        else { return "appcast.xml" }
        return name
    }

    var validatedStableFeedURL: URL? {
        stableFeedURL
    }

    var validatedPreReleaseFeedURL: URL? {
        preReleaseFeedURL
    }

    private var stableFeedURL: URL? {
        guard let stableFeedURLString,
              let components = URLComponents(string: stableFeedURLString),
              components.scheme == "https",
              components.host == "download.sayall.app",
              components.port == nil,
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil,
              let url = components.url,
              ["appcast.xml", "appcast-intel.xml"].contains(url.lastPathComponent),
              components.path == "/mac/channels/stable/\(url.lastPathComponent)"
        else { return nil }
        return url
    }

    private var preReleaseFeedURL: URL? {
        guard let stableFeedURL,
              var components = URLComponents(url: stableFeedURL, resolvingAgainstBaseURL: false)
        else { return nil }
        components.path = "/mac/channels/preview/\(stableFeedURL.lastPathComponent)"
        return components.url
    }
}

struct UpdateCheckPolicy: Equatable {
    let checksForPreReleaseUpdates: Bool

    var startsUpdaterAutomatically: Bool {
        !checksForPreReleaseUpdates
    }

    var allowsBackgroundUpdatePrompts: Bool {
        !checksForPreReleaseUpdates
    }

    var refreshesAboutInformationOnAppear: Bool {
        !checksForPreReleaseUpdates
    }
}

enum SettingsWindowActivationPolicy {
    static func value(showDockIcon: Bool, isSettingsWindowOpen: Bool) -> NSApplication.ActivationPolicy {
        (showDockIcon || isSettingsWindowOpen) ? .regular : .accessory
    }
}

enum AppEntryPointVisibilityPolicy {
    static func shouldShowMainWindow(
        baseLaunchDecision: Bool,
        showDockIcon: Bool,
        showStatusBarIcon: Bool
    ) -> Bool {
        baseLaunchDecision || (!showDockIcon && !showStatusBarIcon)
    }
}

struct ButtonProfileImportRequest: Equatable {
    let url: URL
    let operationID: UInt
    let source: String
}

final class ButtonProfileImportRequestStore: ObservableObject {
    @Published private(set) var pendingRequest: ButtonProfileImportRequest?
    private var nextOperationID: UInt = 0

    @discardableResult
    func enqueue(url: URL, source: String = "finder_file") -> ButtonProfileImportRequest {
        nextOperationID += 1
        let request = ButtonProfileImportRequest(
            url: url,
            operationID: nextOperationID,
            source: source
        )
        pendingRequest = request
        return request
    }

    func clear() {
        pendingRequest = nil
    }
}

@main
enum RemoteMicApp {
    @MainActor
    static func main() {
        if ProcessInfo.processInfo.arguments.contains("--agent-configure") {
            let arguments = Array(ProcessInfo.processInfo.arguments.dropFirst())
            exit(AgentConfigurationCommand.run(arguments: arguments))
        }
        if let screenshotDirectory = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ACTION_FEEDBACK_SCREENSHOT_DIR"
        ] {
            do {
                try ActionFeedbackScreenshotRenderer.renderAll(
                    to: URL(fileURLWithPath: screenshotDirectory, isDirectory: true)
                )
            } catch {
                fputs("Action feedback screenshot rendering failed: \(error)\n", stderr)
                exit(EXIT_FAILURE)
            }
            return
        }
        if let preview = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ACTION_FEEDBACK_PANEL_PREVIEW"
        ], preview == "success" || preview == "failure" {
            do {
                try ActionFeedbackScreenshotRenderer.presentPanelPreview(preview)
            } catch {
                fputs("Action feedback panel preview failed: \(error)\n", stderr)
                exit(EXIT_FAILURE)
            }
            return
        }
        if let screenshotDirectory = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"
        ] {
            do {
                try SettingsScreenshotRenderer.renderAll(
                    to: URL(fileURLWithPath: screenshotDirectory, isDirectory: true),
                    sizeValue: ProcessInfo.processInfo.environment[
                        "REMOTE_MIC_SETTINGS_SCREENSHOT_SIZE"
                    ],
                    appearanceName: ProcessInfo.processInfo.environment[
                        "REMOTE_MIC_SETTINGS_SCREENSHOT_APPEARANCE"
                    ],
                    languageName: ProcessInfo.processInfo.environment[
                        "REMOTE_MIC_SETTINGS_SCREENSHOT_LANGUAGE"
                    ]
                )
            } catch {
                fputs("Settings screenshot rendering failed: \(error)\n", stderr)
                exit(EXIT_FAILURE)
            }
            return
        }
        #if !SAYALL_RC003_ONLY
        if let screenshotDirectory = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_DIR"
        ] {
            do {
                try OnboardingScreenshotRenderer.renderAll(
                    to: URL(fileURLWithPath: screenshotDirectory, isDirectory: true),
                    appearanceName: ProcessInfo.processInfo.environment[
                        "REMOTE_MIC_ONBOARDING_SCREENSHOT_APPEARANCE"
                    ]
                )
            } catch {
                fputs("Onboarding screenshot rendering failed: \(error)\n", stderr)
                exit(EXIT_FAILURE)
            }
            return
        }
        #endif
        let bundleIdentifier = Bundle.main.bundleIdentifier
            ?? ApplicationInstanceGuard.fallbackBundleIdentifier
        // runningApplications includes this process; expose the other-instance count
        // explicitly so a normal existing_instances=1 is not mistaken for a duplicate.
        let runningInstances = NSRunningApplication.runningApplications(
            withBundleIdentifier: bundleIdentifier
        ).count
        let otherInstances = max(0, runningInstances - 1)
        AppLogger.shared.write(
            "APP INSTANCE phase=launch bundle_id=\(bundleIdentifier) " +
                "pid=\(ProcessInfo.processInfo.processIdentifier) " +
                "existing_instances=\(runningInstances) other_instances=\(otherInstances)"
        )
        var instanceLock: ApplicationInstanceLock?
        if let lockURL = ApplicationInstanceGuard.defaultLockURL() {
            switch ApplicationInstanceLock.acquire(at: lockURL) {
            case let .acquired(lock):
                instanceLock = lock
                HardwareMappingWriteAuthorization.authorize()
            case .alreadyLocked:
                AppLogger.shared.write(
                    "APP INSTANCE phase=blocked result=existing_instance reason=lock_held"
                )
                ApplicationInstanceGuard.existingApplication(
                    bundleIdentifier: bundleIdentifier
                )?.activate(options: [.activateAllWindows])
                return
            case let .failed(reason):
                AppLogger.shared.write(
                    "APP INSTANCE phase=warning result=lock_unavailable reason=\(reason)"
                )
                fputs("Single-instance lock unavailable: \(reason)\n", stderr)
                // The lock failed for a reason other than another live instance.
                // Keep the established single-process behavior instead of
                // silently disabling voice-key mapping.
                HardwareMappingWriteAuthorization.authorize()
            }
        } else {
            AppLogger.shared.write(
                "APP INSTANCE phase=warning result=lock_unavailable reason=application_support_missing"
            )
            fputs("Single-instance lock unavailable: application_support_missing\n", stderr)
            HardwareMappingWriteAuthorization.authorize()
        }

        if let existingApplication = ApplicationInstanceGuard.existingApplication(
            bundleIdentifier: bundleIdentifier,
            requiresFinishedLaunch: true
        ) {
            AppLogger.shared.write(
                "APP INSTANCE phase=blocked result=existing_instance reason=finished_launch"
            )
            existingApplication.activate(options: [.activateAllWindows])
            return
        }

        let application = NSApplication.shared
        let delegate = RemoteMicAppDelegate()
        application.delegate = delegate
        delegate.updateDockActivationPolicy(source: "launch")
        withExtendedLifetime(instanceLock) {
            withExtendedLifetime(delegate) {
                application.run()
            }
        }
    }
}

@MainActor
private final class RemoteMicAppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation,
    NSWindowDelegate
{
    /// 设置窗口的默认尺寸与最小尺寸（整窗，含标题栏）。
    ///
    /// 数值取自用户确认的按键页截图（实测整窗 1067×760）。默认值和最小值都绑这一个常量，
    /// 避免两处各写一遍后再次漂移。
    ///
    /// 760 必须等于 `SettingsView.minimumContentSize` 的高度 732 加标题栏 28：内容下限比
    /// 整窗下限高时，SwiftUI 会在首次布局后把窗口压回内容下限，常量就只剩记录作用。
    private static let settingsWindowFrameSize = NSSize(width: 1067, height: 760)

    private let model = BridgeAppModel()
    private lazy var appIconController = AppIconController()
    private let updateInformation = UpdateInformationStore()
    private let hardwareAnnouncements = HardwareAnnouncementStore()
    private lazy var localization = LocalizationStore(settings: model.settings)
    private var statusItem: NSStatusItem?
    private var statusItemPresentation: StatusItemPresentation = .disconnected
    private var appliedStatusItemPresentation: StatusItemPresentation?
    private var statusItemOperationID: UInt = 0
    private var statusItemWarningBlinkTimer: Timer?
    private var statusItemWarningBlinkVisible = true
    private var entryPointOperationID: UInt = 0
    private var statusMenu: NSMenu?
    private var statusMenuOperationID: UInt = 0
    private var activeStatusMenuOperation: (id: UInt, startedAt: TimeInterval, menu: NSMenu)?
    private var settingsWindowController: NSWindowController?
    private var isSettingsWindowOpen = false
    private var subscriptions = Set<AnyCancellable>()
    private var terminationSignalSources: [DispatchSourceSignal] = []
    private var applicationShortcutMonitor: Any?
    private var workspaceAudioLifecycleObservers: [NSObjectProtocol] = []
    #if !SAYALL_RC003_ONLY
    private var updateFeedSelection = UpdateFeedSelection(
        stableFeedURLString: Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String
    )
    private var updateCheckTask: Task<Void, Never>?
    private var updateChecks = UpdateCheckCoordinator()
    #endif

    private let buttonProfileImportRequests = ButtonProfileImportRequestStore()
    private let searchFocusCoordinator = SearchFocusCoordinator()
    /// 「编辑 > 查找…」当前实例。`configureApplicationMenu()` 在语言切换后会重建菜单，
    /// 因此这里必须保存最新引用，供 `validateMenuItem` 判断。
    private var findMenuItem: NSMenuItem?
    private let settingsNavigation = SettingsNavigationStore()
    private let actionFeedbackWindow = ActionFeedbackWindowCoordinator()
    /// 「前往」菜单。`configureApplicationMenu()` 在语言切换后会重建菜单，
    /// 因此保存最新引用，供 `menuNeedsUpdate` 识别。
    private var goMenu: NSMenu?
    #if !SAYALL_RC003_ONLY
    private var resolvedUpdateFeedURLString: String?
    private var updaterStarted = false
    private lazy var updaterController = SPUStandardUpdaterController(
        startingUpdater: false,
        updaterDelegate: self,
        userDriverDelegate: self
    )
    #endif

    private let connectionItem = NSMenuItem()
    private let reconnectItem = NSMenuItem()
    private let privacyItem = NSMenuItem()
    private let profilesItem = NSMenuItem()
    private let audioItem = NSMenuItem()
    private let hidItem = NSMenuItem()
    private let macMicrophoneItem = NSMenuItem()

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppLogger.shared.write(
            "APP BUILD diagnostic_schema=3 phase=completed result=metadata_observed " +
                FirstUseDiagnosticSnapshot.buildIdentityFields(Bundle.main.infoDictionary ?? [:])
        )
        if let environmentEvent = AppEnvironmentSnapshot.current(
            settings: model.settings
        ).publicEvent {
            AppLogger.shared.record(environmentEvent)
        }
        let accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
        let inputMonitoringGranted = HIDRemoteMonitor.isInputMonitoringGranted
        FnKeyDiagnostics.logSnapshot(
            source: "launch",
            voiceKeyMode: model.settings.voiceKeyMode.rawValue,
            voiceFnTap: model.settings.voiceFnTapModeEnabled,
            voiceTool: model.settings.onboardingVoiceTool.rawValue,
            accessibilityGranted: accessibilityGranted
        )
        let currentBuild = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let completedUpdate = model.settings.recordLaunchAndDetectCompletedUpdate(
            currentBuild: currentBuild,
            sparkleHadLaunchedBefore: UserDefaults.standard.bool(forKey: "SUHasLaunchedBefore")
        )
        observeAppIconPreference()
        if RC003ConnectionPolicy.isRestrictedBuild {
            if !model.settings.isOnboardingComplete { model.settings.completeOnboarding() }
        }
        #if !SAYALL_RC003_ONLY
        observeUpdatePreferences()
        configureUpdater()
        #endif
        installTerminationSignalHandlers()
        configureApplicationMenu()
        configureActionFeedback()
        installApplicationKeyboardShortcuts()
        applyStatusBarIconVisibility(
            model.settings.showStatusBarIcon,
            source: "launch"
        )
        observeModel()
        observeLocalization()
        observePhoneRemoteButtonTitles()
        installWorkspaceAudioLifecycleObservers()
        model.privateFeature.refreshAccessIfNeeded()
        model.macroFeature.refreshAccessIfNeeded()
        if OnboardingLaunchPolicy.shouldStartRuntime(
            isComplete: model.settings.isOnboardingComplete,
            step: model.settings.onboardingStep
        ) {
            model.startIfNeeded()
        }
        if completedUpdate {
            model.recoverSiriRemoteAfterCompletedUpdate()
        }
        if model.settings.isOnboardingComplete,
           BridgeAppModel.shouldRecoverHIDAfterCompletedUpdate(
            completedUpdate: completedUpdate,
            customMappingEnabled: model.settings.customMappingEnabled
        ) {
            model.recoverHIDAfterCompletedUpdate()
        }
        let shouldOpenPermissionRepair = CompletedUpdatePermissionRepairPolicy.shouldOpenPermissions(
            isOnboardingComplete: model.settings.isOnboardingComplete,
            completedUpdate: completedUpdate,
            bluetoothGranted: CBManager.authorization == .allowedAlways,
            inputMonitoringGranted: inputMonitoringGranted,
            accessibilityGranted: accessibilityGranted
        )
        if shouldOpenPermissionRepair {
            AppLogger.shared.write(
                "UPDATE PERMISSION_REPAIR bluetooth=\(CBManager.authorization == .allowedAlways) " +
                    "input=\(inputMonitoringGranted) " +
                    "accessibility=\(accessibilityGranted)"
            )
        }
        refreshMenuStatus()

        let baseLaunchDecision = OnboardingLaunchPolicy.shouldShowMainWindow(
            isComplete: model.settings.isOnboardingComplete,
            completedUpdate: completedUpdate,
            openMainWindowAtLaunch: model.settings.openMainWindowAtLaunch
        )
        let shouldShowMainWindow = AppEntryPointVisibilityPolicy.shouldShowMainWindow(
            baseLaunchDecision: baseLaunchDecision,
            showDockIcon: model.settings.showDockIcon,
            showStatusBarIcon: model.settings.showStatusBarIcon
        )
        if shouldShowMainWindow {
            if !baseLaunchDecision {
                AppLogger.shared.write(
                    "UI ENTRY_POINT phase=decision result=required source=launch_recovery " +
                        "show_dock=false show_status_bar=false decision=open_settings"
                )
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if shouldOpenPermissionRepair {
                    self.showSettingsWindow(initialSection: .about)
                } else {
                    self.showSettingsWindow()
                }
                // 升级后不再弹「已成功更新到版本」确认框：完成更新的人已经知道版本变了，
                // 弹窗只是挡住刚打开的窗口。主窗口与权限修复照旧自动呈现。
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        let accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
        FnKeyDiagnostics.logSnapshot(
            source: "terminate_begin",
            voiceKeyMode: model.settings.voiceKeyMode.rawValue,
            voiceFnTap: model.settings.voiceFnTapModeEnabled,
            voiceTool: model.settings.onboardingVoiceTool.rawValue,
            accessibilityGranted: accessibilityGranted
        )
        model.privateFeature.hideHUDImmediately()
        model.stop()
        actionFeedbackWindow.stop()
        FnKeyDiagnostics.logSnapshot(
            source: "terminate_end",
            voiceKeyMode: model.settings.voiceKeyMode.rawValue,
            voiceFnTap: model.settings.voiceFnTapModeEnabled,
            voiceTool: model.settings.onboardingVoiceTool.rawValue,
            accessibilityGranted: accessibilityGranted
        )
        model.settings.discardOnboardingVoiceTrial()
        #if !SAYALL_RC003_ONLY
        updateCheckTask?.cancel()
        #endif
        terminationSignalSources.forEach { $0.cancel() }
        terminationSignalSources.removeAll()
        if let applicationShortcutMonitor {
            NSEvent.removeMonitor(applicationShortcutMonitor)
            self.applicationShortcutMonitor = nil
        }
        let workspaceNotificationCenter = NSWorkspace.shared.notificationCenter
        workspaceAudioLifecycleObservers.forEach(workspaceNotificationCenter.removeObserver)
        workspaceAudioLifecycleObservers.removeAll()
        AppLogger.shared.write("SYSTEM AUDIO observers_stopped")
        AppLogger.shared.flush()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        model.refreshRemoteDiscovery()
        model.refreshRemoteDeviceNames(reason: .foreground)
        model.privateFeature.refreshAccessIfNeeded()
        model.macroFeature.refreshAccessIfNeeded()
        model.refreshHIDAfterPermissionChange()
    }

    func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        showSettingsWindow()
        AppLogger.shared.write(
            "UI ENTRY_POINT phase=completed result=passed source=application_reopen " +
                "show_dock=\(model.settings.showDockIcon) " +
                "show_status_bar=\(model.settings.showStatusBarIcon) " +
                "decision=open_settings"
        )
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let buttonProfileURL = urls.first(where: {
            $0.isFileURL && ConfigurationFileDropPolicy.backupExtensions.contains($0.pathExtension.lowercased())
        }) {
            let request = buttonProfileImportRequests.enqueue(url: buttonProfileURL)
            AppLogger.shared.write(
                "BUTTON_PROFILE_IMPORT phase=requested result=accepted " +
                    "source=\(request.source) operation_id=button_profile_import_\(request.operationID)"
            )
            showSettingsWindow()
        }

        guard !RC003ConnectionPolicy.isRestrictedBuild,
              let request = urls.lazy.compactMap(SayAllDeepLinkRequest.parse).first else {
            return
        }
        AppLogger.shared.write(
            "DEEPLINK SAYALL source=\(request.source ?? "unknown") " +
                "status=\(request.status?.rawValue ?? "none") " +
                "reason=\(request.reason ?? "none")"
        )
        NotificationCenter.default.post(
            name: .sayAllDeepLinkReceived,
            object: request
        )
        showSettingsWindow()
        NSApp.activate(ignoringOtherApps: true)
    }

    private func installTerminationSignalHandlers() {
        for signalNumber in [SIGTERM, SIGINT] {
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(
                signal: signalNumber,
                queue: .main
            )
            source.setEventHandler {
                NSApp.terminate(nil)
            }
            source.resume()
            terminationSignalSources.append(source)
        }
    }

    private func installWorkspaceAudioLifecycleObservers() {
        let notificationCenter = NSWorkspace.shared.notificationCenter
        let events: [(Notification.Name, SystemAudioLifecycleEvent)] = [
            (NSWorkspace.screensDidSleepNotification, .screenDidSleep),
            (NSWorkspace.screensDidWakeNotification, .screenDidWake),
            (NSWorkspace.sessionDidResignActiveNotification, .sessionDidResignActive),
            (NSWorkspace.sessionDidBecomeActiveNotification, .sessionDidBecomeActive),
            (NSWorkspace.willSleepNotification, .systemWillSleep),
            (NSWorkspace.didWakeNotification, .systemDidWake),
        ]
        workspaceAudioLifecycleObservers = events.map { name, event in
            notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { [weak self] in
                    guard let self else { return }
                    self.model.handleSystemAudioLifecycle(event)
                    if event == .systemDidWake {
                        self.model.privateFeature.refreshAccessIfNeeded()
                        self.model.macroFeature.refreshAccessIfNeeded()
                    }
                }
            }
        }
        AppLogger.shared.write(
            "SYSTEM AUDIO observers_started events=\(events.map { $0.1.rawValue }.joined(separator: ","))"
        )
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if let findMenuItem, menuItem === findMenuItem {
            // 纯状态查询：打开「编辑」菜单本身不得产生聚焦副作用。
            return searchFocusCoordinator.hasRegisteredSearchField
        }
        return menuItem !== macMicrophoneItem || model.macMicrophoneState != .stopping
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        privacyItem.title = localization.text(model.settings.privacyActive ? "echo.privacy.on" : "echo.privacy.title")
        if menu === statusMenu {
            refreshMenuStatus()
            updateProfilesMenu()
            StatusMenuBatterySection.update(
                in: menu, before: reconnectItem, profiles: model.settings.remoteDeviceProfiles,
                connectedIDs: model.connectedRemoteProfileIDs, levels: model.remoteBatteryLevels,
                powerStates: model.remotePowerStates, localization: localization
            )
            return
        }
        guard let goMenu, menu === goMenu else { return }
        menu.removeAllItems()
        for section in settingsNavigation.visibleSections {
            let shortcut = SettingsPageBehavior.sidebarShortcutOrder.firstIndex(of: section)
            let item = NSMenuItem(
                title: settingsSectionTitle(section),
                action: #selector(selectSettingsSection(_:)),
                keyEquivalent: ""
            )
            item.representedObject = section.rawValue
            if let shortcut, let key = SettingsPageBehavior.shortcutKey(for: shortcut) {
                item.keyEquivalent = key
                item.keyEquivalentModifierMask = .command
            }
            item.target = self
            menu.addItem(item)
        }
    }

    /// 私有页签的标题由私有组件提供（`SettingsSection.titleKey` 对它们返回空串），
    /// 这里现算，避免语言切换后菜单里出现空白标题。
    private func settingsSectionTitle(_ section: SettingsSection) -> String {
        switch section {
        case .macros: return model.macroFeature.sectionTitle
        case .buttonProfiles: return model.macroFeature.buttonProfilesSectionTitle
        case .membership: return model.membershipFeature.sectionTitle
        case .privateFeature: return model.privateFeature.sectionTitle
        default: return localization.text(section.titleKey)
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === statusMenu else { return }
        finishStatusMenuOperation(result: "cancelled", reason: "menu_replaced")
        statusMenuOperationID &+= 1
        let operationID = statusMenuOperationID
        let source: String
        switch NSApp.currentEvent?.type {
        case .leftMouseDown, .leftMouseUp: source = "left_click"
        case .rightMouseDown, .rightMouseUp: source = "right_click"
        case .keyDown, .keyUp: source = "keyboard"
        default: source = "other"
        }
        activeStatusMenuOperation = (operationID, ProcessInfo.processInfo.systemUptime, menu)
        AppLogger.shared.write(
            "UI STATUS_MENU operation_id=\(operationID) phase=requested source=\(source)"
        )
        refreshMenuStatus()
        AppLogger.shared.write(
            "UI STATUS_MENU operation_id=\(operationID) phase=started result=opening"
        )
    }

    func menuDidClose(_ menu: NSMenu) {
        guard let operation = activeStatusMenuOperation, menu === operation.menu else { return }
        finishStatusMenuOperation(result: "closed", reason: "menu_did_close")
    }

    @discardableResult
    private func configureStatusItem() -> Bool {
        guard statusItem == nil else {
            rebuildStatusMenu()
            refreshStatusItemPresentation()
            return false
        }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        statusItem = item
        appliedStatusItemPresentation = nil
        statusItemPresentation = .resolve(
            physicalConnected: model.isConnected,
            phoneConnected: model.isPhoneRemoteConnected,
            watchConnected: model.isWatchRemoteConnected,
            webState: model.webRemoteState,
            isStreaming: model.isStreaming,
            voiceWarningLevel: model.voiceSessionWarningLevel
        )
        refreshStatusItemPresentation()
        rebuildStatusMenu()
        return true
    }

    @discardableResult
    private func removeStatusItem() -> Bool {
        guard let statusItem else { return false }
        finishStatusMenuOperation(result: "cancelled", reason: "status_item_hidden")
        stopStatusItemWarningBlinking()
        statusMenu?.removeItem(privacyItem)
        statusMenu?.removeItem(profilesItem)
        statusMenu?.removeItem(reconnectItem)
        statusMenu?.removeItem(connectionItem)
        statusMenu?.removeItem(audioItem)
        statusMenu?.removeItem(hidItem)
        statusMenu?.removeItem(macMicrophoneItem)
        stopIconUpdates()
        NSStatusBar.system.removeStatusItem(statusItem)
        self.statusItem = nil
        statusMenu = nil
        appliedStatusItemPresentation = nil
        return true
    }

    private func applyStatusBarIconVisibility(_ isVisible: Bool, source: String) {
        entryPointOperationID &+= 1
        let operationID = entryPointOperationID
        AppLogger.shared.write(
            "UI ENTRY_POINT operation_id=\(operationID) phase=requested source=\(source) " +
                "show_dock=\(model.settings.showDockIcon) show_status_bar=\(isVisible)"
        )
        let changed = isVisible ? configureStatusItem() : removeStatusItem()
        AppLogger.shared.write(
            "UI ENTRY_POINT operation_id=\(operationID) phase=completed result=passed " +
                "source=\(source) show_dock=\(model.settings.showDockIcon) show_status_bar=\(isVisible) " +
                "change=\(changed ? (isVisible ? "created" : "removed") : "none")"
        )
    }

    private func rebuildStatusMenu() {
        statusMenu?.removeItem(profilesItem)
        statusMenu?.removeItem(reconnectItem)
        statusMenu?.removeItem(connectionItem)
        statusMenu?.removeItem(audioItem)
        statusMenu?.removeItem(hidItem)
        statusMenu?.removeItem(macMicrophoneItem)

        let menu = NSMenu()
        menu.delegate = self
        func add(_ item: NSMenuItem, _ icon: String, _ action: Selector) {
            item.target = self
            item.action = action
            item.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            menu.addItem(item)
        }
        add(connectionItem, "appletvremote.gen3", #selector(openConnection))
        add(reconnectItem, "arrow.clockwise", #selector(reconnect))
        add(hidItem, "lock.open", #selector(repairMapping))
        add(audioItem, "speaker.badge.exclamationmark", #selector(openConnection))
        menu.addItem(.separator())
        add(macMicrophoneItem, "mic", #selector(toggleMacMicrophone))
        func command(_ key: String, _ icon: String, _ action: Selector) {
            let item = menuItem(key, action: action)
            item.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            menu.addItem(item)
        }
        privacyItem.title = localization.text("echo.privacy.title")
        privacyItem.image = NSImage(systemSymbolName: "hand.raised", accessibilityDescription: nil)
        let privacy = NSMenu()
        for (key, minutes) in [("echo.privacy.short",15), ("echo.privacy.hour",60), ("echo.privacy.always",-1), ("echo.privacy.off",0)] {
            let name = localization.text(key)
            let item = NSMenuItem(title: name, action: #selector(changePrivacy(_:)), keyEquivalent: "")
            item.target = self
            item.tag = minutes
            privacy.addItem(item)
        }
        privacyItem.submenu = privacy
        menu.addItem(privacyItem)
        command("menu.edit_keys", "keyboard", #selector(editKeys))
        profilesItem.title = localization.text("local_features.profiles")
        profilesItem.image = NSImage(systemSymbolName: "square.stack", accessibilityDescription: nil)
        menu.addItem(profilesItem)
        command("common_phrases.title", "text.bubble", #selector(editPhrases))
        menu.addItem(.separator())
        if RC003ConnectionPolicy.isRestrictedBuild {
            command("voice.icon.jump", "menubar.rectangle", #selector(openVoiceIcon))
        }
        command("menu.open_settings", "macwindow", #selector(showSettingsFromStatusMenu))
        let more = NSMenuItem(title: localization.text("menu.more"), action: nil, keyEquivalent: "")
        more.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: nil)
        let tools = NSMenu()
        tools.addItem(menuItem("menu.show_logs", action: #selector(showLog)))
        tools.addItem(languageMenuItem())
        tools.addItem(menuItem("menu.about", action: #selector(showAbout)))
        more.submenu = tools
        menu.addItem(more)
        menu.addItem(.separator())
        command("common.action.quit", "power", #selector(quit))
        statusMenu = menu
        statusItem?.menu = menu
        refreshMenuStatus()
    }

    private func configureApplicationMenu() {
        let mainMenu = NSMenu()

        let applicationMenuItem = NSMenuItem()
        let applicationMenu = NSMenu(title: localization.text("app.name"))
        applicationMenu.addItem(menuItem("menu.about", action: #selector(showAbout)))
        applicationMenu.addItem(.separator())
        applicationMenu.addItem(responderMenuItem(
            "common.action.hide",
            action: "hide:",
            keyEquivalent: "h"
        ))
        applicationMenu.addItem(responderMenuItem(
            "common.action.hide_others",
            action: "hideOtherApplications:",
            keyEquivalent: "h",
            modifierMask: [.command, .option]
        ))
        applicationMenu.addItem(responderMenuItem(
            "common.action.show_all",
            action: "unhideAllApplications:",
            keyEquivalent: ""
        ))
        applicationMenu.addItem(.separator())
        let quitItem = NSMenuItem(
            title: localization.text("common.action.quit"),
            action: #selector(quit),
            keyEquivalent: "q"
        )
        quitItem.keyEquivalentModifierMask = .command
        quitItem.target = self
        applicationMenu.addItem(quitItem)
        applicationMenuItem.submenu = applicationMenu
        mainMenu.addItem(applicationMenuItem)

        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: localization.text("menu.file"))
        let closeItem = NSMenuItem(
            title: localization.text("common.action.close"),
            action: #selector(closeKeyWindow),
            keyEquivalent: "w"
        )
        closeItem.keyEquivalentModifierMask = .command
        closeItem.target = self
        fileMenu.addItem(menuItem("menu.open_log_folder", action: #selector(showLog)))
        fileMenu.addItem(.separator())
        fileMenu.addItem(closeItem)
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: localization.text("menu.edit"))
        editMenu.addItem(responderMenuItem("common.action.undo", action: "undo:", keyEquivalent: "z"))
        editMenu.addItem(responderMenuItem("common.action.redo", action: "redo:", keyEquivalent: "Z"))
        editMenu.addItem(.separator())
        editMenu.addItem(responderMenuItem("common.action.cut", action: "cut:", keyEquivalent: "x"))
        editMenu.addItem(responderMenuItem("common.action.copy", action: "copy:", keyEquivalent: "c"))
        editMenu.addItem(responderMenuItem("common.action.paste", action: "paste:", keyEquivalent: "v"))
        editMenu.addItem(.separator())
        editMenu.addItem(responderMenuItem("common.action.select_all", action: "selectAll:", keyEquivalent: "a"))
        editMenu.addItem(.separator())
        let findItem = NSMenuItem(
            title: localization.text("common.action.find"),
            action: #selector(focusVisibleSearchField),
            keyEquivalent: "f"
        )
        findItem.keyEquivalentModifierMask = [.command]
        // 不能用 responderMenuItem：它会把 target 置 nil，让 AppKit 把动作路由到
        // 当前聚焦的文本框；而 ⌘F 需要由宿主统一决定聚焦哪个搜索框。
        findItem.target = self
        editMenu.addItem(findItem)
        findMenuItem = findItem
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let goMenuItem = NSMenuItem()
        let goMenu = NSMenu(title: localization.text("menu.go"))
        // 页签可见性随会员开通、私有功能启停与 supplemental 动态页变化，
        // 因此每次打开菜单时按当前可见页签重建，避免标题或快捷键标签陈旧。
        goMenu.delegate = self
        goMenuItem.submenu = goMenu
        self.goMenu = goMenu
        mainMenu.addItem(goMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: localization.text("menu.window"))
        windowMenu.addItem(responderMenuItem(
            "common.action.minimize",
            action: "performMiniaturize:",
            keyEquivalent: "m"
        ))
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    private func responderMenuItem(
        _ titleKey: String,
        action: String,
        keyEquivalent: String,
        modifierMask: NSEvent.ModifierFlags = [.command]
    ) -> NSMenuItem {
        let item = NSMenuItem(
            title: localization.text(titleKey),
            action: Selector(action),
            keyEquivalent: keyEquivalent
        )
        item.keyEquivalentModifierMask = modifierMask
        // A nil target lets AppKit route the standard editing action to the focused text field.
        item.target = nil
        return item
    }

    private func installApplicationKeyboardShortcuts() {
        applicationShortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
            [weak self] event in
            let relevantModifiers = event.modifierFlags.intersection([
                .command, .control, .option, .shift,
            ])
            guard relevantModifiers == .command else { return event }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "q":
                self?.quit()
                return nil
            case "w":
                self?.closeKeyWindow()
                return nil
            case "f":
                // 与既有 ⌘Q / ⌘W 同一范式：本地监听先于菜单 keyEquivalent 派发，
                // 返回 nil 后按键路径由此统一处理，菜单项保留 ⌘F 用于显示与鼠标点击。
                // 无条件吞掉也保证没有可用搜索框时静默（灰掉的菜单项不会再引发
                // AppKit 对未处理 ⌘F 的提示音）；是否聚焦由内部 guard 决定。
                self?.performSearchFocus()
                return nil
            case "1", "2", "3", "4", "5", "6", "7", "8", "9", "0":
                // 与 ⌘Q / ⌘W 同一范式：本地监听先于菜单 keyEquivalent 派发，
                // 返回 nil 后按键路径由此统一处理，菜单项保留 ⌘N 用于显示与鼠标点击。
                guard self?.requestSettingsSection(from: event) == true else { return event }
                return nil
            default:
                return event
            }
        }
    }

    @objc private func focusVisibleSearchField() {
        performSearchFocus()
    }

    /// 菜单项与本地监听共用同一条路径，重复调用幂等。
    /// 没有可用搜索框时既不广播也不吞掉已有焦点。
    private func performSearchFocus() {
        // 「常用语浮窗」等独立窗口也复用带搜索框的页面；只有设置窗口是 key window
        // 时才聚焦，避免把浮窗里的搜索框抢过来。
        guard settingsWindowController?.window?.isKeyWindow == true,
              searchFocusCoordinator.hasRegisteredSearchField
        else { return }
        searchFocusCoordinator.requestFocus()
    }

    private func requestSettingsSection(from event: NSEvent) -> Bool {
        let slots = SettingsPageBehavior.sidebarShortcutOrder
        guard let digit = event.charactersIgnoringModifiers?.first,
              let index = SettingsPageBehavior.shortcutIndex(forDigit: String(digit)),
              let section = slots[index - 1] else { return false }
        requestSettingsSection(rawValue: section.rawValue)
        return true
    }

    @objc private func selectSettingsSection(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        requestSettingsSection(rawValue: raw)
    }

    private func requestSettingsSection(rawValue: String) {
        let section = SettingsSection(rawValue: rawValue)
        // 不可见的目标不生效，也不跳到别的页签；「前往」菜单本身就只列可见页签。
        guard settingsNavigation.visibleSections.contains(section) else { return }
        settingsNavigation.request(section: section)
    }

    private func menuItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: localization.text(title), action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func languageMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: localization.text("menu.language"), action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for language in AppLanguage.allCases {
            let title: String
            switch language {
            case .system:
                title = localization.text("language.system")
            case .simplifiedChinese, .english:
                title = language.nativeDisplayName
            }
            let languageItem = NSMenuItem(title: title, action: #selector(selectLanguage(_:)), keyEquivalent: "")
            languageItem.target = self
            languageItem.representedObject = language.rawValue
            languageItem.state = language == localization.language ? .on : .off
            submenu.addItem(languageItem)
        }
        item.submenu = submenu
        return item
    }

    private func openPage(_ page: SettingsSection) {
        let existing = settingsWindowController != nil
        showSettingsWindow(initialSection: page)
        if existing { settingsNavigation.request(section: page) }
    }

    @objc private func repairBluetooth() { model.openBluetoothPrivacySettings() }
    @objc private func openConnection() { openPage(.connection) }
    @objc private func openVoiceIcon() {
        settingsNavigation.focusVoiceIcon = true
        openPage(.about)
    }

    @objc private func editKeys() { openPage(.mapping) }
    @objc private func changePrivacy(_ item: NSMenuItem) { model.setPrivacy(minutes: item.tag) }
    @objc private func editPhrases() { openPage(.commonPhrases) }
    @objc private func manageProfiles() { openPage(.buttonProfiles) }

    private func updateProfilesMenu() {
        profilesItem.isHidden = model.localButtonProfiles == nil
        guard let library = model.localButtonProfiles else { return }
        let device = model.settings.selectedRemoteProfileID
        let schemes = library.schemes(for: device)
        profilesItem.target = self
        profilesItem.submenu = nil
        profilesItem.action = schemes.isEmpty ? #selector(manageProfiles) : nil
        guard !schemes.isEmpty else { return }
        let submenu = NSMenu()
        let selection = library.manualSelection(for: device)
        let status = NSMenuItem(title: library.status(model.settings, localization), action: nil, keyEquivalent: "")
        status.isEnabled = false
        submenu.addItem(status)
        submenu.addItem(.separator())
        func option(_ id: UUID?, _ name: String) {
            let item = NSMenuItem(title: name, action: #selector(selectProfile(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = ProfileChoice(device: device, scheme: id)
            item.state = model.settings.customMappingEnabled && library.previewID(for: device) == id ? .on : .off
            if id == selection { item.title += " · " + localization.text("rc.manual") }
            submenu.addItem(item)
        }
        option(nil, localization.text("local_features.base_profile"))
        for scheme in schemes { option(scheme.id, scheme.name) }
        submenu.addItem(.separator())
        let auto = menuItem("local_features.auto_switch", action: #selector(toggleAutoSwitch))
        auto.state = library.autoSwitch ? .on : .off
        submenu.addItem(auto)
        submenu.addItem(.separator())
        submenu.addItem(menuItem("menu.manage_profiles", action: #selector(manageProfiles)))
        profilesItem.submenu = submenu
    }

    private struct ProfileChoice {
        let device: UUID?
        let scheme: UUID?
    }

    @objc private func selectProfile(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? ProfileChoice,
              choice.device == model.settings.selectedRemoteProfileID else { return }
        model.localButtonProfiles?.select(choice.scheme, for: choice.device)
    }

    @objc private func toggleAutoSwitch() {
        model.localButtonProfiles?.autoSwitch.toggle()
    }

    @objc private func repairMapping() {
        switch model.hidStatus.key {
        case "button_mapping.permission.input_monitoring_required": model.requestInputMonitoringPermission()
        case "button_mapping.permission.accessibility_required", "button_mapping.permission.accessibility_expired":
            model.requestAccessibilityPermission()
        default: openPage(.about)
        }
    }

    private func observeModel() {
        model.$macMicrophoneState.receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshMenuStatus() }
            .store(in: &subscriptions)
        if RC003ConnectionPolicy.isRestrictedBuild {
            Publishers.CombineLatest4(VoiceIconPreferences.shared.$options, model.$remoteBatteryLevels,
                                      model.$connectedRemoteProfileIDs, model.settings.$selectedRemoteProfileID)
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.refreshStatusItemPresentation() }
                .store(in: &subscriptions)
        }
        StatusItemPresentation.publisher(
            physicalConnected: model.$isConnected.eraseToAnyPublisher(),
            phoneConnected: model.$isPhoneRemoteConnected.eraseToAnyPublisher(),
            watchConnected: model.$isWatchRemoteConnected.eraseToAnyPublisher(),
            webState: model.$webRemoteState.eraseToAnyPublisher(),
            isStreaming: model.$isStreaming.eraseToAnyPublisher(),
            voiceWarningLevel: model.$voiceSessionWarningLevel.eraseToAnyPublisher()
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] presentation in
            // Consume the published snapshot, not properties that @Published has yet to set.
            self?.statusItemPresentation = presentation
            self?.refreshStatusItemPresentation()
        }
        .store(in: &subscriptions)

        Publishers.CombineLatest4(
            model.$connectionStatus,
            model.$audioStatus,
            model.$hidStatus,
            model.$isStreaming
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in
            self?.refreshMenuStatus()
        }
        .store(in: &subscriptions)

        model.privateFeature.$hudShouldBeVisible
        .removeDuplicates()
        .receive(on: RunLoop.main)
        .sink { [weak self] isVisible in
            self?.setPrivateFeatureHUDVisible(isVisible)
        }
        .store(in: &subscriptions)
    }

    private func setPrivateFeatureHUDVisible(_ isVisible: Bool) {
        model.privateFeature.setHUDVisible(isVisible)
    }

    private func observeLocalization() {
        localization.$locale
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.refreshStatusItemPresentation()
                self.settingsWindowController?.window?.title = self.localization.text("app.name")
                self.model.privateFeature.updateLocaleIdentifier(
                    self.localization.locale.identifier
                )
                self.model.macroFeature.updateLocaleIdentifier(
                    self.localization.locale.identifier
                )
                self.model.membershipFeature.updateLocaleIdentifier(
                    self.localization.locale.identifier
                )
                self.configureApplicationMenu()
                if self.statusItem != nil {
                    self.rebuildStatusMenu()
                }
                self.updateInformation.reloadReleaseNotes(
                    localeIdentifier: self.localization.locale.identifier
                )
            }
            .store(in: &subscriptions)
    }

    private func observePhoneRemoteButtonTitles() {
        Publishers.CombineLatest(
            Publishers.CombineLatest4(
                model.settings.$buttonBindings,
                model.settings.$buttonShortcuts,
                model.settings.$buttonApplicationProfileIDs,
                model.settings.$customApplicationProfiles
            ),
            localization.$locale
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] values, _ in
            guard let self else { return }
            self.refreshPhoneRemoteButtonTitles(
                bindings: values.0,
                shortcuts: values.1,
                applicationProfileIDs: values.2,
                customApplicationProfiles: values.3
            )
        }
        .store(in: &subscriptions)

        model.macroFeature.buttonProfileChanges
            .receive(on: RunLoop.main)
            .sink { [weak self] in
                self?.refreshPhoneRemoteButtonTitles()
            }
            .store(in: &subscriptions)
    }

    private func refreshPhoneRemoteButtonTitles(
        bindings: [RemoteButton: ButtonAction]? = nil,
        shortcuts: [RemoteButton: CustomKeyboardShortcut]? = nil,
        applicationProfileIDs: [RemoteButton: UUID]? = nil,
        customApplicationProfiles: [CustomApplicationProfile]? = nil
    ) {
        model.updatePhoneRemoteButtonTitles(
            bindings: bindings ?? model.settings.buttonBindings,
            shortcuts: shortcuts ?? model.settings.buttonShortcuts,
            applicationProfileIDs: applicationProfileIDs ?? model.settings.buttonApplicationProfileIDs,
            customApplicationProfiles: customApplicationProfiles ?? model.settings.customApplicationProfiles,
            localization: localization
        )
    }

    #if !SAYALL_RC003_ONLY
    private func observeUpdatePreferences() {
        model.settings.$checksForPreReleaseUpdates
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] isEnabled in
                guard let self else { return }
                updateChecks.invalidate(cancelPreparation: updateCheckTask != nil)
                updateCheckTask?.cancel()
                updateCheckTask = nil
                resolvedUpdateFeedURLString = nil
                updateInformation.reset()
                let policy = UpdateCheckPolicy(checksForPreReleaseUpdates: isEnabled)
                if updaterStarted {
                    updaterController.updater.automaticallyChecksForUpdates =
                        policy.allowsBackgroundUpdatePrompts
                }
                if policy.startsUpdaterAutomatically {
                    startUpdaterIfNeeded()
                    updaterController.updater.resetUpdateCycleAfterShortDelay()
                    refreshUpdateInformation()
                }
            }
            .store(in: &subscriptions)
    }
    #endif

    private func observeAppIconPreference() {
        model.settings.$appIconIdentifier
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] identifier in
                self?.applyAppIcon(identifier, source: "preference")
            }
            .store(in: &subscriptions)
    }

    private func applyAppIcon(_ identifier: AppIconIdentifier, source: String) {
        // Let macOS choose the appearance of the compiled Icon Composer asset.
        guard !RC003ConnectionPolicy.isRestrictedBuild else { return }
        appIconController.apply(identifier, source: source)
    }

    private func reapplyCurrentAppIcon(source: String) {
        applyAppIcon(model.settings.appIconIdentifier, source: source)
    }

    #if !SAYALL_RC003_ONLY
    private func configureUpdater() {
        let checksForPreReleaseUpdates = model.settings.checksForPreReleaseUpdates
        guard checksForPreReleaseUpdates else {
            startUpdaterIfNeeded()
            return
        }
    }

    private func startUpdaterIfNeeded() {
        guard !updaterStarted else { return }
        updaterController.updater.automaticallyChecksForUpdates =
            UpdateCheckPolicy(
                checksForPreReleaseUpdates: model.settings.checksForPreReleaseUpdates
            ).allowsBackgroundUpdatePrompts
        updaterController.startUpdater()
        updaterStarted = true
    }

    func feedURLString(for updater: SPUUpdater) -> String? {
        let includePreRelease = model.settings.checksForPreReleaseUpdates
        if let testFeed = UpdateFeedResolver.testInjectedFeed(
            environment: ProcessInfo.processInfo.environment,
            assetName: updateFeedSelection.appcastAssetName,
            includePreRelease: includePreRelease
        ) {
            return testFeed.url.absoluteString
        }
        if includePreRelease, let resolvedUpdateFeedURLString {
            return resolvedUpdateFeedURLString
        }
        return updateFeedSelection.feedURLString(
            checksForPreReleaseUpdates: includePreRelease
        )
    }
    #endif

    private func refreshMenuStatus() {
        let connected = model.isConnected
        let state = model.bluetoothConnectionBlock?.key
        let blocked = state == "bluetooth.status.off" || state == "bluetooth.status.permission_denied"
        connectionItem.action = blocked ? #selector(repairBluetooth) : #selector(openConnection)
        connectionItem.title = blocked ? localization.text(state ?? model.connectionStatus.key)
            : localization.text(connected ? "menu.remote_online" : "menu.remote_offline")
        if model.isStreaming { connectionItem.title += " · " + localization.text("connection.status.voice_active") }
        connectionItem.toolTip = model.connectionStatus.text(using: localization)
        reconnectItem.isHidden = connected || blocked
        reconnectItem.title = localization.text("connection.action.reconnect")
        let repair = StatusMenuRepair.titleKey(for: model.hidStatus.key)
        hidItem.isHidden = repair == nil
        hidItem.title = repair.map { localization.text($0) } ?? ""
        audioItem.isHidden = model.audioStatus.key != "audio.output.selected_unavailable"
        audioItem.title = model.audioStatus.text(using: localization)
        macMicrophoneItem.title = model.macMicrophoneState == .stopping
            ? localization.text("audio.mac_microphone.stopping")
            : localization.text(model.macMicrophoneEnabled ? "menu.mic_stop" : "menu.mic_start")
        macMicrophoneItem.image = NSImage(
            systemSymbolName: model.macMicrophoneEnabled ? "stop.circle.fill" : "mic", accessibilityDescription: nil
        )
        if model.macMicrophoneEnabled {
            macMicrophoneItem.attributedTitle = NSAttributedString(
                string: macMicrophoneItem.title,
                attributes: [.foregroundColor: NSColor.systemRed]
            )
        } else {
            macMicrophoneItem.attributedTitle = nil
        }
        macMicrophoneItem.toolTip = model.macMicrophoneButtonTitle(using: localization)
        macMicrophoneItem.state = model.macMicrophoneEnabled ? .on : .off
        macMicrophoneItem.isEnabled = model.macMicrophoneState != .stopping
        macMicrophoneItem.isHidden = !model.macMicrophoneSelectedDeviceIsReady && !model.macMicrophoneEnabled
    }

    private var iconTicker: AnyCancellable?
    private var tickingStyle: VoiceIconStyle?
    private var peaks = [CGFloat](repeating: 0, count: 5)

    private func stopIconUpdates() {
        iconTicker = nil
        tickingStyle = nil
        peaks = Array(repeating: 0, count: 5)
    }

    private func drawVoiceIcon(_ button: NSStatusBarButton, description: String) {
        let options = VoiceIconPreferences.shared.options
        let ids = model.connectedRemoteProfileIDs
        let id = model.settings.selectedRemoteProfileID.flatMap { ids.contains($0) ? $0 : nil }
            ?? model.settings.remoteDeviceProfiles.first(where: { ids.contains($0.id) })?.id
        let level = id.flatMap { model.remoteBatteryLevels[$0] }
        let now = ProcessInfo.processInfo.systemUptime
        let seconds = max(0, Int(now - (model.voiceIconStart ?? now)))
        statusItemPresentation.apply(to: button, description: description, options: options,
                                     level: level, seconds: seconds, peaks: peaks)
        let style = statusItemPresentation.transmitting ? options.style : nil
        guard tickingStyle != style else { return }
        stopIconUpdates()
        guard let style else { return }
        tickingStyle = style
        iconTicker = Timer.publish(every: style == .wave ? 0.09 : 0.25, on: .main, in: .common)
            .autoconnect().sink { [weak self] _ in
                guard let self else { return }
                if style == .wave {
                    self.peaks.removeFirst()
                    self.peaks.append(self.model.consumeVoicePeak())
                }
                self.refreshStatusItemPresentation()
            }
    }

    private func refreshStatusItemPresentation() {
        guard let button = statusItem?.button else { return }
        let description = LocalizedMessage(
            statusItemPresentation.descriptionKey,
            arguments: [localization.text("app.name")]
        ).text(using: localization)
        if RC003ConnectionPolicy.isRestrictedBuild {
            drawVoiceIcon(button, description: description)
        } else {
            statusItemPresentation.apply(to: button, description: description)
        }
        updateStatusItemWarningBlinking(button: button)
        guard appliedStatusItemPresentation != statusItemPresentation else { return }
        statusItemOperationID &+= 1
        AppLogger.shared.write(
            "UI STATUS_ITEM operation_id=\(statusItemOperationID) phase=completed result=applied " +
                "from=\(appliedStatusItemPresentation?.rawValue ?? "none") " +
                "to=\(statusItemPresentation.rawValue) " +
                "rendering=\(button.image == nil ? "text" : "image") " +
                "tooltip=\(button.toolTip == nil ? "disabled" : "enabled")"
        )
        appliedStatusItemPresentation = statusItemPresentation
    }

    private func updateStatusItemWarningBlinking(button: NSStatusBarButton) {
        guard statusItemPresentation == .streamingWarning else {
            stopStatusItemWarningBlinking()
            button.alphaValue = 1
            return
        }
        guard statusItemWarningBlinkTimer == nil else { return }
        statusItemWarningBlinkVisible = true
        button.alphaValue = 1
        let timer = Timer(
            timeInterval: 0.55,
            target: self,
            selector: #selector(handleStatusItemWarningBlink(_:)),
            userInfo: button,
            repeats: true
        )
        statusItemWarningBlinkTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func handleStatusItemWarningBlink(_ timer: Timer) {
        guard statusItemPresentation == .streamingWarning,
              let button = timer.userInfo as? NSStatusBarButton
        else {
            stopStatusItemWarningBlinking()
            return
        }
        statusItemWarningBlinkVisible.toggle()
        button.alphaValue = statusItemWarningBlinkVisible ? 1 : 0.35
    }

    private func stopStatusItemWarningBlinking() {
        statusItemWarningBlinkTimer?.invalidate()
        statusItemWarningBlinkTimer = nil
        statusItemWarningBlinkVisible = true
    }

    private func finishStatusMenuOperation(result: String, reason: String) {
        guard let operation = activeStatusMenuOperation else { return }
        activeStatusMenuOperation = nil
        let elapsedMilliseconds = max(
            0,
            Int((ProcessInfo.processInfo.systemUptime - operation.startedAt) * 1_000)
        )
        let batteryRows = operation.menu.items.filter { $0.identifier == StatusMenuBatterySection.itemIdentifier }.count
        AppLogger.shared.write(
            "UI STATUS_MENU operation_id=\(operation.id) phase=completed " +
                "result=\(result) reason=\(reason) elapsed_ms=\(elapsedMilliseconds) battery_rows=\(batteryRows)"
        )
    }

    @objc private func toggleMacMicrophone() {
        guard model.macMicrophoneState != .stopping else { return }
        model.toggleMacMicrophone(from: .statusMenu)
    }

    @objc private func reconnect() {
        model.reconnect()
    }

    @objc private func showSettingsFromStatusMenu() {
        showSettingsWindow()
    }

    private func configureActionFeedback() {
        ActionFeedbackCenter.shared.configureStandardActions(
            openSystemSettings: {
                guard let url = URL(
                    string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
                ) else { return }
                NSWorkspace.shared.open(url)
            },
            openAutomationSettings: {
                guard let url = URL(
                    string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
                ) else { return }
                NSWorkspace.shared.open(url)
            },
            reselectAction: { [weak self] in
                self?.showSettingsWindow(initialSection: .mapping)
            }
        )
        actionFeedbackWindow.start()
        showActionFeedbackPreviewIfRequested()
    }

    private func showActionFeedbackPreviewIfRequested() {
        guard let preview = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ACTION_FEEDBACK_PREVIEW"
        ], preview == "success" || preview == "failure" else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self else { return }
            let localization = LocalizationStore(
                settings: model.settings,
                resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
            )
            let strings = ActionFeedbackStrings(localization: localization)
            let event: ActionFeedbackEvent
            if preview == "success" {
                event = ActionFeedbackEvent(
                    operationID: "preview-success",
                    actionID: "openWeChat",
                    actionName: localization.text("action.open_wechat"),
                    result: .success,
                    elapsedMilliseconds: 96
                )
            } else {
                event = ActionFeedbackEvent(
                    operationID: "preview-failure",
                    actionID: "combinationAction",
                    actionName: localization.text("action.combination_action"),
                    result: .failure(.shortcutNotDelivered),
                    elapsedMilliseconds: 128,
                    stepCount: 3
                )
            }
            ActionFeedbackCenter.shared.record(
                event,
                strings: strings,
                handlers: ActionFeedbackActionHandlers(retry: {})
            )
        }
    }

    private func showSettingsWindow(initialSection: SettingsSection? = nil) {
        if settingsWindowController == nil {
            settingsWindowController = makeSettingsWindowController(
                initialSettingsSection: initialSection
            )
        }
        guard let windowController = settingsWindowController,
              let window = windowController.window else { return }
        isSettingsWindowOpen = true
        updateDockActivationPolicy(source: "window_open")
        windowController.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeSettingsWindowController(
        initialSettingsSection: SettingsSection? = nil
    ) -> NSWindowController {
        let hostingController = NSHostingController(
            rootView: RemoteMicRootView(
                model: model,
                buttonProfileImportRequests: buttonProfileImportRequests,
                settingsNavigation: settingsNavigation,
                updateInformation: updateInformation,
                hardwareAnnouncements: hardwareAnnouncements,
                checkForUpdates: { [weak self] in self?.checkForUpdates() },
                refreshUpdateInformation: { [weak self] in
                    self?.refreshUpdateInformation()
                },
                setDockIconVisible: { [weak self] isVisible in
                    self?.setDockIconVisible(isVisible)
                },
                setStatusBarIconVisible: { [weak self] isVisible in
                    self?.setStatusBarIconVisible(isVisible)
                },
                syncEntryPointVisibility: { [weak self] in
                    self?.applyImportedEntryPointVisibility()
                },
                initialSettingsSection: initialSettingsSection
            )
            .environmentObject(localization)
        )
        // 窗口尺寸按设计稿给定的是**整窗**（含标题栏）。`NSWindow` 的初始化和
        // `setContentSize` 用的是内容区，直接传整窗数值会多出一个标题栏的高度，
        // 所以统一从目标 frame 反算内容区，默认值与最小值才能对齐同一张设计稿。
        let styleMask: NSWindow.StyleMask = [
            .titled, .closable, .miniaturizable, .resizable, .fullSizeContentView,
        ]
        let frameSize = Self.settingsWindowFrameSize
        let contentRect = NSWindow.contentRect(
            forFrameRect: NSRect(origin: .zero, size: frameSize),
            styleMask: styleMask
        )
        let window = NSWindow(
            contentRect: contentRect,
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        window.title = localization.text("app.name")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = false
        // A settings window must remain visible when the user switches to another app.
        // Closing it remains an explicit red-button or Command-W action.
        window.hidesOnDeactivate = false
        window.delegate = self
        window.contentViewController = hostingController
        window.isReleasedWhenClosed = false
        window.miniwindowImage = appIconController.catalog.image(
            for: model.settings.appIconIdentifier
        )
        window.minSize = frameSize
        window.setContentSize(contentRect.size)
        window.setFrameAutosaveName("RemoteMicSettings")
        window.center()
        return NSWindowController(window: window)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window === settingsWindowController?.window
        else { return }
        model.macroFeature.setEditorActive(false)
        isSettingsWindowOpen = false
        updateDockActivationPolicy(source: "window_close")
    }

    func windowDidMiniaturize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window === settingsWindowController?.window
        else { return }
        DispatchQueue.main.async { [weak self] in
            self?.reapplyCurrentAppIcon(source: "window_miniaturized")
        }
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window === settingsWindowController?.window
        else { return }
        DispatchQueue.main.async { [weak self] in
            self?.reapplyCurrentAppIcon(source: "window_deminiaturized")
        }
    }

    func applicationDidHide(_ notification: Notification) {
        model.macroFeature.setEditorActive(false)
    }

    @objc private func showLog() {
        model.openLogFolder()
    }

    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        let shortVersion = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? localization.text("common.value.unknown")
        let alert = NSAlert()
        alert.messageText = localization.text("app.name")
        alert.informativeText = String(
            format: localization.text("about.alert.description_with_version"),
            locale: localization.locale,
            arguments: [shortVersion]
        )
        alert.addButton(withTitle: localization.text("common.action.ok"))
        alert.runModal()
    }

    @objc private func selectLanguage(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let language = AppLanguage(rawValue: rawValue)
        else { return }
        localization.select(language)
    }

    #if !SAYALL_RC003_ONLY
    @objc private func checkForUpdates() {
        performUpdateCheck(.userInitiated)
    }

    private func refreshUpdateInformation() {
        performUpdateCheck(.information)
    }

    private func performUpdateCheck(_ purpose: UpdateCheckCoordinator.Purpose) {
        let decision = updateChecks.request(
            purpose,
            sessionInProgress: updaterStarted && updaterController.updater.sessionInProgress
        )
        guard decision == .start else {
            AppLogger.shared.write(
                "UPDATE CHECK phase=completed result=reused " +
                    "reason=\(decision == .cached ? "fresh_information" : "check_in_progress")"
            )
            return
        }
        updateCheckTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if !Task.isCancelled { updateCheckTask = nil }
            }
            updateInformation.beginChecking()
            let includePreRelease = model.settings.checksForPreReleaseUpdates
            let testFeed = UpdateFeedResolver.testInjectedFeed(
                environment: ProcessInfo.processInfo.environment,
                assetName: updateFeedSelection.appcastAssetName,
                includePreRelease: includePreRelease
            )
            resolvedUpdateFeedURLString = nil
            if includePreRelease {
                let resolution: UpdateFeedResolver.FeedResolution
                if let testFeed {
                    resolution = UpdateFeedResolver.FeedResolution(
                        stable: nil,
                        preview: testFeed
                    )
                } else if let stableURL = updateFeedSelection.validatedStableFeedURL,
                          let previewURL = updateFeedSelection.validatedPreReleaseFeedURL {
                    resolution = await UpdateFeedResolver.resolvePreviewFeed(
                        stableURL: stableURL,
                        previewURL: previewURL
                    )
                } else {
                    resolution = UpdateFeedResolver.FeedResolution(stable: nil, preview: nil)
                }
                guard !Task.isCancelled else { return }
                guard let selectedFeed = resolution.selected else {
                    finishUpdateCheck(success: false)
                    updateInformation.setUnavailable()
                    AppLogger.shared.write(
                        "UPDATE CHECK prerelease_enabled=true resolved=false " +
                            "stable_version=unknown preview_version=unknown " +
                            "selected_channel=unknown source=cloudflare_channel user_alert=false"
                    )
                    return
                }
                resolvedUpdateFeedURLString = selectedFeed.url.absoluteString
                AppLogger.shared.write(
                    "UPDATE CHECK prerelease_enabled=true resolved=true " +
                        "stable_version=\(resolution.stable?.version ?? "unknown") " +
                        "preview_version=\(resolution.preview?.version ?? "unknown") " +
                        "selected_channel=\(selectedFeed.isPreRelease ? "preview" : "stable") " +
                        "source=\(testFeed == nil ? "cloudflare_channel" : "ui_test")"
                )
            } else {
                guard updateFeedSelection.feedURLString(checksForPreReleaseUpdates: false) != nil else {
                    finishUpdateCheck(success: false)
                    updateInformation.setUnavailable()
                    AppLogger.shared.write(
                        "UPDATE CHECK prerelease_enabled=false resolved=false " +
                            "source=cloudflare_channel user_alert=false"
                    )
                    return
                }
                AppLogger.shared.write(
                    "UPDATE CHECK prerelease_enabled=false resolved=true " +
                        "selected_channel=stable source=cloudflare_channel"
                )
            }
            startUpdaterIfNeeded()
            guard !updaterController.updater.sessionInProgress else {
                let queuedUserCheck = updateChecks.finish(success: false)
                if purpose == .userInitiated || queuedUserCheck {
                    _ = updateChecks.request(.userInitiated, sessionInProgress: true)
                }
                return
            }
            switch purpose {
            case .information:
                updateInformation.beginChecking()
                updaterController.updater.checkForUpdateInformation()
            case .userInitiated:
                updaterController.checkForUpdates(nil)
            }
        }
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        updateInformation.setAvailable(
            displayVersion: item.displayVersionString,
            buildVersion: item.versionString,
            archiveURL: item.fileURL,
            fallbackDescription: item.itemDescription,
            localeIdentifier: localization.locale.identifier
        )
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        updateInformation.setUpToDate()
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        let sparkleError = error as NSError
        guard let latestItem = sparkleError.userInfo[SPULatestAppcastItemFoundKey] as? SUAppcastItem,
              let currentVersion = Bundle.main.object(
                  forInfoDictionaryKey: "CFBundleShortVersionString"
              ) as? String,
              let currentBuild = Bundle.main.object(
                  forInfoDictionaryKey: "CFBundleVersion"
              ) as? String,
              let candidateBuild = Int(latestItem.versionString),
              let installedBuild = Int(currentBuild),
              candidateBuild < installedBuild,
              UpdateVersion.isNewer(
                  latestItem.displayVersionString,
                  than: currentVersion
              )
        else {
            updateInformation.setUpToDate()
            return
        }

        updateInformation.setAvailable(
            displayVersion: latestItem.displayVersionString,
            buildVersion: latestItem.versionString,
            archiveURL: latestItem.fileURL,
            fallbackDescription: latestItem.itemDescription,
            localeIdentifier: localization.locale.identifier
        )
        AppLogger.shared.write(
            "UPDATE CHECK semantic_newer_but_sparkle_rejected " +
                "display_version=\(latestItem.displayVersionString) " +
                "candidate_build=\(latestItem.versionString) " +
                "installed_build=\(currentBuild)"
        )
    }

    func standardUserDriverShouldShowVersionHistory(for item: SUAppcastItem) -> Bool {
        false
    }

    func updater(
        _ updater: SPUUpdater,
        didFinishUpdateCycleFor updateCheck: SPUUpdateCheck,
        error: Error?
    ) {
        if error != nil, updateInformation.state == .checking {
            updateInformation.setUnavailable()
        }
        let success: Bool
        switch updateInformation.state {
        case .available, .upToDate: success = true
        case .idle, .checking, .unavailable: success = false
        }
        finishUpdateCheck(success: success)
    }

    private func finishUpdateCheck(success: Bool) {
        guard updateChecks.finish(success: success) else { return }
        Task { @MainActor [weak self] in
            // Let Sparkle finish closing its previous session before opening the requested UI.
            self?.performUpdateCheck(.userInitiated)
        }
    }
    #else
    // The RC003 build never contacts the upstream update feed.
    private func checkForUpdates() {}
    private func refreshUpdateInformation() {}
    #endif

    private func setDockIconVisible(_ isVisible: Bool) {
        model.settings.showDockIcon = isVisible
        updateDockActivationPolicy(source: "dock_toggle")
    }

    private func setStatusBarIconVisible(_ isVisible: Bool) {
        model.settings.showStatusBarIcon = isVisible
        applyStatusBarIconVisibility(isVisible, source: "status_bar_toggle")
    }

    private func applyImportedEntryPointVisibility() {
        updateDockActivationPolicy(source: "configuration_import")
        applyStatusBarIconVisibility(
            model.settings.showStatusBarIcon,
            source: "configuration_import"
        )
    }

    func updateDockActivationPolicy(source: String) {
        entryPointOperationID &+= 1
        let startedAt = ProcessInfo.processInfo.systemUptime
        let policy = SettingsWindowActivationPolicy.value(
            showDockIcon: model.settings.showDockIcon,
            isSettingsWindowOpen: isSettingsWindowOpen
        )
        let fields = "operation_id=\(entryPointOperationID) source=\(source) " +
            "show_dock=\(model.settings.showDockIcon) window_open=\(isSettingsWindowOpen) " +
            "target_policy=\(policy == .regular ? "regular" : "accessory")"
        AppLogger.shared.write("UI DOCK_POLICY phase=requested \(fields)")
        let unchanged = NSApp.activationPolicy() == policy
        let applied = unchanged || NSApp.setActivationPolicy(policy)
        if applied && !unchanged {
            reapplyCurrentAppIcon(source: "activation_policy")
        }
        let elapsedMilliseconds = Int((ProcessInfo.processInfo.systemUptime - startedAt) * 1_000)
        AppLogger.shared.write(
            "UI DOCK_POLICY phase=completed result=\(applied ? "applied" : "failed") " +
                "reason=\(applied ? "policy_active" : "appkit_rejected") " +
                "elapsed_ms=\(elapsedMilliseconds) dock_visible=unknown \(fields)"
        )
    }


    @objc private func closeKeyWindow() {
        NSApp.keyWindow?.performClose(nil)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

#if !SAYALL_RC003_ONLY
extension RemoteMicAppDelegate: SPUUpdaterDelegate, @preconcurrency SPUStandardUserDriverDelegate {}
#endif
