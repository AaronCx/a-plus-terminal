# a+VNC for Windows

Share one window or display with the **View Windows PC** feature in the
a+Terminal beta. The Windows host and the PlusRFB viewer are both part of
this repository. This is an opt-in, view-only session for one viewer.
It has no remote input, clipboard sharing, audio, service or unattended mode.

## Run the host

Use Windows 10 build 19041 or later with screen capture enabled, a Direct3D 11
device and the .NET 10 desktop runtime. To build from source, install the
.NET 10 SDK with Windows desktop support. Run these commands on Windows
from this directory.

```powershell
dotnet build APlusVNC.csproj -c Release
dotnet run --project APlusVNC.csproj -c Release --no-build
```

1. On Windows, select **Choose source** and use the system picker. A single
   window helps keep notifications and other apps out of view. Keep the
   source at the same size, up to 4,096 pixels per side and 9 million pixels.
2. Choose an address your phone can reach on your private network. Select
   **Create invitation**. The host listens on that address and a temporary
   port for one connection. It does not open firewall rules or forward ports.
3. In a+Terminal, use **+ → View Windows PC**. On the PC select **Reveal
   invitation**. Enter the entire invitation, including the spaces, in
   the phone's masked field. Keep the invitation private. It expires in
   two minutes and a failed connection consumes it.
4. Confirm the request on your PC only if you initiated it on the phone.
   The source starts capturing after you choose **Start sharing**.
5. Use **Stop sharing** or press **Esc** in the host window. A locked
   session, sleep, network change, closed source or disconnect also ends
   the share. Reconnect with a fresh invitation.

If the phone cannot connect, verify that the selected network permits a
direct connection and that the invitation is still current. Keep private
network traffic private. Never paste an invitation into a support report.

## Scope and verification

The host uses the Windows capture picker and system capture indicator.
Each invitation carries a numeric private IPv4 endpoint, a fresh TLS
certificate fingerprint and a one-use random token. Windows manages a
temporary user key for Schannel. The host disposes its certificate on
normal exit. Windows controls temporary key storage and cleanup after
an unexpected exit. The app installs no trusted certificate.
After a pinned TLS handshake, the token and local approval gate a restricted
RFB 3.8 session. The host serves Raw updates at most eight times per
second. Select **Use 16-bit color** on the phone to reduce bandwidth.
A saved Monitor and a PC invitation are separate connections.

Run the executable checks from the same directory.

```powershell
dotnet run --project Tests/APlusVNC.Tests.csproj -c Release
```

They use loopback, synthetic frames and an in-memory platform bitmap.
They never open a picker or capture the desktop. Check the
[device procedure](../../docs/qa/vnc-perf.md#6-windows-host-and-iphone-viewer-beta)
separately on a phone and PC before release.
Include lock and suspend while the host UI is busy. Verify that the
viewer disconnects and that unlocking or resuming never restarts capture.
