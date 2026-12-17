//
//  ATVInstallManager.swift
//  CaliSign
//
//  Runs installations on the Apple TVs through atvloadly, one after another:
//  make sure the identity exists, upload the unsigned IPA, wait for the result.
//

import Foundation
import Combine
import CoreData

struct ATVInstallJob: Identifiable, Hashable {
	enum State: Hashable {
		case waiting
		case preparing
		case uploading
		case installing
		case done
		case failed(String)

		var isFinished: Bool {
			switch self {
			case .done, .failed: return true
			default: return false
			}
		}
	}

	let id = UUID()
	let appUUID: String
	let appName: String
	let appVersion: String?
	let deviceUDID: String
	let deviceName: String
	var state: State = .waiting
}

@MainActor
final class ATVInstallManager: ObservableObject {
	static let shared = ATVInstallManager()

	@Published private(set) var jobs: [ATVInstallJob] = []
	@Published private(set) var isRunning = false

	private var _apps: [String: AppInfoPresentable] = [:]
	private var _runner: Task<Void, Never>?

	private static let _pollInterval: UInt64 = 3_000_000_000
	private static let _timeout: TimeInterval = 60 * 20

	var hasFinishedJobs: Bool { jobs.contains { $0.state.isFinished } }

	/// Queues every app on every given Apple TV and starts working.
	func enqueue(apps: [AppInfoPresentable], devices: [ATVKnownDevice]) {
		for app in apps {
			guard let uuid = app.uuid else { continue }
			_apps[uuid] = app
			for device in devices {
				jobs.append(ATVInstallJob(
					appUUID: uuid,
					appName: app.name ?? .localized("Unknown"),
					appVersion: app.version,
					deviceUDID: device.udid,
					deviceName: device.name
				))
			}
		}
		_startIfNeeded()
	}

	func clearFinished() {
		jobs.removeAll { $0.state.isFinished }
	}

	func cancelAll() {
		_runner?.cancel()
		for index in jobs.indices where !jobs[index].state.isFinished {
			jobs[index].state = .failed(.localized("Cancelled"))
		}
	}

	// MARK: Runner

	private func _startIfNeeded() {
		guard _runner == nil else { return }
		isRunning = true
		_runner = Task { [weak self] in
			await self?._run()
			self?._runner = nil
			self?.isRunning = false
		}
	}

	private func _run() async {
		BackgroundAudioManager.shared.start()
		defer { BackgroundAudioManager.shared.stop() }

		var packages: [String: URL] = [:]
		var identities: [String: ATVSigningIdentity] = [:]
		defer {
			for url in packages.values { try? FileManager.default.removeItem(at: url) }
		}

		while let index = jobs.firstIndex(where: { $0.state == .waiting }) {
			if Task.isCancelled { return }
			let job = jobs[index]
			do {
				let client = try ATVClient.current()

				// 1. Device and certificate
				_set(job.id, .preparing)
				guard let device = ATVStore.shared.device(udid: job.deviceUDID) else {
					throw ATVClientError.api(.localized("Unknown Apple TV."))
				}
				guard
					let certUUID = device.certificateUUID,
					let cert = Storage.shared.certificate(uuid: certUUID)
				else {
					throw ATVClientError.api(.localized("No certificate assigned to %@.", arguments: device.name))
				}

				let identity: ATVSigningIdentity
				if let cached = identities[certUUID] {
					identity = cached
				} else {
					let material = try ATVIdentitySync.material(for: cert)
					try ATVIdentitySync.validate(material, for: device)
					identity = try await ATVIdentitySync.ensureIdentity(
						for: material,
						name: cert.nickname ?? material.decodedProfile.Name,
						client: client
					)
					identities[certUUID] = identity
				}

				// 2. Package
				guard let app = _apps[job.appUUID] else {
					throw ATVPackagerError.appMissing
				}
				let ipa: URL
				if let cached = packages[job.appUUID] {
					ipa = cached
				} else {
					ipa = try await ATVPackager.makeIPA(for: app)
					packages[job.appUUID] = ipa
				}

				// 3. Upload and queue
				_set(job.id, .uploading)
				let before = Set((try? await client.activityLogs(limit: 50))?.map(\.runID) ?? [])
				let uploadName = Self._uploadName(for: job)
				try await client.install(
					ipaURL: ipa,
					uploadName: uploadName,
					deviceID: device.deviceID,
					identityID: identity.id,
					allowMissingEntitlements: ATVStore.shared.allowMissingEntitlements
				)

				// 4. Wait for the result
				_set(job.id, .installing)
				let entry = try await _waitForResult(client: client, deviceName: device.name, knownRuns: before)
				if entry.succeeded {
					_set(job.id, .done)
				} else {
					let log = (try? await client.activityLog(runID: entry.runID)) ?? ""
					_set(job.id, .failed(Self._summary(of: log)))
				}
			} catch is CancellationError {
				return
			} catch {
				_set(job.id, .failed(error.localizedDescription))
			}
		}
	}

	private func _waitForResult(client: ATVClient, deviceName: String, knownRuns: Set<String>) async throws -> ATVActivityEntry {
		let deadline = Date().addingTimeInterval(Self._timeout)
		while Date() < deadline {
			try await Task.sleep(nanoseconds: Self._pollInterval)
			guard let entries = try? await client.activityLogs(limit: 50) else { continue }
			if let entry = entries.first(where: {
				!knownRuns.contains($0.runID) &&
				($0.device ?? "").caseInsensitiveCompare(deviceName) == .orderedSame
			}) {
				return entry
			}
		}
		throw ATVClientError.api(.localized("No result from atvloadly after 20 minutes. Check its activity page."))
	}

	private func _set(_ id: UUID, _ state: ATVInstallJob.State) {
		guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
		jobs[index].state = state
	}

	private static func _uploadName(for job: ATVInstallJob) -> String {
		let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
		let base = job.appName.unicodeScalars.map { allowed.contains($0) ? String($0) : "_" }.joined()
		let version = job.appVersion.map { "_\($0)" } ?? ""
		return "\(base.isEmpty ? "App" : base)\(version).ipa"
	}

	/// The last meaningful lines of an atvloadly install log.
	private static func _summary(of log: String) -> String {
		let lines = log
			.split(whereSeparator: \.isNewline)
			.map { $0.trimmingCharacters(in: .whitespaces) }
			.filter { !$0.isEmpty }
		let errors = lines.filter { $0.localizedCaseInsensitiveContains("error") || $0.localizedCaseInsensitiveContains("fail") }
		let picked = (errors.isEmpty ? lines : errors).suffix(4)
		return picked.isEmpty ? .localized("Installation failed.") : picked.joined(separator: "\n")
	}
}

// MARK: - Storage helper
extension Storage {
	func certificate(uuid: String) -> CertificatePair? {
		let request = NSFetchRequest<CertificatePair>(entityName: "CertificatePair")
		request.predicate = NSPredicate(format: "uuid == %@", uuid)
		request.fetchLimit = 1
		return try? context.fetch(request).first
	}
}
