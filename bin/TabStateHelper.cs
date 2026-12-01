using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;
using Microsoft.Win32.SafeHandles;

namespace SmartPSTabs {
    public class TabStateHelper {
        private const string BASE_KEEPER_MUTEX = "Local\\SmartPSTabs_Keeper_";
        private const string BASE_CLEAR_EVENT  = "Local\\SmartPSTabs_Clear_";
        private const int STARTF_USESTDHANDLES = 0x00000100;
        private const int CTRL_C_EVENT         = 0;
        private const int CTRL_BREAK_EVENT     = 1;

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
        private static extern IntPtr GetStdHandle(int nStdHandle);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern uint GetFileType(IntPtr hFile);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool PeekNamedPipe(
            IntPtr hNamedPipe,
            IntPtr lpBuffer,
            uint nBufferSize,
            IntPtr lpBytesRead,
            out uint lpTotalBytesAvail,
            IntPtr lpBytesLeftThisMessage);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool SetConsoleCtrlHandler(ConsoleCtrlDelegate HandlerRoutine, bool Add);

        private delegate bool ConsoleCtrlDelegate(int ctrlType);
        private static ConsoleCtrlDelegate _ctrlHandlerRef; // Prevent GC collection
        private static volatile bool _ctrlCPending = false;
        private static long _ctrlCTicksUtc = 0;

