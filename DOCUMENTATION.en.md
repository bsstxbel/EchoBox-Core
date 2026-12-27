# Building EchoBox

[Back to the README](README.en.md) · [简体中文](DOCUMENTATION.md)

## Requirements

- macOS 14 or later, a full Xcode installation, Swift 6.2 or later and Python 3.
- The Xcode toolchain must include an `actool` version that compiles `.icon` assets. Open Xcode once to install its components.
- Button and voice input require a Xiaomi Bluetooth Remote 2 Pro, model RC003 or RC003-MS. Building and running the software tests does not require a remote.

## Build and test

Run these commands at the repository root. Adjust the first line if Xcode is installed elsewhere.

```zsh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcrun swift --version
xcrun swift build --disable-keychain --product RemoteMic -j 4
xcrun swift test --disable-keychain -j 4
```

SwiftPM has no remote dependencies to resolve. These commands compile and test the code. Packaging adds the app icon, localized resources and the local history helper.

## Sign and install on your Mac

The packaging script expects a code-signing identity named `EchoBox RC003 Local Signing` and its private key in your login keychain. Manage this identity on your own Mac. The script will not generate a certificate or fall back to ad hoc signing.

1. Verify the certificate name and SHA-1 fingerprint in Keychain Access. The fingerprint pins the local signing identity.
2. Create `config/rc003-signing.sha1` in the repository. Put the 40 uppercase hexadecimal characters on one line without spaces or colons. The config directory is ignored by Git. Keep private keys and certificate bundles out of the checkout.
3. Run the commands below. The first creates a local archive. The second replaces the app in Applications.

```zsh
scripts/package-rc003-app.sh
scripts/install-rc003-app.sh "$PWD/builds/1.0.0-build45/回声盒-1.0.0.zip"
```

This is a source distribution. Archives made with a local identity are for personal use on the build machine. If the identity check fails, verify the original certificate and the selected keychain. The script stops if the target archive already exists. For a new build, increment `build_number` in the packaging script and use the new archive path it prints.

The installer checks the bundle identifier, signature and build number. If the app is running, the installer asks it to quit and reopens it after replacement. It keeps the four newest verified builds. To restore an older version, rebuild the corresponding source with the same identity and a higher build number. The installer rejects direct downgrades.

## Check a real remote

| Check | Expected result |
| --- | --- |
| Refresh the connection status in **Connect** | The Xiaomi Bluetooth Remote 2 Pro is connected. Bluetooth, Input Monitoring and Accessibility are available. |
| Start **Test buttons** and press an arrow | The matching button appears in the app. End the test when finished. |
| Speak into the test field in **Voice** | Your dictation tool enters the text. If the field stays empty, check the virtual microphone and shortcut in both apps. |
| Associate a profile with an app | The mapping changes when the app comes to the front and switches back when you leave. |
| Export a backup in **Settings** | You get an `.echobox` file. You can review the restore scope and cancel before any settings change. |

Automated checks, demo screenshots and signature verification cannot establish that a particular remote, microphone and dictation tool work together. Run these checks with your own setup.

## Repository guide

| Path | Contents |
| --- | --- |
| `Sources/RemoteMic/` | The Mac app, buttons, audio routing, profiles, phrases and history |
| `Resources/` | Icons, fonts and localized strings |
| `Tests/RemoteMicTests/` | Swift Testing and XCTest coverage |
| `scripts/` | Packaging, resources, signature checks and installation |
| `examples/` | Profile fixtures used in import, app switching and round-trip tests |
| `Screenshots/echobox/` | Demo screenshots and their integrity manifest |

When reporting a problem, include the macOS version, remote model, build number and steps to reproduce. Redact personal details from logs and keep recordings, transcripts, complete backups and client credentials out of issues.

[License](LICENSE.md) · [Copyright and provenance](COPYRIGHT.en.md) · [Third-party notices](THIRD_PARTY_NOTICES.md)
