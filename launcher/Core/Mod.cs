using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using static OpenComms.Lang;

namespace OpenComms
{
    class ModStatus
    {
        public bool Installed, Lips;
        public string Version = "";
        public List<string> Bad = new List<string>();          // missing or different from the ones in this launcher
        public List<string> Elsewhere = new List<string>();    // other copies of the mod, or one unzipped a folder too deep
        public bool Vortex, VortexGame;                        // Vortex put this mod here / Vortex manages this game's mods
        public bool Newer;                                     // newer than the one in this launcher: nothing to repair with
        public bool Current => Installed && (Newer || Bad.Count == 0);
    }

    // The mod travels inside this program (payload.zip): installing it downloads nothing.
    static class Mod
    {
        const string Mark = "__P2_CLIENT_ID__", Lua = "ui/betty_ai.lua";
        static Dictionary<string, byte[]> payload;
        public static string Folder(string game) => Path.Combine(game, @"extensions\betty_ai");

        public static Dictionary<string, byte[]> Payload()
        {
            if (payload != null) return payload;
            var d = new Dictionary<string, byte[]>();
            using (var s = Assembly.GetExecutingAssembly().GetManifestResourceStream("payload.zip"))
            using (var z = new ZipArchive(s))
                foreach (var e in z.Entries)
                    using (var m = new MemoryStream()) using (var i = e.Open()) { i.CopyTo(m); d[e.FullName] = m.ToArray(); }
            return payload = d;
        }

        static string VersionOf(string contentXml)
        {
            var m = Regex.Match(contentXml, "<content [^>]*\\bversion=\"(\\d+)\"");
            return m.Success ? (int.Parse(m.Groups[1].Value) / 100.0).ToString("0.00", System.Globalization.CultureInfo.InvariantCulture) : "";
        }
        public static string Version => VersionOf(Encoding.UTF8.GetString(Payload()["betty_ai/content.xml"]));

        // The mod's Player2 id is not a secret, but it is not in the public source either: a home-made build keeps the one
        // of the mod that is already installed.
        public static string ClientId(string game)
        {
            foreach (var text in new[] { Encoding.UTF8.GetString(Payload()["betty_ai/" + Lua]), game == null ? "" : Paths.ReadText(Path.Combine(Folder(game), Lua)) })
            {
                var m = Regex.Match(text, "clientId = \"([^\"]+)\"");
                if (m.Success && m.Groups[1].Value != Mark) return m.Groups[1].Value;
            }
            return null;
        }

        // the files as they should be in this game's folder
        static IEnumerable<KeyValuePair<string, byte[]>> Files(string game)
        {
            var id = ClientId(game);
            foreach (var f in Payload().Where(f => f.Key.StartsWith("betty_ai/")))
            {
                var name = f.Key.Substring(9); var data = f.Value;
                if (name == Lua && id != null) data = Encoding.UTF8.GetBytes(Encoding.UTF8.GetString(data).Replace(Mark, id));
                yield return new KeyValuePair<string, byte[]>(name, data);
            }
        }

        static bool Same(string file, byte[] data)
        {
            try { return new FileInfo(file).Length == data.Length && File.ReadAllBytes(file).SequenceEqual(data); } catch (Exception) { return false; }
        }

        public static ModStatus Status(string game)
        {
            var s = new ModStatus(); var dir = Folder(game);
            s.Installed = File.Exists(Path.Combine(dir, "content.xml"));
            if (s.Installed)
            {
                s.Version = VersionOf(Paths.ReadText(Path.Combine(dir, "content.xml")));
                s.Bad = Files(game).Where(f => !Same(Path.Combine(dir, f.Key), f.Value)).Select(f => f.Key).ToList();
                s.Newer = string.CompareOrdinal(s.Version.PadLeft(8), Version.PadLeft(8)) > 0;
                if (s.Newer) s.Bad.Clear();
                s.Lips = File.Exists(Path.Combine(dir, "subst_01.cat")) && File.Exists(Path.Combine(dir, "subst_01.dat"));
            }
            var profile = Game.Profile();
            s.VortexGame = Vortex(game).Any(); s.Vortex = s.Installed && Vortex(game).Any(f => f.StartsWith(dir + "\\", StringComparison.OrdinalIgnoreCase));
            foreach (var root in new[] { Path.Combine(game, "extensions"), profile == null ? null : Path.Combine(profile, "extensions") })
                s.Elsewhere.AddRange(Copies(root, 3).Where(d => !string.Equals(d, dir, StringComparison.OrdinalIgnoreCase)));
            return s;
        }

