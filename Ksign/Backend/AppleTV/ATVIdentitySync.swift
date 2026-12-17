//
//  ATVIdentitySync.swift
//  CaliSign
//
//  Keeps atvloadly's signing identities in step with CaliSign's certificates.
//  atvloadly identifies an identity by the SHA-256 of its certificate plus the
//  UUID of its profile; CaliSign computes both from its own files, so it never
//  has to remember atvloadly's ids.
//

import Foundation
import Security
import CryptoKit

enum ATVIdentityError: LocalizedError {
	case missingFiles
	case unreadableP12(OSStatus)
	case unreadableProfile
	case notTVOS
	case deviceMissing(String)

	var errorDescription: String? {
		switch self {
		case .missingFiles:
			return .localized("The certificate files (.p12 or .mobileprovision) are missing.")
		case .unreadableP12(let status):
			return .localized("The .p12 could not be opened (error %d). Check the password.", arguments: Int(status))
		case .unreadableProfile:
			return .localized("The provisioning profile could not be read.")
		case .notTVOS:
			return .localized("This certificate has no tvOS provisioning profile.")
		case .deviceMissing(let name):
			return .localized("The profile does not include the UDID of %@.", arguments: name)
		}
	}
}

/// What CaliSign knows about one of its certificates, as atvloadly needs it.
struct ATVCertificateMaterial {
	let p12: Data
	let password: String
	let profile: Data
	let decodedProfile: Certificate
	let certificateSHA256: String

	var profileUUID: String { decodedProfile.UUID }
	var isTVOS: Bool { decodedProfile.Platform.contains { $0.lowercased() == "tvos" } }

	func provisions(udid: String) -> Bool {
		if decodedProfile.ProvisionsAllDevices == true { return true }
		return (decodedProfile.ProvisionedDevices ?? []).contains { $0.caseInsensitiveCompare(udid) == .orderedSame }
	}
}

enum ATVIdentitySync {
	/// Reads the .p12, password and profile of a CaliSign certificate.
	static func material(for cert: CertificatePair) throws -> ATVCertificateMaterial {
		guard
			let p12URL = Storage.shared.getFile(.certificate, from: cert),
			let profileURL = Storage.shared.getFile(.provision, from: cert),
			let p12 = try? Data(contentsOf: p12URL),
			let profile = try? Data(contentsOf: profileURL)
		else {
			throw ATVIdentityError.missingFiles
		}
		guard let decoded = CertificateReader.parseData(profile) else {
			throw ATVIdentityError.unreadableProfile
		}
		let password = cert.password ?? ""
		let sha256 = try certificateSHA256(p12: p12, password: password)
		return ATVCertificateMaterial(
			p12: p12,
			password: password,
			profile: profile,
			decodedProfile: decoded,
			certificateSHA256: sha256
		)
	}

	/// Checks that a certificate can be used for an Apple TV.
	static func validate(_ material: ATVCertificateMaterial, for device: ATVKnownDevice) throws {
		guard material.isTVOS else { throw ATVIdentityError.notTVOS }
		guard material.provisions(udid: device.udid) else { throw ATVIdentityError.deviceMissing(device.name) }
	}

	/// SHA-256 (lowercase hex) of the DER certificate inside a .p12.
	static func certificateSHA256(p12: Data, password: String) throws -> String {
		let options = [kSecImportExportPassphrase as String: password] as CFDictionary
		var items: CFArray?
		let status = SecPKCS12Import(p12 as CFData, options, &items)
		guard
			status == errSecSuccess,
			let array = items as? [[String: Any]],
			let first = array.first,
			let identityRef = first[kSecImportItemIdentity as String]
		else {
			throw ATVIdentityError.unreadableP12(status)
		}
		// swiftlint:disable:next force_cast
		let identity = identityRef as! SecIdentity
		var certificate: SecCertificate?
		let copyStatus = SecIdentityCopyCertificate(identity, &certificate)
		guard copyStatus == errSecSuccess, let certificate else {
			throw ATVIdentityError.unreadableP12(copyStatus)
		}
		let der = SecCertificateCopyData(certificate) as Data
		return SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
	}

	/// Returns the atvloadly identity for a certificate, importing it first
	/// when atvloadly does not have it yet.
	static func ensureIdentity(
		for material: ATVCertificateMaterial,
		name: String,
		client: ATVClient,
		known: [ATVSigningIdentity]? = nil
	) async throws -> ATVSigningIdentity {
		let identities: [ATVSigningIdentity]
		if let known {
			identities = known
		} else {
			identities = try await client.identities()
		}
		if let match = identities.first(where: {
			$0.certificateSHA256.caseInsensitiveCompare(material.certificateSHA256) == .orderedSame &&
			$0.profileUUID.caseInsensitiveCompare(material.profileUUID) == .orderedSame
		}) {
			return match
		}
		return try await client.importIdentity(
			name: name,
			p12: material.p12,
			password: material.password,
			profile: material.profile
		)
	}
}
