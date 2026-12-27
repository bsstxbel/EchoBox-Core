import Foundation
import Testing
@testable import RemoteMic

@Suite("Application localization")
struct LocalizationTests {
    @Test func navigationUsesTheLanguageSelectedInSettings() throws {
        let name = "RemoteMicTests.NavigationLanguage.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: name))
        defer { TestUserDefaults.cleanupForTesting(name) }
        let localization = LocalizationStore(settings: AppSettings(defaults: defaults),
                                             resourceBundle: RemoteMicResourceBundle.mainOrDevelopment)
        for (language, title) in [(AppLanguage.english, "Global Navigation"),
                                  (.simplifiedChinese, "全局导航")] {
            localization.select(language)
            #expect(ButtonAction.globalNavigation.displayName(using: localization) == title)
        }
    }

    @Test func localizedNoticesAndNewPhraseGroupsUseTheSameLanguage() throws {
        let suite = "RemoteMicTests.LocalizedGroup.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { TestUserDefaults.cleanupForTesting(suite) }
        defaults.set("en", forKey: "applicationLanguage")
        #expect(LocalizationStore.currentText("echo.phrases.default", defaults: defaults) == "Default")
        defaults.set("zh-Hans", forKey: "applicationLanguage")
        #expect(LocalizationStore.currentText("echo.phrases.default", defaults: defaults) == "默认")
    }

    @Test func echoTitleMatchesBothSidebarLayoutsAndExportName() throws {
        for (language, title) in [("zh-Hans", "回声"), ("en", "Echo")] {
            let copy = try strings(at: repositoryRoot.appendingPathComponent(
                "Resources/\(language).lproj/Localizable.strings"))
            for key in ["settings.section.transcripts", "local.sidebar.history", "statistics.transcripts.title"] {
                #expect(copy[key] == title)
            }
            #expect(copy["statistics.recordings.export_filename"] == "\(title)-%@.m4a")
        }
    }

    @Test func packagedLanguagesDescribeOnlyTheLocalApp() throws {
        for (language, product) in [("en", "EchoBox"), ("zh-Hans", "回声盒")] {
            let folder = repositoryRoot.appendingPathComponent("Resources/\(language).lproj")
            let copy = try strings(at: folder.appendingPathComponent("Localizable.strings"))
            let info = try strings(at: folder.appendingPathComponent("InfoPlist.strings"))
            #expect(copy["app.name"] == product)
            #expect(copy["permission.helper.product"] == product)
            #expect(info["CFBundleDisplayName"] == product)
            #expect(copy["remote.device.model.rc003"]?.contains("2 Pro") == true)
            #expect(copy["configuration.import.drop_detail"]?.contains(".echobox") == true)
            #expect(copy["voice_input.steps.microphone"]?.contains("%@") == true)
            for prefix in ["membership.", "share.", "community.", "connection.web.", "siri_remote."] {
                #expect(!copy.keys.contains { $0.hasPrefix(prefix) })
            }
            let visible = (Array(copy.values) + Array(info.values)).joined(separator: "\n").lowercased()
            for forbidden in ["sayall", "无线麦", "hd838a", "会员", "membership", "使用教程", "siri remote"] {
                #expect(!visible.contains(forbidden), Comment(rawValue: forbidden))
            }
        }
    }

