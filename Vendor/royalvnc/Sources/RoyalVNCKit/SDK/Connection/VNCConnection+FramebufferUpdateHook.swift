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

		/// Wall-clock seconds the message took, from starting to read what
		/// follows its message-type byte to the end of decoding it and
		/// notifying the delegate. It is a total of three things, and is
		/// neither decode time nor CPU time:
		///   - waiting on the socket for the message's bytes
		///     (`readWaitDuration`, when measured);
		///   - decoding;
		///   - every delegate callback made while the message is processed,
		///     which run synchronously on the receive task: the per-rectangle
		///     `connection(_:didUpdateFramebuffer:x:y:width:height:)` burst and
		///     any cursor, pointer-position or resize callback.
		public let duration: TimeInterval

		/// Wall-clock seconds, out of `duration`, spent waiting on the socket
		/// for this message's bytes: the time inside the connection's `read`
		/// calls, from asking for bytes to having them. That is the wait for
		/// data to arrive plus the cost of the read calls themselves (each is
		/// a round trip to the network layer, even for bytes already
		/// buffered). 0 unless `VNCConnection.measuresFramebufferUpdateReads`
		/// is on.
		public let readWaitDuration: TimeInterval

		/// Bytes read from the socket for this message, including its one-byte
		/// message type. 0 unless `VNCConnection.measuresFramebufferUpdateReads`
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

		let measuringReader = measuresFramebufferUpdateReads
			? MeasuringNetworkConnectionReader(base: reader)
			: nil

		let messageReader: NetworkConnectionReading = measuringReader ?? reader

		let start = DispatchTime.now().uptimeNanoseconds

		let framebufferUpdate = try await VNCProtocol.FramebufferUpdate.receive(connection: messageReader,
																				framebuffer: framebuffer,
																				encodings: encodings,
																				logger: logger)

		let end = DispatchTime.now().uptimeNanoseconds

		logger.logDebug("Received Framebuffer Update: \(framebufferUpdate)")

		// The message type was read by the receive loop before it dispatched
		// here, so it never went through the measuring reader: its byte is
		// added to the count, and the wait for it (which is mostly the idle
		// time between two messages) is in neither duration.
		let messageTypeLength = MemoryLayout<UInt8>.size

		handler(.init(rectangleEncodings: framebufferUpdate.rectangles.map({ $0.encodingType }),
					  duration: TimeInterval(end - start) / 1_000_000_000,
					  readWaitDuration: measuringReader.map({ TimeInterval($0.waitNanoseconds) / 1_000_000_000 }) ?? 0,
					  byteCount: measuringReader.map({ $0.byteCount + messageTypeLength }) ?? 0))
	}
}

/// Measures the reads made through it: the bytes they return and the wall
/// time spent awaiting them. Every `NetworkConnectionReading` method is a
/// protocol-extension default that funnels into
/// `read(minimumLength:maximumLength:)`, so forwarding that one method covers
/// every read. Used from the receive task only; not thread-safe.
final class MeasuringNetworkConnectionReader: NetworkConnectionReading {
	private let base: NetworkConnectionReading

	private(set) var byteCount = 0

	/// Time spent inside `base.read`, summed over the reads that returned.
	/// A read that throws is not added: its message is never reported.
	private(set) var waitNanoseconds: UInt64 = 0

	init(base: NetworkConnectionReading) {
		self.base = base
	}

	func read(minimumLength: Int,
			  maximumLength: Int) async throws -> Data {
		let start = DispatchTime.now().uptimeNanoseconds

		let data = try await base.read(minimumLength: minimumLength,
									   maximumLength: maximumLength)

		waitNanoseconds += DispatchTime.now().uptimeNanoseconds - start
		byteCount += data.count

		return data
	}
}
