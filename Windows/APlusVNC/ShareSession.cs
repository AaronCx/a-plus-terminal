using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;

namespace APlusVNC;

// APV1 binds one invitation, a fresh TLS identity and one connection. There is
// no RFB listener. Only the accepted, pinned TLS channel can reach the encoder.
internal sealed class ShareSession : IDisposable
{
    internal static readonly TimeSpan Lifetime = TimeSpan.FromMinutes(2);
    private static readonly TimeSpan AuthenticationLimit = TimeSpan.FromSeconds(12);
    private readonly TcpListener listener;
    private readonly X509Certificate2 certificate;
    private readonly byte[] greeting;
    private readonly CancellationTokenSource invitation;
    private int used;

    internal ShareSession(IPAddress address, TimeSpan? validity = null)
    {
        if (!IsPrivate(address) && !address.Equals(IPAddress.Loopback))
            throw new ArgumentException("Choose a private IPv4 address.", nameof(address));

        certificate = NewIdentity(address);
        listener = new TcpListener(address, 0) { ExclusiveAddressUse = true };
        try
        {
            listener.Start(1);
            if (Endpoint.Port < 1024)
                throw new IOException("An unprivileged port is required.");
            invitation = new CancellationTokenSource(validity ?? Lifetime);
            greeting = "APV1 00000000000000000000000000000000\n"u8.ToArray();
            Span<byte> random = stackalloc byte[16];
            RandomNumberGenerator.Fill(random);
            if (!Convert.TryToHexStringLower(random, greeting.AsSpan(5, 32), out var written) || written != 32)
                throw new CryptographicException();
            CryptographicOperations.ZeroMemory(random);
        }
        catch
        {
            listener.Stop();
            certificate.Dispose();
            throw;
        }
    }

    internal static bool IsPrivate(IPAddress address) =>
        address.AddressFamily == AddressFamily.InterNetwork &&
        address.GetAddressBytes() is [10, ..] or [192, 168, ..] or
            [172, >= 16 and <= 31, ..] or [100, >= 64 and <= 127, ..];

    internal IPEndPoint Endpoint => (IPEndPoint)listener.LocalEndpoint;

    // Fetch only for the foreground invite view. Do not log, store, or put it
    // in a URI, the command line, or clipboard history.
    internal string InvitationText()
    {
        if (Volatile.Read(ref used) != 0 || invitation.IsCancellationRequested)
            throw new InvalidOperationException();
        var pin = Convert.ToHexStringLower(certificate.GetCertHash(HashAlgorithmName.SHA256));
        return FormattableString.Invariant(
            $"APV1 {Endpoint.Address} {Endpoint.Port} {pin} {System.Text.Encoding.ASCII.GetString(greeting, 5, 32)}");
    }

    private static X509Certificate2 NewIdentity(IPAddress address)
    {
        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        var request = new CertificateRequest("CN=APlusVNC", key, HashAlgorithmName.SHA256);
        var names = new SubjectAlternativeNameBuilder();
        names.AddIpAddress(address);
        request.CertificateExtensions.Add(names.Build());
        request.CertificateExtensions.Add(new X509BasicConstraintsExtension(false, false, 0, true));
        request.CertificateExtensions.Add(new X509KeyUsageExtension(X509KeyUsageFlags.DigitalSignature, true));
        request.CertificateExtensions.Add(new X509EnhancedKeyUsageExtension(
            new OidCollection { new Oid("1.3.6.1.5.5.7.3.1") }, false));
        var now = DateTimeOffset.UtcNow;
        using var generated = request.CreateSelfSigned(now.AddMinutes(-5), now.AddMinutes(10));
        // Schannel rejects purely ephemeral keys on some Windows versions
        // (SEC_E_NO_CREDENTIALS). Let Windows manage a temporary user key
        // without installing a certificate or requesting PersistKeySet.
        var pfx = generated.Export(X509ContentType.Pkcs12);
        try
        {
            return X509CertificateLoader.LoadPkcs12(pfx, null, X509KeyStorageFlags.UserKeySet);
        }
        finally
        {
            CryptographicOperations.ZeroMemory(pfx);
        }
    }

