using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using Microsoft.Win32;
using static OpenComms.Lang;

namespace OpenComms
{
    // Finds X4: the copy that is running, every Steam library, GOG and the usual folders of every drive. Nothing is changed.
    static class Game
    {
        public const string SteamId = "392160";
        public static bool Is(string folder) => !string.IsNullOrEmpty(folder) && File.Exists(Path.Combine(folder, "X4.exe"));

        // whatever the player picks (X4.exe, the game's folder or one inside it) -> the game's folder
        public static string Normalize(string picked)
        {
            var dir = File.Exists(picked) ? Path.GetDirectoryName(picked) : picked;
            for (int i = 0; i < 4 && !string.IsNullOrEmpty(dir); i++, dir = Path.GetDirectoryName(dir))
                if (Is(dir)) return Path.GetFullPath(dir).TrimEnd('\\');
            return null;
        }

        static string Reg(RegistryKey hive, string key, string name)
        {
            try { using (var k = hive.OpenSubKey(key)) return k?.GetValue(name) as string; } catch (Exception) { return null; }
        }

        public static List<string> FindAll(IEnumerable<string> known = null)
        {
            var list = new List<string>();
            foreach (var p in Process.GetProcessesByName("X4")) try { list.Add(Path.GetDirectoryName(p.MainModule.FileName)); } catch (Exception) { }
            list.AddRange(known ?? new string[0]);
            var libraries = new[] { Reg(Registry.CurrentUser, @"Software\Valve\Steam", "SteamPath"), Reg(Registry.LocalMachine, @"SOFTWARE\WOW6432Node\Valve\Steam", "InstallPath") }
                .Where(s => !string.IsNullOrEmpty(s)).Select(s => s.Replace('/', '\\')).ToList();
            foreach (var steam in libraries.ToList())
                foreach (Match m in Regex.Matches(Paths.ReadText(Path.Combine(steam, @"steamapps\libraryfolders.vdf")), "\"path\"\\s+\"([^\"]+)\""))
                    libraries.Add(m.Groups[1].Value.Replace(@"\\", @"\"));
            list.AddRange(libraries.Select(l => Path.Combine(l, @"steamapps\common\X4 Foundations")));
            try
            {
                using (var gog = Registry.LocalMachine.OpenSubKey(@"SOFTWARE\WOW6432Node\GOG.com\Games"))
                    foreach (var id in gog?.GetSubKeyNames() ?? new string[0]) list.Add(Reg(Registry.LocalMachine, @"SOFTWARE\WOW6432Node\GOG.com\Games\" + id, "path"));
            }
            catch (Exception) { }
            foreach (var d in DriveInfo.GetDrives().Where(d => d.DriveType == DriveType.Fixed && d.IsReady))
                foreach (var f in new[] { "X4 Foundations", @"Games\X4 Foundations", @"Juegos\X4 Foundations", @"GOG Games\X4 Foundations", @"SteamLibrary\steamapps\common\X4 Foundations",
                                          @"Program Files (x86)\Steam\steamapps\common\X4 Foundations", @"Program Files (x86)\GOG Galaxy\Games\X4 Foundations" })
                    list.Add(d.Name + f);
            var found = new List<string>();
            foreach (var p in list)
                try
                {
                    if (!Is(p)) continue;
                    var full = Path.GetFullPath(p).TrimEnd('\\');
                    if (!found.Contains(full, StringComparer.OrdinalIgnoreCase)) found.Add(full);
                }
                catch (Exception) { }
            return found;
        }

        public static bool Running { get { var p = Process.GetProcessesByName("X4"); foreach (var x in p) x.Dispose(); return p.Length > 0; } }
        public static bool IsSteam(string game) => game.IndexOf(@"\steamapps\common\", StringComparison.OrdinalIgnoreCase) >= 0;

        // version.dat says "900"
        public static int Version(string game) => int.TryParse(Regex.Match(Paths.ReadText(Path.Combine(game, "version.dat")), @"\d+").Value, out var v) ? v : 0;

        // Documents\Egosoft\X4\<number>\config.xml, the one used last (Documents may be in OneDrive: Windows says where it is)
        public static string Profile()
        {
            try
            {
                var root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), @"Egosoft\X4");
                return new[] { root }.Concat(Directory.GetDirectories(root)).Select(d => Path.Combine(d, "config.xml")).Where(File.Exists)
                    .OrderByDescending(File.GetLastWriteTimeUtc).Select(Path.GetDirectoryName).FirstOrDefault();
            }
            catch (Exception) { return null; }
        }

        // The game's "Protected UI Mode": with it on, no mod may load a DLL. true / false, or null if the game was never opened.
        public static bool? ProtectedUi()
        {
            var p = Profile();
            if (p == null) return null;
            var m = Regex.Match(Paths.ReadText(Path.Combine(p, "config.xml")), @"<uisafemode>\s*(\w+)\s*</uisafemode>");
            return !m.Success || m.Groups[1].Value != "false";
        }

        // switched off in the game's Extensions menu?
        public static bool DisabledInGame()
        {
            var p = Profile();
            return p != null && Regex.IsMatch(Paths.ReadText(Path.Combine(p, "content.xml")), "<extension[^>]*id=\"betty_ai\"[^>]*enabled=\"(false|0)\"");
        }

        public static void Launch(string game, bool withLog)
        {
            const string log = "-logfile open_comms.log";
            var steam = Reg(Registry.CurrentUser, @"Software\Valve\Steam", "SteamExe");
            if (IsSteam(game) && !string.IsNullOrEmpty(steam) && File.Exists(steam))
                Process.Start(new ProcessStartInfo(steam.Replace('/', '\\'), "-applaunch " + SteamId + (withLog ? " " + log : "")) { UseShellExecute = false });
            else
                Process.Start(new ProcessStartInfo(Path.Combine(game, "X4.exe"), withLog ? log : "") { UseShellExecute = false, WorkingDirectory = game });
        }
    }
}
