import Foundation

extension AudioDeviceInfo {
    func displayName(using localization: LocalizationStore) -> String {
        guard RC003ConnectionPolicy.isRestrictedBuild, name == VirtualMicrophonePolicy.deviceName,
              uid == VirtualMicrophonePolicy.deviceUID else { return name }
        return localization.text("local.audio.virtual_device")
    }
}

enum VirtualMicrophonePolicy {
    // The display name changed to SayAll. Existing device selections use the same UID.
    static let deviceUID = "MiRemoteV2ch_UID"
    static let deviceName = "SayAll"
    static let legacyDeviceName = "MiRemoteV 2ch"

    static func device(in devices: [AudioDeviceInfo]) -> AudioDeviceInfo? {
        // Prefer the stable UID, even if a physical device has the same name.
        devices.first { $0.uid == deviceUID }
            ?? devices.first { $0.name == legacyDeviceName }
    }
}
