// a+Terminal VENDOR PATCH (see Package.swift header): per-message framebuffer
// update hook. Upstream only reports framebuffer changes per rectangle
// (`connection(_:didUpdateFramebuffer:x:y:width:height:)`), in a burst after a
// whole FramebufferUpdate message has been decoded, with no message boundary,
// no encoding, no timing and no byte count. `framebufferUpdateHandler` (declared
// in VNCConnection.swift, called from VNCConnection+Receive.swift) is called
// once per message instead, at the one point where the framebuffer is known
// to be consistent: after the message is decoded and before the next
// FramebufferUpdateRequest is sent.

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

import Dispatch

public extension VNCConnection {
	/// What one FramebufferUpdate message contained, as passed to
	/// `VNCConnection.framebufferUpdateHandler`.
	struct FramebufferUpdateInfo {
		/// The encoding type of each frame rectangle decoded from the message,
		/// in wire order (`VNCFrameEncodingType` raw values: 0 raw, 1 copyRect,
		/// 7 tight, 16 zrle, …). Pseudo-encoding rectangles (cursor shape,
		/// pointer position, desktop size, …) are not listed, so a message
		/// that carried only those has an empty array.
		public let rectangleEncodings: [Int32]

		/// Wall-clock seconds from starting to read the message to the end of
		/// decoding it. This includes waiting on the socket for the message's
		/// bytes and the per-rectangle delegate callbacks, so it is
		/// receive-plus-decode time, not CPU time.
		public let duration: TimeInterval

		/// Bytes read from the socket for this message, including its one-byte
		/// message type. 0 unless `VNCConnection.countsFramebufferUpdateBytes`
		/// is on.
		public let byteCount: Int
	}
}

extension VNCConnection {
	/// Receives and decodes one FramebufferUpdate message whose message type
	/// has already been read, then reports it to `framebufferUpdateHandler`.
	///
	/// With no handler this is upstream's code path: no clock read, no array
	/// and no reader wrapper.
	func receiveFramebufferUpdate(from reader: NetworkConnectionReading,
								  framebuffer: VNCFramebuffer) async throws {
		guard let handler = framebufferUpdateHandler else {
			let framebufferUpdate = try await VNCProtocol.FramebufferUpdate.receive(connection: reader,
																					framebuffer: framebuffer,
																					encodings: encodings,
																					logger: logger)

			logger.logDebug("Received Framebuffer Update: \(framebufferUpdate)")

			return
		}

		let counter = countsFramebufferUpdateBytes
			? CountingNetworkConnectionReader(base: reader)
			: nil

		let countedReader: NetworkConnectionReading = counter ?? reader

		let start = DispatchTime.now().uptimeNanoseconds

		let framebufferUpdate = try await VNCProtocol.FramebufferUpdate.receive(connection: countedReader,
																				framebuffer: framebuffer,
																				encodings: encodings,
																				logger: logger)

		let end = DispatchTime.now().uptimeNanoseconds

		logger.logDebug("Received Framebuffer Update: \(framebufferUpdate)")

		// The message type was read by the receive loop before it dispatched
		// here, so it never went through the counting reader.
		let messageTypeLength = MemoryLayout<UInt8>.size

		handler(.init(rectangleEncodings: framebufferUpdate.rectangles.map({ $0.encodingType }),
					  duration: TimeInterval(end - start) / 1_000_000_000,
					  byteCount: counter.map({ $0.byteCount + messageTypeLength }) ?? 0))
	}
}

/// Counts the bytes read through it. Every `NetworkConnectionReading` method
/// is a protocol-extension default that funnels into
/// `read(minimumLength:maximumLength:)`, so forwarding that one method counts
/// every read. Used from the receive task only; not thread-safe.
final class CountingNetworkConnectionReader: NetworkConnectionReading {
	private let base: NetworkConnectionReading

	private(set) var byteCount = 0

	init(base: NetworkConnectionReading) {
		self.base = base
	}

	func read(minimumLength: Int,
			  maximumLength: Int) async throws -> Data {
		let data = try await base.read(minimumLength: minimumLength,
									   maximumLength: maximumLength)

		byteCount += data.count

		return data
	}
}
