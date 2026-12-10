#Requires -Version 5.1
<#
.SYNOPSIS
    Creates a Windows Job Object that kills its processes when its handle closes.

.DESCRIPTION
    robocopy runs as a child process. If the console window is closed or the PowerShell
    host dies, Windows does NOT stop the child: it keeps copying into the destination
    with nobody watching, and a later run could start a second robocopy on the same
    folders. A Job Object created with JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE ties the child
    to this process: when the last handle to the job closes (normal Dispose, or the
    operating system closing handles because the host exited), Windows terminates every
    process in it.

    Needs no elevation (Windows 8 / Server 2012 and later support nested jobs, so it works
    even when the host already runs inside a job). The returned object exposes:
        TryAssign([System.Diagnostics.Process]) -> [bool]
        Dispose()
    Returns $null when the native API cannot be used (Constrained Language Mode, blocked
    P/Invoke, creation failure): callers continue without the safety net.

.OUTPUTS
    [Efc.JobObject] or $null.

.NOTES
    Author  : Yorga Babuscan <yorgabr@gmail.com>
    License : Apache License 2.0
#>

$script:EfcJobObjectSource = @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;

namespace Efc
{
    public sealed class JobObject : IDisposable
    {
        [StructLayout(LayoutKind.Sequential)]
        private struct IO_COUNTERS
        {
            public ulong ReadOperationCount;
            public ulong WriteOperationCount;
            public ulong OtherOperationCount;
            public ulong ReadTransferCount;
            public ulong WriteTransferCount;
            public ulong OtherTransferCount;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct JOBOBJECT_BASIC_LIMIT_INFORMATION
        {
            public long PerProcessUserTimeLimit;
            public long PerJobUserTimeLimit;
            public uint LimitFlags;
            public UIntPtr MinimumWorkingSetSize;
            public UIntPtr MaximumWorkingSetSize;
            public uint ActiveProcessLimit;
            public UIntPtr Affinity;
            public uint PriorityClass;
            public uint SchedulingClass;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct JOBOBJECT_EXTENDED_LIMIT_INFORMATION
        {
            public JOBOBJECT_BASIC_LIMIT_INFORMATION BasicLimitInformation;
            public IO_COUNTERS IoInfo;
            public UIntPtr ProcessMemoryLimit;
            public UIntPtr JobMemoryLimit;
            public UIntPtr PeakProcessMemoryUsed;
            public UIntPtr PeakJobMemoryUsed;
        }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr CreateJobObjectW(IntPtr attributes, string name);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool SetInformationJobObject(IntPtr job, int infoClass, IntPtr info, uint length);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool CloseHandle(IntPtr handle);

        private const int JobObjectExtendedLimitInformation = 9;
        private const uint JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE = 0x2000;

        private IntPtr handle;

        private JobObject(IntPtr h) { handle = h; }

        public int LastError;

        public static JobObject Create(out int error)
        {
            error = 0;
            IntPtr h = CreateJobObjectW(IntPtr.Zero, null);
            if (h == IntPtr.Zero) { error = Marshal.GetLastWin32Error(); return null; }

            JOBOBJECT_EXTENDED_LIMIT_INFORMATION info = new JOBOBJECT_EXTENDED_LIMIT_INFORMATION();
            info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;

            int size = Marshal.SizeOf(typeof(JOBOBJECT_EXTENDED_LIMIT_INFORMATION));
            IntPtr ptr = Marshal.AllocHGlobal(size);
            try
            {
                Marshal.StructureToPtr(info, ptr, false);
                if (!SetInformationJobObject(h, JobObjectExtendedLimitInformation, ptr, (uint)size))
                {
                    error = Marshal.GetLastWin32Error();
                    CloseHandle(h);
                    return null;
                }
            }
            finally { Marshal.FreeHGlobal(ptr); }

            return new JobObject(h);
        }

        public bool TryAssign(Process process)
        {
            if (handle == IntPtr.Zero || process == null) { return false; }
            if (!AssignProcessToJobObject(handle, process.Handle))
            {
                LastError = Marshal.GetLastWin32Error();
                return false;
            }
            return true;
        }

        public void Dispose()
        {
            if (handle != IntPtr.Zero)
            {
                CloseHandle(handle);   // KILL_ON_JOB_CLOSE: terminates processes still in the job
                handle = IntPtr.Zero;
            }
        }
    }
}
'@

function New-EfcJobObject {
    [CmdletBinding()]
    [OutputType([object])]
    param()

    Set-StrictMode -Version Latest

    try {
        if (-not ('Efc.JobObject' -as [type])) {
            Add-Type -TypeDefinition $script:EfcJobObjectSource -ErrorAction Stop
        }

        $err = 0
        $job = [Efc.JobObject]::Create([ref] $err)
        if ($null -eq $job) {
            Write-Verbose "CreateJobObject/SetInformationJobObject failed (Win32 error $err); continuing without kill-on-close."
            return $null
        }
        return $job
    }
    catch {
        Write-Verbose "Job object unavailable: $($_.Exception.Message)"
        return $null
    }
}
