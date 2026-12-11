using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

// Launch suspended so even the first child of the compiler belongs to the job.
internal static class MaestroTexProcess
{
    private static readonly object LaunchLock = new object();

    public static uint Run(string engine, string arguments, string directory, string log,
        TimeSpan timeout, CancellationToken cancellation)
    {
        var job = CreateJobObject(IntPtr.Zero, null);
        if (job == IntPtr.Zero) throw new Win32Exception();
        var process = new ProcessInfo();
        var assigned = false;
        try
        {
            var limits = new ExtendedLimits();
            limits.Basic.Flags = 0x2000; // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
            Check(SetInformationJobObject(job, 9, ref limits, Marshal.SizeOf(typeof(ExtendedLimits))));
            lock (LaunchLock)
            {
                cancellation.ThrowIfCancellationRequested();
                var security = new SecurityAttributes
                {
                    Size = Marshal.SizeOf(typeof(SecurityAttributes)), Inherit = true
                };
                var start = new StartupInfo
                {
                    Size = Marshal.SizeOf(typeof(StartupInfo)),
                    Flags = 0x100 // STARTF_USESTDHANDLES
                };
                try
                {
                    start.Input = CreateFile("NUL", 0x80000000, 3, ref security, 3, 0, IntPtr.Zero);
                    if (start.Input.ToInt64() == -1) throw new Win32Exception();
                    start.Output = CreateFile(log, 0x40000000, 1, ref security, 2, 0x80, IntPtr.Zero);
                    if (start.Output.ToInt64() == -1) throw new Win32Exception();
                    start.Error = start.Output;
                    // CREATE_SUSPENDED | CREATE_NO_WINDOW
                    Check(CreateProcess(engine, new StringBuilder("\"" + engine + "\" " + arguments),
                        IntPtr.Zero, IntPtr.Zero, true, 0x08000004, IntPtr.Zero, directory, ref start, out process));
                }
                finally
                {
                    Close(start.Input);
                    Close(start.Output);
                }
            }
            Check(AssignProcessToJobObject(job, process.Handle));
            assigned = true;
            cancellation.ThrowIfCancellationRequested();
            Check(ResumeThread(process.Thread) != uint.MaxValue);
            var clock = Stopwatch.StartNew();
            while (true)
            {
                cancellation.ThrowIfCancellationRequested();
                var remaining = (timeout - clock.Elapsed).TotalMilliseconds;
                if (remaining <= 0) throw new TimeoutException();
                var status = WaitForSingleObject(process.Handle, (uint)Math.Min(remaining + 1, 50));
                if (status == 0)
                {
                    uint exit;
                    Check(GetExitCodeProcess(process.Handle, out exit));
                    return exit;
                }
                Check(status == 258); // WAIT_TIMEOUT
            }
        }
        finally
        {
            if (!assigned && process.Handle != IntPtr.Zero) TerminateProcess(process.Handle, 1);
            Close(job);
            Close(process.Thread);
            Close(process.Handle);
        }
    }

    private static void Check(bool success)
    {
        if (!success) throw new Win32Exception();
    }

    private static void Close(IntPtr handle)
    {
        if (handle != IntPtr.Zero && handle.ToInt64() != -1) CloseHandle(handle);
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct SecurityAttributes
    {
        public int Size;
        public IntPtr Descriptor;
        [MarshalAs(UnmanagedType.Bool)] public bool Inherit;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct StartupInfo
    {
        public int Size;
        public IntPtr Reserved, Desktop, Title;
        public int X, Y, Width, Height, XChars, YChars, Fill, Flags;
        public short Show, ReservedSize;
        public IntPtr ReservedData, Input, Output, Error;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct ProcessInfo
    {
        public IntPtr Handle, Thread;
        public int ProcessId, ThreadId;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct BasicLimits
    {
        public long ProcessTime, JobTime;
        public uint Flags;
        public UIntPtr MinWorkingSet, MaxWorkingSet;
        public uint ActiveProcessLimit;
        public UIntPtr Affinity;
        public uint PriorityClass, SchedulingClass;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct ExtendedLimits
    {
        public BasicLimits Basic;
        public ulong ReadOps, WriteOps, OtherOps, ReadBytes, WriteBytes, OtherBytes;
        public UIntPtr ProcessMemory, JobMemory, PeakProcessMemory, PeakJobMemory;
    }

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern IntPtr CreateJobObject(IntPtr attributes, string name);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool SetInformationJobObject(IntPtr job, int kind, ref ExtendedLimits limits, int size);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern IntPtr CreateFile(string path, uint access, uint share, ref SecurityAttributes attributes,
        uint mode, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool CreateProcess(string application, StringBuilder command, IntPtr procAttributes,
        IntPtr threadAttributes, bool inherit, uint flags, IntPtr environment, string directory,
        ref StartupInfo startup, out ProcessInfo process);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern uint ResumeThread(IntPtr thread);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern uint WaitForSingleObject(IntPtr handle, uint milliseconds);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetExitCodeProcess(IntPtr process, out uint exitCode);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool TerminateProcess(IntPtr process, uint exitCode);
    [DllImport("kernel32.dll")]
    private static extern bool CloseHandle(IntPtr handle);
}
