namespace Heron.Core;

/// <summary>Reads the hardware on one background thread: often while a surface is open, slowly in the tray.</summary>
internal sealed class Sampler(IHardwareSource hardware, TimeProvider time, Action<Snapshot> deliver)
{
    /// <summary>The shortest time that gives a good rate. The first half second has no reading.</summary>
    public static readonly TimeSpan Shortest = TimeSpan.FromMilliseconds(500);

    private readonly CancellationTokenSource _stop = new();
    private readonly TaskCompletionSource _ended = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly Lock _lock = new();
    private TaskCompletionSource _wake = new();
    private TimeSpan _interval = TimeSpan.FromSeconds(5);
    private bool _processes, _soon, _started;

    public void Start()
    {
        _started = true;
        new Thread(Run) { IsBackground = true, Name = "Heron sampler" }.Start();
    }

    /// <summary>A surface that opens gets a new reading soon, not after the slow interval.</summary>
    public void Set(TimeSpan interval, bool processes)
    {
        lock (_lock)
        {
            if (interval == _interval && processes == _processes) return;
            _soon |= interval < _interval || processes && !_processes;
            (_interval, _processes) = (interval, processes);
            _wake.TrySetResult();
        }
    }

    public Task Stop()
    {
        _stop.Cancel();
        if (!_started) End();
        return _ended.Task;
    }

    private void End()
    {
        hardware.Dispose();
        _ended.TrySetResult();
    }

    private void Run()
    {
        try
        {
            // A rate needs two readings, so nobody sees the first one.
            Read();
            var last = time.GetTimestamp();
            lock (_lock) _soon = true;
            while (Wait(last))
            {
                last = time.GetTimestamp();
                if (Read() is { } snapshot) deliver(snapshot);
            }
        }
        finally { End(); }
    }

    /// <summary>Until the next reading is due. False when Heron ends.</summary>
    private bool Wait(long last)
    {
        while (!_stop.IsCancellationRequested)
        {
            TimeSpan left;
            Task wake;
            lock (_lock)
            {
                left = (_soon ? Shortest : _interval) - time.GetElapsedTime(last);
                if (left <= TimeSpan.Zero) { _soon = false; return true; }
                if (_wake.Task.IsCompleted) _wake = new();
                wake = _wake.Task;
            }
            using var cancel = CancellationTokenSource.CreateLinkedTokenSource(_stop.Token);
            Task.WaitAny(Task.Delay(left, time, cancel.Token), wake);
            cancel.Cancel();
        }
        return false;
    }

    private Snapshot? Read()
    {
        bool processes;
        lock (_lock) processes = _processes;
        // One reading that fails (a driver that goes away) must not end all the next ones.
        try { return hardware.Read(processes); }
        catch (Exception) { return null; }
    }
}
