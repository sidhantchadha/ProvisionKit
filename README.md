# ProvisionKit

Inspect, diff, and expiry-check iOS provisioning profiles from the
command line and from Swift. Built for the moment signing breaks and the
error message says nothing useful: this tells you what is actually in
the profile.

## Command line

```sh
swift build -c release
.build/release/provisionlint inspect MyApp.mobileprovision
.build/release/provisionlint expiry MyApp.mobileprovision --warn-days 14
.build/release/provisionlint diff Old.mobileprovision New.mobileprovision
```

Exit codes are designed for CI: 0 clean, 1 findings (issues present,
entitlements differ, expiry warning), 2 usage error, 3 unreadable file.
A typical CI gate is one line:

```sh
provisionlint expiry Signing/AppStore.mobileprovision --warn-days 30
```

`inspect` prints name, UUID, team, app ID, profile type (development,
ad hoc, App Store, enterprise), dates, device count, every entitlement,
certificate SHA-256 fingerprints, and any issues it finds: expired or
expiring soon, wildcard app ID, development profile with no devices,
push environment mismatched with the profile type, missing certificates.

`diff` exists for the pull request where someone regenerates a profile.
Instead of a binary blob changing, the review shows exactly which
entitlements were added, removed, or changed.

## Library

```swift
import ProvisionKit

let profile = try ProvisioningProfile(contentsOf: url)
print(ProfileAnalyzer.classification(of: profile))
for issue in ProfileAnalyzer.issues(in: profile) {
    print(issue.description)
}
let changes = EntitlementsDiff.between(old.entitlements, new.entitlements)
```

## Design notes

- A .mobileprovision file is a CMS-signed wrapper around an XML plist.
  ProvisionKit extracts and parses the plist. It does not verify the CMS
  signature; that belongs to codesign. Making the contents inspectable
  in CI, diffs, and scripts is the gap this fills, and the scope line is
  stated plainly instead of implied.
- Entitlement values are normalized into a typed enum, so diffing is a
  plain equality check. Plist booleans and numbers both bridge to
  NSNumber; they are told apart by CF type ID, because get-task-allow
  false and the number 0 must never be confused.
- Classification uses the same signals Xcode uses: get-task-allow,
  device list, and the all-devices flag.
- Certificate fingerprints are SHA-256 over the DER bytes, formatted the
  way Keychain Access shows them, so they can be compared by eye.

## Requirements

macOS 13+ or iOS 16+, Swift 5.9+. No third-party dependencies.

## Tests

```sh
swift test
```

Or open `ProvisionKit.xcodeproj` in Xcode; the project and the Swift package share the same Sources and Tests folders.

Tests build synthetic profiles (a real plist wrapped in junk bytes, the
same shape as the signed original) and cover parsing, entitlement
accessors, boolean-versus-number handling, the classification matrix,
expiry math, issue detection, diffing, and fingerprint formatting.

## License

MIT. See [LICENSE](LICENSE).
