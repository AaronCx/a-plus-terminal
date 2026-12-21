using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Security.Cryptography;
using System.Text;
using Windows.Graphics.Imaging;

namespace APlusVNC.Tests;

// Small executable test suite, with no package or external server dependency.
// Each test drives a single loopback invitation with synthetic pixels only.
internal static class Program
{
    private static readonly byte[] Banner = "RFB 003.008\n"u8.ToArray();
    private static readonly byte[] Full = [3, 0, 0, 0, 0, 0, 0, 2, 0, 2];
    private static readonly byte[] Next = [3, 1, 0, 0, 0, 0, 0, 2, 0, 2];
    private static readonly byte[] Header = [0, 0, 0, 1, 0, 0, 0, 0, 0, 2, 0, 2, 0, 0, 0, 0];

    private static async Task<int> Main()
    {
        (string Name, Func<Task> Run)[] tests =
        [
            ("private IPv4 scope and size caps", Limits),
            ("synthetic Windows bitmap and D3D creation", Bitmap),
            ("two final frames, then idle or resized", FrameBurst),
            ("pinned TLS, approval and raw frame delivery", HappyPath),
            ("deny viewer without opening capture", Declined),
            ("expired invitation closes listener", Expired),
            ("unanswered prompt expires without capture", ApprovalExpiry),
            ("fresh identity and token per invitation", Unique),
            ("invalid pin sends no access request", WrongPin),
            ("wrong token and token replay stop before approval", BadToken),
            ("malformed greeting and trailing data rejected", BadLine),
            ("plain RFB rejected before approval", Plain),
            ("viewer leaving before approval cancels prompt", Departed),
            ("Stop ends stalled TLS handshake", StopHandshake),
            ("Stop ends pending approval", StopApproval),
            ("closed capture ends active session", CloseSource),
            ("external cancellation closes a stalled session", ExternalStop),
            ("reject invalid update, encoding and pixel bounds", Bounds),
            ("reject keyboard, pointer and clipboard messages", ViewOnly),
            ("accept split greeting and RGB565 / RGB332", Formats),
            ("partial update plus unsent pixels", Partial),
            ("ignore changes below the negotiated precision", Quantization),
            ("large frame crosses packet boundaries", Large),
            ("reject old inner protocol or credential selection", Protocol),
        ];
        int failed = 0;
        foreach (var (name, run) in tests)
        {
            try
            {
                await run().WaitAsync(TimeSpan.FromSeconds(12));
                Console.WriteLine($"PASS  {name}");
            }
            catch (Exception ex)
            {
                // Test output never includes invitation text or wire data.
                failed++;
                if (ex.GetBaseException() is System.ComponentModel.Win32Exception system)
                    Console.Error.WriteLine($"Windows status 0x{system.NativeErrorCode:x8}");
                Console.Error.WriteLine($"FAIL  {name} ({ex.GetBaseException().GetType().Name}, " +
                    $"0x{ex.GetBaseException().HResult:x8})");
            }
        }
        Console.WriteLine($"{tests.Length - failed}/{tests.Length} passed");
        return failed == 0 ? 0 : 1;
    }

    private static void Require(bool condition)
    {
        if (!condition) throw new InvalidOperationException("Check failed.");
    }

    private static Task Limits()
    {
        foreach (string address in new[] { "10.0.0.1", "192.168.5.8", "172.16.0.1", "172.31.255.254",
                     "100.64.0.1", "100.127.255.254" })
            Require(ShareSession.IsPrivate(IPAddress.Parse(address)));
        foreach (string address in new[] { "0.0.0.0", "127.0.0.1", "169.254.42.1", "172.15.1.1",
                     "172.32.0.1", "100.63.0.1", "100.128.0.1", "203.0.113.1", "::1", "::ffff:10.0.1.2" })
            Require(!ShareSession.IsPrivate(IPAddress.Parse(address)));
        Require(new FrameSize(4096, 2160).Supported);
        Require(!new FrameSize(0, 10).Supported && !new FrameSize(4097, 1).Supported);
        Require(!new FrameSize(4000, 3000).Supported && !new FrameSize(-1, -2).Supported);
        return Task.CompletedTask;
    }

    private static Task Bitmap()
    {
        using var device = WindowsFrames.CreateDevice();
        using var bitmap = new SoftwareBitmap(BitmapPixelFormat.Bgra8, 2, 2);
        byte[] pixels = new byte[16];
        WindowsFrames.Copy(bitmap, new FrameSize(2, 2), pixels);
        try
        {
            WindowsFrames.Copy(bitmap, new FrameSize(1, 4), pixels);
            throw new InvalidOperationException();
        }
        catch (SourceChangedException) { }
        return Task.CompletedTask;
    }