    internal async Task RunAsync(
        Func<IPAddress, CancellationToken, Task<bool>> approve,
        Func<IFrameSource> open,
        CancellationToken stop)
    {
        if (Interlocked.Exchange(ref used, 1) != 0)
            throw new InvalidOperationException("An invitation can be used only once.");

        using var gate = CancellationTokenSource.CreateLinkedTokenSource(stop, invitation.Token);
        try
        {
            using TcpClient client = await listener.AcceptTcpClientAsync(gate.Token);
            listener.Stop();
            client.NoDelay = true;
            var peer = (IPEndPoint)client.Client.RemoteEndPoint!;
            using var close = gate.Token.Register(client.Dispose);
            using var tls = new SslStream(client.GetStream(), leaveInnerStreamOpen: false);
            await AuthenticateAsync(tls, gate.Token);
            if (!await ApprovedAsync(tls, peer.Address, approve, gate.Token))
                return;
            gate.Token.ThrowIfCancellationRequested();

            // The deadline applies to approval, never to an active share.
            invitation.CancelAfter(Timeout.InfiniteTimeSpan);
            using var source = open();
            using var active = CancellationTokenSource.CreateLinkedTokenSource(gate.Token, source.Closed);
            using var end = active.Token.Register(client.Dispose);
            await Task.Run(() => FrameServer.ServeAsync(tls, source, active.Token), active.Token);
        }
        finally
        {
            listener.Stop();
            CryptographicOperations.ZeroMemory(greeting);
        }
    }

    private static async Task<bool> ApprovedAsync(SslStream tls, IPAddress peer,
        Func<IPAddress, CancellationToken, Task<bool>> approve, CancellationToken stop)
    {
        // Until the RFB banner the viewer must remain silent. Stop waiting
        // immediately if it disconnects, cancels or sends unsolicited data.
        using var wait = CancellationTokenSource.CreateLinkedTokenSource(stop);
        var early = tls.ReadAsync(new byte[1], wait.Token).AsTask();
        try
        {
            if (early.IsCompleted) throw new InvalidDataException();
            var decision = approve(peer, wait.Token);
            if (await Task.WhenAny(early, decision) == early)
                throw new InvalidDataException();
            return await decision;
        }
        finally
        {
            wait.Cancel();
            try
            {
                await early;
                throw new InvalidDataException();
            }
            catch (OperationCanceledException) when (wait.IsCancellationRequested) { }
        }
    }

    private async Task AuthenticateAsync(SslStream tls, CancellationToken stop)
    {
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(stop);
        limit.CancelAfter(AuthenticationLimit);
        await tls.AuthenticateAsServerAsync(new SslServerAuthenticationOptions
        {
            ServerCertificate = certificate,
            EnabledSslProtocols = SslProtocols.Tls12 | SslProtocols.Tls13,
            AllowRenegotiation = false,
            AllowTlsResume = false,
            EncryptionPolicy = EncryptionPolicy.RequireEncryption
        }, limit.Token);

        var received = new byte[greeting.Length + 1];
        try
        {
            int count = 0;
            while (count < greeting.Length)
            {
                int part = await tls.ReadAsync(received.AsMemory(count), limit.Token);
                if (part == 0) throw new EndOfStreamException();
                count += part;
            }
            if (count != greeting.Length ||
                !CryptographicOperations.FixedTimeEquals(received.AsSpan(0, count), greeting))
                throw new AuthenticationException();
        }
        finally
        {
            CryptographicOperations.ZeroMemory(received);
            CryptographicOperations.ZeroMemory(greeting);
        }
    }

    public void Dispose()
    {
        invitation.Cancel();
        listener.Stop();
        invitation.Dispose();
        certificate.Dispose();
        CryptographicOperations.ZeroMemory(greeting);
    }
}
