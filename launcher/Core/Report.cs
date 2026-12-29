using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using static OpenComms.Lang;

namespace OpenComms
{
    // Everything the window shows, looked at in one pass that changes nothing.
    class Checkup
    {
        public List<string> Games; public string Game; public bool Running, Disabled, Sac; public bool? Protected; public int GameVersion;
        public ModStatus Mod; public Dictionary<string, string> Engine = new Dictionary<string, string>(); public Gpu Gpu; public bool Player2; public string AiMissing;
        public const int Needs = 900;

        public static Checkup Run(string wanted, IEnumerable<string> known = null)
        {
            var c = new Checkup { Games = OpenComms.Game.FindAll(known), Running = OpenComms.Game.Running, Gpu = Gpu.Find(), Player2 = OpenComms.Player2.Connected, AiMissing = Ai.Missing(), Sac = Engines.SmartAppControl() };
            c.Game = c.Games.FirstOrDefault(g => string.Equals(g, wanted, StringComparison.OrdinalIgnoreCase)) ?? c.Games.FirstOrDefault();
            foreach (var e in Engines.All) c.Engine[e] = Engines.Find(e);
            if (c.Game == null) return c;
            c.GameVersion = OpenComms.Game.Version(c.Game); c.Protected = OpenComms.Game.ProtectedUi(); c.Disabled = OpenComms.Game.DisabledInGame();
            c.Mod = OpenComms.Mod.Status(c.Game);
            return c;
        }
        // the engine the mod would use: the chosen one, or the other if that one is missing
        public string Voice
        {
            get
            {
                Paths.ReadPairs(Paths.InData("settings.txt")).TryGetValue("clone_engine", out var chosen);
                var first = chosen == "omnivoice" ? "omnivoice" : "pocket"; var second = first == "pocket" ? "omnivoice" : "pocket";
                return Engine[first] != null ? first : Engine[second] != null ? second : null;
            }
        }

        // For bug reports, in English. No keys, no conversations, no Windows user name.
        public string Text(string tests)
        {
            var s = new StringBuilder();
            s.AppendLine("Open Comms Launcher " + Program.Version + " (mod " + OpenComms.Mod.Version + ")   Windows " + Environment.OSVersion.Version);
            s.AppendLine("X4: " + (Games.Count == 0 ? "NOT FOUND" : string.Join("  |  ", Games)));
            if (Game != null)
            {
                s.AppendLine("Checked: " + Game + "  version " + GameVersion + (GameVersion < Needs ? "  TOO OLD" : "") + (Running ? "  (running)" : ""));
                s.AppendLine("Protected UI Mode: " + (Protected == null ? "unknown (the game was never opened)" : Protected.Value ? "ON: the mod cannot load" : "off (right)"));
                s.AppendLine("Mod: " + (!Mod.Installed ? "not installed" : Mod.Version + (Mod.Bad.Count == 0 ? ", all files right" : ", different or missing: " + string.Join(", ", Mod.Bad.Take(12)))) + (Mod.Installed ? Mod.Lips ? ", lips made" : ", lips NOT made" : "") + (Mod.Vortex ? ", installed by Vortex" : Mod.VortexGame ? ", Vortex manages this game" : "") + (Disabled ? "  DISABLED in the game" : ""));
                foreach (var e in Mod.Elsewhere) s.AppendLine("  another copy: " + e);
            }
            foreach (var e in Engines.All) s.AppendLine(Engines.Title(e) + ": " + (Engine[e] == null ? "not installed" : Engine[e] + (Engines.Unfinished(Engine[e]) ? "  UNFINISHED" : "")));
            s.AppendLine("NVIDIA card: " + (Gpu.Name == "" ? "none" : Gpu.Name + ", " + Gpu.Mb + " MB") + (Sac ? "   Smart App Control ON" : ""));
            s.AppendLine("AI: " + Ai.Now.Id + (AiMissing == null ? ", ready" : ", NOT ready: " + AiMissing));
            s.AppendLine("Player2: " + (Player2 ? "connected" : "not connected"));
            s.AppendLine("Free space: " + string.Join(", ", DriveInfo.GetDrives().Where(d => d.DriveType == DriveType.Fixed && d.IsReady).Select(d => d.Name + " " + d.AvailableFreeSpace / 1073741824 + " GB")));
            if (!string.IsNullOrEmpty(tests)) s.AppendLine("\r\nTests:\r\n" + tests);
            var settings = Paths.ReadText(Paths.InData("settings.txt"));
            s.AppendLine("\r\nSettings:\r\n" + Public(settings));
            var session = Paths.InData("session.txt");
            s.AppendLine("\r\nLast time in the game: " + (File.Exists(session) ? File.GetLastWriteTime(session).ToString("yyyy-MM-dd HH:mm") + (Mod != null && Mod.Installed && File.GetLastWriteTime(Path.Combine(OpenComms.Mod.Folder(Game), "content.xml")) > File.GetLastWriteTime(session) ? "  (before the mod was updated)" : "") + "\r\n" + Public(Paths.ReadText(session)) : "the mod has not run yet"));
            return Clean(s.ToString());
        }

        // without the lines where the player wrote something of their own
        static string Public(string text) => string.Join("\r\n", text.Split('\n').Select(l => l.Trim()).Where(l => l.Length > 0 && l[0] != '#' && !Regex.IsMatch(l, @"token|personality|(^|\s)\S*key\s*=|_url", RegexOptions.IgnoreCase)));

        public static string Clean(string s) => Clean(s, Environment.GetFolderPath(Environment.SpecialFolder.UserProfile).TrimEnd('\\'), Environment.UserName);
        public static string Clean(string s, string profile, string account)
        {
            // the whole folder first: a name with a space would be cut in half
            if (profile.Length > 3) s = Regex.Replace(s, Regex.Escape(profile).Replace(@"\\", @"[\\/]+"), @"C:\Users\<user>", RegexOptions.IgnoreCase);
            s = Regex.Replace(s, @"([\\/]Users[\\/])[^\\/\s""]+", "$1<user>", RegexOptions.IgnoreCase);
            foreach (var user in new[] { Path.GetFileName(profile), account }) if (user.Length > 2) s = Regex.Replace(s, @"(?<!\w)" + Regex.Escape(user) + @"(?!\w)", "<user>", RegexOptions.IgnoreCase);
            foreach (var key in Settings.Keys.Concat(new[] { OpenComms.Player2.Key })) if (key.Length > 5) s = s.Replace(key, "<key>");
            s = Regex.Replace(s, @"\b(hf_|sk[-_]|p2_|gsk_|AIza|AQ\.)[A-Za-z0-9_\-]{6,}", "<key>");
            s = Regex.Replace(s, @"(?i)bearer\s+\S+", "Bearer <key>");
            return Regex.Replace(s, @"[\w.+-]+@[\w-]+\.[\w.]+", "<mail>");
        }

        public static string LogFile()
        {
            var p = OpenComms.Game.Profile();
            return p == null ? null : Directory.GetFiles(p, "*.log").Concat(Directory.GetFiles(p, "debuglog*.txt")).OrderByDescending(File.GetLastWriteTimeUtc).FirstOrDefault();
        }
    }
}