    @Test func remoteCardStatusDetailsMatchTheApprovedDesign() throws {
        let chinese = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings")
        )
        let english = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/en.lproj/Localizable.strings")
        )
        #expect(chinese["remote.card.detail.connected"] == "遥控器已连接，可用功能正常。")
        #expect(chinese["remote.card.detail.checking"] == "已连接，正在检查按键和已启用的语音功能。")
        #expect(chinese["remote.card.detail.confirming"] == "已连接，正在检查可用功能。")
        #expect(chinese["remote.card.detail.buttons_failed"] == "已连接，按键无响应。")
        #expect(chinese["remote.card.detail.voice_failed"] == "已连接，语音暂不可用。")
        #expect(chinese["remote.card.detail.device_failed"] == "已连接，按键和语音均不可用。")
        #expect(chinese["remote.card.recover_voice"] == "恢复语音")
        #expect(chinese["remote.card.recover_voice.help"] == "重新尝试启动语音输出")
        #expect(english["remote.card.recover_voice"] == "Restore")
        #expect(english["remote.card.recover_voice.help"] == "Restore Voice")
        #expect(chinese["remote.card.detail.connected"]?.contains("第三方 App") == false)
        #expect(english["remote.card.detail.connected"] == "Remote connected. Available functions are working.")
        #expect(english["remote.card.detail.checking"] == "Connected. Checking buttons and enabled voice features.")
        #expect(english["remote.card.detail.confirming"] == "Connected. Checking available functions.")
        #expect(english["remote.card.detail.buttons_failed"] == "Connected. Buttons are unresponsive.")
        #expect(english["remote.card.detail.voice_failed"] == "Connected. Voice is unavailable.")
        #expect(english["remote.card.detail.device_failed"] == "Connected. Buttons and voice are unavailable.")
    }

    @Test func permissionDragHelperCopyUsesUnifiedProductNaming() throws {
        let chinese = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings")
        )
        let english = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/en.lproj/Localizable.strings")
        )

        #expect(chinese["permission.helper.product"] == "回声盒")
        #expect(english["permission.helper.product"] == "EchoBox")
        #expect(chinese["permission.helper.drag"] == "拖动图标")
        #expect(english["permission.helper.drag"] == "Drag icon")
        #expect(chinese["permission.helper.hint"] == "拖入列表，或点 + 添加")
        #expect(english["permission.helper.hint"] == "Drag into the list, or click + to add")
        #expect(chinese["permission.helper.idle"] == "拖入后自动检查")
        #expect(english["permission.helper.idle"] == "Checked after you drop it")
        #expect(chinese["permission.helper.checking"] == "已拖入，正在检查权限…")
        #expect(english["permission.helper.checking"] == "Added. Checking permission…")
        #expect(chinese["permission.helper.waiting"] == "还在等待系统授权")
        #expect(english["permission.helper.waiting"] == "Waiting for macOS permission")
        #expect(chinese["permission.helper.added"] == "已添加")
        #expect(english["permission.helper.added"] == "Added")
        #expect(chinese["permission.helper.drag_failed"] == "拖动失败，请点 + 添加")
        #expect(english["permission.helper.drag_failed"] == "Couldn't drag. Click + to add.")
        #expect(chinese["permission.helper.reopen"] == "重新打开系统设置")
        #expect(english["permission.helper.reopen"] == "Reopen System Settings")
        #expect(chinese["permission.helper.accessibility_label"]?.contains("回声盒") == true)
        #expect(english["permission.helper.accessibility_label"]?.contains("EchoBox") == true)
        #expect(chinese["permission.helper.product"]?.contains("Remote Mic") == false)
        #expect(english["permission.helper.product"] == "EchoBox")
    }

    @Test func accessibilityPermissionCopyFollowsMacOSVersion() throws {
        let suiteName = "RemoteMicTests.Localization.AccessibilityEra.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)

        let versions: [(OperatingSystemVersion, String, String)] = [
            (
                OperatingSystemVersion(majorVersion: 26, minorVersion: 6, patchVersion: 2),
                "辅助功能",
                "Accessibility"
            ),
            (
                OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 1),
                "辅助功能（新名称：设备控制和数据访问）",
                "Accessibility (new name: Device Control and Data Access)"
            ),
            (
                OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 0),
                "辅助功能（新名称：设备控制和数据访问）",
                "Accessibility (new name: Device Control and Data Access)"
            ),
            (
                OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0),
                "辅助功能（新名称：系统与 App 保护覆盖）",
                "Accessibility (new name: System & App Protection Override)"
            ),
            (
                OperatingSystemVersion(majorVersion: 28, minorVersion: 0, patchVersion: 0),
                "辅助功能（新名称：系统与 App 保护覆盖）",
                "Accessibility (new name: System & App Protection Override)"
            ),
        ]

        for (version, expectedChinese, expectedEnglish) in versions {
            settings.applicationLanguage = .simplifiedChinese
            let chinese = LocalizationStore(
                settings: settings,
                resourceBundle: RemoteMicResourceBundle.mainOrDevelopment,
                operatingSystemVersion: version
            )
            #expect(chinese.text("permission.accessibility.title") == expectedChinese)
            let chineseStatus = chinese.text("button_mapping.permission.accessibility_required")
            #expect(chineseStatus.contains(expectedChinese))
            #expect(!chineseStatus.contains("%{"))

            settings.applicationLanguage = .english
            let english = LocalizationStore(
                settings: settings,
                resourceBundle: RemoteMicResourceBundle.mainOrDevelopment,
                operatingSystemVersion: version
            )
            #expect(english.text("permission.accessibility.title") == expectedEnglish)
            let englishStatus = english.text("button_mapping.permission.accessibility_required")
            #expect(englishStatus.contains(expectedEnglish))
            #expect(!englishStatus.contains("%{"))
        }

        let latest = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)
        settings.applicationLanguage = .simplifiedChinese
        let chinese = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment,
            operatingSystemVersion: latest
        )
        #expect(chinese.text("voice_input.permission.title") == "需要「系统与 App 保护覆盖」权限")
        #expect(chinese.text("permission.guide.title") == "系统与 App 保护覆盖")
        #expect(chinese.text("permission.guide.step.add") == "点列表下方的“+”")
        #expect(chinese.text("permission.guide.step.choose_app").contains("最近请求"))
        #expect(chinese.text("permission.guide.step.override").contains("覆盖系统保护"))
        #expect(chinese.text("permission.guide.step.confirm").contains("允许系统与 App 保护覆盖"))
        #expect(chinese.text("permission.guide.scope.title") == "回声盒 会做什么，不会做什么")
        #expect(chinese.text("permission.guide.scope.body").contains("辅助功能"))
        #expect(chinese.text("permission.guide.scope.body").contains("按所选范围保存转写"))

        settings.applicationLanguage = .english
        let english = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment,
            operatingSystemVersion: latest
        )
        #expect(english.text("permission.guide.title") == "System & App Protection Override")
        #expect(english.text("permission.guide.step.confirm")
            .contains("Allow System & App Protection Override"))
        #expect(english.text("permission.guide.scope.title") == "What EchoBox does and does not do")
        #expect(english.text("permission.guide.scope.body").contains("only within your selected scope"))
    }

    @Test func permissionBluetoothAndOnboardingCopyMatchButtons() throws {
        let chinese = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings")
        )
        let english = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/en.lproj/Localizable.strings")
        )

        #expect(chinese["permission.bluetooth.open_connection"] == "打开蓝牙连接")
        #expect(chinese["permission.bluetooth.open_privacy"] == "打开蓝牙权限")
        #expect(english["permission.bluetooth.open_connection"] == "Open Bluetooth Connection")
        #expect(english["permission.bluetooth.open_privacy"] == "Open Bluetooth Permission")
        #expect(chinese["onboarding.remote.open_bluetooth"] == "打开蓝牙连接")
        #expect(english["onboarding.remote.open_bluetooth"] == "Open Bluetooth Connection")
    }

    @Test func screenshotResourceFallbackLoadsRepositoryLocalizations() throws {
        let suiteName = "RemoteMicTests.Localization.ScreenshotFallback.(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.applicationLanguage = .simplifiedChinese
        let localization = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )

        #expect(
            localization.text("local.action.global_navigation") ==
                "全局导航"
        )
    }

    @Test func languageSelectionPersistsAndUpdatesTheLocaleImmediately() throws {
        let suiteName = "RemoteMicTests.Localization.(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        let localization = LocalizationStore(settings: settings)

        localization.select(.english)
        #expect(localization.language == .english)
        #expect(localization.locale.identifier == "en")
        #expect(AppSettings(defaults: defaults).applicationLanguage == .english)

        localization.select(.simplifiedChinese)
        #expect(localization.language == .simplifiedChinese)
        #expect(localization.locale.identifier == "zh-Hans")
        #expect(AppSettings(defaults: defaults).applicationLanguage == .simplifiedChinese)
    }

    @Test func simplifiedChineseCopyAvoidsForwardSlashes() throws {
        let chinese = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings")
        )
        for (key, value) in chinese {
            #expect(!value.contains("/"), Comment(rawValue: key))
        }
    }

    @Test func localizedReadmesDescribeTheSourceBuildAndLinkToEachOther() throws {
        for (readmeName, alternateName, language, docs) in [
            ("README.md", "README.en.md", "zh-Hans", "DOCUMENTATION.md"),
            ("README.en.md", "README.md", "en", "DOCUMENTATION.en.md"),
        ] {
            let readme = try String(
                contentsOf: repositoryRoot.appendingPathComponent(readmeName), encoding: .utf8
            )
            for term in ["EchoBox", "RC003-MS", "macOS 14", "GPL-3.0-only",
                         "](\(alternateName))", "](\(docs))",
                         "](Screenshots/echobox/buttons-\(language).png)",
                         "](Screenshots/echobox/voice-\(language).png)"] {
                #expect(readme.contains(term), Comment(rawValue: "\(readmeName) needs \(term)"))
            }
            #expect(!readme.contains("download.sayall.app/mac"))
            #expect(!readme.contains("/releases/latest/download/"))
        }
    }

    @Test func localizationFilesUseSemanticCompleteKeysAndMatchingFormats() throws {
        let localizationDirectories = try sourceLocalizationDirectories()
        let englishDirectory = try #require(
            localizationDirectories.first { $0.lastPathComponent == "en.lproj" }
        )
        let simplifiedChineseDirectory = try #require(
            localizationDirectories.first { $0.lastPathComponent == "zh-Hans.lproj" }
        )
        let english = try strings(at: englishDirectory.appendingPathComponent("Localizable.strings"))
        let chinese = try strings(
            at: simplifiedChineseDirectory.appendingPathComponent("Localizable.strings")
        )
        let englishInfo = try strings(at: englishDirectory.appendingPathComponent("InfoPlist.strings"))

        #expect(english["action.command_delete"] == "Delete to Line Start")
        #expect(english["button_mapping.action_filter.all"] == "All")
        #expect(english["shortcut.editor.instructions"]?.contains("single key") == true)
        #expect(english["shortcut.editor.instructions"]?.contains("recorded alone") == true)
        #expect(english["action.scroll_up"] == "Scroll Up")
        #expect(english["action.scroll_down"] == "Scroll Down")
        #expect(english["action.page_up_half"] == "Half Page Up")
        #expect(english["action.page_down_half"] == "Half Page Down")
        #expect(english["keyboard.key.delete"] == "Delete")
        #expect(english["keyboard.key.left"] == "Left")
        #expect(english["keyboard.key.right"] == "Right")
        #expect(english["keyboard.key.up"] == "Up")
        #expect(english["keyboard.key.down"] == "Down")
        #expect(english["onboarding.remote.first_pairing.wake"] == "Hold the TV button for about 2 seconds until the white light at the bottom starts flashing")
        #expect(english["onboarding.remote.first_pairing.pair"] == "Then hold Home + Menu together to enter Bluetooth pairing mode")
        #expect(english["onboarding.remote.button_waiting_detail"] == "Press the center OK button or an arrow button. Do not press the microphone/voice button")
        #expect(english["onboarding.remote.voice_button_mistake.title"] == "That was the voice button")
        #expect(english["onboarding.remote.voice_button_mistake.detail"] == "This step checks button controls. Press the center OK button or an arrow button instead")
        #expect(english["onboarding.voice_tool.other.title"] == "Voice Input Tool")
        #expect(english["onboarding.voice_tool.detail"]?.contains("voice typing") == true)
        for (copy, name) in [(english, "WeChat"), (chinese, "微信")] {
            let hint = try #require(copy["onboarding.voice_tool.guide.screenshot.wechat_app_shortcuts"])
            #expect(hint.contains(name) && hint.contains("Fn"))
        }
        #expect(english.contains { entry in
            entry.key.hasPrefix("onboarding.") &&
                entry.value.localizedCaseInsensitiveContains("voice tool")
        } == false)
        #expect(english["onboarding.voice_tool.system_fn.conflict"] == "The macOS Fn action needs to be changed")
        #expect(english["local.action.global_navigation"] == "Global Navigation")
        #expect(english["configuration.import.drop_detail"]?.contains(".echobox") == true)

        // Counter words such as “次” do not exist in English, so this unit is intentionally empty.
        let intentionallyEmptyKeys: Set<String> = ["statistics.metric.count_unit"]
        #expect(!english.isEmpty)
        for (key, value) in english {
            #expect(key.range(of: #"^[a-z0-9]+(?:[._][a-z0-9]+)*$"#, options: .regularExpression) != nil)
            if !intentionallyEmptyKeys.contains(key) {
                #expect(!value.isEmpty)
            }
            #expect(value != key)
        }

        for directory in localizationDirectories {
            let localized = try strings(at: directory.appendingPathComponent("Localizable.strings"))
            let localizedInfo = try strings(at: directory.appendingPathComponent("InfoPlist.strings"))
            if directory.lastPathComponent == "zh-Hans.lproj" {
                #expect(localized["action.command_delete"] == "删除到行首")
                #expect(localized["button_mapping.action_filter.all"] == "全部")
                #expect(localized["shortcut.editor.instructions"]?.contains("单个按键") == true)
                #expect(localized["shortcut.editor.instructions"]?.contains("单独录入") == true)
                #expect(localized["action.scroll_up"] == "向上滚动")
                #expect(localized["action.scroll_down"] == "向下滚动")
                #expect(localized["action.page_up_half"] == "向上翻半页")
                #expect(localized["action.page_down_half"] == "向下翻半页")
                #expect(localized["onboarding.remote.first_pairing.wake"] == "长按 TV 键约 2 秒，直到遥控器底部白灯开始闪烁")
                #expect(localized["onboarding.remote.first_pairing.pair"] == "同时长按 Home（主页）+ Menu（菜单）键，进入蓝牙配对模式")
                #expect(localized["onboarding.remote.button_waiting_detail"] == "请短按圆盘中间的确定键或任意方向键，不要按语音键")
                #expect(localized["onboarding.remote.voice_button_mistake.title"] == "刚才按的是语音键")
                #expect(localized["onboarding.remote.voice_button_mistake.detail"] == "这一步检查普通控制键。请改为短按圆盘中间的确定键或任意方向键")
                #expect(localized["onboarding.voice_tool.system_fn.conflict"] == "系统仍在使用 Fn")
            }
            #expect(Set(localized.keys) == Set(english.keys))
            #expect(Set(localizedInfo.keys) == Set(englishInfo.keys))

            for key in english.keys {
                let englishValue = try #require(english[key])
                let localizedValue = try #require(localized[key])
                if !intentionallyEmptyKeys.contains(key) {
                    #expect(!localizedValue.isEmpty)
                }
                #expect(localizedValue != key)
                #expect(formatPlaceholders(in: localizedValue) == formatPlaceholders(in: englishValue))
                #expect(!containsRestrictedUserTerm(localizedValue))
            }
        }
    }

    @Test func focusAndScrollingPageUsesClearNames() throws {
        let localizationDirectories = try sourceLocalizationDirectories()
        let englishDirectory = try #require(
            localizationDirectories.first { $0.lastPathComponent == "en.lproj" }
        )
        let simplifiedChineseDirectory = try #require(
            localizationDirectories.first { $0.lastPathComponent == "zh-Hans.lproj" }
        )
        let english = try strings(at: englishDirectory.appendingPathComponent("Localizable.strings"))
        let chinese = try strings(
            at: simplifiedChineseDirectory.appendingPathComponent("Localizable.strings")
        )

        #expect(chinese["settings.section.applications"] == "聚焦与翻页")
        #expect(chinese["settings.section.applications.sidebar"] == "聚焦与翻页")
        #expect(english["settings.section.applications"] == "Focus & Scrolling")
        #expect(english["settings.section.applications.sidebar"] == "Focus/Scroll")
        #expect(chinese["custom_application.focus.scope_note"]?.contains("不会改变按键绑定") == true)
        #expect(english["custom_application.focus.scope_note"]?.contains("do not change button bindings") == true)
        #expect(chinese["custom_application.bindings.title"] == "哪些按键会打开它")
        #expect(english["custom_application.bindings.title"] == "Buttons that open it")
    }

    @Test func glossaryResourcesContainTheDocumentedTechnicalTerms() throws {
        for localization in ["en", "zh-Hans"] {
            let glossaryURL = repositoryRoot
                .appendingPathComponent("Resources")
                .appendingPathComponent("\(localization).lproj")
                .appendingPathComponent("Glossary.md")
            let glossary = try String(contentsOf: glossaryURL, encoding: .utf8)
            for term in ["RC003", "ATVV", "HID", "UUID", "Core Audio", "DMG", "PKG"] {
                #expect(glossary.contains(term))
            }
        }
    }

    @Test func localizedDocumentsFallBackToEnglish() throws {
        let fileManager = FileManager.default
        let temporaryRoot = fileManager.temporaryDirectory
            .appendingPathComponent("RemoteMicLocalizationTests-\(UUID().uuidString)")
        let bundleURL = temporaryRoot.appendingPathComponent("Localization.bundle")
        let contentsURL = bundleURL.appendingPathComponent("Contents")
        let resourcesURL = contentsURL.appendingPathComponent("Resources")
        let englishURL = resourcesURL.appendingPathComponent("en.lproj")
        let chineseURL = resourcesURL.appendingPathComponent("zh-Hans.lproj")
        defer { try? fileManager.removeItem(at: temporaryRoot) }

        try fileManager.createDirectory(at: englishURL, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: chineseURL, withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundleDevelopmentRegion": "en",
            "CFBundleIdentifier": "com.hd838a.RemoteMic.LocalizationTests",
            "CFBundlePackageType": "BNDL"
        ]
        let infoData = try PropertyListSerialization.data(
            fromPropertyList: info,
            format: .xml,
            options: 0
        )
        try infoData.write(to: contentsURL.appendingPathComponent("Info.plist"))
        try Data("English glossary".utf8).write(to: englishURL.appendingPathComponent("Glossary.md"))

        let bundle = try #require(Bundle(url: bundleURL))
        let suiteName = "RemoteMicTests.LocalizationFallback.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.applicationLanguage = .simplifiedChinese
        let localization = LocalizationStore(settings: settings, resourceBundle: bundle)
        let localizedURL = try #require(
            localization.localizedURL(forResource: "Glossary", withExtension: "md")
        )

        #expect(try String(contentsOf: localizedURL, encoding: .utf8) == "English glossary")
    }
}

