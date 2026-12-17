//
//  AppleTVInstallSheet.swift
//  CaliSign
//
//  Choose the Apple TVs for one or more tvOS apps and start the installation.
//

import SwiftUI
import NimbleViews

struct AppleTVInstallSheet: View {
	@Environment(\.dismiss) private var _dismiss
	@ObservedObject private var _store = ATVStore.shared

	let apps: [Imported]
	var onStart: () -> Void = {}

	@State private var _chosen: Set<String> = []

	private var _ready: [ATVKnownDevice] {
		_store.devices.filter { $0.certificateUUID != nil }
	}

	private var _withoutCertificate: [ATVKnownDevice] {
		_store.devices.filter { $0.certificateUUID == nil }
	}

	var body: some View {
		NBNavigationView(.localized("Install on Apple TV"), displayMode: .inline) {
			List {
				Section {
					ForEach(apps, id: \.uuid) { app in
						HStack(spacing: 10) {
							FRAppIconView(app: app, size: 36)
							Text(app.name ?? String.localized("Unknown"))
							Spacer()
							Text(app.version ?? "")
								.font(.caption)
								.foregroundStyle(.secondary)
						}
					}
				} header: {
					Text(.localized("Apps"))
				}

				Section {
					ForEach(_ready) { device in
						Button {
							if _chosen.contains(device.udid) {
								_chosen.remove(device.udid)
							} else {
								_chosen.insert(device.udid)
							}
						} label: {
							HStack {
								Image(systemName: "appletv")
								Text(device.name)
									.foregroundStyle(.primary)
								Spacer()
								if _chosen.contains(device.udid) {
									Image(systemName: "checkmark")
										.foregroundStyle(.tint)
								}
							}
						}
					}
					ForEach(_withoutCertificate) { device in
						HStack {
							Image(systemName: "appletv")
							Text(device.name)
							Spacer()
							Text(.localized("No certificate"))
								.font(.caption)
						}
						.foregroundStyle(.secondary)
					}
				} header: {
					Text(.localized("Apple TVs"))
				} footer: {
					if _ready.isEmpty {
						Text(.localized("Assign a certificate to an Apple TV in Settings → Apple TV first."))
					}
				}
			}
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(.localized("Cancel")) { _dismiss() }
				}
				ToolbarItem(placement: .confirmationAction) {
					Button(.localized("Install")) {
						let devices = _ready.filter { _chosen.contains($0.udid) }
						ATVInstallManager.shared.enqueue(apps: apps, devices: devices)
						onStart()
						_dismiss()
					}
					.disabled(_chosen.isEmpty)
				}
			}
			.onAppear {
				_chosen = Set(_ready.map(\.udid))
			}
		}
	}
}
