using System;
using System.IO;
using System.Threading;
using System.Diagnostics;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace SmartPSTabs {
    public class TabStateHelper {
        private const string BASE_EVENT_NAME = "Local\\SmartPSTabs_Idle_Event";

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
                using (SafeFileHandle handle = CreateFile("CONOUT$", 0x40000000, 2, IntPtr.Zero, 3, 0, IntPtr.Zero)) {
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
                            string line1 = sr.ReadLine();
                            if (line1 != null && line1.Contains(targetPidStr)) {
                                return fi.FullName;
                            }
                        }
                    } catch { }
                }
            }

            return files.Length > 0 ? files[0].FullName : null;
        }

        public static void RunWatchdog(int pid) {
            char esc = (char)27;
            string stillSeq = esc + "]9;4;1;100" + esc + "\\";

            string eventName = pid > 0 ? (BASE_EVENT_NAME + "_" + pid) : BASE_EVENT_NAME;
            EventWaitHandle idleEvent = null;
            try {
                idleEvent = new EventWaitHandle(false, EventResetMode.ManualReset, eventName);
            } catch { }

            string logPath = FindLogForPid(pid);
            if (string.IsNullOrEmpty(logPath) || !File.Exists(logPath)) return;

            long lastOffset = 0;
            try {
                FileInfo fi = new FileInfo(logPath);
                lastOffset = fi.Length;
            } catch { }

            Process agyProc = null;
            if (pid > 0) {
                try { agyProc = Process.GetProcessById(pid); } catch { }
            }

            DateTime deadline = DateTime.UtcNow.AddMinutes(20);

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

                Thread.Sleep(50);

                try {
                    FileInfo fi = new FileInfo(logPath);
                    fi.Refresh();
                    if (fi.Length > lastOffset) {
                        using (FileStream fs = new FileStream(logPath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite)) {
                            fs.Seek(lastOffset, SeekOrigin.Begin);
                            using (StreamReader sr = new StreamReader(fs, System.Text.Encoding.UTF8)) {
                                string newContent = sr.ReadToEnd();
                                lastOffset = fs.Position;

                                if (newContent.Contains("Cancelling in-progress response") ||
                                    newContent.Contains("Cancelling conversation") ||
                                    newContent.Contains("Stream goroutine exited") ||
                                    newContent.Contains("HandleUserInput called") ||
                                    newContent.Contains("Stopping conversation stream")) {
                                    // User interrupted response or turn stream terminated!
                                    // Set STILL circle immediately
                                    WriteVt(stillSeq);
                                    if (idleEvent != null) {
                                        try { idleEvent.Set(); } catch { }
                                    }
                                    return;
                                }
                            }
                        }
                    }
                } catch { }
            }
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

                // Reset idle event
                try {
                    using (EventWaitHandle idleEvent = new EventWaitHandle(false, EventResetMode.ManualReset, eventName)) {
                        idleEvent.Reset();
                    }
                } catch { }

                // Spawn background watchdog process to catch user cancellations / stream interrupts
                try {
                    ProcessStartInfo psi = new ProcessStartInfo();
                    psi.FileName = Process.GetCurrentProcess().MainModule.FileName;
                    psi.Arguments = "watch " + agyPid;
                    psi.UseShellExecute = false;
                    psi.CreateNoWindow = true;
                    Process.Start(psi);
                } catch { }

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
