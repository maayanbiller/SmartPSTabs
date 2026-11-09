using System;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace SmartPSTabs {
    public class TabStateHelper {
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

        public static int Main(string[] args) {
            string mode = args.Length > 0 ? args[0].ToLowerInvariant() : "still";
            string seq = "";
            char esc = (char)27;

            if (mode == "busy" || mode == "loading" || mode == "work" || mode == "working") {
                // State 3: Indeterminate / Spinning Animated Circle (Agent is working)
                seq = esc + "]9;4;3;0" + esc + "\\";
            } else if (mode == "still" || mode == "idle" || mode == "rest") {
                // State 1: Determinate 100% -> Static, Full Circle (Agent is not working / at rest)
                seq = esc + "]9;4;1;100" + esc + "\\";
            } else if (mode == "clear" || mode == "none" || mode == "exit") {
                // State 0: Clear / Restore default icon
                seq = esc + "]9;4;0;0" + esc + "\\";
            }

            if (!string.IsNullOrEmpty(seq)) {
                bool writtenViaConout = false;
                try {
                    using (SafeFileHandle handle = CreateFile("CONOUT$", 0x40000000, 2, IntPtr.Zero, 3, 0, IntPtr.Zero)) {
                        if (!handle.IsInvalid) {
                            uint written;
                            writtenViaConout = WriteConsoleW(handle, seq, (uint)seq.Length, out written, IntPtr.Zero);
                        }
                    }
                } catch { }

                if (!writtenViaConout) {
                    try {
                        Console.Error.Write(seq);
                        Console.Error.Flush();
                    } catch { }
                }
            }

            // Always output valid JSON object {} on stdout for Antigravity hook contract
            Console.WriteLine("{}");
            return 0;
        }
    }
}
