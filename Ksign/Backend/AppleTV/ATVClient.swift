//
//  ATVClient.swift
//  CaliSign
//
//  Small HTTP client for the atvloadly API on the home server.
//  atvloadly has no authentication and must only be reachable in the home network.
//

import Foundation

enum ATVClientError: LocalizedError {
	case noServer
	case invalidServer(String)
	case http(Int)
	case api(String)
	case emptyAnswer

	var errorDescription: String? {
		switch self {
		case .noServer:
			return .localized("No atvloadly server set. Add its address in Settings → Apple TV.")
		case .invalidServer(let value):
			return .localized("Invalid server address: %@", arguments: value)
		case .http(let status):
			return .localized("atvloadly answered with HTTP %d.", arguments: status)
		case .api(let message):
			return message
		case .emptyAnswer:
			return .localized("atvloadly sent an empty answer.")
		}
	}
}

final class ATVClient {
	let baseURL: URL
	private let _session: URLSession

	init(baseURL: URL) {
		self.baseURL = baseURL
		let configuration = URLSessionConfiguration.default
		configuration.timeoutIntervalForRequest = 30
		configuration.timeoutIntervalForResource = 60 * 30
		configuration.waitsForConnectivity = false
		self._session = URLSession(configuration: configuration)
	}

	/// Client for the address saved in the settings.
	static func current() throws -> ATVClient {
		let raw = ATVStore.shared.serverAddress.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !raw.isEmpty else { throw ATVClientError.noServer }
		guard let url = normalizedURL(raw) else { throw ATVClientError.invalidServer(raw) }
		return ATVClient(baseURL: url)
	}

	/// Accepts `192.168.1.10`, `192.168.1.10:5533` or a full `http://` URL.
	static func normalizedURL(_ raw: String) -> URL? {
		var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
		while value.hasSuffix("/") { value.removeLast() }
		if !value.lowercased().hasPrefix("http://") && !value.lowercased().hasPrefix("https://") {
			value = "http://" + value
		}
		guard let components = URLComponents(string: value), components.host?.isEmpty == false else {
			return nil
		}
		var fixed = components
		if fixed.port == nil && fixed.scheme == "http" {
			fixed.port = 5533
		}
		return fixed.url
	}

	// MARK: Endpoints

	func version() async throws -> String {
		let result: ATVVersion = try await _get("api/version")
		return result.version ?? "?"
	}

	func devices() async throws -> [ATVDevice] {
		let result: [ATVDevice]? = try await _getOptional("api/devices")
		return result ?? []
	}

	/// Scans the network for devices, paired or waiting to be paired.
	func scan() async throws -> [ATVDevice] {
		let result: [ATVDevice]? = try await _getOptional("api/scan")
		return result ?? []
	}

	/// WebSocket address of the pairing endpoint.
	var pairingSocketURL: URL? {
		guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else { return nil }
		components.scheme = components.scheme == "https" ? "wss" : "ws"
		components.path = "/ws/pair"
		return components.url
	}

	func identities() async throws -> [ATVSigningIdentity] {
		let result: [ATVSigningIdentity]? = try await _getOptional("api/signing/identities")
		return result ?? []
	}

	func importIdentity(name: String, p12: Data, password: String, profile: Data) async throws -> ATVSigningIdentity {
		var form = ATVMultipartForm()
		form.addField("name", name)
		form.addField("password", password)
		form.addFile("p12", filename: "certificate.p12", mimeType: "application/x-pkcs12", data: p12)
		form.addFile("profile", filename: "profile.mobileprovision", mimeType: "application/octet-stream", data: profile)
		return try await _post("api/signing/identities/import", form: form)
	}

	func activityLogs(limit: Int = 50) async throws -> [ATVActivityEntry] {
		let page: ATVActivityPage? = try await _getOptional("api/activity/logs?offset=0&limit=\(limit)")
		return page?.entries ?? []
	}

	func activityLog(runID: String) async throws -> String {
		let url = _url("api/activity/logs/\(runID)")
		let (data, response) = try await _session.data(from: url)
		try Self._check(response)
		return String(decoding: data, as: UTF8.self)
	}

	func installing() async throws -> [ATVInstallingApp] {
		let result: [ATVInstallingApp]? = try await _getOptional("api/apps/installing")
		return result ?? []
	}

