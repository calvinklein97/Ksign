//
//  AppleTVSettingsView.swift
//  CaliSign
//
//  atvloadly address, the Apple TVs paired there and the certificate of each.
//

import SwiftUI
import NimbleViews

struct AppleTVSettingsView: View {
	@ObservedObject private var _store = ATVStore.shared

	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)],
		animation: .snappy
	) private var _certificates: FetchedResults<CertificatePair>

	@State private var _address = ATVStore.shared.serverAddress
	@State private var _connectionText: String?
	@State private var _connectionOK = false
	@State private var _isLoading = false
	@State private var _loadError: String?
	/// Decoded profiles by certificate UUID, read once per appearance.
	@State private var _profiles: [String: Certificate] = [:]
	@State private var _isPairing = false

	var body: some View {
		Form {
			Section {
				TextField("192.168.178.10:5533", text: $_address)
					.keyboardType(.URL)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
					.onSubmit(_saveAddress)
				Button {
					_saveAddress()
					Task { await _testConnection() }
				} label: {
					HStack {
						Text(.localized("Test Connection"))
						Spacer()
						if _isLoading { ProgressView() }
					}
				}
				.disabled(_address.trimmingCharacters(in: .whitespaces).isEmpty || _isLoading)
				if let _connectionText {
					Label(_connectionText, systemImage: _connectionOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
						.font(.footnote)
						.foregroundStyle(_connectionOK ? Color.green : Color.red)
				}
			} header: {
				Text(.localized("atvloadly Server"))
			} footer: {
				Text(.localized("Address of atvloadly on your home server, for example 192.168.178.10:5533. Port 5533 is used when none is given. Keep atvloadly reachable only in your home network: it has no login."))
			}

			Section {
				Toggle(String.localized("Allow Missing Entitlements"), isOn: $_store.allowMissingEntitlements)
			} footer: {
				Text(.localized("Installs apps even when your profile does not grant everything they request, such as iCloud or App Groups. The app runs, but those features may not work."))
			}

			Section {
				if _store.devices.isEmpty {
					Text(.localized("No Apple TVs loaded yet."))
						.font(.footnote)
						.foregroundStyle(.secondary)
				}
				ForEach(_store.devices) { device in
					_deviceRow(device)
				}
				.onDelete { offsets in
					for index in offsets {
						_store.remove(udid: _store.devices[index].udid)
					}
				}
				Button {
					_isPairing = true
				} label: {
					Label(.localized("Pair New Apple TV"), systemImage: "plus.circle")
				}
				.disabled(!_store.hasServer)
				Button {
					Task { await _loadDevices() }
				} label: {
					Label(.localized("Load Apple TVs from atvloadly"), systemImage: "arrow.clockwise")
				}
				.disabled(!_store.hasServer || _isLoading)
				if let _loadError {
					Text(_loadError)
						.font(.footnote)
						.foregroundStyle(.red)
				}
			} header: {
				Text(.localized("Apple TVs"))
			} footer: {
				Text(.localized("Only certificates with a tvOS profile that lists the UDID of the Apple TV can be chosen. Put the Apple TV in pairing mode to pair it from here."))
			}
		}
		.navigationTitle(String.localized("Apple TV"))
		.navigationBarTitleDisplayMode(.inline)
		.sheet(isPresented: $_isPairing) {
			AppleTVPairView()
		}
		.onAppear(perform: _readProfiles)
		.onDisappear(perform: _saveAddress)
	}

	// MARK: Rows

	@ViewBuilder
	private func _deviceRow(_ device: ATVKnownDevice) -> some View {
		let eligible = _eligibleCertificates(for: device)
		VStack(alignment: .leading, spacing: 6) {
			HStack {
				Image(systemName: "appletv.fill")
				Text(device.name)
			}
			Text(device.udid)
				.font(.caption2.monospaced())
				.foregroundStyle(.secondary)
				.textSelection(.enabled)
			if eligible.isEmpty {
				Text(.localized("No matching tvOS certificate in CaliSign."))
					.font(.caption)
					.foregroundStyle(.orange)
			} else {
				Picker(String.localized("Certificate"), selection: Binding(
					get: { device.certificateUUID ?? "" },
					set: { _store.assign(certificateUUID: $0.isEmpty ? nil : $0, to: device.udid) }
				)) {
					Text(.localized("None")).tag("")
					ForEach(eligible, id: \.uuid) { cert in
						Text(_title(of: cert)).tag(cert.uuid ?? "")
					}
				}
			}
		}
		.padding(.vertical, 2)
	}

	// MARK: Actions

	private func _saveAddress() {
		let trimmed = _address.trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmed != _store.serverAddress {
			_store.serverAddress = trimmed
		}
	}

	@MainActor
	private func _testConnection() async {
		_isLoading = true
		defer { _isLoading = false }
		do {
			let client = try ATVClient.current()
			let version = try await client.version()
			let devices = try await client.devices()
			let count = devices.filter { $0.isAppleTV && $0.isPaired }.count
			_connectionOK = true
			_connectionText = String.localized("Connected to atvloadly %@, %d Apple TV(s) paired.", arguments: version, count)
			_store.merge(devices)
		} catch {
			_connectionOK = false
			_connectionText = error.localizedDescription
		}
	}

	@MainActor
	private func _loadDevices() async {
		_isLoading = true
		_loadError = nil
		defer { _isLoading = false }
		do {
			let devices = try await ATVClient.current().devices()
			_store.merge(devices)
			_readProfiles()
		} catch {
			_loadError = error.localizedDescription
		}
	}

	// MARK: Certificates

	private func _readProfiles() {
		var result: [String: Certificate] = [:]
		for cert in _certificates {
			guard let uuid = cert.uuid, let decoded = Storage.shared.getProvisionFileDecoded(for: cert) else { continue }
			result[uuid] = decoded
		}
		_profiles = result
	}

	private func _eligibleCertificates(for device: ATVKnownDevice) -> [CertificatePair] {
		_certificates.filter { cert in
			guard let uuid = cert.uuid, let profile = _profiles[uuid] else { return false }
			let isTVOS = profile.Platform.contains { $0.lowercased() == "tvos" }
			let listsDevice = profile.ProvisionsAllDevices == true ||
				(profile.ProvisionedDevices ?? []).contains { $0.caseInsensitiveCompare(device.udid) == .orderedSame }
			return isTVOS && listsDevice
		}
	}

	private func _title(of cert: CertificatePair) -> String {
		let name = cert.nickname ?? _profiles[cert.uuid ?? ""]?.Name ?? String.localized("Certificate")
		guard let expiration = cert.expiration else { return name }
		return "\(name) (\(expiration.formatted(date: .numeric, time: .omitted)))"
	}
}