    private sealed class BufferedFrame(FrameSize size) : IDisposable
    {
        internal FrameSize Size => size;
        internal bool Disposed { get; private set; }
        public void Dispose() => Disposed = true;
    }

    private static Task FrameBurst()
    {
        FrameSize size = new(2, 2);
        foreach (var resize in new[] { false, true })
        {
            var a = new BufferedFrame(size);
            var b = new BufferedFrame(resize ? new FrameSize(2, 3) : size);
            var queue = new Queue<BufferedFrame>([a, b]);
            BufferedFrame? Next() => queue.TryDequeue(out var value) ? value : null;
            try
            {
                using var newest = WindowsFrames.TakeNewest(Next, frame => frame.Size, size);
                Require(!resize && a.Disposed && !b.Disposed && newest == b);
            }
            catch (SourceChangedException) when (resize) { }
            Require(a.Disposed && b.Disposed && queue.Count == 0);
            Require(WindowsFrames.TakeNewest(Next, frame => frame.Size, size) is null);
        }
        return Task.CompletedTask;
    }

    private static async Task HappyPath()
    {
        using var trial = new Trial();
        using var viewer = await trial.Connect();
        await trial.Submit(viewer);
        await trial.Prompted.Task;
        Require(trial.Frames.Calls == 0 && trial.Client.Available == 0);
        trial.Decide(true);
        await Rfb(viewer);
        await viewer.WriteAsync(new byte[] { 2, 0, 0, 1, 0, 0, 0, 0 });
        await viewer.WriteAsync(Full);
        await Expect(viewer, Header);
        await Expect(viewer, [0, 0, 255, 255, 0, 255, 0, 255, 255, 0, 0, 255, 0, 0, 0, 255]);
        await viewer.WriteAsync(Next);
        await Expect(viewer, [0, 0, 0, 0]);
        trial.Frames.Change = true;
        await viewer.WriteAsync(Next);
        await Expect(viewer, [0, 0, 0, 1, 0, 1, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0, 255, 255, 255, 255]);
        trial.Stop.Cancel();
        await trial.Ended();
        Require(trial.Frames.Disposed && trial.Frames.Calls == 3);
    }

    private static async Task Rfb(Stream stream)
    {
        await Expect(stream, Banner);
        await stream.WriteAsync(Banner);
        await Expect(stream, [1, 1]);
        await stream.WriteAsync(new byte[] { 1 });
        await Expect(stream, [0, 0, 0, 0]);
        await stream.WriteAsync(new byte[] { 1 });
        await Expect(stream, [0, 2, 0, 2, 32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 16, 8, 0, 0,
            0, 0, 0, 0, 0, 13]);
        await Expect(stream, "a+VNC Windows"u8.ToArray());
    }

    private static async Task Declined()
    {
        using var trial = new Trial();
        using var viewer = await trial.Connect();
        await trial.Submit(viewer);
        await trial.Prompted.Task;
        trial.Decide(false);
        await trial.Serving;
        Require(!trial.Opened);
        await Closed(viewer);
        await trial.CannotReuse();
    }

    private static async Task Expired()
    {
        using var trial = new Trial(TimeSpan.FromMilliseconds(120));
        await trial.Ended();
        Require(!trial.Prompted.Task.IsCompleted && !trial.Opened);
        await trial.CannotReuse();
        try
        {
            await trial.Client.ConnectAsync(IPAddress.Loopback, int.Parse(trial.Parts[2]), trial.Stop.Token);
            throw new InvalidOperationException();
        }
        catch (SocketException ex) when (ex.SocketErrorCode == SocketError.ConnectionRefused) { }
    }

    private static async Task ApprovalExpiry()
    {
        using var trial = new Trial(TimeSpan.FromSeconds(2));
        using var viewer = await trial.Connect();
        await trial.Submit(viewer);
        await trial.Prompted.Task;
        await trial.Ended();
        Require(!trial.Opened && !trial.Stop.IsCancellationRequested);
        await Closed(viewer);
    }

    private static Task Unique()
    {
        using var first = new ShareSession(IPAddress.Loopback);
        using var second = new ShareSession(IPAddress.Loopback);
        var parts = first.InvitationText().Split(' ');
        var other = second.InvitationText().Split(' ');
        foreach (var i in new[] { 3, 4 })
            Require(parts[i] != other[i] && parts[i].All(char.IsAsciiHexDigitLower));
        return Task.CompletedTask;
    }

