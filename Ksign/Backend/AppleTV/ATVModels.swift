//
//  ATVModels.swift
//  CaliSign
//
//  Models of the atvloadly HTTP API (https://github.com/bitxeno/atvloadly),
//  as served by atvloadly v0.9.x. Only the fields CaliSign uses are decoded.
//

import Foundation

/// Envelope of every atvloadly API answer: `code` 200 is success.
struct ATVResponse<T: Decodable>: Decodable {
	let code: Int
	let msg: String?
	let data: T?
}

/// Envelope used when only `code` and `msg` matter.
struct ATVEmpty: Decodable {}

/// A device known to atvloadly (`GET /api/devices`).
struct ATVDevice: Decodable, Identifiable, Hashable {
	let id: String
	let name: String
	let udid: String
	let ip: String?
	let status: String?
	let deviceClass: String?
	let productType: String?
	let productVersion: String?
	let message: String?

	enum CodingKeys: String, CodingKey {
		case id, name, udid, ip, status, message
		case deviceClass = "device_class"
		case productType = "product_type"
		case productVersion = "product_version"
	}

	var isAppleTV: Bool {
		(deviceClass ?? "AppleTV") == "AppleTV"
	}

	var isPaired: Bool {
		status == "paired"
	}
}

/// An external signing identity imported into atvloadly
/// (`GET /api/signing/identities`).
struct ATVSigningIdentity: Decodable, Identifiable, Hashable {
	let id: UInt
	let name: String?
	let certificateSHA256: String
	let certificateCommonName: String?
	let profileUUID: String
	let profileName: String?
	let profilePlatforms: [String]?
	let expiresAt: Date?
	let appCount: Int?

	enum CodingKeys: String, CodingKey {
		case id, name
		case certificateSHA256 = "certificate_sha256"
		case certificateCommonName = "certificate_common_name"
		case profileUUID = "profile_uuid"
		case profileName = "profile_name"
		case profilePlatforms = "profile_platforms"
		case expiresAt = "expires_at"
		case appCount = "app_count"
	}
}

/// One finished install run (`GET /api/activity/logs`).
struct ATVActivityEntry: Decodable, Hashable {
	let runID: String
	let appName: String?
	let customName: String?
	let device: String?
	let version: String?
	let finishedAt: Date?
	let status: String?

	enum CodingKeys: String, CodingKey {
		case runID = "run_id"
		case appName = "app_name"
		case customName = "custom_name"
		case device, version, status
		case finishedAt = "finished_at"
	}

	var succeeded: Bool { status == "success" }
}

struct ATVActivityPage: Decodable {
	let entries: [ATVActivityEntry]
	let total: Int?
}

/// An install queued or running in atvloadly (`GET /api/apps/installing`).
struct ATVInstallingApp: Decodable, Hashable {
	let ipaName: String?
	let udid: String?
	let bundleIdentifier: String?

	enum CodingKeys: String, CodingKey {
		case udid
		case ipaName = "ipa_name"
		case bundleIdentifier = "bundle_identifier"
	}
}

struct ATVVersion: Decodable {
	let version: String?

	init(from decoder: Decoder) throws {
		// `/api/version` answers a plain string; accept an object too.
		if let single = try? decoder.singleValueContainer(), let value = try? single.decode(String.self) {
			version = value
			return
		}
		let container = try decoder.container(keyedBy: CodingKeys.self)
		version = try container.decodeIfPresent(String.self, forKey: .version)
	}

	enum CodingKeys: String, CodingKey { case version }
}