        public static int GetAgyPid() {
            try {
                uint[] procs = new uint[64];
                uint count = GetConsoleProcessList(procs, 64);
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

        private static string SanitizeVtParam(string text) {
            if (string.IsNullOrEmpty(text)) return "";
            return Regex.Replace(text, @"[\x00-\x1F\x7F]", " ").Trim();
        }

        private static string BuildAgyVt(string state, string title) {
            char esc = (char)27;
            StringBuilder sb = new StringBuilder();

            // Always assert Cosmic Violet (#BD93F9 = rgb:bd/93/f9) via OSC 4;264
            sb.Append(esc).Append("]4;264;rgb:bd/93/f9").Append(esc).Append("\\");

            string cleanTitle = SanitizeVtParam(title);
            if (!string.IsNullOrEmpty(cleanTitle)) {
                sb.Append(esc).Append("]0;").Append(cleanTitle).Append(esc).Append("\\");
                sb.Append(esc).Append("]2;").Append(cleanTitle).Append(esc).Append("\\");
            }

            if (state == "busy") {
                sb.Append(esc).Append("]9;4;3;0").Append(esc).Append("\\");
            } else if (state == "still") {
                sb.Append(esc).Append("]9;4;1;100").Append(esc).Append("\\");
            } else {
                sb.Append(esc).Append("]9;4;0;0").Append(esc).Append("\\");
            }

            return sb.ToString();
        }

        private static Dictionary<string, object> ParseJson(string json) {
            if (string.IsNullOrWhiteSpace(json)) return null;
            try {
                JavaScriptSerializer serializer = new JavaScriptSerializer();
                serializer.MaxJsonLength = int.MaxValue;
                return serializer.Deserialize<Dictionary<string, object>>(json);
            } catch {
                return null;
            }
        }

        private static string GetString(Dictionary<string, object> dict, string key) {
            if (dict == null) return null;
            object val;
            if (dict.TryGetValue(key, out val) && val != null) {
                return val.ToString().Trim();
            }
            return null;
        }

        private static bool? GetBool(Dictionary<string, object> dict, string key) {
            if (dict == null) return null;
            object val;
            if (dict.TryGetValue(key, out val) && val != null) {
                if (val is bool) return (bool)val;
                bool parsed;
                if (bool.TryParse(val.ToString(), out parsed)) return parsed;
            }
            return null;
        }

        private static string DetectSubagent(Dictionary<string, object> payload) {
            if (payload == null) return null;

            // Check 1: parentConversationId is non-empty
            if (!string.IsNullOrEmpty(GetString(payload, "parentConversationId")) ||
                !string.IsNullOrEmpty(GetString(payload, "parent_conversation_id"))) {
                return "SUBAGENT_PARENT";
            }

            // Check 2: rootConversationId differs from conversationId
            string convId = GetString(payload, "conversationId") ?? GetString(payload, "conversation_id");
            string rootId = GetString(payload, "rootConversationId") ?? GetString(payload, "root_conversation_id");
            if (!string.IsNullOrEmpty(convId) && !string.IsNullOrEmpty(rootId) &&
                !string.Equals(convId, rootId, StringComparison.OrdinalIgnoreCase)) {
                return "SUBAGENT_ROOT";
            }

            // Check 3: callerContext is present and non-empty
            if (!string.IsNullOrEmpty(GetString(payload, "callerContext")) ||
                !string.IsNullOrEmpty(GetString(payload, "caller_context"))) {
                return "SUBAGENT_CALLER";
            }

            // Check 4: Inspect transcriptPath step 0 (subagents start with SYSTEM, root sessions start with USER_EXPLICIT)
            try {
                string transcriptPath = GetString(payload, "transcriptPath") ?? GetString(payload, "transcript_path");
                if (!string.IsNullOrEmpty(transcriptPath) && File.Exists(transcriptPath)) {
                    using (FileStream fs = new FileStream(transcriptPath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                    using (StreamReader sr = new StreamReader(fs, Encoding.UTF8)) {
                        string firstLine = sr.ReadLine();
                        if (firstLine != null && !firstLine.Contains("\"USER_EXPLICIT\"")) {
                            return "SUBAGENT_TRANSCRIPT";
                        }
                    }
                }
            } catch { }

            return null;
        }

        private static string TranslateHebrewFolder(string folder) {
            if (string.IsNullOrWhiteSpace(folder)) return "Workspace";
            if (Regex.IsMatch(folder, "(?i)(documents|\\u05de\\u05e1\\u05de\\u05db\\u05d9\\u05dd)")) return "Documents";
            if (Regex.IsMatch(folder, "(?i)(desktop|\\u05e9\\u05d5\\u05dc\\u05d7\\u05df)")) return "Desktop";
            if (Regex.IsMatch(folder, "(?i)(downloads|\\u05d4\\u05d5\\u05e8\\u05d3\\u05d5\\u05ea)")) return "Downloads";
            if (Regex.IsMatch(folder, "(?i)(pictures|\\u05ea\\u05de\\u05d5\\u05e0\\u05d5\\u05ea)")) return "Pictures";
            if (Regex.IsMatch(folder, "(?i)(music|\\u05de\\u05d5\\u05d6\\u05d9\\u05e7\\u05d4)")) return "Music";
            if (Regex.IsMatch(folder, "(?i)(videos|\\u05e1\\u05e8\\u05d8\\u05d5\\u05e0\\u05d9\\u05dd)")) return "Videos";
            return folder;
        }

        private static string GetWorkspaceTitle(Dictionary<string, object> payload) {
            string cwd = GetString(payload, "cwd");
            if (string.IsNullOrEmpty(cwd) && payload != null) {
                object wpObj;
                if (payload.TryGetValue("workspacePaths", out wpObj) && wpObj is IEnumerable) {
                    foreach (object item in (IEnumerable)wpObj) {
                        if (item != null && !string.IsNullOrWhiteSpace(item.ToString())) {
                            cwd = item.ToString().Trim();
                            break;
                        }
                    }
                }
            }
            if (string.IsNullOrEmpty(cwd)) {
                try { cwd = Environment.CurrentDirectory; } catch { }
            }

            string leaf = "";
            if (!string.IsNullOrEmpty(cwd)) {
                string trimmed = cwd.TrimEnd('\\', '/');
                leaf = Path.GetFileName(trimmed);
                if (string.IsNullOrWhiteSpace(leaf)) leaf = trimmed;
            }
            leaf = TranslateHebrewFolder(leaf);
            return "AGY: " + SanitizeVtParam(leaf);
        }

        private static string GetStateFilePath(int pid) {
            return Path.Combine(Path.GetTempPath(), "smartpstabs_state_" + pid + ".txt");
        }

        private static void WriteStateFile(int pid, string state, string convId, string title) {
            if (pid <= 0) return;
            try {
                string path = GetStateFilePath(pid);
                string content = (state ?? "still") + "\n" + (convId ?? "") + "\n" + (title ?? "");
                using (FileStream fs = new FileStream(path, FileMode.Create, FileAccess.Write, FileShare.ReadWrite))
                using (StreamWriter sw = new StreamWriter(fs, new UTF8Encoding(false))) {
                    sw.Write(content);
                    sw.Flush();
                }
            } catch { }
        }

        private static void DeleteStateFile(int pid) {
            if (pid <= 0) return;
            try {
                string path = GetStateFilePath(pid);
                if (File.Exists(path)) File.Delete(path);
            } catch { }
        }

        private static bool ReadStateFile(string path, ref string state, ref string convId, ref string title) {
            try {
                if (!File.Exists(path)) return false;
                using (FileStream fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                using (StreamReader sr = new StreamReader(fs, Encoding.UTF8)) {
                    string s = sr.ReadLine();
                    string c = sr.ReadLine();
                    string t = sr.ReadLine();
                    if (!string.IsNullOrWhiteSpace(s)) state = s.Trim();
                    if (c != null) convId = c.Trim();
                    if (t != null) title = t.Trim();
                    return true;
                }
            } catch {
                return false;
            }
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
                        using (StreamReader sr = new StreamReader(fs, Encoding.UTF8)) {
                            for (int lineIdx = 0; lineIdx < 15; lineIdx++) {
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

        private static bool SpawnKeeperDetached(string exePath, int agyPid) {
            if (agyPid <= 0) return false;

            // Fast in-process check: if keeper mutex already exists, no need to spawn another process
            try {
                Mutex existing;
                if (Mutex.TryOpenExisting(BASE_KEEPER_MUTEX + agyPid, out existing)) {
                    existing.Dispose();
                    return true;
                }
            } catch { }

            try {
                STARTUPINFO si = new STARTUPINFO();
                si.cb = Marshal.SizeOf(si);
                // Explicitly zero standard handles so Go os/exec stdout/stderr pipes are NEVER inherited
                si.dwFlags = STARTF_USESTDHANDLES;
                si.hStdInput = IntPtr.Zero;
                si.hStdOutput = IntPtr.Zero;
                si.hStdError = IntPtr.Zero;

                PROCESS_INFORMATION pi = new PROCESS_INFORMATION();
                string cmdLine = "\"" + exePath + "\" watch " + agyPid;

                bool ok = CreateProcess(null, cmdLine, IntPtr.Zero, IntPtr.Zero, false, 0, IntPtr.Zero, null, ref si, out pi);
                if (ok) {
                    CloseHandle(pi.hProcess);
                    CloseHandle(pi.hThread);
                    return true;
                }
            } catch { }
            return false;
        }

        public static void RunKeeper(int pid) {
            if (pid <= 0) return;

            bool createdNew = false;
            Mutex keeperMutex = null;
            try {
                keeperMutex = new Mutex(true, BASE_KEEPER_MUTEX + pid, out createdNew);
                if (!createdNew) {
                    return;
                }
            } catch {
                if (keeperMutex != null) keeperMutex.Dispose();
                return;
            }

            try {
                Process agyProc = null;
                try {
                    agyProc = Process.GetProcessById(pid);
                    if (agyProc.HasExited) return;
                } catch {
                    return;
                }

                EventWaitHandle clearEvent = null;
                try {
                    clearEvent = new EventWaitHandle(false, EventResetMode.ManualReset, BASE_CLEAR_EVENT + pid);
                } catch { }

                // Defer Ctrl+C reaction slightly (~200ms) so exiting agy won't flash a still circle after exit
                _ctrlHandlerRef = (ctrlType) => {
                    if (ctrlType == CTRL_C_EVENT || ctrlType == CTRL_BREAK_EVENT) {
                        Interlocked.Exchange(ref _ctrlCTicksUtc, DateTime.UtcNow.Ticks);
                        _ctrlCPending = true;
                        return true;
                    }
                    return false;
                };
                SetConsoleCtrlHandler(_ctrlHandlerRef, true);

                string stateFilePath = GetStateFilePath(pid);
                string currentState = "still";
                string currentConvId = "";
                string currentTitle = "";
                DateTime lastStateWriteUtc = DateTime.MinValue;

                try {
                    if (File.Exists(stateFilePath)) {
                        lastStateWriteUtc = File.GetLastWriteTimeUtc(stateFilePath);
                        ReadStateFile(stateFilePath, ref currentState, ref currentConvId, ref currentTitle);
                    }
                } catch { }

                string logPath = FindLogForPid(pid);
                FileStream logFs = null;
                StreamReader logSr = null;

                try {
                    if (!string.IsNullOrEmpty(logPath) && File.Exists(logPath)) {
                        logFs = new FileStream(logPath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
                        logSr = new StreamReader(logFs, Encoding.UTF8);
                        logFs.Seek(0, SeekOrigin.End);
                    }

                    DateTime lastAssertUtc = DateTime.UtcNow;

                    while (true) {
                        if (clearEvent != null) {
                            try {
                                if (clearEvent.WaitOne(0)) break;
                            } catch { }
                        }

                        try {
                            if (agyProc.HasExited) break;
                        } catch {
                            break;
                        }

                        // 1. Check deferred Ctrl+C cancellation
                        if (_ctrlCPending) {
                            long elapsedTicks = DateTime.UtcNow.Ticks - Interlocked.Read(ref _ctrlCTicksUtc);
                            if (elapsedTicks >= TimeSpan.FromMilliseconds(200).Ticks) {
                                _ctrlCPending = false;
                                try {
                                    if (agyProc.HasExited) break;
                                } catch {
                                    break;
                                }
                                if (currentState == "busy") {
                                    currentState = "still";
                                    WriteStateFile(pid, currentState, currentConvId, currentTitle);
                                    try { lastStateWriteUtc = File.GetLastWriteTimeUtc(stateFilePath); } catch { }
                                    WriteVt(BuildAgyVt("still", currentTitle));
                                    lastAssertUtc = DateTime.UtcNow;
                                }
                            }
                        }

                        // 2. Reload state file if modified by PreInvocation / Stop / SessionStart hooks
                        try {
                            if (File.Exists(stateFilePath)) {
                                DateTime wt = File.GetLastWriteTimeUtc(stateFilePath);
                                if (wt > lastStateWriteUtc) {
                                    lastStateWriteUtc = wt;
                                    ReadStateFile(stateFilePath, ref currentState, ref currentConvId, ref currentTitle);
                                }
                            }
                        } catch { }

                        // 3. Lazy-open log file if it wasn't ready at session start
                        if (logSr == null) {
                            logPath = FindLogForPid(pid);
                            if (!string.IsNullOrEmpty(logPath) && File.Exists(logPath)) {
                                try {
                                    logFs = new FileStream(logPath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
                                    logSr = new StreamReader(logFs, Encoding.UTF8);
                                    logFs.Seek(0, SeekOrigin.End);
                                } catch {
                                    if (logSr != null) { logSr.Dispose(); logSr = null; }
                                    if (logFs != null) { logFs.Dispose(); logFs = null; }
                                }
                            }
                        }

                        // 4. Tail log strictly for root cancellation events ONLY while busy
                        if (logSr != null) {
                            string line;
                            while ((line = logSr.ReadLine()) != null) {
                                if (currentState == "busy") {
                                    if ((line.Contains("Cancelling in-progress response") ||
                                         line.Contains("Cancelling conversation")) &&
                                        (string.IsNullOrEmpty(currentConvId) || line.Contains(currentConvId))) {
                                        currentState = "still";
                                        WriteStateFile(pid, currentState, currentConvId, currentTitle);
                                        try { lastStateWriteUtc = File.GetLastWriteTimeUtc(stateFilePath); } catch { }
                                        WriteVt(BuildAgyVt("still", currentTitle));
                                        lastAssertUtc = DateTime.UtcNow;
                                    }
                                }
                            }
                        }

                        // 5. Periodic keepalive every 2s to guarantee tab color, title, and circle never vanish
                        if ((DateTime.UtcNow - lastAssertUtc).TotalMilliseconds >= 2000) {
                            try {
                                if (agyProc.HasExited) break;
                            } catch {
                                break;
                            }
                            if (clearEvent != null) {
                                try {
                                    if (clearEvent.WaitOne(0)) break;
                                } catch { }
                            }
                            WriteVt(BuildAgyVt(currentState, currentTitle));
                            lastAssertUtc = DateTime.UtcNow;
                        }

                        Thread.Sleep(50);
                    }
                } finally {
                    if (logSr != null) logSr.Dispose();
                    if (logFs != null) logFs.Dispose();
                    if (clearEvent != null) clearEvent.Dispose();
                }
            } finally {
                DeleteStateFile(pid);
                if (keeperMutex != null) {
                    try {
                        if (createdNew) keeperMutex.ReleaseMutex();
                    } catch { }
                    keeperMutex.Dispose();
                }
            }
        }

        private static void ResetClearEvent(int agyPid) {
            if (agyPid <= 0) return;
            try {
                using (EventWaitHandle clearEvent = new EventWaitHandle(false, EventResetMode.ManualReset, BASE_CLEAR_EVENT + agyPid)) {
                    clearEvent.Reset();
                }
            } catch { }
        }

        private static void SignalClearEvent(int agyPid) {
            if (agyPid <= 0) return;
            try {
                using (EventWaitHandle clearEvent = new EventWaitHandle(false, EventResetMode.ManualReset, BASE_CLEAR_EVENT + agyPid)) {
                    clearEvent.Set();
                }
            } catch { }
        }

        private static string ReadStdinSafe() {
            try {
                if (!Console.IsInputRedirected) return "";
                IntPtr hIn = GetStdHandle(-10); // STD_INPUT_HANDLE
                uint fileType = GetFileType(hIn);
                if (fileType == 0x0003) { // FILE_TYPE_PIPE
                    uint avail = 0;
                    for (int i = 0; i < 4; i++) {
                        bool ok = PeekNamedPipe(hIn, IntPtr.Zero, 0, IntPtr.Zero, out avail, IntPtr.Zero);
                        if (!ok) return ""; // Broken/closed empty pipe
                        if (avail > 0) break;
                        Thread.Sleep(5);
                    }
                    if (avail == 0) return ""; // Open idle pipe with no JSON payload
                }

                string captured = "";
                Thread readerThread = new Thread(() => {
                    try { captured = Console.In.ReadToEnd(); } catch { }
                });
                readerThread.IsBackground = true;
                readerThread.Start();
                readerThread.Join(500);
                return captured ?? "";
            } catch {
                return "";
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
                RunKeeper(watchPid);
                return 0;
            }

            // Read optional hook JSON payload from stdin without hanging on open idle pipes
            string stdinJson = "";
            if (mode != "clear" && mode != "none" && mode != "exit") {
                stdinJson = ReadStdinSafe();
            }

            Dictionary<string, object> payload = ParseJson(stdinJson);
            string convId = GetString(payload, "conversationId") ?? GetString(payload, "conversation_id") ?? "";
            string title = GetWorkspaceTitle(payload);
            int agyPid = GetAgyPid();

            if (mode == "session") {
                if (payload != null && DetectSubagent(payload) != null) {
                    Console.Out.Write("{}");
                    Console.Out.Flush();
                    return 0;
                }

                ResetClearEvent(agyPid);
                WriteStateFile(agyPid, "still", convId, title);
                WriteVt(BuildAgyVt("still", title));
                if (agyPid > 0) {
                    SpawnKeeperDetached(Process.GetCurrentProcess().MainModule.FileName, agyPid);
                }
            } else if (mode == "busy" || mode == "loading" || mode == "work" || mode == "working") {
                if (payload != null && DetectSubagent(payload) != null) {
                    Console.Out.Write("{}");
                    Console.Out.Flush();
                    return 0;
                }

                ResetClearEvent(agyPid);
                WriteStateFile(agyPid, "busy", convId, title);
                WriteVt(BuildAgyVt("busy", title));
                if (agyPid > 0) {
                    SpawnKeeperDetached(Process.GetCurrentProcess().MainModule.FileName, agyPid);
                }
            } else if (mode == "stop" || mode == "still" || mode == "idle" || mode == "rest") {
                if (payload != null) {
                    if (DetectSubagent(payload) != null) {
                        Console.Out.Write("{}");
                        Console.Out.Flush();
                        return 0;
                    }

                    bool? fullyIdle = GetBool(payload, "fullyIdle");
                    string reason = GetString(payload, "terminationReason");
                    if (fullyIdle.HasValue && !fullyIdle.Value &&
                        !string.Equals(reason, "USER_CANCELED", StringComparison.OrdinalIgnoreCase)) {
                        // Root agent paused while waiting for subagents or background tasks — keep spinning!
                        Console.Out.Write("{}");
                        Console.Out.Flush();
                        return 0;
                    }
                }

                ResetClearEvent(agyPid);
                WriteStateFile(agyPid, "still", convId, title);
                WriteVt(BuildAgyVt("still", title));
                if (agyPid > 0) {
                    SpawnKeeperDetached(Process.GetCurrentProcess().MainModule.FileName, agyPid);
                }
            } else if (mode == "clear" || mode == "none" || mode == "exit") {
                SignalClearEvent(agyPid);
                DeleteStateFile(agyPid);
                WriteVt(esc + "]9;4;0;0" + esc + "\\");
            }

            // Always output valid JSON object {} on stdout for Antigravity hook contract
            Console.Out.Write("{}");
            Console.Out.Flush();
            return 0;
        }
    }
}
