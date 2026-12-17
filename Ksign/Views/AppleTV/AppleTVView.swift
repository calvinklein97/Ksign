//
//  AppleTVView.swift
//  CaliSign
//
//  The Apple TV tab: tvOS apps from the Library, installed on the Apple TVs
//  at home through atvloadly on the home server.
//

import SwiftUI
import NimbleViews

struct AppleTVView: View {
	@ObservedObject private var _store = ATVStore.shared
	@ObservedObject private var _manager = ATVInstallManager.shared

	@FetchRequest(
		entity: Imported.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \Imported.date, ascending: false)],
		animation: .snappy
	) private var _importedApps: FetchedResults<Imported>

	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)],
		animation: .snappy
	) private var _certificates: FetchedResults<CertificatePair>

	/// UUIDs of the Library apps built for tvOS (reading Info.plist is cached).
	@State private var _tvOSAppIDs: Set<String> = []
	@State private var _isSelecting = false
	@State private var _selectedIDs: Set<String> = []
	@State private var _installRequest: ATVInstallRequest?

	private var _tvOSApps: [Imported] {
		_importedApps.filter { _tvOSAppIDs.contains($0.uuid ?? "") }
	}

	var body: some View {
		NBNavigationView(.localized("Apple TV")) {
			List {
				if !_store.hasServer {
					Section {
						NavigationLink(destination: AppleTVSettingsView()) {
							Label(.localized("Set up atvloadly"), systemImage: "server.rack")
						}
					} footer: {
						Text(.localized("Enter the address of atvloadly on your home server and assign a certificate to each Apple TV."))
					}
				}

				_devicesSection()

				if !_manager.jobs.isEmpty {
					_jobsSection()
				}

				_appsSection()
			}
			.toolbar {
				ToolbarItem(placement: .navigationBarLeading) {
					NavigationLink(destination: AppleTVSettingsView()) {
						Image(systemName: "gearshape")
					}
				}
				ToolbarItem(placement: .navigationBarTrailing) {
					if !_tvOSApps.isEmpty {
						Button(_isSelecting ? String.localized("Done") : String.localized("Select")) {
							_isSelecting.toggle()
							if !_isSelecting { _selectedIDs.removeAll() }
						}
					}
				}
				ToolbarItemGroup(placement: .bottomBar) {
					if _isSelecting {
						Button(_selectedIDs.count == _tvOSApps.count ? String.localized("Select None") : String.localized("Select All")) {
							if _selectedIDs.count == _tvOSApps.count {
								_selectedIDs.removeAll()
							} else {
								_selectedIDs = Set(_tvOSApps.compactMap(\.uuid))
							}
						}
						Spacer()
						Button(String.localized("Install (%d)", arguments: _selectedIDs.count)) {
							let apps = _tvOSApps.filter { _selectedIDs.contains($0.uuid ?? "") }
							_installRequest = ATVInstallRequest(apps: apps)
						}
						.disabled(_selectedIDs.isEmpty)
					}
				}
			}
			.sheet(item: $_installRequest) { request in
				AppleTVInstallSheet(apps: request.apps) {
					_isSelecting = false
					_selectedIDs.removeAll()
				}
			}
			.task(id: _importedApps.count) {
				_refreshTVOSApps()
			}
		}
	}

	// MARK: Sections

	@ViewBuilder
	private func _devicesSection() -> some View {
		Section {
			if _store.devices.isEmpty {
				Text(.localized("No Apple TVs yet. Load them from atvloadly in the settings."))
					.font(.footnote)
					.foregroundStyle(.secondary)
			}
			ForEach(_store.devices) { device in
				HStack(spacing: 12) {
					Image(systemName: "appletv.fill")
						.font(.title2)
						.foregroundStyle(.tint)
						.frame(width: 36)
					VStack(alignment: .leading, spacing: 2) {
						Text(device.name)
						if let cert = _certificate(for: device) {
							Text(_certificateLine(cert))
								.font(.caption)
								.foregroundStyle(.secondary)
						} else {
							Text(.localized("No certificate assigned"))
								.font(.caption)
								.foregroundStyle(.orange)
						}
					}
				}
			}
		} header: {
			Text(.localized("Apple TVs"))
		}
	}

	@ViewBuilder
	private func _jobsSection() -> some View {
		Section {
			ForEach(_manager.jobs) { job in
				AppleTVJobRow(job: job)
			}
		} header: {
			HStack {
				Text(.localized("Installations"))
				Spacer()
				if _manager.isRunning {
					Button(.localized("Cancel")) { _manager.cancelAll() }
						.font(.caption)
				} else if _manager.hasFinishedJobs {
					Button(.localized("Clear")) { _manager.clearFinished() }
						.font(.caption)
				}
			}
		}
	}

	@ViewBuilder
	private func _appsSection() -> some View {
		Section {
			if _tvOSApps.isEmpty {
				Text(.localized("No tvOS apps in the Library. Import a tvOS IPA first."))
					.font(.footnote)
					.foregroundStyle(.secondary)
			}
			ForEach(_tvOSApps, id: \.uuid) { app in
				Button {
					if _isSelecting {
						_toggle(app)
					} else {
						_installRequest = ATVInstallRequest(apps: [app])
					}
				} label: {
					HStack(spacing: 10) {
						if _isSelecting {
							Image(systemName: _selectedIDs.contains(app.uuid ?? "") ? "checkmark.circle.fill" : "circle")
								.font(.title2)
								.foregroundStyle(_selectedIDs.contains(app.uuid ?? "") ? Color.accentColor : Color.secondary)
						}
						FRAppIconView(app: app, size: 48)
						VStack(alignment: .leading, spacing: 2) {
							Text(app.name ?? String.localized("Unknown"))
								.foregroundStyle(.primary)
							Text([app.version, app.identifier].compactMap { $0 }.joined(separator: " · "))
								.font(.caption)
								.foregroundStyle(.secondary)
								.lineLimit(1)
						}
						Spacer()
						if !_isSelecting {
							Image(systemName: "arrow.down.app")
								.foregroundStyle(.tint)
						}
					}
				}
				.buttonStyle(.plain)
			}
		} header: {
			Text(.localized("tvOS Apps"))
		}
	}

	// MARK: Helpers

	private func _refreshTVOSApps() {
		let apps = Array(_importedApps)
		_tvOSAppIDs = Set(apps.filter { ATVPackager.isTVOSApp($0) }.compactMap(\.uuid))
		_selectedIDs = _selectedIDs.intersection(_tvOSAppIDs)
	}

	private func _toggle(_ app: Imported) {
		guard let uuid = app.uuid else { return }
		if _selectedIDs.contains(uuid) {
			_selectedIDs.remove(uuid)
		} else {
			_selectedIDs.insert(uuid)
		}
	}

	private func _certificate(for device: ATVKnownDevice) -> CertificatePair? {
		guard let uuid = device.certificateUUID else { return nil }
		return _certificates.first { $0.uuid == uuid }
	}

	private func _certificateLine(_ cert: CertificatePair) -> String {
		let name = cert.nickname ?? String.localized("Certificate")
		guard let expiration = cert.expiration else { return name }
		return "\(name) · " + String.localized("until %@", arguments: expiration.formatted(date: .abbreviated, time: .omitted))
	}
}

