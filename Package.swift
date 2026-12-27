// swift-tools-version: 6.2
import PackageDescription

// These two flags preserve event types used by the public compatibility layer.
// RC003-only builds never start a phone, watch or web remote service.
let compatibility: [SwiftSetting] = [
    .define("SAYALL_PHONE_POINTER_EVENTS"),
    .define("SAYALL_PHONE_TRACKPAD_SWIPES"),
]

let package = Package(
    name: "EchoBox",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "RemoteMic", targets: ["RemoteMic"]),
        .executable(name: "SayAllMCP", targets: ["SayAllMCP"]),
    ],
    targets: [
        .target(name: "SayAllMacRemoteCore", path: "Sources/PublicRemoteCompatibility/Core"),
        .target(name: "SayAllMacRemoteUI", dependencies: ["SayAllMacRemoteCore"],
                path: "Sources/PublicRemoteCompatibility/UI"),
        .target(name: "AudioExceptionGuard", publicHeadersPath: "include"),
        .target(name: "AppleRemoteSupport", publicHeadersPath: "include",
                linkerSettings: [.linkedFramework("CoreFoundation"), .linkedFramework("IOKit")]),
        .target(name: "AppleRemoteAudioCore"),
        .target(name: "AppleRemoteHCIProtocol"),
        .target(name: "AppleRemotePacketLogger",
                dependencies: ["AppleRemoteAudioCore", "AppleRemoteHCIProtocol"],
                path: "Sources/AppleRemoteAudioCapture",
                sources: ["SayAllBTPacketLoggerClient.swift"],
                linkerSettings: [.linkedFramework("Security")]),
        .target(name: "SayAllMCPKit"),
        .executableTarget(name: "SayAllMCP", dependencies: ["SayAllMCPKit"]),
        .executableTarget(
            name: "RemoteMic",
            dependencies: ["AudioExceptionGuard", "AppleRemoteSupport", "AppleRemoteAudioCore",
                           "AppleRemoteHCIProtocol", "AppleRemotePacketLogger", "SayAllMCPKit",
                           "SayAllMacRemoteCore", "SayAllMacRemoteUI"],
            swiftSettings: compatibility + [.define("SAYALL_RC003_ONLY")],
            linkerSettings: [.linkedFramework("Network")]
        ),
        .testTarget(
            name: "RemoteMicTests",
            dependencies: ["RemoteMic", "AppleRemoteAudioCore", "AppleRemotePacketLogger",
                           "SayAllMacRemoteCore", "SayAllMCPKit", "AppleRemoteHCIProtocol"],
            swiftSettings: compatibility
        ),
    ],
    swiftLanguageModes: [.v5]
)