        // Vortex keeps a list of what it has put in each folder (vortex.deployment.json, one more per kind of mod): full paths
        static IEnumerable<string> Vortex(string game)
        {
            var list = new List<string>();
            foreach (var folder in new[] { Path.Combine(game, "extensions"), game })
            {
                string[] lists; try { lists = Directory.GetFiles(folder, "vortex.deployment*.json"); } catch (Exception) { continue; }
                foreach (var l in lists)
                {
                    list.Add("");   // it manages this game, even with an empty list
                    var d = Json.Read(Paths.ReadText(l));
                    foreach (var f in (d.Get("files") as object[] ?? new object[0]).OfType<Dictionary<string, object>>())
                        try { list.Add(Path.Combine(folder, f.Str("target"), f.Str("relPath").Replace('/', '\\'))); } catch (ArgumentException) { }
                }
            }
            return list;
        }

        static IEnumerable<string> Copies(string root, int depth)
        {
            if (root == null || depth == 0 || !Directory.Exists(root)) yield break;
            string[] dirs; try { dirs = Directory.GetDirectories(root); } catch (Exception) { yield break; }
            foreach (var d in dirs)
            {
                if (Path.GetFileName(d).StartsWith("ego_")) continue;
                if (Regex.IsMatch(Paths.ReadText(Path.Combine(d, "content.xml")), "<content [^>]*id=\"betty_ai\"")) yield return d;
                foreach (var c in Copies(d, depth - 1)) yield return c;
            }
        }

        public static void Install(string game, Action<string> step)
        {
            if (Game.Running) throw new Problem(T("Close X4 first.", "Cierra X4 primero."));
            var dir = Folder(game); var status = Status(game);
            if (status.Vortex || status.Newer)
            {
                // Vortex's files are left to Vortex: written over, it would ask what to do with them, or undo it
                if (status.Bad.Count > 0) throw new Problem(T("Vortex installed this mod: update or reinstall it there and press Deploy Mods.", "Este mod lo instaló Vortex: actualízalo o reinstálalo allí y pulsa Deploy Mods."));
                step(T("Making the lip movement from your game...", "Creando el movimiento de labios con tu juego..."));
                Lips(game);
                return;
            }
            step(T("Copying the mod...", "Copiando el mod..."));
            try
            {
                foreach (var f in Files(game))
                {
                    var file = Path.Combine(dir, f.Key.Replace('/', '\\'));
                    if (Same(file, f.Value)) continue;
                    Directory.CreateDirectory(Path.GetDirectoryName(file));
                    File.Delete(file);   // a new file: the old one may be a link shared with Vortex's own folder
                    File.WriteAllBytes(file, f.Value);
                }
            }
            catch (UnauthorizedAccessException)
            {
                throw new Problem(T("Windows does not let me write in {0}. Close the game and any file manager open there; if the game is in Program Files, run this launcher once as administrator.",
                    "Windows no me deja escribir en {0}. Cierra el juego y las carpetas abiertas ahí; si el juego está en Archivos de programa, abre este launcher una vez como administrador.", dir));
            }
            step(T("Making the lip movement from your game...", "Creando el movimiento de labios con tu juego..."));
            Lips(game);
            // an antivirus may take a file away without a word: look again a moment later
            System.Threading.Thread.Sleep(1500);
            var bad = Status(game).Bad;
            if (bad.Count > 0)
                throw new Problem(T("These files disappeared or changed after copying them: {0}. An antivirus may have removed them: check its history and allow the folder {1}.",
                    "Estos archivos desaparecieron o cambiaron después de copiarlos: {0}. Puede que un antivirus los haya quitado: revisa su historial y permite la carpeta {1}.", string.Join(", ", bad.Take(5)), dir));
        }

