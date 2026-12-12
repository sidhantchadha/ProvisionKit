import XCTest
@testable import ProvisionKit

/// Builds synthetic profiles: a real plist wrapped in junk bytes, the
/// same shape as a CMS-signed .mobileprovision.
enum ProfileFactory {
    static func data(
        name: String = "Test Profile",
        uuid: String = "11111111-2222-3333-4444-555555555555",
        creation: Date = Date(timeIntervalSince1970: 1_700_000_000),
        expiration: Date = Date(timeIntervalSince1970: 1_800_000_000),
        entitlements: [String: Any] = [
            "application-identifier": "ABCDE12345.com.example.app",
            "com.apple.developer.team-identifier": "ABCDE12345",
            "get-task-allow": true,
            "aps-environment": "development",
            "keychain-access-groups": ["ABCDE12345.com.example.app"]
        ],
        devices: [String]? = ["00008110-000000000000001E"],
        provisionsAllDevices: Bool = false,
        certificates: [Data] = [Data("fake-der".utf8)]
    ) -> Data {
        var plist: [String: Any] = [
            "Name": name,
            "UUID": uuid,
            "TeamIdentifier": ["ABCDE12345"],
            "TeamName": "Example Inc",
            "AppIDName": "Example App",
            "CreationDate": creation,
            "ExpirationDate": expiration,
            "Entitlements": entitlements,
            "Platform": ["iOS"],
            "DeveloperCertificates": certificates,
            "IsXcodeManaged": false
        ]
        if let devices {
            plist["ProvisionedDevices"] = devices
        }
        if provisionsAllDevices {
            plist["ProvisionsAllDevices"] = true
        }
        let xml = try! PropertyListSerialization.data(
            fromPropertyList: plist, format: .xml, options: 0)
        var wrapped = Data([0x30, 0x82, 0x00, 0x00]) // fake CMS prefix
        wrapped.append(xml)
        wrapped.append(Data([0x00, 0x00]))          // fake signature tail
        return wrapped
    }

    static func profile(
        entitlements: [String: Any]? = nil,
        devices: [String]? = ["00008110-000000000000001E"],
        provisionsAllDevices: Bool = false,
        expiration: Date = Date(timeIntervalSince1970: 1_800_000_000)
    ) throws -> ProvisioningProfile {
        let data: Data
        if let entitlements {
            data = self.data(
                expiration: expiration,
                entitlements: entitlements,
                devices: devices,
                provisionsAllDevices: provisionsAllDevices)
        } else {
            data = self.data(
                expiration: expiration,
                devices: devices,
                provisionsAllDevices: provisionsAllDevices)
        }
        return try ProvisioningProfile(data: data)
    }
}

final class ProvisioningProfileTests: XCTestCase {
    func testParsesWrappedPlist() throws {
        let profile = try ProvisioningProfile(data: ProfileFactory.data())
        XCTAssertEqual(profile.name, "Test Profile")
        XCTAssertEqual(profile.uuid, "11111111-2222-3333-4444-555555555555")
        XCTAssertEqual(profile.teamIdentifiers, ["ABCDE12345"])
        XCTAssertEqual(profile.teamName, "Example Inc")
        XCTAssertEqual(profile.provisionedDevices?.count, 1)
        XCTAssertEqual(profile.developerCertificates.count, 1)
        XCTAssertFalse(profile.isXcodeManaged)
    }

    func testEntitlementsAccessors() throws {
        let profile = try ProvisioningProfile(data: ProfileFactory.data())
        let entitlements = profile.entitlements
        XCTAssertEqual(entitlements.applicationIdentifier, "ABCDE12345.com.example.app")
        XCTAssertEqual(entitlements.bundleIdentifier, "com.example.app")
        XCTAssertFalse(entitlements.isWildcard)
        XCTAssertEqual(entitlements.teamIdentifier, "ABCDE12345")
        XCTAssertEqual(entitlements.apsEnvironment, "development")
        XCTAssertTrue(entitlements.getTaskAllow)
        XCTAssertEqual(entitlements.keychainAccessGroups, ["ABCDE12345.com.example.app"])
    }

    func testRejectsNonProfileData() {
        XCTAssertThrowsError(try ProvisioningProfile(data: Data("hello".utf8))) { error in
            guard case ProvisioningProfileError.plistNotFound = error else {
                return XCTFail("expected plistNotFound, got \(error)")
            }
        }
    }

    func testBoolVersusNumberEntitlements() throws {
        let profile = try ProfileFactory.profile(entitlements: [
            "application-identifier": "ABCDE12345.com.example.app",
            "get-task-allow": false,
            "com.example.count": 3
        ])
        XCTAssertEqual(profile.entitlements.values["get-task-allow"], .bool(false))
        XCTAssertEqual(profile.entitlements.values["com.example.count"], .number(3))
    }
}