private var repositoryRoot: URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
}

private func sourceLocalizationDirectories() throws -> [URL] {
    let resourcesURL = repositoryRoot.appendingPathComponent("Resources")
    return try FileManager.default.contentsOfDirectory(
        at: resourcesURL,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles]
    )
    .filter { $0.pathExtension == "lproj" }
    .sorted { $0.lastPathComponent < $1.lastPathComponent }
}

private func strings(at url: URL) throws -> [String: String] {
    let data = try Data(contentsOf: url)
    let propertyList = try PropertyListSerialization.propertyList(
        from: data,
        options: [],
        format: nil
    )
    return try #require(propertyList as? [String: String])
}

private func formatPlaceholders(in value: String) -> [String] {
    let expression = try! NSRegularExpression(pattern: #"%(?:[0-9]+\$)?[a-zA-Z@]"#)
    let range = NSRange(value.startIndex..., in: value)
    return expression.matches(in: value, range: range).compactMap { match in
        guard let range = Range(match.range, in: value) else { return nil }
        return String(value[range])
    }.sorted()
}

private func containsRestrictedUserTerm(_ value: String) -> Bool {
    value.range(
        of: #"RC003|ATVV|\bHID\b|\bUUID\b|virtual[ -]transport"#,
        options: [.regularExpression, .caseInsensitive]
    ) != nil
}
