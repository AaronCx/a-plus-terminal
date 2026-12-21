using System.Diagnostics;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Security.Cryptography;
using Microsoft.Win32;
using Windows.Graphics.Capture;
using WinRT.Interop;

namespace APlusVNC;

internal sealed class HostWindow : Form
{
    private static readonly Color Ink = Color.FromArgb(19, 38, 51);
    private static readonly Color Teal = Color.FromArgb(0, 105, 92);
    private static readonly Color StopColor = Color.FromArgb(157, 41, 48);
    private static readonly Color Slate = Color.FromArgb(64, 82, 94);
    private static readonly Color Paper = Color.FromArgb(245, 248, 250);

    private readonly Label state = Caption("OFFLINE", 10, true);
    private readonly Label source = Caption("No window or display selected", 11, true);
    private readonly Label headline = Caption("", 15, true);
    private readonly Label detail = Caption("", 10);
    private readonly Label secret = Caption("", 10);
    private readonly ComboBox addresses = new() { DropDownStyle = ComboBoxStyle.DropDownList };
    private readonly Button choose = ActionButton("Choose source", Ink);
    private readonly Button primary = ActionButton("Create invitation", Teal);
    private readonly Button allow = ActionButton("Start sharing", Teal);
    private readonly Button stop = ActionButton("Cancel", StopColor);
    private readonly System.Windows.Forms.Timer timer = new() { Interval = 250 };

    private volatile GraphicsCaptureItem? selection;
    private FrameSize selectedSize;
    private volatile CancellationTokenSource? lifetime;
    private int interruptions;
    private int selectedAt;
    private TaskCompletionSource<bool>? consent;
    private string? invitation;
    private long issuedAt;
    private bool closing;
    private bool sharing;
    private bool picking;

    internal HostWindow()
    {
        Text = "a+VNC  ·  Windows";
        AutoScaleDimensions = new SizeF(96, 96);
        AutoScaleMode = AutoScaleMode.Dpi;
        Font = new Font("Segoe UI", 10);
        ClientSize = new Size(680, 522);
        StartPosition = FormStartPosition.CenterScreen;
        BackColor = Paper;
        ForeColor = Ink;
        MaximizeBox = false;
        FormBorderStyle = FormBorderStyle.FixedSingle;
        KeyPreview = true;

        var header = new Panel { BackColor = Ink };
        Place(this, header, 0, 0, 680, 74);
        Place(header, Caption("a+VNC", 21, true, Color.White), 28, 11, 118, 49);
        Place(header, Caption("Windows host", 11, false, Color.FromArgb(193, 211, 221)), 151, 17, 183, 40);
        state.TextAlign = ContentAlignment.MiddleRight;
        state.ForeColor = Color.FromArgb(140, 234, 204);
        Place(header, state, 330, 16, 320, 42);

        Place(this, Caption("1    SHARE SOURCE", 9, true, Slate), 30, 89, 390, 25);
        source.AutoEllipsis = true;
        Place(this, source, 30, 114, 412, 35);
        Place(this, choose, 462, 103, 188, 44);
        Place(this, Caption("2    PRIVATE NETWORK", 9, true, Slate), 30, 161, 340, 24);
        addresses.AccessibleName = "Private network for this invitation";
        Place(this, addresses, 30, 191, 620, 34);

        var card = new Panel { BackColor = Color.White };
        Place(this, card, 30, 235, 620, 179);
        Place(card, headline, 18, 10, 584, 36);
        detail.ForeColor = Slate;
        Place(card, detail, 18, 47, 584, 57);
        secret.Font = new Font("Consolas", 10);
        secret.ForeColor = Teal;
        Place(card, secret, 18, 102, 584, 70);

        Place(this, Caption("View only  ·  No keyboard, mouse or clipboard", 9, false, Slate), 30, 469, 560, 40);
        Place(this, stop, 30, 429, 177, 44);
        Place(this, allow, 221, 429, 191, 44);
        Place(this, primary, 425, 429, 225, 44);
        choose.TabIndex = 0;
        addresses.TabIndex = 1;
        primary.TabIndex = 2;
        stop.TabIndex = 3;
        allow.TabIndex = 4;
        choose.Click += Pick;
        primary.Click += Proceed;
        allow.Click += (_, _) =>
        {
            allow.Enabled = false;
            consent?.TrySetResult(true);
        };
        stop.Click += (_, _) => Stop();
        addresses.SelectedIndexChanged += (_, _) => EnablePrimary();
        timer.Tick += (_, _) => UpdateClock();
        ResetView();
    }