final class ProfileAnalyzerTests: XCTestCase {
    func testClassificationMatrix() throws {
        let development = try ProfileFactory.profile()
        XCTAssertEqual(ProfileAnalyzer.classification(of: development), .development)

        let adHoc = try ProfileFactory.profile(entitlements: [
            "application-identifier": "ABCDE12345.com.example.app",
            "get-task-allow": false
        ])
        XCTAssertEqual(ProfileAnalyzer.classification(of: adHoc), .adHoc)

        let appStore = try ProfileFactory.profile(
            entitlements: [
                "application-identifier": "ABCDE12345.com.example.app",
                "get-task-allow": false
            ],
            devices: nil)
        XCTAssertEqual(ProfileAnalyzer.classification(of: appStore), .appStore)

        let enterprise = try ProfileFactory.profile(
            entitlements: [
                "application-identifier": "ABCDE12345.com.example.app",
                "get-task-allow": false
            ],
            devices: nil,
            provisionsAllDevices: true)
        XCTAssertEqual(ProfileAnalyzer.classification(of: enterprise), .enterprise)
    }

    func testExpiryStatus() throws {
        let expiry = Date(timeIntervalSince1970: 1_800_000_000)
        let profile = try ProfileFactory.profile(expiration: expiry)
        let day: TimeInterval = 86_400
        XCTAssertEqual(
            ProfileAnalyzer.expiryStatus(of: profile, now: expiry.addingTimeInterval(-90 * day)),
            .valid(daysRemaining: 90))
        XCTAssertEqual(
            ProfileAnalyzer.expiryStatus(of: profile, now: expiry.addingTimeInterval(-10 * day)),
            .expiringSoon(daysRemaining: 10))
        XCTAssertEqual(
            ProfileAnalyzer.expiryStatus(of: profile, now: expiry.addingTimeInterval(5 * day)),
            .expired(daysAgo: 5))
    }

    func testIssues() throws {
        let expiry = Date(timeIntervalSince1970: 1_800_000_000)
        let wildcard = try ProfileFactory.profile(
            entitlements: [
                "application-identifier": "ABCDE12345.*",
                "get-task-allow": true,
                "aps-environment": "production"
            ],
            devices: [],
            expiration: expiry)
        let issues = ProfileAnalyzer.issues(
            in: wildcard, now: expiry.addingTimeInterval(-10 * 86_400))
        XCTAssertTrue(issues.contains(.expiringSoon(daysRemaining: 10)))
        XCTAssertTrue(issues.contains(.wildcardAppID("ABCDE12345.*")))
        XCTAssertTrue(issues.contains(.developmentProfileWithoutDevices))
        XCTAssertTrue(issues.contains(.pushEnvironmentMismatch(
            classification: .development, apsEnvironment: "production")))
    }

    func testCleanProfileHasNoIssues() throws {
        let expiry = Date(timeIntervalSince1970: 1_800_000_000)
        let profile = try ProfileFactory.profile(expiration: expiry)
        let issues = ProfileAnalyzer.issues(
            in: profile, now: expiry.addingTimeInterval(-90 * 86_400))
        XCTAssertTrue(issues.isEmpty)
    }
}

final class EntitlementsDiffTests: XCTestCase {
    func testDiff() {
        let old = Entitlements(values: [
            "a": .string("1"),
            "b": .bool(true),
            "c": .string("gone")
        ])
        let new = Entitlements(values: [
            "a": .string("2"),
            "b": .bool(true),
            "d": .array([.string("x")])
        ])
        let changes = EntitlementsDiff.between(old, new)
        XCTAssertEqual(changes.map(\.key), ["a", "c", "d"])
        XCTAssertEqual(changes[0].kind, .changed)
        XCTAssertEqual(changes[1].kind, .removed)
        XCTAssertEqual(changes[2].kind, .added)
        XCTAssertEqual(changes[0].rendered, "~ a: 1 -> 2")
    }

    func testNoDiff() {
        let entitlements = Entitlements(values: ["a": .string("1")])
        XCTAssertTrue(EntitlementsDiff.between(entitlements, entitlements).isEmpty)
    }
}

final class CertificateInfoTests: XCTestCase {
    func testFingerprintOfKnownData() {
        // SHA-256 of the empty input is a well-known constant.
        let info = CertificateInfo(derData: Data())
        XCTAssertEqual(
            info.sha256Fingerprint,
            "E3:B0:C4:42:98:FC:1C:14:9A:FB:F4:C8:99:6F:B9:24:"
                + "27:AE:41:E4:64:9B:93:4C:A4:95:99:1B:78:52:B8:55")
        XCTAssertNil(info.subject)
        XCTAssertEqual(info.byteCount, 0)
    }
}
