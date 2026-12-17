//
//  ATVPairingSession.swift
//  CaliSign
//
//  Pairs an Apple TV with atvloadly through its WebSocket `/ws/pair`, the
//  same way the atvloadly web page does: send the device id, wait for
//  "Enter PIN", send the code shown on the TV, wait for "SUCCESS".
//

import Foundation
import Combine

@MainActor
final class ATVPairingSession: ObservableObject {
	enum State: Equatable {
		case idle
		case connecting
		case waitingForPIN
		case confirming
		case success
		case failed(String)
	}

	@Published private(set) var state: State = .idle

	private var _task: URLSessionWebSocketTask?
	private var _receiver: Task<Void, Never>?

	func start(deviceID: String, client: ATVClient) {
		cancel()
		guard let url = client.pairingSocketURL else {
			state = .failed(String.localized("Invalid server address."))
			return
		}
		state = .connecting
		let task = URLSession.shared.webSocketTask(with: url)
		_task = task
		task.resume()
		_send(type: 1, data: deviceID)
		_receiver = Task { [weak self] in
			await self?._receiveLoop(task)
		}
	}

	func submit(pin: String) {
		guard state == .waitingForPIN else { return }
		state = .confirming
		_send(type: 2, data: pin)
	}

	func cancel() {
		_receiver?.cancel()
		_receiver = nil
		_task?.cancel(with: .goingAway, reason: nil)
		_task = nil
		if state != .success { state = .idle }
	}

	// MARK: Socket

	private func _send(type: Int, data: String) {
		guard
			let task = _task,
			let json = try? JSONSerialization.data(withJSONObject: ["t": type, "d": data]),
			let text = String(data: json, encoding: .utf8)
		else { return }
		task.send(.string(text)) { [weak self] error in
			guard let error else { return }
			Task { @MainActor in
				self?._fail(error.localizedDescription)
			}
		}
	}

	private func _receiveLoop(_ task: URLSessionWebSocketTask) async {
		while !Task.isCancelled {
			do {
				let message = try await task.receive()
				let text: String
				switch message {
				case .string(let value): text = value
				case .data(let value): text = String(decoding: value, as: UTF8.self)
				@unknown default: continue
				}
				_handle(text)
				if case .success = state { break }
				if case .failed = state { break }
			} catch {
				if !Task.isCancelled, state != .success {
					_fail(error.localizedDescription)
				}
				break
			}
		}
		task.cancel(with: .normalClosure, reason: nil)
	}

	private func _handle(_ line: String) {
		// Discovery progress (manual pairing) is JSON; pairing output is plain text.
		if line.hasPrefix("{") { return }

		if line.contains("Enter PIN") {
			state = .waitingForPIN
		} else if line.contains("Invalid PIN") {
			_fail(String.localized("Wrong PIN. Start the pairing again."))
		} else if line.contains("No device found") {
			_fail(String.localized("Apple TV not found. Keep it on the pairing screen and try again."))
		} else if line.contains("ERROR") {
			_fail(line.replacingOccurrences(of: "ERROR:", with: "").trimmingCharacters(in: .whitespaces))
		} else if line.contains("SUCCESS") {
			state = .success
		}
	}

	private func _fail(_ message: String) {
		guard state != .success else { return }
		state = .failed(message.isEmpty ? String.localized("Pairing failed.") : message)
	}
}