    private static Label Caption(string text, float size, bool bold = false, Color? color = null) => new()
    {
        Text = text,
        ForeColor = color ?? Ink,
        TextAlign = ContentAlignment.MiddleLeft,
        UseMnemonic = false,
        Font = new Font("Segoe UI", size, bold ? FontStyle.Bold : FontStyle.Regular)
    };

    private static Button ActionButton(string title, Color color) => new()
    {
        Text = title,
        ForeColor = Color.White,
        BackColor = color,
        Font = new Font("Segoe UI", 10, FontStyle.Bold),
        FlatStyle = FlatStyle.Flat,
        FlatAppearance = { BorderSize = 0 },
        Cursor = Cursors.Hand
    };

    private static void Place(Control parent, Control child, int x, int y, int width, int height)
    {
        child.SetBounds(x, y, width, height);
        parent.Controls.Add(child);
    }

    protected override void OnShown(EventArgs e)
    {
        base.OnShown(e);
        // SystemEvents uses the subscriber's synchronization context. Register
        // off the UI thread so a blocked window cannot defer socket closure.
        Task.Run(WatchSystemSession).GetAwaiter().GetResult();
        NetworkChange.NetworkAddressChanged += NetworkChanged;
    }

    private void WatchSystemSession()
    {
        SystemEvents.SessionSwitch += SessionChanged;
        SystemEvents.PowerModeChanged += PowerChanged;
    }

    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        if (lifetime is not null)
        {
            closing = true;
            Stop();
            e.Cancel = true;
        }
        base.OnFormClosing(e);
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        SystemEvents.SessionSwitch -= SessionChanged;
        SystemEvents.PowerModeChanged -= PowerChanged;
        NetworkChange.NetworkAddressChanged -= NetworkChanged;
        ForgetSelection();
        timer.Dispose();
        base.OnFormClosed(e);
    }

    protected override void OnDeactivate(EventArgs e)
    {
        HideCode();
        base.OnDeactivate(e);
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        if (e.KeyCode == Keys.Escape && lifetime is not null)
        {
            Stop();
            e.Handled = true;
        }
        base.OnKeyDown(e);
    }

    private void SessionChanged(object? sender, SessionSwitchEventArgs e) => Interrupt();
    private void PowerChanged(object sender, PowerModeChangedEventArgs e)
    {
        if (e.Mode == PowerModes.Suspend) Interrupt();
    }

    private void NetworkChanged(object? sender, EventArgs e) => Interrupt();

    private void SourceClosed(GraphicsCaptureItem sender, object args)
    {
        if (ReferenceEquals(sender, selection))
            Interrupt();
    }

    private void Interrupt()
    {
        // A lock or suspend notification can arrive off the UI thread.
        // Close the active socket immediately, even with a blocked UI.
        Interlocked.Increment(ref interruptions);
        var current = lifetime;
        try { current?.Cancel(); }
        catch (ObjectDisposedException) { } // Already stopped and disposed.
        Post(() =>
        {
            if (!ReferenceEquals(current, lifetime)) return;
            if (current is not null) Stop();
            else if (!picking) ResetView("Sharing unavailable", "The source, network or Windows session changed. Choose again.");
        });
    }

    private void Post(Action action)
    {
        if (!IsHandleCreated || IsDisposed) return;
        try { BeginInvoke(action); }
        catch (InvalidOperationException) { } // Window already closing.
    }

    private void Stop()
    {
        ForgetCode();
        lifetime?.Cancel();
        consent?.TrySetResult(false);
    }

    private void ResetView(string title = "Connect your iPhone", string? message = null)
    {
        ForgetSelection();
        ForgetCode();
        consent = null;
        sharing = false;
        Text = "a+VNC  ·  Windows";
        state.Text = "OFFLINE";
        source.Text = "No window or display selected";
        choose.Enabled = addresses.Enabled = true;
        stop.Visible = false;
        allow.Visible = false;
        primary.Visible = true;
        primary.Text = "Create invitation";
        headline.Text = title;
        detail.Text = message ?? "Choose a window or display and a network your iPhone can reach. Only share with a device you trust.";
        secret.Text = "";
        addresses.Items.Clear();
        addresses.Items.Add("Choose the address your iPhone can reach");
        try
        {
            foreach (var address in Networks())
                addresses.Items.Add(address);
        }
        catch (NetworkInformationException) { }
        if (addresses.Items.Count == 1)
            detail.Text = "Connect to a private network first. Public addresses and automatic port forwarding are disabled.";
        addresses.SelectedIndex = 0;
        EnablePrimary();
    }

    private sealed record Network(string Name, IPAddress Address)
    {
        public override string ToString() => $"{Name}   ·   {Address}";
    }

    private static IEnumerable<Network> Networks() =>
        NetworkInterface.GetAllNetworkInterfaces()
            .Where(adapter => adapter.OperationalStatus == OperationalStatus.Up &&
                adapter.NetworkInterfaceType != NetworkInterfaceType.Loopback)
            .SelectMany(adapter => adapter.GetIPProperties().UnicastAddresses
                .Where(info => ShareSession.IsPrivate(info.Address))
                .Select(info => new Network(adapter.Name, info.Address)))
            .DistinctBy(network => network.Address);

    private void EnablePrimary() => primary.Enabled = !picking &&
        selection is not null && addresses.SelectedItem is Network;

    private async void Pick(object? sender, EventArgs e)
    {
        if (picking || lifetime is not null) return;
        picking = true;
        var generation = Volatile.Read(ref interruptions);
        ForgetSelection();
        source.Text = "No window or display selected";
        headline.Text = "Choose what to share";
        detail.Text = "Windows will ask you to pick one window or display.";
        choose.Enabled = primary.Enabled = false;
        try
        {
            if (!GraphicsCaptureSession.IsSupported()) throw new NotSupportedException();
            var picker = new GraphicsCapturePicker();
            InitializeWithWindow.Initialize(picker, Handle);
            var item = await picker.PickSingleItemAsync();
            if (IsDisposed) return;
            if (generation != Volatile.Read(ref interruptions))
            {
                ResetView("Selection canceled", "Your network or Windows session changed. Choose again.");
                return;
            }
            if (item is null) return;
            var size = WindowsFrames.SizeOf(item);
            if (!size.Supported)
            {
                ResetView("Choose a smaller source", "Use up to 4,096 pixels per side and 9 megapixels in total. A single window works well.");
                return;
            }
            selection = item;
            selectedSize = size;
            selectedAt = generation;
            item.Closed += SourceClosed;
            source.Text = $"{size.Width} × {size.Height}   ·   {item.DisplayName}";
            headline.Text = "Create a one-time invitation";
            detail.Text = "Your phone has two minutes to connect. You’ll confirm on this PC before a single frame is shared.";
        }
        catch (Exception ex) when (ex is NotSupportedException or UnauthorizedAccessException or
            ArgumentException or OperationCanceledException or
            System.Runtime.InteropServices.COMException or InvalidOperationException)
        {
            if (!IsDisposed) ResetView("Can’t select that source", "Make sure Windows permits screen capture and try again.");
        }
        finally
        {
            picking = false;
            if (!IsDisposed)
            {
                choose.Enabled = true;
                EnablePrimary();
            }
        }
    }

    private void ForgetSelection()
    {
        if (selection is not null) selection.Closed -= SourceClosed;
        selection = null;
    }

    private async void Proceed(object? sender, EventArgs e)
    {
        if (lifetime is not null)
        {
            if (invitation is null) return;
            if (secret.Text.Length != 0) HideCode();
            else
            {
                secret.Text = invitation;
                primary.Text = "Hide invitation";
            }
            return;
        }
        if (picking || selection is null || addresses.SelectedItem is not Network network) return;
        lifetime = new CancellationTokenSource();
        choose.Enabled = addresses.Enabled = false;
        stop.Text = "Cancel";
        stop.Visible = true;
        string result = "Invitation closed";
        issuedAt = Stopwatch.GetTimestamp();
        try
        {
            if (selectedAt != Volatile.Read(ref interruptions))
                throw new OperationCanceledException();
            using var session = new ShareSession(network.Address);
            invitation = session.InvitationText();
            issuedAt = Stopwatch.GetTimestamp();
            headline.Text = "Waiting for your iPhone";
            detail.Text = "In a+Terminal, tap + and choose View Windows PC. Reveal the invitation and enter it privately. Anyone with this text can request access.";
            primary.Text = "Reveal invitation";
            timer.Start();
            UpdateClock();
            stop.Focus();
            await session.RunAsync(Approve, Open, lifetime.Token);
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or SocketException or
            CryptographicException or AuthenticationException or OperationCanceledException or ObjectDisposedException or
            TimeoutException or SourceChangedException or UnauthorizedAccessException or ArgumentException or
            System.Runtime.InteropServices.COMException or NotSupportedException or InvalidOperationException)
        {
            result = ex switch
            {
                SourceChangedException => "The shared source changed size",
                _ when lifetime.IsCancellationRequested => sharing ? "Sharing stopped" : "Invitation canceled",
                _ when sharing => "Sharing ended",
                _ when Stopwatch.GetElapsedTime(issuedAt) >= ShareSession.Lifetime => "Invitation expired",
                _ when ex is AuthenticationException or InvalidDataException => "Connection declined",
                _ => "Couldn’t connect"
            };
        }
        finally
        {
            lifetime.Dispose();
            lifetime = null;
            if (closing) Close();
            else ResetView(result, "Nothing is being shared. Choose a source to start again.");
        }
    }

    private Task<bool> Approve(IPAddress address, CancellationToken stopToken)
    {
        ForgetCode();
        consent = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        state.Text = "APPROVAL REQUIRED";
        headline.Text = "Share with this viewer?";
        detail.Text = $"A viewer at {address} has your invitation. Allow only if you just requested access on your iPhone.";
        stop.Text = "Decline";
        // Use a separate location from Reveal so a second click can't
        // accidentally authorize a viewer as the prompt appears.
        primary.Visible = false;
        allow.Enabled = allow.Visible = true;
        stop.Focus();
        return consent.Task.WaitAsync(stopToken);
    }

    private IFrameSource Open()
    {
        if (selection is null || lifetime is null || lifetime.IsCancellationRequested)
            throw new OperationCanceledException();
        var frames = new WindowsFrames(selection, selectedSize);
        consent = null;
        sharing = true;
        allow.Visible = false;
        Text = "Sharing  ·  a+VNC";
        state.Text = "SHARING  ·  VIEW ONLY";
        headline.Text = "Your iPhone can see this source";
        detail.Text = "Use Stop sharing or press Esc here to end the session. Changing the source size ends sharing.";
        primary.Visible = false;
        stop.Text = "Stop sharing";
        stop.Focus();
        return frames;
    }

    private void UpdateClock()
    {
        if (invitation is null) return;
        var seconds = Math.Max(0, (int)Math.Ceiling((ShareSession.Lifetime - Stopwatch.GetElapsedTime(issuedAt)).TotalSeconds));
        state.Text = $"WAITING   ·   {seconds / 60}:{seconds % 60:00}";
        if (seconds == 0) HideCode();
    }

    private void HideCode()
    {
        secret.Text = "";
        if (invitation is not null) primary.Text = "Reveal invitation";
    }

    private void ForgetCode()
    {
        timer.Stop();
        invitation = null;
        HideCode();
    }
}