    private static async Task WrongPin()
    {
        using var trial = new Trial();
        try
        {
            using var viewer = await trial.Connect(validPin: false);
            throw new InvalidOperationException();
        }
        catch (AuthenticationException) { }
        await trial.Ended();
        Require(!trial.Prompted.Task.IsCompleted && !trial.Opened);
    }

    private static async Task BadToken()
    {
        using var other = new ShareSession(IPAddress.Loopback);
        using var trial = new Trial();
        using var viewer = await trial.Connect();
        await trial.Submit(viewer, other.InvitationText().Split(' ')[4]);
        await trial.Ended();
        Require(!trial.Prompted.Task.IsCompleted && !trial.Opened);
        await Closed(viewer);
        await trial.CannotReuse();
    }

    private static async Task BadLine()
    {
        foreach (var tail in new[] { "\r\n", "\nextra" })
        {
            using var trial = new Trial();
            using var viewer = await trial.Connect();
            await viewer.WriteAsync(Encoding.ASCII.GetBytes($"APV1 {trial.Parts[4]}{tail}"));
            await trial.Ended();
            Require(!trial.Prompted.Task.IsCompleted && !trial.Opened);
        }
    }

    private static async Task Plain()
    {
        using var trial = new Trial();
        await trial.Client.ConnectAsync(IPAddress.Loopback, int.Parse(trial.Parts[2]), trial.Stop.Token);
        await trial.Client.GetStream().WriteAsync(Banner);
        trial.Client.Client.Shutdown(SocketShutdown.Send);
        await trial.Ended();
        Require(!trial.Opened && !trial.Prompted.Task.IsCompleted);
    }

    private static async Task Departed()
    {
        using var trial = new Trial();
        using var viewer = await trial.Connect();
        await trial.Submit(viewer);
        await trial.Prompted.Task;
        viewer.Dispose();
        await trial.Ended();
        Require(!trial.Opened);
    }

    private static async Task StopHandshake()
    {
        using var trial = new Trial();
        await trial.Client.ConnectAsync(IPAddress.Loopback, int.Parse(trial.Parts[2]), trial.Stop.Token);
        await trial.Client.GetStream().WriteAsync(new byte[] { 0x16 });
        trial.Stop.Cancel();
        await trial.Ended();
        Require(!trial.Opened && !trial.Prompted.Task.IsCompleted);
    }

    private static async Task StopApproval()
    {
        using var trial = new Trial();
        using var viewer = await trial.Connect();
        await trial.Submit(viewer);
        await trial.Prompted.Task;
        trial.Stop.Cancel();
        await trial.Ended();
        Require(!trial.Opened);
        await Closed(viewer);
    }

    private static async Task CloseSource()
    {
        using var trial = new Trial();
        using var viewer = await trial.Authorized();
        await Rfb(viewer);
        trial.Frames.Close();
        await trial.Ended();
        Require(trial.Frames.Disposed && trial.Frames.Calls == 0);
        await Closed(viewer);
    }

    private static async Task ExternalStop()
    {
        using var trial = new Trial();
        using var viewer = await trial.Authorized();
        await Rfb(viewer);
        await viewer.WriteAsync(Full.AsMemory(0, 2));
        // The request is incomplete and the host is waiting in a TLS read.
        await Task.Run(trial.Stop.Cancel);
        await Closed(viewer);
        await trial.Ended();
        Require(trial.Frames.Disposed && trial.Frames.Calls == 0);
    }

    private static async Task Bounds()
    {
        byte[][] bad =
        [
            [3, 0, 0, 0, 0, 0, 0, 0, 0, 2],  // zero width
            [3, 0, 0xff, 0xff, 0, 0, 0, 2, 0, 2],
            [3, 2, 0, 0, 0, 0, 0, 2, 0, 2],
            [2, 0, 1, 1], // excessive encoding count
            new byte[20], // unsupported pixel format
            new byte[17 * 4].Select((_, i) => i % 4 == 0 ? (byte)2 : (byte)0).ToArray()
        ];
        foreach (var bytes in bad) await RejectedRequest(bytes);
    }

    private static async Task ViewOnly()
    {
        foreach (byte kind in new byte[] { 4, 5, 6, 255 })
            await RejectedRequest([kind]);
    }

    private static async Task RejectedRequest(byte[] bytes)
    {
        using var trial = new Trial();
        using var viewer = await trial.Authorized();
        await Rfb(viewer);
        await viewer.WriteAsync(bytes);
        await trial.Ended();
        Require(trial.Serving.Exception?.InnerException is InvalidDataException);
        Require(trial.Frames.Disposed && trial.Frames.Calls == 0);
    }

