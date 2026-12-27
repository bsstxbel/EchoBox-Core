import CoreFoundation
import Foundation

/// A complete Mac backup is deliberately not a marketplace sharing package.
/// Older readers reject its format before interpreting any configuration.
struct MacConfigurationBackup {
    static let format = "echobox-macos-configuration"
    static let legacyFormat = "sayall-macos-configuration"

    static func recognizes(_ value: String?) -> Bool {
        value == format || value == legacyFormat
    }

    static let maximumBytes = 32 * 1024 * 1024
    let host: Data
    let components: Data?

    func encoded(version: String, build: String, forEchoBox: Bool = false) throws -> Data {
        let format = forEchoBox ? Self.format : Self.legacyFormat
        var object: [String: Any] = [
            "format": format, "schemaVersion": 2, "type": "personalBackup",
            "product": forEchoBox ? "EchoBox" : "SayAll", "platform": "macOS",
            "source": ["version": version, "build": build],
            "requirements": ["reader": format + "/2", "platform": "macOS",
                "minimumAppVersion": forEchoBox ? "1.0.0" : "2.0.0"],
            "configuration": try JSONSerialization.jsonObject(with: host)
        ]
        if let components { object["components"] = try JSONSerialization.jsonObject(with: components) }
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        guard data.count <= Self.maximumBytes else { throw AppConfigurationError.invalidValues }
        return data
    }

    static func decode(_ data: Data, platform: String = "macOS", version: String = "2.0.0",
                       supportsLocalFormat: Bool = false) throws -> Self {
        guard data.count <= maximumBytes,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let identifier = object["format"] as? String, recognizes(identifier),
              identifier == legacyFormat || supportsLocalFormat,
              let number = object["schemaVersion"] as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              let schema = number as? Int, [1, 2].contains(schema),
              object["type"] as? String == "personalBackup",
              object["product"] as? String == (identifier == format ? "EchoBox" : "SayAll"),
              object["platform"] as? String == platform, platform == "macOS",
              let source = object["source"] as? [String: String],
              source["version"]?.isEmpty == false, source["build"]?.isEmpty == false,
              let requirements = object["requirements"] as? [String: String],
              requirements["reader"] == "\(identifier)/\(schema)",
              requirements["platform"] == platform,
              requirements["minimumAppVersion"] == (identifier == format ? "1.0.0" : "2.0.0"),
              supportsLocalFormat || version.compare("2.0.0", options: .numeric) != .orderedAscending,
              let host = object["configuration"] as? [String: Any]
        else { throw AppConfigurationError.unsupportedVersion }
        // A scalar is legal inside the envelope but cannot be serialized on its own.
        // Validate it before calling JSONSerialization, which can raise an ObjC exception.
        let components = try object["components"].map { value -> Data in
            guard JSONSerialization.isValidJSONObject(value) else {
                throw AppConfigurationError.invalidValues
            }
            return try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
        }
        return try .init(host: JSONSerialization.data(withJSONObject: host, options: [.sortedKeys]),
                         components: components)
    }

    static func read(_ url: URL) throws -> Data {
        guard url.isFileURL,
              let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= maximumBytes else { throw AppConfigurationError.invalidValues }
        let data = try Data(contentsOf: url)
        guard data.count <= maximumBytes else { throw AppConfigurationError.invalidValues }
        return data
    }
}

enum ConfigurationImportDestination: Equatable {
    case settings
    case buttonProfiles

    static func detect(_ data: Data) throws -> Self {
        guard data.count <= MacConfigurationBackup.maximumBytes,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw AppConfigurationError.invalidValues }
        if object["format"] as? String == "xiaomi-rc003-button-profiles" { return .settings }
        if MacConfigurationBackup.recognizes(object["format"] as? String) { return .settings }
        if object["format"] as? String == "sayall-transfer" {
            switch object["type"] as? String {
            case "personalBackup", "macro", "application": return .settings
            case "buttonProfile": return .buttonProfiles
            default: throw AppConfigurationError.invalidValues
            }
        }
        // 旧版个人配置没有 `format` 信封。这里只负责分流，字段校验仍由导入器完成。
        guard isLegacyPersonalConfiguration(object) else { throw AppConfigurationError.invalidValues }
        return .settings
    }

    private static func isLegacyPersonalConfiguration(_ object: [String: Any]) -> Bool {
        guard object["format"] == nil,
              let number = object["formatVersion"] as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              let version = number as? Int, [1, 2].contains(version),
              let gain = object["gainDB"] as? NSNumber, CFGetTypeID(gain) != CFBooleanGetTypeID(),
              object["selectedAudioDeviceUID"] is String,
              let enabled = object["customMappingEnabled"] as? NSNumber,
              CFGetTypeID(enabled) == CFBooleanGetTypeID(),
              object["buttonBindings"] is [String: Any],
              object["buttonShortcuts"] is [String: Any],
              object["secondaryButtonBindings"] is [String: Any],
              object["applicationLanguage"] is String,
              let dock = object["showDockIcon"] as? NSNumber,
              CFGetTypeID(dock) == CFBooleanGetTypeID()
        else { return false }
        return true
    }
}

/// Explicit preference list. Account, pairing, history, permissions and diagnostic state are not settings.
struct CompleteConfigurationPreferences: Codable {
    var remoteDeviceProfiles: [RemoteDeviceProfile]
    var selectedRemoteProfileID: UUID?
    var chromecastAllowSystemReservedKeys: Bool
    var chromecastSystemReservedExceptions: [String]
    var chromecastEnabled: Bool
    var chromecastVoiceMode: ChromecastVoiceMode
    var siriRemoteScrollArrowReversed: Bool
    /// 旧备份没有该字段；缺失时保持当前值，避免恢复旧配置把反馈重新打开。
    var siriRemoteCursorFeedbackVisible: Bool?
    /// 旧备份没有该字段；缺失时保持当前值。
    var siriRemoteTouchEnabled: Bool?
    /// 旧备份没有该字段；缺失时保持当前值。
    var mouseCursorIndicatorEnabled: Bool?
    var siriRemoteEnabled: Bool
    var siriRemoteNeedsUserAction: Bool
    var localTranscriptHistoryEnabled: Bool
    var localOriginalAudioRecordingEnabled: Bool
    /// 旧备份没有该字段；导入时按空允许列表处理，保持默认拒绝。
    var localTranscriptAllowedBundleIdentifiers: [String]?
    var voiceTool: OnboardingVoiceTool?
    var voiceInputTool: String?
    var voiceInputMode: String?
}
