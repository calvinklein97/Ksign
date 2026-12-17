//
//  AppleTVPairView.swift
//  CaliSign
//
//  Pair a new Apple TV with atvloadly without opening its web page.
//

import SwiftUI
import NimbleViews

struct AppleTVPairView: View {
	@Environment(\.dismiss) private var _dismiss
	@StateObject private var _session = ATVPairingSession()

	@State private var _candidates: [ATVDevice] = []
	@State private var _isScanning = false
	@State private var _scanError: String?
	@State private var _selected: ATVDevice?
	@State private var _pin = ""

	var body: some View {
		NBNavigationView(.localized("Pair Apple TV"), displayMode: .inline) {
			Form {
				if let device = _selected {
					_pairingSection(device)
				} else {
					_instructionsSection()
					_devicesSection()
				}
			}
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(.localized("Close")) {
						_session.cancel()
						_dismiss()
					}
				}
			}
			.task { await _scan() }
			.onDisappear { _session.cancel() }
		}
	}

	// MARK: Sections

	@ViewBuilder
	private func _instructionsSection() -> some View {
		Section {
			Label(.localized("On the Apple TV open Settings → Remotes and Devices → Remote App and Devices and stay on that screen."), systemImage: "appletv")
				.font(.footnote)
		}
	}

	@ViewBuilder
	private func _devicesSection() -> some View {
		Section {
			if _candidates.isEmpty && !_isScanning {
				Text(.localized("No Apple TV in pairing mode found."))
					.font(.footnote)
					.foregroundStyle(.secondary)
			}
			ForEach(_candidates) { device in
				Button {
					_startPairing(device)
				} label: {
					HStack {
						Image(systemName: "appletv")
						VStack(alignment: .leading) {
							Text(device.name).foregroundStyle(.primary)
							if let ip = device.ip, !ip.isEmpty {
								Text(ip).font(.caption).foregroundStyle(.secondary)
							}
						}
						Spacer()
						Image(systemName: "chevron.right").foregroundStyle(.tertiary)
					}
				}
			}
			Button {
				Task { await _scan() }
			} label: {
				HStack {
					Label(.localized("Search Again"), systemImage: "arrow.clockwise")
					Spacer()
					if _isScanning { ProgressView() }
				}
			}
			.disabled(_isScanning)
			if let _scanError {
				Text(_scanError).font(.footnote).foregroundStyle(.red)
			}
		} header: {
			Text(.localized("Apple TVs ready to pair"))
		}
	}

	@ViewBuilder
	private func _pairingSection(_ device: ATVDevice) -> some View {
		Section {
			HStack {
				Image(systemName: "appletv.fill")
				Text(device.name)
			}
			switch _session.state {
			case .idle, .connecting:
				HStack {
					ProgressView()
					Text(.localized("Connecting to the Apple TV…")).foregroundStyle(.secondary)
				}
			case .waitingForPIN, .confirming:
				TextField(String.localized("PIN shown on the TV"), text: $_pin)
					.keyboardType(.numberPad)
					.font(.title2.monospacedDigit())
					.onChange(of: _pin) { value in
						let digits = String(value.filter(\.isNumber).prefix(6))
						if digits != value { _pin = digits }
					}
				Button {
					_session.submit(pin: _pin)
				} label: {
					HStack {
						Text(.localized("Pair"))
						Spacer()
						if _session.state == .confirming { ProgressView() }
					}
				}
				.disabled(_pin.count < 4 || _session.state == .confirming)
			case .success:
				Label(.localized("Paired. Now assign a certificate to it."), systemImage: "checkmark.circle.fill")
					.foregroundStyle(.green)
				Button(.localized("Done")) { _dismiss() }
			case .failed(let message):
				Label(message, systemImage: "xmark.octagon.fill")
					.foregroundStyle(.red)
				Button(.localized("Try Again")) {
					_startPairing(device)
				}
				Button(.localized("Back")) {
					_session.cancel()
					_selected = nil
				}
			}
		} footer: {
			Text(.localized("Keep the Apple TV on the pairing screen until the PIN appears."))
		}
		.onChange(of: _session.state) { state in
			if state == .success {
				Task { await _refreshKnownDevices() }
			}
		}
	}

	// MARK: Actions

	@MainActor
	private func _scan() async {
		_isScanning = true
		_scanError = nil
		defer { _isScanning = false }
		do {
			let devices = try await ATVClient.current().scan()
			_candidates = devices.filter { $0.isAppleTV && !$0.isPaired }
			ATVStore.shared.merge(devices)
		} catch {
			_scanError = error.localizedDescription
		}
	}

	private func _startPairing(_ device: ATVDevice) {
		do {
			let client = try ATVClient.current()
			_pin = ""
			_selected = device
			_session.start(deviceID: device.id, client: client)
		} catch {
			_scanError = error.localizedDescription
		}
	}

	@MainActor
	private func _refreshKnownDevices() async {
		if let devices = try? await ATVClient.current().devices() {
			ATVStore.shared.merge(devices)
		}
	}
}
