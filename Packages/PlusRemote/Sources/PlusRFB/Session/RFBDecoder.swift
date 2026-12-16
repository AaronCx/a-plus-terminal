import Foundation
import RemoteCore

/// The decoding lane of one connection: an actor on a serial queue of its
/// own.
///
/// It takes the framed items one at a time, in the order of the wire, and is
/// the only code that writes the framebuffer. Everything the connection
/// promises about frames follows from that and from nothing else
/// (docs/protocol/rfb.md, sections 6.1 and 7.3; `RemoteFrameSink`):
///
/// - a rectangle that overlaps an earlier one, and a CopyRect that reads what
///   an earlier one wrote, come out as the host meant them;
/// - the frame sink is told that an update has ended by the code that wrote
///   it, so at that moment the framebuffer holds that update whole and
///   nothing of the next;
/// - that call may block for as long as the sink likes, and nothing writes
///   until it returns, because the one writer is inside it. The reader goes
///   on reading meanwhile, up to its marks.
///
/// This queue may block, and it is the only one of the connection that does:
/// it is ours and serial, so a blocked sink holds up decoding and nothing
/// else.
///
/// The framebuffer, the zlib stream and the decoders' scratch memory are
/// made, used and let go here, so no memory is ever freed under a decoder
/// that is using it, whatever the moment the connection ends.
actor RFBDecoder {
    nonisolated let queue = DispatchSerialQueue(label: "plusrfb.decode", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let format: RFBPixelFormat
    private let limits: RFBLimits
    private let inbox: Inbox
    private let ledger: ChunkLedger
    private let delivery: Delivery
    /// Weak: the link owns the decoder.
    private weak var link: RFBLink?

    private var framebuffer: RFBFramebuffer?
    private var decoders: RectangleDecoder?
    /// The encoding of the rectangle that is open.
    private var openEncoding: Int32 = 0
    /// Nil without a statistics sink: then no clock is read here.
    private var meter: UpdateMeter?
    /// The size a change of size has asked for, and not yet made: a run of
    /// changes with no pixel rectangle between them makes one surface, of
    /// the last size (rfb.md 8.2). `kept` is the top-left part that the
    /// framebuffer and every size of the run share: only that is still a
    /// picture, whatever the order of the run.
    private var pendingSize: (size: RemotePixelSize, kept: RemotePixelSize)?

    init(format: RFBPixelFormat, limits: RFBLimits, clock: @escaping @Sendable () -> UInt64, inbox: Inbox,
         ledger: ChunkLedger, delivery: Delivery, link: RFBLink) {
        self.format = format
        self.limits = limits
        self.inbox = inbox
        self.ledger = ledger
        self.delivery = delivery
        self.link = link
        meter = delivery.statsSink == nil ? nil : UpdateMeter(clock: clock)
    }

    /// Called when `Inbox.push` asks for it. Drains run one after another,
    /// in the order they were asked for.
    nonisolated func scheduleDrain() {
        queue.async { self.assumeIsolated { $0.drain() } }
    }

    /// One drain: every item that waits, in order, and then one report to
    /// the link, by which time nothing taken here holds received bytes any
    /// more.
    private func drain() {
        meter?.goesOn()
        takeEverything()
        meter?.ranDry()
        link?.post { $0.bytesWereReleased() }
    }

    private func takeEverything() {
        while let item = inbox.pop() {
            guard !delivery.stop.isSet else { return release() }
            do {
                try handle(item)
            } catch {
                link?.post { $0.fail(error) }
                return release()
            }
            // A reader that stopped need not wait until everything is
            // decoded: it goes on below its low marks, so that the next
            // bytes are here before the last have been used up.
            if ledger.retained < limits.inboxLowWater, inbox.readerCanGoOn(below: limits.inboxItemLowWater) {
                link?.post { $0.bytesWereReleased() }
            }
        }
    }

    // MARK: One item

    private func handle(_ item: FramedItem) throws(RFBFailure) {
        switch item {
        case .updateBegin:
            meter?.begin()

        case .rectBegin(let header, let plan):
            try makePendingSurface()
            guard let framebuffer, decoders != nil else { throw .internalError }
            openEncoding = header.encoding
            try decoders?.begin(header, plan, on: framebuffer)

        case .cursor(let hotspotX, let hotspotY, let width, let height):
            guard decoders != nil else { throw .internalError }
            try decoders?.beginCursor(hotspotX: hotspotX, hotspotY: hotspotY, width: width, height: height)

        case .payload(let slice):
            guard decoders != nil else { throw .internalError }
            try decoders?.feed(slice)

        case .rectEnd:
            guard let completed = try decoders?.finish() else { throw .internalError }
            switch completed {
            case .pixels(let rect): rectangleDone(rect)
            case .cursor(let shape): deliver(shape)
            }

        case .resize(let size, let cause):
            if cause == .initial || framebuffer == nil {
                try replaceFramebuffer(size, cause, keeping: nil)
            } else {
                let before = pendingSize?.kept ?? framebuffer?.size ?? size
                pendingSize = (size, RemotePixelSize(width: min(before.width, size.width),
                                                     height: min(before.height, size.height)))
            }

        case .updateEnd(let byteCount):
            try makePendingSurface()
            finishUpdate(byteCount)

        case .cutText(let slice, _):
            // The part the link kept. A text cut at the limit is delivered
            // cut (rfb.md 14.2).
            let text = slice.withBytes { CutText.text($0) }
            if delivery.clipboard.put(text) { delivery.post(.clipboardWaiting) }

        case .shutdown:
            release()
        }
    }

    /// Every byte of a pixel rectangle has been stored.
    private func rectangleDone(_ rect: PixelRect) {
        meter?.rectangle(encoding: openEncoding)
        // A rectangle of no width or no height changed nothing.
        guard rect.width > 0, rect.height > 0, let framebuffer, let sink = delivery.frameSink,
              !delivery.stop.isSet else { return }
        let source = delivery.source
        inCallback {
            sink.framebufferDidUpdate(framebuffer, x: rect.x, y: rect.y, width: rect.width, height: rect.height,
                                      source: source)
        }
    }

    private func deliver(_ shape: CursorPixels?) {
        if delivery.cursor.put(shape.map { .pixels($0) } ?? .empty) { delivery.post(.cursorWaiting) }
    }

    /// Makes the surface that changes of size have asked for, before
    /// anything is drawn or shown. Nothing, when the run of changes ended
    /// where it began and every size of it held the whole picture.
    private func makePendingSurface() throws(RFBFailure) {
        guard let pending = pendingSize else { return }
        pendingSize = nil
        if let current = framebuffer?.size, current == pending.size, pending.kept == pending.size { return }
        try replaceFramebuffer(pending.size, .desktopSize, keeping: pending.kept)
    }

    /// A new surface (rfb.md 8.2): the top-left part that both sizes share,
    /// and no more than `kept`, is kept; the rest is black. The sink hears
    /// of it before the old one is let go, because it holds that one
    /// weakly.
    private func replaceFramebuffer(_ size: RemotePixelSize, _ cause: ResizeCause,
                                    keeping kept: RemotePixelSize?) throws(RFBFailure) {
        if decoders == nil { decoders = try RectangleDecoder(format: format, limits: limits) }
        let old = framebuffer
        old?.endWriting()
        let new = try RFBFramebuffer.make(size: size, limits: limits)
        if let old { try new.copySharedTopLeft(from: old, within: kept) }
        framebuffer = new
        if let sink = delivery.frameSink, !delivery.stop.isSet {
            let source = delivery.source
            inCallback { sink.framebufferDidChange(new, source: source) }
        }
        withExtendedLifetime(old) {}
        // The first size was reported by the link, with the handshake's end.
        // The owner hears the newest size: a host that changes it faster
        // than the main actor runs piles up nothing there.
        if cause != .initial, delivery.size.put(size) { delivery.post(.sizeWaiting) }
    }

    /// The framebuffer holds one whole update. The statistics go out before
    /// the sink is told, so that the sink's own work is not counted, and
    /// nothing is written until its call has returned.
    private func finishUpdate(_ byteCount: Int) {
        framebuffer?.endWriting()
        let figures = meter?.finish(byteCount: byteCount, framebufferSize: framebuffer?.size)
        guard !delivery.stop.isSet else { return }
        // What a sink leaves to be released later is released with the
        // update: one drain can last for many.
        autoreleasepool {
            if let figures { delivery.statsSink?.backendDidFinishUpdate(figures) }
            delivery.frameSink?.framebufferUpdateDidEnd(source: delivery.source)
        }
        link?.post { $0.updateWasShown() }
    }

    private func inCallback(_ body: () -> Void) {
        if meter == nil {
            body()
        } else {
            meter?.callback(body)
        }
    }

    /// Lets go of everything this lane owns. An update that was not
    /// complete is never shown: only `finishUpdate` tells the sink that one
    /// has ended. Nothing is decoded after this, and what still arrives is
    /// dropped.
    private func release() {
        framebuffer?.endWriting()
        framebuffer = nil
        decoders = nil
        inbox.close()
    }
}