	/// Queues an installation with an external signing identity. The IPA is
	/// streamed from `ipaURL`; atvloadly signs it with the identity and installs it.
	func install(ipaURL: URL, uploadName: String, deviceID: String, identityID: UInt, allowMissingEntitlements: Bool) async throws {
		var form = ATVMultipartForm()
		form.addField("device_id", deviceID)
		form.addField("device_type", "AppleTV")
		form.addField("signing_mode", "external_certificate")
		form.addField("signing_identity_id", String(identityID))
		if allowMissingEntitlements {
			form.addField("allow_missing_entitlements", "true")
		}
		let body = try form.writeToFile(fileField: "file", filename: uploadName, fileURL: ipaURL)
		defer { try? FileManager.default.removeItem(at: body) }

		var request = URLRequest(url: _url("api/install"))
		request.httpMethod = "POST"
		request.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
		request.timeoutInterval = 60 * 30
		let (data, response) = try await _session.upload(for: request, fromFile: body)
		try Self._check(response)
		let decoded = try Self.decoder.decode(ATVResponse<ATVEmpty>.self, from: data)
		guard decoded.code == 200 else { throw ATVClientError.api(decoded.msg ?? "install failed") }
	}

	// MARK: Plumbing

	static let decoder: JSONDecoder = {
		let decoder = JSONDecoder()
		let fractional = ISO8601DateFormatter()
		fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
		let plain = ISO8601DateFormatter()
		plain.formatOptions = [.withInternetDateTime]
		decoder.dateDecodingStrategy = .custom { decoder in
			let container = try decoder.singleValueContainer()
			let value = try container.decode(String.self)
			if let date = fractional.date(from: value) ?? plain.date(from: value) {
				return date
			}
			return Date(timeIntervalSince1970: 0)
		}
		return decoder
	}()

	private func _url(_ path: String) -> URL {
		URL(string: path, relativeTo: baseURL.appendingPathComponent(""))!.absoluteURL
	}

	private func _get<T: Decodable>(_ path: String) async throws -> T {
		guard let value: T = try await _getOptional(path) else { throw ATVClientError.emptyAnswer }
		return value
	}

	private func _getOptional<T: Decodable>(_ path: String) async throws -> T? {
		let (data, response) = try await _session.data(from: _url(path))
		try Self._check(response)
		let decoded = try Self.decoder.decode(ATVResponse<T>.self, from: data)
		guard decoded.code == 200 else { throw ATVClientError.api(decoded.msg ?? "error \(decoded.code)") }
		return decoded.data
	}

	private func _post<T: Decodable>(_ path: String, form: ATVMultipartForm) async throws -> T {
		var request = URLRequest(url: _url(path))
		request.httpMethod = "POST"
		request.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
		let (data, response) = try await _session.upload(for: request, from: form.finalizedData())
		try Self._check(response)
		let decoded = try Self.decoder.decode(ATVResponse<T>.self, from: data)
		guard decoded.code == 200 else { throw ATVClientError.api(decoded.msg ?? "error \(decoded.code)") }
		guard let value = decoded.data else { throw ATVClientError.emptyAnswer }
		return value
	}

	private static func _check(_ response: URLResponse) throws {
		if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
			throw ATVClientError.http(http.statusCode)
		}
	}
}

// MARK: - Multipart form
struct ATVMultipartForm {
	let boundary = "CaliSign-\(UUID().uuidString)"
	private var _data = Data()

	var contentType: String { "multipart/form-data; boundary=\(boundary)" }

	mutating func addField(_ name: String, _ value: String) {
		_data.append("--\(boundary)\r\n")
		_data.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
		_data.append("\(value)\r\n")
	}

	mutating func addFile(_ name: String, filename: String, mimeType: String, data: Data) {
		_data.append(_fileHeader(name, filename: filename, mimeType: mimeType))
		_data.append(data)
		_data.append("\r\n")
	}

	func finalizedData() -> Data {
		var result = _data
		result.append("--\(boundary)--\r\n")
		return result
	}

	/// Writes the form with a large file to a temporary file, without loading
	/// the file into memory, for `URLSession.upload(for:fromFile:)`.
	func writeToFile(fileField: String, filename: String, fileURL: URL) throws -> URL {
		let output = FileManager.default.temporaryDirectory
			.appendingPathComponent("ATVUpload_\(UUID().uuidString).form")
		FileManager.default.createFile(atPath: output.path, contents: nil)
		let writer = try FileHandle(forWritingTo: output)
		defer { try? writer.close() }

		writer.write(_data)
		writer.write(_fileHeader(fileField, filename: filename, mimeType: "application/octet-stream"))

		let reader = try FileHandle(forReadingFrom: fileURL)
		defer { try? reader.close() }
		while true {
			let chunk = reader.readData(ofLength: 4 * 1024 * 1024)
			if chunk.isEmpty { break }
			writer.write(chunk)
		}
		var tail = Data()
		tail.append("\r\n--\(boundary)--\r\n")
		writer.write(tail)
		return output
	}

	private func _fileHeader(_ name: String, filename: String, mimeType: String) -> Data {
		var header = Data()
		header.append("--\(boundary)\r\n")
		header.append("Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\n")
		header.append("Content-Type: \(mimeType)\r\n\r\n")
		return header
	}
}

private extension Data {
	mutating func append(_ string: String) {
		append(Data(string.utf8))
	}
}
