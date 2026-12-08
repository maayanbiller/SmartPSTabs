using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net;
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
        private const string BASE_WAKE_EVENT   = "Local\\SmartPSTabs_Wake_";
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

        private static Dictionary<string, object> GetDict(Dictionary<string, object> dict, string key) {
            if (dict == null) return null;
            object val;
            if (dict.TryGetValue(key, out val)) {
                return val as Dictionary<string, object>;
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

        private static string GetAnnotationPath(string convId) {
            if (string.IsNullOrWhiteSpace(convId)) return null;
            string safeId = Path.GetFileName(convId.Trim());
            if (string.IsNullOrEmpty(safeId)) return null;
            string userProfile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            return Path.Combine(userProfile, @".gemini\antigravity-cli\annotations", safeId + ".pbtxt");
        }

        private static string UnescapePbtxtString(string raw) {
            if (string.IsNullOrEmpty(raw)) return "";
            using (MemoryStream ms = new MemoryStream()) {
                int i = 0;
                while (i < raw.Length) {
                    char ch = raw[i];
                    if (ch == '\\' && i + 1 < raw.Length) {
                        char next = raw[i + 1];
                        if (next >= '0' && next <= '7') {
                            int len = 1;
                            while (len < 3 && i + 1 + len < raw.Length &&
                                   raw[i + 1 + len] >= '0' && raw[i + 1 + len] <= '7') {
                                len++;
                            }
                            try {
                                byte b = Convert.ToByte(raw.Substring(i + 1, len), 8);
                                ms.WriteByte(b);
                            } catch { }
                            i += 1 + len;
                            continue;
                        }

                        byte escapedByte = 0;
                        bool singleByte = true;
                        switch (next) {
                            case '"':  escapedByte = (byte)'"'; break;
                            case '\'': escapedByte = (byte)'\''; break;
                            case '\\': escapedByte = (byte)'\\'; break;
                            case 'n':  escapedByte = (byte)'\n'; break;
                            case 'r':  escapedByte = (byte)'\r'; break;
                            case 't':  escapedByte = (byte)'\t'; break;
                            case 'a':  escapedByte = (byte)'\a'; break;
                            case 'b':  escapedByte = (byte)'\b'; break;
                            case 'f':  escapedByte = (byte)'\f'; break;
                            case 'v':  escapedByte = (byte)'\v'; break;
                            default:
                                singleByte = false;
                                byte[] fallback = Encoding.UTF8.GetBytes(new char[] { next });
                                ms.Write(fallback, 0, fallback.Length);
                                break;
                        }
                        if (singleByte) ms.WriteByte(escapedByte);
                        i += 2;
                        continue;
                    }

                    byte[] utf8 = Encoding.UTF8.GetBytes(new char[] { ch });
                    ms.Write(utf8, 0, utf8.Length);
                    i++;
                }
                return Encoding.UTF8.GetString(ms.ToArray());
            }
        }

        private static string ReadAnnotationTitle(string convId) {
            try {
                string path = GetAnnotationPath(convId);
                if (string.IsNullOrEmpty(path) || !File.Exists(path)) return "";
                string content;
                using (FileStream fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                using (StreamReader sr = new StreamReader(fs, Encoding.UTF8)) {
                    content = sr.ReadToEnd();
                }
                Match m = Regex.Match(content, "title\\s*:\\s*\"((?:\\\\.|[^\"\\\\])*)\"");
                if (m.Success) {
                    return UnescapePbtxtString(m.Groups[1].Value).Trim();
                }
            } catch { }
            return "";
        }

        private static string QueryConversationTitle(string convId) {
            if (string.IsNullOrWhiteSpace(convId)) return "";
            try {
                string lsAddr = Environment.GetEnvironmentVariable("ANTIGRAVITY_LS_ADDRESS");
                string csrf   = Environment.GetEnvironmentVariable("ANTIGRAVITY_CSRF_TOKEN");
                if (string.IsNullOrWhiteSpace(lsAddr) || string.IsNullOrWhiteSpace(csrf)) return "";

                string url = "http://" + lsAddr.Trim() + "/product.v1.ConversationService/GetConversation";
                HttpWebRequest req = (HttpWebRequest)WebRequest.Create(url);
                req.Method = "POST";
                req.Proxy = null;
                req.Timeout = 500;
                req.ReadWriteTimeout = 500;
                req.ContentType = "application/json";
                req.Headers["Connect-Protocol-Version"] = "1";
                req.Headers["x-antigravity-csrf-token"] = csrf.Trim();

                string body = new JavaScriptSerializer().Serialize(new { conversationId = convId.Trim() });
                byte[] bytes = Encoding.UTF8.GetBytes(body);
                req.ContentLength = bytes.Length;
                using (Stream reqStream = req.GetRequestStream()) {
                    reqStream.Write(bytes, 0, bytes.Length);
                }

                using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                using (Stream respStream = resp.GetResponseStream())
                using (StreamReader sr = new StreamReader(respStream, Encoding.UTF8)) {
                    string respJson = sr.ReadToEnd();
                    Dictionary<string, object> root = ParseJson(respJson);
                    Dictionary<string, object> conv = GetDict(root, "conversation") ?? root;
                    string title = GetString(GetDict(conv, "annotations"), "title");
                    if (!string.IsNullOrWhiteSpace(title)) return title;
                    string summary = GetString(GetDict(conv, "state"), "summary");
                    if (!string.IsNullOrWhiteSpace(summary)) return summary;
                }
            } catch { }
            return "";
        }

        public static string FormatAgyTitle(string rawTitle) {
            const int MAX_BODY = 18;
            string clean = SanitizeVtParam(rawTitle);
            clean = Regex.Replace(clean, @"\s+", " ").Trim();
            clean = Regex.Replace(clean, @"^(?i)(?:AGY\s*CLI:\s*|AGY:\s*|Antigravity\s+CLI\s*:?\s*|Antigravity\s*:?\s*)", "").Trim();

            if (clean.Length > MAX_BODY) {
                int colonIdx = clean.IndexOf(':');
                if (colonIdx > 0) {
                    string left = clean.Substring(0, colonIdx).Trim();
                    if (left.Length >= 3 && left.Length <= MAX_BODY) {
                        clean = left;
                    }
                }
            }

            if (clean.Length > MAX_BODY) {
                string strippedVerb = Regex.Replace(
                    clean,
                    @"^(?i)(?:Setting\s+up|Uninstalling|Implementing|Configuring|Installing|Implement|Configure|Creating|Building|Opening|Fixing|Create|Build|Fix)\b\s*",
                    "").Trim();
                if (strippedVerb.Length >= 3) {
                    clean = strippedVerb;
                }
            }

            if (clean.Length > MAX_BODY) {
                clean = clean.Replace(',', ' ');
                clean = Regex.Replace(clean, @"\s+", " ").Trim();
            }

            if (clean.Length > MAX_BODY) {
                int lastSpace = clean.LastIndexOf(' ', MAX_BODY);
                if (lastSpace > 0) {
                    clean = clean.Substring(0, lastSpace).Trim();
                } else {
                    clean = clean.Substring(0, MAX_BODY).Trim();
                }
                clean = clean.TrimEnd(':', ',', '-', '&', '.', '/', ' ');
            }

            if (string.IsNullOrWhiteSpace(clean)) clean = "Workspace";
            return "AGY: " + clean;
        }

        private static bool IsGenericWorkspaceName(string leaf) {
            if (string.IsNullOrWhiteSpace(leaf)) return true;
            if (Regex.IsMatch(leaf, @"^(?i)(GeneralWorkspace|temp|tmp|scratch|sandbox|workspace|home|desktop|documents)$")) {
                return true;
            }
            try {
                string user = Environment.UserName;
                if (!string.IsNullOrEmpty(user) && string.Equals(leaf, user, StringComparison.OrdinalIgnoreCase)) {
                    return true;
                }
            } catch { }
            return false;
        }

        private static string ResolveAgyTitle(string convId, Dictionary<string, object> payload) {
            // Priority 1: Local annotation file
            string annotTitle = ReadAnnotationTitle(convId);
            if (!string.IsNullOrWhiteSpace(annotTitle)) {
                return FormatAgyTitle(annotTitle);
            }

            // Priority 2: ConversationService HTTP fallback
            string apiTitle = QueryConversationTitle(convId);
            if (!string.IsNullOrWhiteSpace(apiTitle)) {
                return FormatAgyTitle(apiTitle);
            }

            // Priority 3: Generic workspace -> derive from lastUserInput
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

            if (IsGenericWorkspaceName(leaf)) {
                string lastInput = GetString(payload, "lastUserInput") ?? GetString(payload, "last_user_input");
                if (!string.IsNullOrWhiteSpace(lastInput)) {
                    string snippet = Regex.Replace(lastInput.Trim(), @"^(?:/[a-zA-Z0-9_-]+\s+)+", "");
                    snippet = SanitizeVtParam(snippet);
                    if (!string.IsNullOrWhiteSpace(snippet)) {
                        return FormatAgyTitle(snippet);
                    }
                }
            }

            // Priority 4: Folder leaf fallback
            return FormatAgyTitle(leaf);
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

            // Fast in-process check: if keeper mutex already exists, wake existing keeper and return
            try {
                Mutex existing;
                if (Mutex.TryOpenExisting(BASE_KEEPER_MUTEX + agyPid, out existing)) {
                    existing.Dispose();
                    SignalWakeEvent(agyPid);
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
                EventWaitHandle wakeEvent  = null;
                try {
                    clearEvent = new EventWaitHandle(false, EventResetMode.ManualReset, BASE_CLEAR_EVENT + pid);
                    wakeEvent  = new EventWaitHandle(false, EventResetMode.AutoReset, BASE_WAKE_EVENT + pid);
                } catch { }

                // Defer Ctrl+C reaction slightly (~200ms) so exiting agy won't flash a still circle after exit
                _ctrlHandlerRef = (ctrlType) => {
                    if (ctrlType == CTRL_C_EVENT || ctrlType == CTRL_BREAK_EVENT) {
                        Interlocked.Exchange(ref _ctrlCTicksUtc, DateTime.UtcNow.Ticks);
                        _ctrlCPending = true;
                        if (wakeEvent != null) {
                            try { wakeEvent.Set(); } catch { }
                        }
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
                DateTime lastAnnotWriteUtc = DateTime.MinValue;
                string trackedConvId = "";

                try {
                    if (File.Exists(stateFilePath)) {
                        lastStateWriteUtc = File.GetLastWriteTimeUtc(stateFilePath);
                        ReadStateFile(stateFilePath, ref currentState, ref currentConvId, ref currentTitle);
                        trackedConvId = currentConvId;
                        string initAnnotPath = GetAnnotationPath(trackedConvId);
                        if (!string.IsNullOrEmpty(initAnnotPath) && File.Exists(initAnnotPath)) {
                            lastAnnotWriteUtc = File.GetLastWriteTimeUtc(initAnnotPath);
                        }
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

                        // 2. Reload state file if modified by SessionStart / PreInvocation / Stop hooks
                        try {
                            if (File.Exists(stateFilePath)) {
                                DateTime wt = File.GetLastWriteTimeUtc(stateFilePath);
                                if (wt > lastStateWriteUtc) {
                                    lastStateWriteUtc = wt;
                                    ReadStateFile(stateFilePath, ref currentState, ref currentConvId, ref currentTitle);
                                    if (!string.Equals(currentConvId, trackedConvId, StringComparison.OrdinalIgnoreCase)) {
                                        trackedConvId = currentConvId;
                                        lastAnnotWriteUtc = DateTime.MinValue;
                                    }
                                }
                            }
                        } catch { }

                        // 3. Watch annotations\<convId>.pbtxt for live renames (e.g. SessionNamer / /rename)
                        if (!string.IsNullOrWhiteSpace(currentConvId)) {
                            try {
                                string annotPath = GetAnnotationPath(currentConvId);
                                if (!string.IsNullOrEmpty(annotPath) && File.Exists(annotPath)) {
                                    DateTime annotWt = File.GetLastWriteTimeUtc(annotPath);
                                    if (annotWt > lastAnnotWriteUtc) {
                                        lastAnnotWriteUtc = annotWt;
                                        string newAnnotTitle = ReadAnnotationTitle(currentConvId);
                                        if (!string.IsNullOrWhiteSpace(newAnnotTitle)) {
                                            string formatted = FormatAgyTitle(newAnnotTitle);
                                            if (!string.Equals(formatted, currentTitle, StringComparison.Ordinal)) {
                                                currentTitle = formatted;
                                                WriteStateFile(pid, currentState, currentConvId, currentTitle);
                                                try { lastStateWriteUtc = File.GetLastWriteTimeUtc(stateFilePath); } catch { }
                                                WriteVt(BuildAgyVt(currentState, currentTitle));
                                                lastAssertUtc = DateTime.UtcNow;
                                            }
                                        }
                                    }
                                }
                            } catch { }
                        }

                        // 4. Lazy-open log file if it wasn't ready at session start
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

                        // 5. Tail log strictly for root cancellation events ONLY while busy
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

                        // 6. Adaptive keepalive: 5s while busy, 15s while still/idle
                        int assertIntervalMs = (currentState == "busy") ? 5000 : 15000;
                        if ((DateTime.UtcNow - lastAssertUtc).TotalMilliseconds >= assertIntervalMs) {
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

                        // 7. Adaptive sleep: 50ms while busy/Ctrl+C pending, 500ms while idle (wakes immediately on wakeEvent)
                        int sleepMs = (currentState == "busy" || _ctrlCPending) ? 50 : 500;
                        if (wakeEvent != null && clearEvent != null) {
                            WaitHandle.WaitAny(new WaitHandle[] { clearEvent, wakeEvent }, sleepMs);
                        } else {
                            Thread.Sleep(sleepMs);
                        }
                    }
                } finally {
                    if (logSr != null) logSr.Dispose();
                    if (logFs != null) logFs.Dispose();
                    if (clearEvent != null) clearEvent.Dispose();
                    if (wakeEvent != null) wakeEvent.Dispose();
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

        private static void SignalWakeEvent(int agyPid) {
            if (agyPid <= 0) return;
            try {
                using (EventWaitHandle wakeEvent = new EventWaitHandle(false, EventResetMode.AutoReset, BASE_WAKE_EVENT + agyPid)) {
                    wakeEvent.Set();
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
            string title = ResolveAgyTitle(convId, payload);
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