    private static async Task Formats()
    {
        using var trial = new Trial();
        using var viewer = await trial.Connect();
        await viewer.WriteAsync("AP"u8.ToArray());
        await viewer.WriteAsync(Encoding.ASCII.GetBytes($"V1 {trial.Parts[4]}\n"));
        await trial.Prompted.Task;
        trial.Decide(true);
        await Rfb(viewer);
        await viewer.WriteAsync(new byte[] { 0, 0, 0, 0, 16, 16, 0, 1, 0, 31, 0, 63, 0, 31, 11, 5, 0, 0, 0, 0 });
        await viewer.WriteAsync(Full);
        await Expect(viewer, Header);
        await Expect(viewer, [0, 248, 224, 7, 31, 0, 0, 0]);
        await viewer.WriteAsync(new byte[] { 0, 0, 0, 0, 8, 8, 0, 1, 0, 7, 0, 7, 0, 3, 5, 2, 0, 0, 0, 0 });
        await viewer.WriteAsync(Next);
        await Expect(viewer, Header);
        await Expect(viewer, [224, 28, 3, 0]);
        trial.Stop.Cancel();
        await trial.Ended();
    }

    private static async Task Partial()
    {
        using var trial = new Trial();
        using var viewer = await trial.Authorized();
        await Rfb(viewer);
        await viewer.WriteAsync(new byte[] { 3, 1, 0, 0, 0, 0, 0, 2, 0, 1 });
        await Expect(viewer, [0, 0, 0, 1, 0, 0, 0, 0, 0, 2, 0, 1, 0, 0, 0, 0]);
        await Expect(viewer, [0, 0, 255, 255, 0, 255, 0, 255]);
        await viewer.WriteAsync(Next);
        await Expect(viewer, [0, 0, 0, 1, 0, 0, 0, 1, 0, 2, 0, 1, 0, 0, 0, 0]);
        await Expect(viewer, [255, 0, 0, 255, 0, 0, 0, 255]);
        trial.Stop.Cancel();
        await trial.Ended();
    }

    private static async Task Quantization()
    {
        foreach (int bytes in new[] { 1, 2 })
        {
            using var encoder = new RawEncoder(new FrameSize(1, 1));
            using var stream = new MemoryStream();
            var rect = new Rectangle(0, 0, 1, 1);
            encoder.Pixels[3] = 255;
            await encoder.SendAsync(stream, rect, true, bytes, default);
            Require(stream.Length == 16 + bytes);
            stream.SetLength(0);
            encoder.Pixels[0] = encoder.Pixels[1] = encoder.Pixels[2] = 1;
            await encoder.SendAsync(stream, rect, true, bytes, default);
            Require(stream.ToArray().SequenceEqual(new byte[4]));
            stream.SetLength(0);
            encoder.Pixels[0] = 128;
            await encoder.SendAsync(stream, rect, true, bytes, default);
            Require(stream.Length == 16 + bytes);
        }
    }

    private static async Task Large()
    {
        FrameSize size = new(1337, 137);
        using var encoder = new RawEncoder(size);
        using var stream = new MemoryStream();
        new Random(7).NextBytes(encoder.Pixels);
        for (int i = 3; i < encoder.Pixels.Length; i += 4) encoder.Pixels[i] = 255;
        var original = encoder.Pixels.ToArray();
        await encoder.SendAsync(stream, new Rectangle(0, 0, size.Width, size.Height), false, 4, default);
        Require(stream.ToArray().AsSpan(16).SequenceEqual(original));
    }

    private static async Task Protocol()
    {
        foreach (bool old in new[] { true, false })
        {
            using var trial = new Trial();
            using var viewer = await trial.Authorized();
            await Expect(viewer, Banner);
            await viewer.WriteAsync(old ? "RFB 003.003\n"u8.ToArray() : Banner);
            if (!old)
            {
                await Expect(viewer, [1, 1]);
                await viewer.WriteAsync(new byte[] { 2 });
            }
            await trial.Ended();
            Require(trial.Serving.Exception?.InnerException is InvalidDataException && trial.Frames.Calls == 0);
        }
    }

    private static async Task Closed(Stream viewer)
    {
        try { Require(await viewer.ReadAsync(new byte[1]) == 0); }
        catch (IOException) { }
    }

