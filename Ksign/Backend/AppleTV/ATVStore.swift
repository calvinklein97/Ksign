//
//  ATVStore.swift
//  CaliSign
//
//  Settings of the Apple TV feature: the atvloadly address and which
//  certificate belongs to which Apple TV. Stored in UserDefaults, so the
//  Core Data model stays untouched.
//

import Foundation
import Combine

/// An Apple TV as CaliSign remembers it. The UDID is the stable key;
/// atvloadly's device id can change after re-pairing and is refreshed from the server.
struct ATVKnownDevice: Codable, Hashable, Identifiable {
	var udid: String
	var name: String
	var deviceID: String
	/// UUID of the assigned `CertificatePair`, nil when none is assigned.
	var certificateUUID: String?

	var id: String { udid }
}

final class ATVStore: ObservableObject {
	static let shared = ATVStore()

	static let serverAddressKey = "CaliSign.appleTV.serverAddress"
	private static let _devicesKey = "CaliSign.appleTV.devices"

	@Published var serverAddress: String {
		didSet { UserDefaults.standard.set(serverAddress, forKey: Self.serverAddressKey) }
	}

	static let allowMissingEntitlementsKey = "CaliSign.appleTV.allowMissingEntitlements"

	/// Sign even when the profile does not grant every entitlement the app
	/// requests (iCloud, App Groups …). Those features may not work, the app does.
	@Published var allowMissingEntitlements: Bool {
		didSet { UserDefaults.standard.set(allowMissingEntitlements, forKey: Self.allowMissingEntitlementsKey) }
	}

	@Published private(set) var devices: [ATVKnownDevice] = []

	private init() {
		serverAddress = UserDefaults.standard.string(forKey: Self.serverAddressKey) ?? ""
		allowMissingEntitlements = UserDefaults.standard.object(forKey: Self.allowMissingEntitlementsKey) as? Bool ?? true
		if
			let data = UserDefaults.standard.data(forKey: Self._devicesKey),
			let decoded = try? JSONDecoder().decode([ATVKnownDevice].self, from: data)
		{
			devices = decoded
		}
	}

	var hasServer: Bool {
		!serverAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
	}

	func device(udid: String) -> ATVKnownDevice? {
		devices.first { $0.udid.caseInsensitiveCompare(udid) == .orderedSame }
	}

	/// Merges the Apple TVs paired in atvloadly into the known list. Known
	/// devices keep their certificate; devices that disappeared stay listed
	/// (they may be switched off) until removed.
	func merge(_ remote: [ATVDevice]) {
		var updated = devices
		for device in remote where device.isAppleTV && device.isPaired {
			if let index = updated.firstIndex(where: { $0.udid.caseInsensitiveCompare(device.udid) == .orderedSame }) {
				updated[index].name = device.name
				updated[index].deviceID = device.id
			} else {
				updated.append(ATVKnownDevice(udid: device.udid, name: device.name, deviceID: device.id, certificateUUID: nil))
			}
		}
		_save(updated)
	}

	func assign(certificateUUID: String?, to udid: String) {
		var updated = devices
		guard let index = updated.firstIndex(where: { $0.udid == udid }) else { return }
		updated[index].certificateUUID = certificateUUID
		_save(updated)
	}

	func remove(udid: String) {
		_save(devices.filter { $0.udid != udid })
	}

	private func _save(_ list: [ATVKnownDevice]) {
		let sorted = list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
		devices = sorted
		if let data = try? JSONEncoder().encode(sorted) {
			UserDefaults.standard.set(data, forKey: Self._devicesKey)
		}
	}
}
