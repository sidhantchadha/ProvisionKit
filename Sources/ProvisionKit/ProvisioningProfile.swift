import Foundation

public enum ProvisioningProfileError: Error, CustomStringConvertible {
    case plistNotFound
    case malformedPlist(underlying: Error)
    case missingKey(String)

    public var description: String {
        switch self {
        case .plistNotFound:
            return "No XML plist found in the file. This does not look like a provisioning profile."
        case .malformedPlist(let underlying):
            return "Embedded plist could not be parsed: \(underlying)"
        case .missingKey(let key):
            return "Profile is missing the required '\(key)' key."
        }
    }
}

/// A parsed .mobileprovision / .provisionprofile file.
///
/// The file is a CMS-signed wrapper around an XML plist. ProvisionKit
/// extracts and parses the plist; it does not verify the CMS signature.
/// That is a deliberate scope line: signature verification belongs to
/// codesign, while making the contents inspectable in CI, diffs, and
/// scripts is the gap this fills.
public struct ProvisioningProfile: Equatable, Sendable {
    public let name: String
    public let uuid: String
    public let teamIdentifiers: [String]
    public let teamName: String?
    public let appIDName: String?
    public let creationDate: Date
    public let expirationDate: Date
    public let entitlements: Entitlements
    /// UDIDs the profile is limited to. Nil for App Store and enterprise
    /// profiles, which are not device-limited.
    public let provisionedDevices: [String]?
    public let provisionsAllDevices: Bool
    public let platform: [String]
    /// DER-encoded developer certificates embedded in the profile.
    public let developerCertificates: [Data]
    public let isXcodeManaged: Bool

    public init(data: Data) throws {
        let plist = try Self.extractPlist(from: data)
        guard let name = plist["Name"] as? String else {
            throw ProvisioningProfileError.missingKey("Name")
        }
        guard let uuid = plist["UUID"] as? String else {
            throw ProvisioningProfileError.missingKey("UUID")
        }
        guard let creation = plist["CreationDate"] as? Date else {
            throw ProvisioningProfileError.missingKey("CreationDate")
        }
        guard let expiration = plist["ExpirationDate"] as? Date else {
            throw ProvisioningProfileError.missingKey("ExpirationDate")
        }
        self.name = name
        self.uuid = uuid
        self.creationDate = creation
        self.expirationDate = expiration
        self.teamIdentifiers = plist["TeamIdentifier"] as? [String] ?? []
        self.teamName = plist["TeamName"] as? String
        self.appIDName = plist["AppIDName"] as? String
        self.entitlements = Entitlements(
            rawDictionary: plist["Entitlements"] as? [String: Any] ?? [:])
        self.provisionedDevices = plist["ProvisionedDevices"] as? [String]
        self.provisionsAllDevices = plist["ProvisionsAllDevices"] as? Bool ?? false
        self.platform = plist["Platform"] as? [String] ?? []
        self.developerCertificates = plist["DeveloperCertificates"] as? [Data] ?? []
        self.isXcodeManaged = plist["IsXcodeManaged"] as? Bool ?? false
    }

    public init(contentsOf url: URL) throws {
        try self.init(data: Data(contentsOf: url))
    }

    /// Finds the XML plist inside the CMS wrapper by its markers. The
    /// signed bytes before and after are ignored.
    static func extractPlist(from data: Data) throws -> [String: Any] {
        let startMarker = Data("<?xml".utf8)
        let endMarker = Data("</plist>".utf8)
        guard let start = data.range(of: startMarker)?.lowerBound,
              let end = data.range(of: endMarker)?.upperBound,
              start < end else {
            throw ProvisioningProfileError.plistNotFound
        }
        let plistData = data[start..<end]
        do {
            let object = try PropertyListSerialization.propertyList(
                from: plistData, options: [], format: nil)
            guard let dictionary = object as? [String: Any] else {
                throw ProvisioningProfileError.plistNotFound
            }
            return dictionary
        } catch let error as ProvisioningProfileError {
            throw error
        } catch {
            throw ProvisioningProfileError.malformedPlist(underlying: error)
        }
    }
}
