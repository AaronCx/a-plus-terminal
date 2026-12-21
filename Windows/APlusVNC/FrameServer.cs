using System.Diagnostics;
using static System.Buffers.Binary.BinaryPrimitives;

namespace APlusVNC;

internal readonly record struct FrameSize(int Width, int Height)
{
    internal bool Supported => Width is > 0 and <= 4096 && Height is > 0 and <= 4096
        && Width * Height <= 9_000_000;
    internal int ByteCount => Supported ? checked(Width * Height * 4) : throw new InvalidDataException();
}

internal interface IFrameSource : IDisposable
{
    FrameSize Size { get; }
    CancellationToken Closed { get; }

    // Top-down, tightly packed BGRA. If unchanged, leave the last frame intact.
    Task UpdateAsync(byte[] pixels, CancellationToken stop);
}

// RFC 6143 sections 7.1, 7.3, 7.5, 7.6.1 and 7.7.1. This restricted profile
// lives inside APV1. No input, clipboard, extensions or second authentication.
internal static class FrameServer
{
    private static ReadOnlySpan<byte> Version => "RFB 003.008\n"u8;
    private static ReadOnlySpan<byte> Name => "a+VNC Windows"u8;
    private static ReadOnlySpan<byte> Bgrx => [32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 16, 8, 0, 0, 0, 0];
    private static ReadOnlySpan<byte> Rgb565 => [16, 16, 0, 1, 0, 31, 0, 63, 0, 31, 11, 5, 0, 0, 0, 0];
    private static ReadOnlySpan<byte> Rgb332 => [8, 8, 0, 1, 0, 7, 0, 7, 0, 3, 5, 2, 0, 0, 0, 0];
    private static readonly TimeSpan FrameInterval = TimeSpan.FromMilliseconds(125);
    private static readonly TimeSpan RequestTimeout = TimeSpan.FromSeconds(30);

    internal static async Task ServeAsync(Stream stream, IFrameSource source, CancellationToken stop)
    {
        FrameSize size = source.Size;
        if (!size.Supported)
            throw new InvalidDataException();
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(stop);
        timeout.CancelAfter(TimeSpan.FromSeconds(15));
        var buffer = new byte[1024];
        await InitializeAsync(stream, size, buffer, timeout.Token);

        using var encoder = new RawEncoder(size);
        int bytesPerPixel = 4;
        long last = 0;
        int setupMessages = 0;
        while (true)
        {
            timeout.CancelAfter(RequestTimeout);
            await stream.ReadExactlyAsync(buffer.AsMemory(0, 1), timeout.Token);
            if (++setupMessages > 16)
                throw new InvalidDataException();
            switch (buffer[0])
            {
                case 0: // SetPixelFormat
                    await stream.ReadExactlyAsync(buffer.AsMemory(0, 19), timeout.Token);
                    bytesPerPixel = Format(buffer.AsSpan(3, 16));
                    encoder.Reset();
                    break;
                case 2: // SetEncodings. Raw is always permitted.
                    await stream.ReadExactlyAsync(buffer.AsMemory(0, 3), timeout.Token);
                    int count = ReadUInt16BigEndian(buffer.AsSpan(1));
                    if (count > buffer.Length / 4)
                        throw new InvalidDataException();
                    await stream.ReadExactlyAsync(buffer.AsMemory(0, count * 4), timeout.Token);
                    break;
                case 3: // FramebufferUpdateRequest
                    await stream.ReadExactlyAsync(buffer.AsMemory(0, 9), timeout.Token);
                    var area = Request(buffer, size);
                    setupMessages = 0;
                    timeout.CancelAfter(RequestTimeout);
                    if (last != 0)
                    {
                        var delay = FrameInterval - Stopwatch.GetElapsedTime(last);
                        if (delay > TimeSpan.Zero)
                            await Task.Delay(delay, timeout.Token);
                    }
                    last = Stopwatch.GetTimestamp();
                    await source.UpdateAsync(encoder.Pixels, timeout.Token);
                    timeout.Token.ThrowIfCancellationRequested();
                    await encoder.SendAsync(stream, area, buffer[0] == 1, bytesPerPixel, timeout.Token);
                    break;
                default:
                    throw new InvalidDataException("This share is view-only.");
            }
        }
    }

    private static async Task InitializeAsync(Stream stream, FrameSize size, byte[] buffer, CancellationToken stop)
    {
        await stream.WriteAsync(Version.ToArray(), stop);
        await stream.ReadExactlyAsync(buffer.AsMemory(0, Version.Length), stop);
        if (!buffer.AsSpan(0, Version.Length).SequenceEqual(Version))
            throw new InvalidDataException();
        await stream.WriteAsync(new byte[] { 1, 1 }, stop);
        await stream.ReadExactlyAsync(buffer.AsMemory(0, 1), stop);
        if (buffer[0] != 1)
            throw new InvalidDataException();
        await stream.WriteAsync(new byte[4], stop);
        await stream.ReadExactlyAsync(buffer.AsMemory(0, 1), stop);
        if (buffer[0] > 1)
            throw new InvalidDataException();

        WriteUInt16BigEndian(buffer, (ushort)size.Width);
        WriteUInt16BigEndian(buffer.AsSpan(2), (ushort)size.Height);
        Bgrx.CopyTo(buffer.AsSpan(4));
        WriteUInt32BigEndian(buffer.AsSpan(20), (uint)Name.Length);
        Name.CopyTo(buffer.AsSpan(24));
        await stream.WriteAsync(buffer.AsMemory(0, 24 + Name.Length), stop);
    }

    private static int Format(ReadOnlySpan<byte> format)
    {
        if (format.SequenceEqual(Bgrx)) return 4;
        if (format.SequenceEqual(Rgb565)) return 2;
        if (format.SequenceEqual(Rgb332)) return 1;
        throw new InvalidDataException("Unsupported pixel format.");
    }

    private static Rectangle Request(ReadOnlySpan<byte> buffer, FrameSize size)
    {
        var area = new Rectangle(ReadUInt16BigEndian(buffer[1..]), ReadUInt16BigEndian(buffer[3..]),
            ReadUInt16BigEndian(buffer[5..]), ReadUInt16BigEndian(buffer[7..]));
        if (buffer[0] > 1 || area.Width == 0 || area.Height == 0 ||
            area.Right > size.Width || area.Bottom > size.Height)
            throw new InvalidDataException("Invalid update area.");
        return area;
    }
}
