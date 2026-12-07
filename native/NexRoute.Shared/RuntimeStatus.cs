using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Web.Script.Serialization;

namespace NexRoute.Shared
{
    public sealed class RuntimeSnapshot
    {
        public string mode { get; set; }
        public string legacyState { get; set; }
        public int schemaVersion { get; set; }
        public int workersTotal { get; set; }
        public int workersRunning { get; set; }
        public int workersUnhealthy { get; set; }
        public bool canStart { get; set; }
        public bool canStop { get; set; }
        public bool canRestart { get; set; }
    }

    public static class RuntimeStatus
    {
        public static string PowerShellPath
        {
            get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "WindowsPowerShell", "v1.0", "powershell.exe"); }
        }

        public static RuntimeSnapshot Parse(string json)
        {
            try
            {
                var serializer = new JavaScriptSerializer();
                var raw = serializer.Deserialize<Dictionary<string, object>>(json);
                foreach (string key in new[] {"mode","legacyState","schemaVersion","workersTotal","workersRunning","workersUnhealthy","canStart","canStop","canRestart"})
                    if (raw == null || !raw.ContainsKey(key)) return null;
                var value = serializer.Deserialize<RuntimeSnapshot>(json);
                if (value == null || value.schemaVersion != 1 ||
                    Array.IndexOf(new[] {"workers","legacy","foreign","transition","inactive","unknown"}, value.mode) < 0 ||
                    Array.IndexOf(new[] {"running","stopped","foreign","transition","missing","unknown"}, value.legacyState) < 0 ||
                    value.workersTotal < 0 || value.workersRunning < 0 || value.workersUnhealthy < 0 ||
                    value.workersRunning > value.workersTotal || value.workersUnhealthy > value.workersTotal) return null;
                if (value.mode == "unknown" || value.mode == "foreign")
                    value.canStart = value.canStop = value.canRestart = false;
                return value;
            }
            catch { return null; }
        }

        public static RuntimeSnapshot Read(string root)
        {
            try
            {
                string script = Path.Combine(root, ".service", "nexroute-runtime-action.ps1");
                var start = new ProcessStartInfo(PowerShellPath, "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"" + script + "\" -Action Status");
                start.WorkingDirectory = root;
                start.UseShellExecute = false;
                start.CreateNoWindow = true;
                start.RedirectStandardOutput = true;
                start.RedirectStandardError = true;
                using (var child = Process.Start(start))
                {
                    var output = child.StandardOutput.ReadToEndAsync();
                    var errors = child.StandardError.ReadToEndAsync();
                    if (!child.WaitForExit(4500))
                    {
                        try { child.Kill(); } catch { }
                        return null;
                    }
                    if (child.ExitCode != 0 || !output.Wait(500) || !errors.Wait(500)) return null;
                    return Parse(output.Result);
                }
            }
            catch { return null; }
        }

        public static bool IsRussian(string root)
        {
            try
            {
                var settings = new JavaScriptSerializer().Deserialize<Dictionary<string, object>>(
                    File.ReadAllText(Path.Combine(root, ".service", "next-state.json")));
                object language;
                if (settings != null && settings.TryGetValue("language", out language))
                {
                    string value = Convert.ToString(language);
                    if (string.Equals(value, "ru", StringComparison.OrdinalIgnoreCase)) return true;
                    if (string.Equals(value, "en", StringComparison.OrdinalIgnoreCase)) return false;
                }
            }
            catch { }
            return CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "ru";
        }

        public static bool Healthy(RuntimeSnapshot value)
        {
            return value != null && value.workersUnhealthy == 0 &&
                value.legacyState != "foreign" && (value.mode == "legacy" ||
                (value.mode == "workers" && value.workersRunning > 0));
        }

        private static string Word(string value, bool ru)
        {
            if (!ru) return value;
            switch (value)
            {
                case "workers": return "воркеры";
                case "legacy": return "служба";
                case "foreign": return "чужая";
                case "transition": return "переход";
                case "inactive": return "неактивно";
                case "running": return "запущена";
                case "stopped": return "остановлена";
                case "missing": return "отсутствует";
                default: return "неизвестно";
            }
        }

        public static string Describe(RuntimeSnapshot value, bool ru)
        {
            if (value == null || value.mode == "unknown") return ru ? "НЕИЗВЕСТНО" : "UNKNOWN";
            return Word(value.mode, ru).ToUpperInvariant() + (ru ? " | воркеры " : " | workers ") +
                value.workersRunning + "/" + value.workersTotal + (ru ? " | проблемы " : " | unhealthy ") +
                value.workersUnhealthy + (ru ? " | служба " : " | legacy ") + Word(value.legacyState, ru);
        }

        public static bool SelfTest()
        {
            var value = Parse("{\"schemaVersion\":1,\"mode\":\"foreign\",\"legacyState\":\"foreign\",\"workersTotal\":0,\"workersRunning\":0,\"workersUnhealthy\":0,\"canStart\":true,\"canStop\":true,\"canRestart\":true}");
            return value != null && !value.canStart && !value.canStop && !value.canRestart &&
                Describe(value, false).Contains("FOREIGN") && Describe(value, true).Contains("ЧУЖАЯ") &&
                Parse("{\"schemaVersion\":1}") == null && !Healthy(value);
        }
    }
}
