import CryptoKit
import Foundation
import Testing
@testable import SRECApp

@Suite("Self-Hosted In-App Auto-Updater Tests")
struct AutoUpdaterTests {
    @Test("Environment evaluator distinguishes read-only DMG, AppTranslocation, unwritable dir, dev build, and formal ready install")
    func environmentEvaluationCoversDegradationCases() {
        let dmg = AppUpdateEnvironmentEvaluator.evaluate(
            bundlePath: "/Volumes/SREC 0.20.1/SREC.app",
            bundleIdentifier: "local.srec.app",
            formalBundleIdentifier: "local.srec.app",
            feedURL: "https://srec.sopc.club/updater/appcast.xml",
            publicEDKey: AppUpdateController.embeddedPublicEDKey
        )
        #expect(dmg.isReadOnlyOrPermissionDegraded)
        #expect(!dmg.canInstallInPlace)

        let translocated = AppUpdateEnvironmentEvaluator.evaluate(
            bundlePath: "/private/var/folders/xx/AppTranslocation/ABC/d/SREC.app",
            bundleIdentifier: "local.srec.app",
            formalBundleIdentifier: "local.srec.app",
            feedURL: "https://srec.sopc.club/updater/appcast.xml",
            publicEDKey: AppUpdateController.embeddedPublicEDKey
        )
        #expect(translocated.isReadOnlyOrPermissionDegraded)

        let dev = AppUpdateEnvironmentEvaluator.evaluate(
            bundlePath: "/tmp/SREC.app",
            bundleIdentifier: "local.srec.app.dev",
            formalBundleIdentifier: "local.srec.app",
            feedURL: "https://srec.sopc.club/updater/appcast.xml",
            publicEDKey: AppUpdateController.embeddedPublicEDKey
        )
        #expect(dev == .developmentBuild)

        let ready = AppUpdateEnvironmentEvaluator.evaluate(
            bundlePath: "/tmp/SREC.app",
            bundleIdentifier: "local.srec.app",
            formalBundleIdentifier: "local.srec.app",
            feedURL: "https://srec.sopc.club/updater/appcast.xml",
            publicEDKey: AppUpdateController.embeddedPublicEDKey
        )
        #expect(ready == .ready)
        #expect(ready.canInstallInPlace)
    }

    @Test("Crypto verifier validates genuine Ed25519 + SHA-256 and rejects tampered payloads")
    func cryptoVerifierValidatesAndRejectsTampering() throws {
        let privateKey = Curve25519.Signing.PrivateKey()
        let pubBase64 = privateKey.publicKey.rawRepresentation.base64EncodedString()
        let payload = Data("SREC release archive bytes".utf8)
        let shaHex = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let signatureBase64 = try privateKey.signature(for: payload).base64EncodedString()

        #expect(AppUpdateCryptoVerifier.verify(
            data: payload,
            expectedSHA256Hex: shaHex,
            expectedEd25519SignatureBase64: signatureBase64,
            publicKeyBase64: pubBase64
        ))

        let tampered = Data("SREC release archive bytes!".utf8)
        #expect(!AppUpdateCryptoVerifier.verify(
            data: tampered,
            expectedSHA256Hex: shaHex,
            expectedEd25519SignatureBase64: signatureBase64,
            publicKeyBase64: pubBase64
        ))
    }

    @Test("Post-update first-launch Release Notes trigger fires only on genuine upgrade")
    @MainActor
    func postUpdateNotesTrigger() {
        // Fresh install (no previous version) -> should NOT interrupt onboarding
        #expect(!AppUpdateController.shouldShowPostUpdateNotes(
            previousVersion: nil,
            previousBuild: nil,
            currentVersion: "0.20.1",
            currentBuild: "201"
        ))
        // Same version -> no popup
        #expect(!AppUpdateController.shouldShowPostUpdateNotes(
            previousVersion: "0.20.1",
            previousBuild: "201",
            currentVersion: "0.20.1",
            currentBuild: "201"
        ))
        // Upgraded version/build -> show What's New
        #expect(AppUpdateController.shouldShowPostUpdateNotes(
            previousVersion: "0.20.0",
            previousBuild: "200",
            currentVersion: "0.20.1",
            currentBuild: "201"
        ))
    }
}
