import CryptoKit
import Foundation
import Security

/// What can be said about an embedded developer certificate without a
/// full X.509 parser: its SHA-256 fingerprint (the value you compare
/// against Keychain Access or the developer portal) and its subject
/// summary when the Security framework can read it.
public struct CertificateInfo: Equatable, Sendable {
    public let sha256Fingerprint: String
    public let subject: String?
    public let byteCount: Int

    public init(derData: Data) {
        let digest = SHA256.hash(data: derData)
        self.sha256Fingerprint = digest
            .map { String(format: "%02X", $0) }
            .joined(separator: ":")
        self.byteCount = derData.count
        if let certificate = SecCertificateCreateWithData(nil, derData as CFData),
           let summary = SecCertificateCopySubjectSummary(certificate) {
            self.subject = summary as String
        } else {
            self.subject = nil
        }
    }
}

extension ProvisioningProfile {
    public var certificateInfos: [CertificateInfo] {
        developerCertificates.map(CertificateInfo.init(derData:))
    }
}
