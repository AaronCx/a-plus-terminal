using System.Runtime.InteropServices;
using static System.Buffers.Binary.BinaryPrimitives;

namespace APlusVNC;

// One response per request, clipped to the requested region. The previous
// buffer represents only pixels sent to this viewer, including partial reads.
internal sealed class RawEncoder(FrameSize size) : IDisposable
{
    internal byte[] Pixels { get; } = new byte[size.ByteCount];
    private readonly byte[] previous = new byte[size.ByteCount];
    private readonly byte[] packet = new byte[64 * 1024];

    internal void Reset() => Array.Clear(previous);

    internal async Task SendAsync(Stream stream, Rectangle request, bool incremental,
        int bytesPerPixel, CancellationToken stop)
    {
        var region = ChangedArea(request, incremental, bytesPerPixel);
        packet.AsSpan(0, 16).Clear();
        if (region.IsEmpty)
        {
            await stream.WriteAsync(packet.AsMemory(0, 4), stop);
            return;
        }

        packet[3] = 1;
        WriteUInt16BigEndian(packet.AsSpan(4), (ushort)region.X);
        WriteUInt16BigEndian(packet.AsSpan(6), (ushort)region.Y);
        WriteUInt16BigEndian(packet.AsSpan(8), (ushort)region.Width);
        WriteUInt16BigEndian(packet.AsSpan(10), (ushort)region.Height);
        int used = 16;
        int rowBytes = region.Width * bytesPerPixel;
        for (int y = region.Y; y < region.Bottom; y++)
        {
            if (used + rowBytes > packet.Length)
            {
                await stream.WriteAsync(packet.AsMemory(0, used), stop);
                used = 0;
            }
            int offset = (y * size.Width + region.X) * 4;
            var row = Pixels.AsSpan(offset, region.Width * 4);
            row.CopyTo(previous.AsSpan(offset));
            EncodeRow(row, packet.AsSpan(used, rowBytes), bytesPerPixel);
            used += rowBytes;
        }
        await stream.WriteAsync(packet.AsMemory(0, used), stop);
    }

    private Rectangle ChangedArea(Rectangle region, bool incremental, int bytesPerPixel)
    {
        uint visible = bytesPerPixel switch
        {
            4 => uint.MaxValue,
            2 => 0xfff8fcf8,
            1 => 0xffe0e0c0,
            _ => throw new InvalidDataException()
        };
        int left = region.Right, top = region.Bottom, right = -1, bottom = -1;
        var current = MemoryMarshal.Cast<byte, uint>(Pixels.AsSpan());
        var sent = MemoryMarshal.Cast<byte, uint>(previous);
        for (int y = region.Y; y < region.Bottom; ++y)
        {
            int offset = y * size.Width;
            for (int x = region.X; x < region.Right; ++x)
            {
                int index = offset + x;
                // No transparent RGB or implementation-specific alpha bytes
                // on the wire. Alpha zero in previous means never sent.
                uint bgra = current[index];
                current[index] = bgra < 0x01000000 ? 0xff000000 : bgra | 0xff000000;
                if (!incremental || ((current[index] ^ sent[index]) & visible) == 0)
                    continue;
                left = Math.Min(left, x);
                top = Math.Min(top, y);
                right = Math.Max(right, x);
                bottom = y;
            }
        }
        if (!incremental) return region;
        return right < 0 ? Rectangle.Empty : Rectangle.FromLTRB(left, top, right + 1, bottom + 1);
    }

    private static void EncodeRow(ReadOnlySpan<byte> row, Span<byte> output, int bytesPerPixel)
    {
        if (bytesPerPixel == 4)
        {
            row.CopyTo(output);
            return;
        }
        for (int i = 0, j = 0; i < row.Length; i += 4, j += bytesPerPixel)
        {
            int blue = row[i], green = row[i + 1], red = row[i + 2];
            if (bytesPerPixel == 2)
            {
                int rgb = (red >> 3 << 11) | (green >> 2 << 5) | (blue >> 3);
                WriteUInt16LittleEndian(output[j..], (ushort)rgb);
            }
            else
            {
                output[j] = (byte)((red & 0xe0) | (green >> 3 & 0x1c) | (blue >> 6));
            }
        }
    }

    public void Dispose()
    {
        Array.Clear(Pixels);
        Array.Clear(previous);
        Array.Clear(packet);
    }
}
