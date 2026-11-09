using System;
using System.IO;
using System.Threading;
using System.Diagnostics;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace SmartPSTabs {
    public class TabStateHelper {
        private const string BASE_EVENT_NAME = "Local\\SmartPSTabs_Idle_Event";
        private const int STARTF_USESTDHANDLES = 0x00000100;

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Auto)]
        private static extern SafeFileHandle CreateFile(
            string lpFileName,
            uint dwDesiredAccess,
            uint dwShareMode,
            IntPtr lpSecurityAttributes,
            uint dwCreationDisposition,
            uint dwFlagsAndAttributes,
            IntPtr hTemplateFile);

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern bool WriteConsoleW(
            SafeFileHandle hConsoleOutput,
            string lpBuffer,
            uint nNumberOfCharsToWrite,
            out uint lpNumberOfCharsWritten,
            IntPtr lpReserved);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern uint GetConsoleProcessList(uint[] ProcessList, uint ProcessCount);

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Auto)]
        private static extern bool CreateProcess(
            string lpApplicationName,
            string lpCommandLine,
            IntPtr lpProcessAttributes,
            IntPtr lpThreadAttributes,
            bool bInheritHandles,
            uint dwCreationFlags,
            IntPtr lpEnvironment,
            string lpCurrentDirectory,
            ref STARTUPINFO lpStartupInfo,
            out PROCESS_INFORMATION lpProcessInformation);

        [StructLayout(LayoutKind.Sequential)]
        private struct STARTUPINFO {
            public int cb;
            public string lpReserved;
            public string lpDesktop;
            public string lpTitle;
            public int dwX, dwY, dwXSize, dwYSize;
            public int dwXCountChars, dwYCountChars;
            public int dwFillAttribute;
            public int dwFlags;
            public short wShowWindow;
            public short cbReserved2;
            public IntPtr lpReserved2;
            public IntPtr hStdInput;
            public IntPtr hStdOutput;
            public IntPtr hStdError;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct PROCESS_INFORMATION {
            public IntPtr hProcess;
            public IntPtr hThread;
            public int dwProcessId;
            public int dwThreadId;
        }

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool CloseHandle(IntPtr hObject);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool SetConsoleCtrlHandler(ConsoleCtrlDelegate HandlerRoutine, bool Add);

        private delegate bool ConsoleCtrlDelegate(int ctrlType);
        private static ConsoleCtrlDelegate _ctrlHandlerRef; // keep alive to prevent GC collection

        public static int GetAgyPid() {
            try {
                uint[] procs = new uint[32];
                uint count = GetConsoleProcessList(procs, 32);
                for (int i = 0; i < count; i++) {
                    try {
                        Process p = Process.GetProcessById((int)procs[i]);
                        if (p.ProcessName.Equals("agy", StringComparison.OrdinalIgnoreCase)) {
                            return p.Id;
                        }
                    } catch { }
                }
            } catch { }
            return 0;
        }

        public static bool WriteVt(string seq) {
            if (string.IsNullOrEmpty(seq)) return false;
            bool written = false;
            try {
                // dwShareMode 3 = FILE_SHARE_READ | FILE_SHARE_WRITE
                using (SafeFileHandle handle = CreateFile("CONOUT$", 0x40000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero)) {
                    if (!handle.IsInvalid) {
                        uint numWritten;
                        written = WriteConsoleW(handle, seq, (uint)seq.Length, out numWritten, IntPtr.Zero);
                    }
                }
            } catch { }

            if (!written) {
                try {
                    Console.Error.Write(seq);
                    Console.Error.Flush();
                    written = true;
                } catch { }
            }
            return written;
        }

        private static string FindLogForPid(int pid) {
            string userProfile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            string logDir = Path.Combine(userProfile, @".gemini\antigravity-cli\log");
            if (!Directory.Exists(logDir)) return null;

            DirectoryInfo di = new DirectoryInfo(logDir);
            FileInfo[] files = di.GetFiles("cli-*.log");
            Array.Sort(files, (a, b) => b.LastWriteTimeUtc.CompareTo(a.LastWriteTimeUtc));

            if (pid > 0) {
                string targetPidStr = "with pid " + pid;
                foreach (FileInfo fi in files) {
                    try {
                        using (FileStream fs = new FileStream(fi.FullName, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                        using (StreamReader sr = new StreamReader(fs)) {
                            for (int lineIdx = 0; lineIdx < 10; lineIdx++) {
                                string line = sr.ReadLine();
                                if (line == null) break;
                                if (line.Contains(targetPidStr)) {
                                    return fi.FullName;
                                }
                            }
                        }
                    } catch { }
                }
            }

            return files.Length > 0 ? files[0].FullName : null;
        }

        private static bool SpawnWatchdogDetached(string exePath, int agyPid) {
            try {
                STARTUPINFO si = new STARTUPINFO();
                si.cb = Marshal.SizeOf(si);
                // Explicitly zero out standard handles with STARTF_USESTDHANDLES.
                // This ensures Go os/exec stdout/stderr anonymous pipe handles are NEVER leaked to the watchdog.
                si.dwFlags = STARTF_USESTDHANDLES;
                si.hStdInput = IntPtr.Zero;
                si.hStdOutput = IntPtr.Zero;
                si.hStdError = IntPtr.Zero;

                PROCESS_INFORMATION pi = new PROCESS_INFORMATION();
                string cmdLine = "\"" + exePath + "\" watch " + agyPid;

                // dwCreationFlags = 0 keeps the child attached to the console so it can receive CTRL_C_EVENT and write to CONOUT$
                bool ok = CreateProcess(null, cmdLine, IntPtr.Zero, IntPtr.Zero, false, 0, IntPtr.Zero, null, ref si, out pi);
                if (ok) {
                    CloseHandle(pi.hProcess);
                    CloseHandle(pi.hThread);
                    return true;
                }
            } catch { }
            return false;
        }

        public static void RunWatchdog(int pid) {
            char esc = (char)27;
            string stillSeq = esc + "]9;4;1;100" + esc + "\\";

            string eventName = pid > 0 ? (BASE_EVENT_NAME + "_" + pid) : BASE_EVENT_NAME;
            EventWaitHandle idleEvent = null;
            try {
                idleEvent = new EventWaitHandle(false, EventResetMode.ManualReset, eventName);
            } catch { }

            // Register Windows Console Ctrl Handler so Ctrl+C directly resets the tab state immediately!
            _ctrlHandlerRef = (ctrlType) => {
                if (ctrlType == 0 || ctrlType == 1) { // CTRL_C_EVENT or CTRL_BREAK_EVENT
                    WriteVt(stillSeq);
                    if (idleEvent != null) {
                        try { idleEvent.Set(); } catch { }
                    }
                    return true; // handled, prevent process termination
                }
                return false;
            };
            SetConsoleCtrlHandler(_ctrlHandlerRef, true);

            string logPath = FindLogForPid(pid);
            if (string.IsNullOrEmpty(logPath) || !File.Exists(logPath)) return;

            Process agyProc = null;
            if (pid > 0) {
                try { agyProc = Process.GetProcessById(pid); } catch { }
            }

            DateTime deadline = DateTime.UtcNow.AddMinutes(20);

            try {
                using (FileStream fs = new FileStream(logPath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                using (StreamReader sr = new StreamReader(fs, System.Text.Encoding.UTF8)) {
                    // Position near end of file to catch current turn events
                    long fileLen = fs.Length;
                    long startPos = Math.Max(0, fileLen - 1024);
                    fs.Seek(startPos, SeekOrigin.Begin);
                    if (startPos > 0) {
                        // Discard partial line
                        sr.ReadLine();
                    }

                    while (DateTime.UtcNow < deadline) {
                        if (idleEvent != null) {
                            try {
                                if (idleEvent.WaitOne(0)) {
                                    // Turn finished normally, exit cleanly
                                    return;
                                }
                            } catch { }
                        }

                        if (agyProc != null) {
                            try {
                                if (agyProc.HasExited) return;
                            } catch {
                                return;
                            }
                        }

                        string line = sr.ReadLine();
                        if (line != null) {
                            if (line.Contains("Cancelling in-progress response") ||
                                line.Contains("Cancelling conversation") ||
                                line.Contains("Stream goroutine exited") ||
                                line.Contains("HandleUserInput called") ||
                                line.Contains("Stopping conversation stream")) {
                                // User interrupted response or turn stream terminated!
                                // Set STILL circle immediately
                                WriteVt(stillSeq);
                                if (idleEvent != null) {
                                    try { idleEvent.Set(); } catch { }
                                }
                                return;
                            }
                        } else {
                            Thread.Sleep(30);
                        }
                    }
                }
            } catch { }
        }

        public static int Main(string[] args) {
            string mode = args.Length > 0 ? args[0].ToLowerInvariant() : "still";
            char esc = (char)27;

            if (mode == "watch") {
                int watchPid = 0;
                if (args.Length > 1) {
                    int.TryParse(args[1], out watchPid);
                }
                RunWatchdog(watchPid);
                return 0;
            }

            int agyPid = GetAgyPid();
            string eventName = agyPid > 0 ? (BASE_EVENT_NAME + "_" + agyPid) : BASE_EVENT_NAME;

            string seq = "";
            if (mode == "busy" || mode == "loading" || mode == "work" || mode == "working") {
                // State 3: Indeterminate / Spinning Animated Circle
                seq = esc + "]9;4;3;0" + esc + "\\";
                WriteVt(seq);

                // Stop any stale watchdog for this session before launching a fresh one
                try {
                    using (EventWaitHandle idleEvent = new EventWaitHandle(false, EventResetMode.ManualReset, eventName)) {
                        idleEvent.Set();
                        Thread.Sleep(20);
                        idleEvent.Reset();
                    }
                } catch { }

                // Spawn background watchdog with STARTF_USESTDHANDLES = Zero so pipe handles are NEVER leaked to Go os/exec
                string currentExe = Process.GetCurrentProcess().MainModule.FileName;
                SpawnWatchdogDetached(currentExe, agyPid);

            } else if (mode == "still" || mode == "idle" || mode == "rest") {
                // State 1: Determinate 100% -> Static, Full Circle
                seq = esc + "]9;4;1;100" + esc + "\\";
                WriteVt(seq);

                // Signal active watchdog to stop
                try {
                    using (EventWaitHandle idleEvent = new EventWaitHandle(false, EventResetMode.ManualReset, eventName)) {
                        idleEvent.Set();
                    }
                } catch { }

            } else if (mode == "clear" || mode == "none" || mode == "exit") {
                // State 0: Clear / Restore default icon
                seq = esc + "]9;4;0;0" + esc + "\\";
                WriteVt(seq);

                // Signal active watchdog to stop
                try {
                    using (EventWaitHandle idleEvent = new EventWaitHandle(false, EventResetMode.ManualReset, eventName)) {
                        idleEvent.Set();
                    }
                } catch { }
            }

            // Always output valid JSON object {} on stdout for Antigravity hook contract
            Console.Out.Write("{}");
            Console.Out.Flush();
            return 0;
        }
    }
}
