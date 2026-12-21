using System.Runtime.InteropServices;
using System.Runtime.InteropServices.WindowsRuntime;
using Windows.Graphics.Capture;
using Windows.Graphics.DirectX;
using Windows.Graphics.DirectX.Direct3D11;
using Windows.Graphics.Imaging;
using WinRT;

namespace APlusVNC;

// Construct only after the host has approved this viewer. The OS picker grants
// one item. Keep its system capture indicator and never fall back to the desktop.
internal sealed class WindowsFrames : IFrameSource
{
    private const int Capacity = 2;
    private readonly IDirect3DDevice device;
    private readonly Direct3D11CaptureFramePool pool;
    private readonly GraphicsCaptureSession session;
    private readonly GraphicsCaptureItem item;
    private readonly CancellationTokenSource closed = new();
    private readonly SemaphoreSlim available = new(0, 1);
    private bool first = true;

    public FrameSize Size { get; }
    public CancellationToken Closed => closed.Token;

    internal WindowsFrames(GraphicsCaptureItem item, FrameSize selected)
    {
        this.item = item;
        Size = selected;
        var dimensions = item.Size;
        if (!Size.Supported || new FrameSize(dimensions.Width, dimensions.Height) != Size)
            throw new SourceChangedException();

        device = CreateDevice();
        try
        {
            pool = Direct3D11CaptureFramePool.CreateFreeThreaded(device,
                DirectXPixelFormat.B8G8R8A8UIntNormalized, Capacity, dimensions);
            try
            {
                session = pool.CreateCaptureSession(item);
                try
                {
                    item.Closed += ItemClosed;
                    pool.FrameArrived += FrameArrived;
                    session.StartCapture();
                }
                catch
                {
                    pool.FrameArrived -= FrameArrived;
                    item.Closed -= ItemClosed;
                    session.Dispose();
                    throw;
                }
            }
            catch
            {
                pool.Dispose();
                throw;
            }
        }
        catch
        {
            device.Dispose();
            throw;
        }
    }

    internal static FrameSize SizeOf(GraphicsCaptureItem item)
    {
        var dimensions = item.Size;
        return new FrameSize(dimensions.Width, dimensions.Height);
    }

    private void ItemClosed(GraphicsCaptureItem sender, object args)
    {
        try { closed.Cancel(); }
        catch (ObjectDisposedException) { } // Event already in flight at teardown.
    }

    private void FrameArrived(Direct3D11CaptureFramePool sender, object args)
    {
        if (available.CurrentCount != 0) return;
        try { available.Release(); }
        catch (SemaphoreFullException) { } // Coalesce frames until the next request.
    }

    public async Task UpdateAsync(byte[] pixels, CancellationToken stop)
    {
        // A still window may submit no new frames. Reuse the previous picture
        // for a full refresh or send an empty incremental heartbeat.
        while (true)
        {
            stop.ThrowIfCancellationRequested();
            // The semaphore is a wake-up hint, not a count. Two arrivals
            // can be followed by a still screen with no further events.
            available.Wait(0);
            using var frame = TakeNewest(pool.TryGetNextFrame, f =>
            {
                var content = f.ContentSize;
                return new FrameSize(content.Width, content.Height);
            }, Size);
            if (frame is null)
            {
                if (await available.WaitAsync(first ? 5000 : 400, stop)) continue;
                if (first) throw new TimeoutException();
                return;
            }
            using var bitmap = await SoftwareBitmap.CreateCopyFromSurfaceAsync(frame.Surface).AsTask(stop);
            Copy(bitmap, Size, pixels);
            first = false;
            return;
        }
    }

    internal static T? TakeNewest<T>(Func<T?> take, Func<T, FrameSize> sizeOf, FrameSize expected)
        where T : class, IDisposable
    {
        T? newest = null;
        try
        {
            for (int i = 0; i < Capacity; i++)
            {
                var next = take();
                if (next is null) break;
                newest?.Dispose();
                newest = next;
                if (sizeOf(next) != expected) throw new SourceChangedException();
            }
            return newest;
        }
        catch
        {
            newest?.Dispose();
            throw;
        }
    }

    internal static void Copy(SoftwareBitmap bitmap, FrameSize expected, byte[] destination)
    {
        if (bitmap.BitmapPixelFormat != BitmapPixelFormat.Bgra8 || bitmap.PixelWidth != expected.Width ||
            bitmap.PixelHeight != expected.Height || destination.Length != expected.ByteCount)
            throw new SourceChangedException();
        bitmap.CopyToBuffer(destination.AsBuffer());
    }

    public void Dispose()
    {
        item.Closed -= ItemClosed;
        pool.FrameArrived -= FrameArrived;
        session.Dispose();
        pool.Dispose();
        device.Dispose();
        closed.Dispose();
    }

    internal static IDirect3DDevice CreateDevice()
    {
        // D3D_DRIVER_TYPE_HARDWARE, D3D11_CREATE_DEVICE_BGRA_SUPPORT, D3D11_SDK_VERSION.
        Marshal.ThrowExceptionForHR(D3D11CreateDevice(0, 1, 0, 0x20, 0, 0, 7,
            out var d3d, 0, 0));
        nint dxgi = 0, inspectable = 0;
        try
        {
            Guid iid = new("54ec77fa-1377-44e6-8c32-88fd5f44c84c"); // IDXGIDevice
            Marshal.ThrowExceptionForHR(Marshal.QueryInterface(d3d, in iid, out dxgi));
            Marshal.ThrowExceptionForHR(CreateDirect3D11DeviceFromDXGIDevice(dxgi, out inspectable));
            return MarshalInterface<IDirect3DDevice>.FromAbi(inspectable);
        }
        finally
        {
            if (inspectable != 0) Marshal.Release(inspectable);
            if (dxgi != 0) Marshal.Release(dxgi);
            Marshal.Release(d3d);
        }
    }

    [DllImport("d3d11.dll", ExactSpelling = true)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    private static extern int D3D11CreateDevice(nint adapter, uint driver, nint software,
        uint flags, nint levels, uint count, uint sdk, out nint device, nint level, nint context);

    [DllImport("d3d11.dll", ExactSpelling = true)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    private static extern int CreateDirect3D11DeviceFromDXGIDevice(nint dxgi, out nint device);
}

internal sealed class SourceChangedException : Exception;