// MARK: - Install request
struct ATVInstallRequest: Identifiable {
	let id = UUID()
	let apps: [Imported]
}

// MARK: - Job row
struct AppleTVJobRow: View {
	let job: ATVInstallJob

	var body: some View {
		HStack(alignment: .top, spacing: 10) {
			_icon
				.frame(width: 22)
			VStack(alignment: .leading, spacing: 2) {
				Text("\(job.appName) → \(job.deviceName)")
					.font(.subheadline)
				Text(_text)
					.font(.caption)
					.foregroundStyle(_isFailure ? Color.red : Color.secondary)
					.textSelection(.enabled)
			}
		}
	}

	private var _isFailure: Bool {
		if case .failed = job.state { return true }
		return false
	}

	@ViewBuilder
	private var _icon: some View {
		switch job.state {
		case .waiting:
			Image(systemName: "clock").foregroundStyle(.secondary)
		case .preparing, .uploading, .installing:
			ProgressView()
		case .done:
			Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
		case .failed:
			Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
		}
	}

	private var _text: String {
		switch job.state {
		case .waiting: return .localized("Waiting")
		case .preparing: return .localized("Checking certificate")
		case .uploading: return .localized("Uploading to atvloadly")
		case .installing: return .localized("Signing and installing on the Apple TV")
		case .done: return .localized("Installed")
		case .failed(let message): return message
		}
	}
}