    private static async Task Expect(Stream stream, byte[] expected)
    {
        byte[] got = new byte[expected.Length];
        await stream.ReadExactlyAsync(got);
        Require(got.SequenceEqual(expected));
    }

    private sealed class Trial : IDisposable
    {
        internal readonly ShareSession Host;
        internal readonly TcpClient Client = new(AddressFamily.InterNetwork);
        internal readonly CancellationTokenSource Stop = new(TimeSpan.FromSeconds(8));
        internal readonly TaskCompletionSource Prompted = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal readonly Synthetic Frames = new();
        internal readonly Task Serving;
        internal readonly string[] Parts;
        private readonly TaskCompletionSource<bool> answer = new(TaskCreationOptions.RunContinuationsAsynchronously);

        internal Trial(TimeSpan? lifetime = null)
        {
            Host = new ShareSession(IPAddress.Loopback, lifetime);
            Parts = Host.InvitationText().Split(' ');
            Require(Parts.Length == 5 && Parts[0] == "APV1" && Parts[1] == "127.0.0.1");
            Require(int.Parse(Parts[2]) >= 1024 && Parts[3].Length == 64 && Parts[4].Length == 32);
            Serving = Host.RunAsync(async (address, stop) =>
            {
                Require(address.Equals(IPAddress.Loopback));
                Prompted.SetResult();
                return await answer.Task.WaitAsync(stop);
            }, () => { Opened = true; return Frames; }, Stop.Token);
        }

        internal bool Opened { get; private set; }
        internal void Decide(bool allow) => answer.SetResult(allow);

        internal async Task<SslStream> Authorized()
        {
            var viewer = await Connect();
            await Submit(viewer);
            await Prompted.Task;
            Decide(true);
            return viewer;
        }

        internal async Task CannotReuse()
        {
            bool rejected = false;
            try { await Host.RunAsync((_, _) => Task.FromResult(true), () => Frames, Stop.Token); }
            catch (InvalidOperationException) { rejected = true; }
            Require(rejected);
        }

        internal async Task<SslStream> Connect(bool validPin = true)
        {
            await Client.ConnectAsync(IPAddress.Loopback, int.Parse(Parts[2]), Stop.Token);
            var tls = new SslStream(Client.GetStream(), false, (_, certificate, _, _) =>
            {
                var hash = certificate!.GetCertHash(HashAlgorithmName.SHA256);
                return CryptographicOperations.FixedTimeEquals(hash,
                    validPin ? Convert.FromHexString(Parts[3]) : new byte[32]);
            });
            try
            {
                await tls.AuthenticateAsClientAsync(new SslClientAuthenticationOptions
                {
                    TargetHost = "127.0.0.1",
                    EnabledSslProtocols = SslProtocols.Tls12 | SslProtocols.Tls13,
                    AllowTlsResume = false
                }, Stop.Token);
                Require(tls.IsEncrypted && tls.IsAuthenticated);
                return tls;
            }
            catch
            {
                tls.Dispose();
                if (Serving.IsFaulted) await Serving;
                throw;
            }
        }

        internal Task Submit(Stream stream, string? token = null) =>
            stream.WriteAsync(Encoding.ASCII.GetBytes($"APV1 {token ?? Parts[4]}\n")).AsTask();

        internal async Task Ended()
        {
            try { await Serving.WaitAsync(TimeSpan.FromSeconds(3)); }
            catch (Exception ex) when (ex is OperationCanceledException or IOException or
                ObjectDisposedException or SocketException or AuthenticationException or InvalidDataException)
            { }
            Require(Serving.IsCompleted);
        }

        public void Dispose()
        {
            Stop.Cancel();
            Client.Dispose();
            Host.Dispose();
            Stop.Dispose();
            Frames.Dispose();
        }
    }

    private sealed class Synthetic : IFrameSource
    {
        private readonly CancellationTokenSource closed = new();
        public FrameSize Size => new(2, 2);
        public CancellationToken Closed => closed.Token;
        internal int Calls;
        internal bool Change;
        internal bool Disposed;
        internal void Close() => closed.Cancel();

        public Task UpdateAsync(byte[] pixels, CancellationToken stop)
        {
            stop.ThrowIfCancellationRequested();
            Calls++;
            byte[] fixture = [0, 0, 255, 255, 0, 255, 0, 255, 255, 0, 0, 255, 1, 2, 3, 0];
            if (Change) fixture.AsSpan(4, 4).Fill(255);
            fixture.CopyTo(pixels, 0);
            return Task.CompletedTask;
        }

        public void Dispose()
        {
            Disposed = true;
            closed.Dispose();
        }
    }
}
