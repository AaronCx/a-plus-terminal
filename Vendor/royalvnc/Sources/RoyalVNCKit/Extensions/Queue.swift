#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

// a+Terminal VENDOR PATCH (see Package.swift header): a class with a lock.
// The app adds input events on the main thread while the send task removes
// them, and the handshake empties the queue from its own task; upstream's
// struct around an array had no lock. The five members keep their names, so
// every caller compiles unchanged. The lock is chosen as
// VNCFramebufferMallocAllocator chooses its own.
final class Queue<T>: @unchecked Sendable {
#if canImport(Glibc) || canImport(Android) || canImport(WinSDK)
	private let lock = Spinlock()
#else
	private let lock = NSLock()
#endif
	private var list = [T]()

	func enqueue(_ element: T) {
		lock.lock()
		defer { lock.unlock() }

		list.append(element)
	}

	func dequeue() -> T? {
		lock.lock()
		defer { lock.unlock() }

		return list.isEmpty ? nil : list.removeFirst()
	}

	func clear() {
		lock.lock()
		defer { lock.unlock() }

		list.removeAll()
	}

	func peek() -> T? {
		lock.lock()
		defer { lock.unlock() }

		return list.first
	}

	var isEmpty: Bool {
		lock.lock()
		defer { lock.unlock() }

		return list.isEmpty
	}
}
