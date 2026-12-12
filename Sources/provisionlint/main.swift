import Foundation
import ProvisionKit

// provisionlint: inspect, diff, and expiry-check provisioning profiles.
//
//   provisionlint inspect <profile>
//   provisionlint diff <old> <new>
//   provisionlint expiry <profile> [--warn-days N]
//
// Exit codes, designed for CI:
//   0  clean (no issues, no diff, not expiring)
//   1  findings (issues present, entitlements differ, expiry warning)
//   2  usage error
//   3  file could not be read or parsed

let usage = """
usage: provisionlint inspect <profile>
       provisionlint diff <old-profile> <new-profile>
       provisionlint expiry <profile> [--warn-days N]
"""

func fail(_ message: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

func loadProfile(_ path: String) -> ProvisioningProfile {
    do {
        return try ProvisioningProfile(contentsOf: URL(fileURLWithPath: path))
    } catch {
        fail("provisionlint: \(path): \(error)", code: 3)
    }
}

func isoDate(_ date: Date) -> String {
    ISO8601DateFormatter().string(from: date)
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard let command = arguments.first else { fail(usage, code: 2) }
let rest = Array(arguments.dropFirst())

switch command {
case "inspect":
    guard rest.count == 1 else { fail(usage, code: 2) }
    let profile = loadProfile(rest[0])
    let classification = ProfileAnalyzer.classification(of: profile)
    print("Name:         \(profile.name)")
    print("UUID:         \(profile.uuid)")
    print("Team:         \(profile.teamName ?? "-") (\(profile.teamIdentifiers.joined(separator: ", ")))")
    print("App ID:       \(profile.entitlements.applicationIdentifier ?? "-")")
    print("Type:         \(classification.rawValue)")
    print("Platform:     \(profile.platform.joined(separator: ", "))")
    print("Created:      \(isoDate(profile.creationDate))")
    print("Expires:      \(isoDate(profile.expirationDate))")
    if let devices = profile.provisionedDevices {
        print("Devices:      \(devices.count)")
    } else {
        print("Devices:      not device-limited")
    }
    print("Xcode managed: \(profile.isXcodeManaged ? "yes" : "no")")
    print("")
    print("Entitlements:")
    for key in profile.entitlements.values.keys.sorted() {
        print("  \(key) = \(profile.entitlements.values[key]!.rendered)")
    }
    print("")
    print("Certificates:")
    for info in profile.certificateInfos {
        print("  SHA-256 \(info.sha256Fingerprint)")
        if let subject = info.subject {
            print("  Subject \(subject)")
        }
    }
    let issues = ProfileAnalyzer.issues(in: profile)
    if !issues.isEmpty {
        print("")
        print("Issues:")
        for issue in issues {
            print("  - \(issue.description)")
        }
        exit(1)
    }

case "diff":
    guard rest.count == 2 else { fail(usage, code: 2) }
    let old = loadProfile(rest[0])
    let new = loadProfile(rest[1])
    if old.uuid != new.uuid {
        print("UUID: \(old.uuid) -> \(new.uuid)")
    }
    if old.expirationDate != new.expirationDate {
        print("Expires: \(isoDate(old.expirationDate)) -> \(isoDate(new.expirationDate))")
    }
    let changes = EntitlementsDiff.between(old.entitlements, new.entitlements)
    if changes.isEmpty {
        print("Entitlements unchanged.")
    } else {
        print("Entitlement changes:")
        for change in changes {
            print("  \(change.rendered)")
        }
        exit(1)
    }

case "expiry":
    var warnDays = 30
    var paths: [String] = []
    var index = 0
    while index < rest.count {
        if rest[index] == "--warn-days" {
            index += 1
            guard index < rest.count, let parsed = Int(rest[index]), parsed >= 0 else {
                fail("--warn-days needs a non-negative integer", code: 2)
            }
            warnDays = parsed
        } else {
            paths.append(rest[index])
        }
        index += 1
    }
    guard paths.count == 1 else { fail(usage, code: 2) }
    let profile = loadProfile(paths[0])
    switch ProfileAnalyzer.expiryStatus(of: profile, warnWithinDays: warnDays) {
    case .valid(let days):
        print("\(profile.name): valid, \(days) day(s) remaining (expires \(isoDate(profile.expirationDate)))")
    case .expiringSoon(let days):
        print("\(profile.name): expires in \(days) day(s) on \(isoDate(profile.expirationDate))")
        exit(1)
    case .expired(let days):
        print("\(profile.name): expired \(days) day(s) ago on \(isoDate(profile.expirationDate))")
        exit(1)
    }

case "--help", "-h", "help":
    print(usage)

default:
    fail("unknown command '\(command)'\n\(usage)", code: 2)
}
