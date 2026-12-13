/// CopyRect (docs/protocol/rfb.md, section 7.3): the rectangle becomes a
/// copy of an equally sized rectangle of the client's own framebuffer, as
/// that framebuffer stands when the rectangle is reached.
///
/// It has no data beyond the source position, which the framer read and
/// checked against the framebuffer (rfb.md 19, row 8). The canvas checks the
/// source once more against the surface it writes: a source outside it is
/// then a fault of the client, not of the host.
///
/// Source and destination may overlap, and often do: a window dragged a few
/// pixels is exactly that. The result must be that of reading the whole
/// source first, so the rows are moved from the bottom up when the
/// destination lies below the source and from the top down otherwise, and
/// each row with a move that allows overlap.
enum CopyRect {
    /// `canvas` is the destination. The source's top-left corner is given
    /// in pixels of the framebuffer.
    static func apply(to canvas: PixelCanvas, sourceX: Int, sourceY: Int) throws(RFBFailure) {
        do {
            try canvas.move(fromX: sourceX, y: sourceY)
        } catch {
            throw error.failure("CopyRect")
        }
    }
}
