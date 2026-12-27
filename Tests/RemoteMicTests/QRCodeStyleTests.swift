import CoreImage
import Foundation
import Testing
@testable import RemoteMic

@Suite("QR code identity and copy")
struct QRCodeStyleTests {
    @Test func sharedQRCodeIdentityIsNeutralAndAccessible() throws {
        let source = try source("Sources/RemoteMic/QRCodeCard.swift")

        #expect(source.contains("enum QRCodeCardKind"))
        #expect(source.contains("struct QRCodeBadge"))
        #expect(source.contains("struct QRCodeImageFrame"))
        #expect(source.contains("Color.primary.opacity"))
        #expect(source.contains(".accessibilityLabel(Text(kind.accessibilityLabelKey))"))
        #expect(source.contains(".accessibilityHint(Text(kind.accessibilityHintKey))"))
        #expect(source.contains(".accessibilityHidden(true)"))
        #expect(source.contains("Color.white"))
        for color in [
            "Color.accentColor",
            "Color.blue",
            "Color.green",
            "Color.purple",
            "Color.orange",
        ] {
            #expect(!source.contains(color))
        }

        #expect(QRCodeCardKind.phoneConnection.badgeSystemImage == "link")
        #expect(QRCodeCardKind.mobileDownload.badgeSystemImage == "arrow.down.app")
        #expect(QRCodeCardKind.websiteShare.badgeSystemImage == "globe")
    }

    @Test func mobileDownloadQRCodeUsesLandingPageURL() throws {
        #expect(AppLinks.mobileDownloadPage.absoluteString == "https://sayall.app/mobile/")
        #expect(AppLinks.androidDownload.absoluteString == "https://www.pgyer.com/sayall-android")
        #expect(MobileDownloadQRCode.payload() == Data("https://sayall.app/mobile/".utf8))
        let image = try #require(MobileDownloadQRCode.image())
        var rect = CGRect(origin: .zero, size: image.size)
        let cgImage = try #require(image.cgImage(forProposedRect: &rect, context: nil, hints: nil))
        let detector = try #require(CIDetector(
            ofType: CIDetectorTypeQRCode,
            context: nil,
            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        ))
        let messages = detector.features(in: CIImage(cgImage: cgImage)).compactMap {
            ($0 as? CIQRCodeFeature)?.messageString
        }
        #expect(messages.contains("https://sayall.app/mobile/"))
    }

    @Test func allThreeSurfacesUseSharedQRCodeIdentity() throws {
        let invitation = try source("Sources/RemoteMic/PhoneRemoteInvitationView.swift")
        #expect(invitation.contains("QRCodeBadge(kind: .phoneConnection)"))
        #expect(invitation.contains("QRCodeImageFrame("))
        #expect(invitation.contains("kind: .phoneConnection"))
        #expect(!invitation.contains("Color.white"))
        #expect(!invitation.contains("MobileDownloadQRCode"))

        let onboarding = try source("Sources/RemoteMic/OnboardingView.swift")
        #expect(onboarding.contains("QRCodeBadge(kind: .phoneConnection)"))
        #expect(onboarding.contains("QRCodeBadge(kind: .mobileDownload)"))
        #expect(onboarding.contains("MobileDownloadQRCode.image()"))
        #expect(onboarding.contains("QRCodeImageFrame("))
        #expect(onboarding.contains("kind: .phoneConnection"))
        #expect(onboarding.contains("kind: .mobileDownload"))
        #expect(onboarding.contains("\"onboarding.iphone_remote.scan_note\""))
        #expect(onboarding.contains("\"onboarding.iphone_remote.scan_refresh\""))
        #expect(!onboarding.contains("\"onboarding.iphone_remote.mobile_download_qr_note\""))
        #expect(onboarding.contains("\"onboarding.iphone_remote.mobile_download_open\""))
        #expect(!onboarding.contains(".background(Color.white, in: RoundedRectangle(cornerRadius: 16))"))

        let settings = try source("Sources/RemoteMic/SettingsView.swift")
        let shareStart = try #require(settings.range(of: "private struct ShareCard"))
        let shareEnd = try #require(settings.range(
            of: "private struct StatisticsRankingEntry",
            range: shareStart.upperBound..<settings.endIndex
        ))
        let shareCard = String(settings[shareStart.lowerBound..<shareEnd.lowerBound])
        #expect(shareCard.contains("QRCodeBadge(kind: .websiteShare)"))
        #expect(shareCard.contains("QRCodeImageFrame("))
        #expect(shareCard.contains("kind: .websiteShare"))
        #expect(!shareCard.contains("Color.white"))
    }

    @Test func localBuildHasNoPromotionOrPairingQRCopy() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        for lang in ["zh-Hans", "en"] {
            let url = root.appendingPathComponent("Resources/\(lang).lproj/Localizable.strings")
            let strings = try String(contentsOf: url, encoding: .utf8)
            #expect(!strings.contains("share.card.title"))
            #expect(!strings.contains("community.help."))
            #expect(!strings.contains("connection.phone.qr_title"))
        }
    }

    @Test func settingsScreenshotFixtureCanRenderWaitingConnectionQR() throws {
        let renderer = try source("Sources/RemoteMic/SettingsScreenshotRenderer.swift")
        #expect(renderer.contains("REMOTE_MIC_SETTINGS_SCREENSHOT_PHONE_REMOTE_INVITATION"))
        #expect(renderer.contains("configurePhoneRemoteConnectionForSettingsScreenshot()"))
        #expect(renderer.contains("canStartCompanionConnection: true"))

        let model = try source("Sources/RemoteMic/BridgeAppModel.swift")
        #expect(model.contains("func configurePhoneRemoteConnectionForSettingsScreenshot()"))
        #expect(model.contains("phoneRemoteInvitation = PhoneRemoteInvitation("))
        #expect(model.contains("screenshotForcesPhoneRemoteConnectionWaiting"))

        let membership = try source("Sources/RemoteMic/MembershipFeatureIntegration.swift")
        #expect(membership.contains("screenshotCanStartCompanionConnection"))
    }

    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(
            contentsOf: repositoryRoot.appendingPathComponent(relativePath),
            encoding: .utf8
        )
    }

    private func strings(_ language: String) throws -> [String: String] {
        let url = repositoryRoot.appendingPathComponent(
            "Resources/\(language).lproj/Localizable.strings"
        )
        return try #require(
            PropertyListSerialization.propertyList(
                from: Data(contentsOf: url),
                format: nil
            ) as? [String: String]
        )
    }
}
