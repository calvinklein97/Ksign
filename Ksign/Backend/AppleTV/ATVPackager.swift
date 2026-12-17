//
//  ATVPackager.swift
//  CaliSign
//
//  Finds tvOS apps in the Library and packs them as unsigned IPAs for atvloadly.
//

import Foundation
import Zip

enum ATVPackagerError: LocalizedError {
	case appMissing

	var errorDescription: String? {
		switch self {
		case .appMissing: return .localized("The app files could not be found.")
		}
	}
}

enum ATVPackager {
	/// True when the app bundle is built for tvOS.
	static func isTVOSApp(_ app: AppInfoPresentable) -> Bool {
		guard let appURL = Storage.shared.getAppDirectory(for: app) else { return false }
		return isTVOSBundle(at: appURL)
	}

	static func isTVOSBundle(at appURL: URL) -> Bool {
		let plistURL = appURL.appendingPathComponent("Info.plist")
		guard
			let data = try? Data(contentsOf: plistURL),
			let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
		else {
			return false
		}
		if let platform = plist["DTPlatformName"] as? String, platform.lowercased().hasPrefix("appletv") {
			return true
		}
		if let platforms = plist["CFBundleSupportedPlatforms"] as? [String],
		   platforms.contains(where: { $0.lowercased().hasPrefix("appletv") }) {
			return true
		}
		if let families = plist["UIDeviceFamily"] as? [Int], families.contains(3) {
			return true
		}
		return false
	}

	/// Packs the app into `Payload/<name>.app` inside a new IPA in the temporary
	/// directory. The caller deletes the returned file when done.
	static func makeIPA(for app: AppInfoPresentable) async throws -> URL {
		guard let appURL = Storage.shared.getAppDirectory(for: app) else {
			throw ATVPackagerError.appMissing
		}
		return try await Task.detached(priority: .userInitiated) {
			let fileManager = FileManager.default
			let workDir = fileManager.temporaryDirectory
				.appendingPathComponent("ATVPackage_\(UUID().uuidString)", isDirectory: true)
			let payload = workDir.appendingPathComponent("Payload", isDirectory: true)
			try fileManager.createDirectory(at: payload, withIntermediateDirectories: true)
			try fileManager.copyItem(at: appURL, to: payload.appendingPathComponent(appURL.lastPathComponent))

			let zipURL = workDir.appendingPathComponent("Archive.zip")
			try Zip.zipFiles(paths: [payload], zipFilePath: zipURL, password: nil, progress: nil)

			let ipaURL = fileManager.temporaryDirectory
				.appendingPathComponent("ATV_\(UUID().uuidString).ipa")
			try fileManager.moveItem(at: zipURL, to: ipaURL)
			try? fileManager.removeItem(at: workDir)
			return ipaURL
		}.value
	}
}