        // The same as lips\make_lips.ps1: copies the lip files of a few lines of the player's own game and joins them to silence.
        public static void Lips(string game)
        {
            var dir = Folder(game); var lips = Path.Combine(dir, "lips");
            var lines = new Dictionary<int, string>();
            foreach (Match m in Regex.Matches(Paths.ReadText(Path.Combine(lips, "lines.txt")), @"^\s*(\d+)\s*=\s*(\d+)/(\d+)", RegexOptions.Multiline))
                lines[int.Parse(m.Groups[1].Value)] = "voice-l044/" + m.Groups[2].Value + "/lipsync/" + m.Groups[3].Value + ".xpm";
            var data = lines.Values.Distinct().ToDictionary(p => p, p => (byte[])null);
            foreach (var cat in Directory.GetFiles(game, "*.cat").Where(f => Regex.IsMatch(Path.GetFileName(f), @"^\d\d\.cat$")).OrderByDescending(f => f, StringComparer.OrdinalIgnoreCase))
            {
                if (data.Values.All(v => v != null)) break;
                var places = new Dictionary<string, long[]>(); long offset = 0;
                foreach (var line in File.ReadLines(cat))
                {
                    var p = line.Split(' '); int n = p.Length;
                    if (n < 4 || !long.TryParse(p[n - 3], out var size)) continue;
                    if (n == 4 && data.TryGetValue(p[0], out var have) && have == null) places[p[0]] = new[] { offset, size };
                    offset += size;
                }
                if (places.Count == 0) continue;
                using (var dat = File.OpenRead(Path.ChangeExtension(cat, ".dat")))
                    foreach (var p in places)
                    {
                        dat.Position = p.Value[0];
                        data[p.Key] = new BinaryReader(dat).ReadBytes((int)p.Value[1]);
                        if (data[p.Key].Length != p.Value[1]) throw new Problem(T("{0} is cut short: verify the game's files.", "{0} está incompleto: verifica los archivos del juego.", Path.GetFileName(cat)));
                    }
            }
            if (lines.Count == 0 || data.Values.Any(v => v == null)) throw new Problem(T("This version of the game does not have the lines the lip movement comes from. The mod works all the same.",
                "Esta versión del juego no tiene las frases de donde sale el movimiento de labios. El mod funciona igual."));
            var files = new SortedDictionary<string, byte[]>(StringComparer.Ordinal);
            foreach (var l in lines)
            {
                var ogg = File.ReadAllBytes(Path.Combine(lips, "silence", l.Key + ".ogg"));
                foreach (var slot in new[] { 1, 2, 3 }) foreach (var voice in new[] { "voice-l044", "voice-l049" })
                {
                    files[voice + "/90104/comm/" + l.Key + slot + ".ogg"] = ogg;
                    files[voice + "/90104/lipsync/" + l.Key + slot + ".xpm"] = data[l.Value];
                }
            }
            var index = new StringBuilder(); var dst = Path.Combine(dir, "subst_01.dat");
            using (var md5 = MD5.Create()) using (var o = File.Create(dst))
                foreach (var f in files)
                {
                    o.Write(f.Value, 0, f.Value.Length);
                    index.Append(f.Key + " " + f.Value.Length + " 1767225600 " + BitConverter.ToString(md5.ComputeHash(f.Value)).Replace("-", "").ToLowerInvariant() + "\n");
                }
            Directory.CreateDirectory(Path.Combine(dir, "libraries"));
            File.Copy(Path.Combine(lips, "sound_library.xml"), Path.Combine(dir, @"libraries\sound_library.xml"), true);
            File.WriteAllText(Path.Combine(dir, "subst_01.cat"), index.ToString(), new UTF8Encoding(false));
        }

        // only the files this program knows about, so nothing of the player's goes with them
        public static void Remove(string game)
        {
            if (Game.Running) throw new Problem(T("Close X4 first.", "Cierra X4 primero."));
            var dir = Folder(game); bool vortex = Status(game).Vortex;
            foreach (var f in Files(game).Select(f => f.Key).Where(f => !vortex).Concat(new[] { "subst_01.cat", "subst_01.dat", "libraries/sound_library.xml" }))
            {
                var file = Path.Combine(dir, f.Replace('/', '\\'));
                if (File.Exists(file)) File.Delete(file);
            }
            if (!Directory.Exists(dir)) return;
            foreach (var d in Directory.GetDirectories(dir, "*", SearchOption.AllDirectories).OrderByDescending(d => d.Length).Concat(new[] { dir }))
                if (Path.GetFileName(d) == "__pycache__") Directory.Delete(d, true); else if (!Directory.EnumerateFileSystemEntries(d).Any()) Directory.Delete(d);
        }
    }
}
