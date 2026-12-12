import Foundation

/// A typed, comparable view of one entitlement value.
///
/// Plist values arrive as `Any`; normalizing them into an enum makes
/// diffing two profiles a plain equality check instead of a pile of
/// casts, and gives every value a stable string rendering for reports.
public enum EntitlementValue: Equatable, Sendable {
    case string(String)
    case bool(Bool)
    case number(Double)
    case array([EntitlementValue])
    case dictionary([String: EntitlementValue])
    case data(byteCount: Int)

    public init(any value: Any) {
        // Plist booleans and numbers both bridge to NSNumber. The CF type
        // ID is the reliable way to tell true/false apart from 1/0, and
        // it must be checked before the NSNumber cast swallows both.
        if CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID(),
           let bool = value as? Bool {
            self = .bool(bool)
        } else if let string = value as? String {
            self = .string(string)
        } else if let number = value as? NSNumber {
            self = .number(number.doubleValue)
        } else if let array = value as? [Any] {
            self = .array(array.map(EntitlementValue.init(any:)))
        } else if let dictionary = value as? [String: Any] {
            self = .dictionary(dictionary.mapValues(EntitlementValue.init(any:)))
        } else if let data = value as? Data {
            self = .data(byteCount: data.count)
        } else {
            self = .string(String(describing: value))
        }
    }

    public var rendered: String {
        switch self {
        case .string(let string):
            return string
        case .bool(let bool):
            return bool ? "true" : "false"
        case .number(let number):
            return number == number.rounded()
                ? String(Int(number)) : String(number)
        case .array(let values):
            return "[" + values.map(\.rendered).joined(separator: ", ") + "]"
        case .dictionary(let dictionary):
            let pairs = dictionary.keys.sorted().map {
                "\($0): \(dictionary[$0]!.rendered)"
            }
            return "{" + pairs.joined(separator: ", ") + "}"
        case .data(let byteCount):
            return "<\(byteCount) bytes>"
        }
    }

    public var stringValue: String? {
        if case .string(let string) = self { return string }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let bool) = self { return bool }
        return nil
    }

    public var stringArrayValue: [String]? {
        guard case .array(let values) = self else { return nil }
        let strings = values.compactMap(\.stringValue)
        return strings.count == values.count ? strings : nil
    }
}

/// The entitlements dictionary from a provisioning profile, with typed
/// accessors for the keys that decide whether signing works.
public struct Entitlements: Equatable, Sendable {
    public let values: [String: EntitlementValue]

    public init(values: [String: EntitlementValue]) {
        self.values = values
    }

    public init(rawDictionary: [String: Any]) {
        self.values = rawDictionary.mapValues(EntitlementValue.init(any:))
    }

    public var applicationIdentifier: String? {
        values["application-identifier"]?.stringValue
    }

    /// The bundle ID portion of the application identifier, after the
    /// team prefix. A trailing `*` means a wildcard profile.
    public var bundleIdentifier: String? {
        guard let appID = applicationIdentifier,
              let dot = appID.firstIndex(of: ".") else { return nil }
        return String(appID[appID.index(after: dot)...])
    }

    public var isWildcard: Bool {
        bundleIdentifier?.contains("*") ?? false
    }

    public var teamIdentifier: String? {
        values["com.apple.developer.team-identifier"]?.stringValue
    }

    public var apsEnvironment: String? {
        values["aps-environment"]?.stringValue
    }

    public var getTaskAllow: Bool {
        values["get-task-allow"]?.boolValue ?? false
    }

    public var keychainAccessGroups: [String] {
        values["keychain-access-groups"]?.stringArrayValue ?? []
    }

    public var associatedDomains: [String] {
        values["com.apple.developer.associated-domains"]?.stringArrayValue ?? []
    }

    public var appGroups: [String] {
        values["com.apple.security.application-groups"]?.stringArrayValue ?? []
    }
}
