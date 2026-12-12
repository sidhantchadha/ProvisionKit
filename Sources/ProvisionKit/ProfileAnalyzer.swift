import Foundation

/// What kind of distribution a profile is for, derived from the same
/// signals Xcode and codesign use: get-task-allow, device list, and the
/// all-devices flag.
public enum ProfileClassification: String, Equatable, Sendable {
    case development
    case adHoc
    case appStore
    case enterprise
}

public enum ExpiryStatus: Equatable, Sendable {
    case valid(daysRemaining: Int)
    case expiringSoon(daysRemaining: Int)
    case expired(daysAgo: Int)
}

/// A finding worth failing a CI job over, or at least printing loudly.
public enum ProfileIssue: Equatable, Sendable, CustomStringConvertible {
    case expired(daysAgo: Int)
    case expiringSoon(daysRemaining: Int)
    case wildcardAppID(String)
    case developmentProfileWithoutDevices
    case pushEnvironmentMismatch(classification: ProfileClassification, apsEnvironment: String)
    case noDeveloperCertificates

    public var description: String {
        switch self {
        case .expired(let days):
            return "Profile expired \(days) day(s) ago. Builds signed with it will not install."
        case .expiringSoon(let days):
            return "Profile expires in \(days) day(s). Regenerate before it breaks a release."
        case .wildcardAppID(let appID):
            return "Wildcard application identifier (\(appID)). Capabilities that need an explicit App ID will not work."
        case .developmentProfileWithoutDevices:
            return "Development profile with no provisioned devices. It cannot install on anything."
        case .pushEnvironmentMismatch(let classification, let environment):
            return "aps-environment is '\(environment)' on a \(classification.rawValue) profile. Push notifications will silently fail."
        case .noDeveloperCertificates:
            return "Profile embeds no developer certificates."
        }
    }
}

public enum ProfileAnalyzer {
    public static func classification(of profile: ProvisioningProfile) -> ProfileClassification {
        if profile.provisionsAllDevices {
            return .enterprise
        }
        if profile.entitlements.getTaskAllow {
            return .development
        }
        if profile.provisionedDevices != nil {
            return .adHoc
        }
        return .appStore
    }

    public static func expiryStatus(
        of profile: ProvisioningProfile,
        now: Date = Date(),
        warnWithinDays: Int = 30
    ) -> ExpiryStatus {
        let seconds = profile.expirationDate.timeIntervalSince(now)
        let days = Int((seconds / 86_400).rounded(.down))
        if seconds < 0 {
            return .expired(daysAgo: -days)
        }
        if days <= warnWithinDays {
            return .expiringSoon(daysRemaining: days)
        }
        return .valid(daysRemaining: days)
    }

    public static func issues(
        in profile: ProvisioningProfile,
        now: Date = Date(),
        warnWithinDays: Int = 30
    ) -> [ProfileIssue] {
        var issues: [ProfileIssue] = []
        switch expiryStatus(of: profile, now: now, warnWithinDays: warnWithinDays) {
        case .expired(let days):
            issues.append(.expired(daysAgo: days))
        case .expiringSoon(let days):
            issues.append(.expiringSoon(daysRemaining: days))
        case .valid:
            break
        }
        if profile.entitlements.isWildcard,
           let appID = profile.entitlements.applicationIdentifier {
            issues.append(.wildcardAppID(appID))
        }
        let classification = classification(of: profile)
        if classification == .development,
           (profile.provisionedDevices ?? []).isEmpty {
            issues.append(.developmentProfileWithoutDevices)
        }
        if let aps = profile.entitlements.apsEnvironment {
            let expected = classification == .development ? "development" : "production"
            if aps != expected {
                issues.append(.pushEnvironmentMismatch(
                    classification: classification, apsEnvironment: aps))
            }
        }
        if profile.developerCertificates.isEmpty {
            issues.append(.noDeveloperCertificates)
        }
        return issues
    }
}

/// One entitlement difference between two profiles.
public struct EntitlementChange: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case added
        case removed
        case changed
    }

    public let key: String
    public let kind: Kind
    public let oldValue: EntitlementValue?
    public let newValue: EntitlementValue?

    public var rendered: String {
        switch kind {
        case .added:
            return "+ \(key) = \(newValue?.rendered ?? "")"
        case .removed:
            return "- \(key) = \(oldValue?.rendered ?? "")"
        case .changed:
            return "~ \(key): \(oldValue?.rendered ?? "") -> \(newValue?.rendered ?? "")"
        }
    }
}

public enum EntitlementsDiff {
    /// Differences that turn `old` into `new`, sorted by key. This is the
    /// diff you want in a pull request when a profile is regenerated: it
    /// shows exactly which capabilities changed, instead of a binary blob
    /// changing.
    public static func between(
        _ old: Entitlements, _ new: Entitlements
    ) -> [EntitlementChange] {
        let keys = Set(old.values.keys).union(new.values.keys).sorted()
        return keys.compactMap { key in
            switch (old.values[key], new.values[key]) {
            case (.none, .some(let value)):
                return EntitlementChange(key: key, kind: .added, oldValue: nil, newValue: value)
            case (.some(let value), .none):
                return EntitlementChange(key: key, kind: .removed, oldValue: value, newValue: nil)
            case (.some(let oldValue), .some(let newValue)) where oldValue != newValue:
                return EntitlementChange(key: key, kind: .changed, oldValue: oldValue, newValue: newValue)
            default:
                return nil
            }
        }
    }
}
