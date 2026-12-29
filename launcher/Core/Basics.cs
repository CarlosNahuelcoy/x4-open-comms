using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Text;
using System.Web.Script.Serialization;

namespace OpenComms
{
    // Every text is written in English and Spanish where it is used.
    static class Lang
    {
        public static bool Spanish;   // English unless the player chose Spanish
        public static string T(string en, string es, params object[] args)
        {
            var s = Spanish ? es : en;
            return args.Length == 0 ? s : string.Format(s, args);
        }
    }

    class Problem : Exception { public Problem(string text) : base(text) { } }

    static class Json
    {
        static JavaScriptSerializer Serializer => new JavaScriptSerializer { MaxJsonLength = 64 << 20 };
        public static string Write(object o) => Serializer.Serialize(o);
        public static Dictionary<string, object> Read(string s)
        {
            try { return Serializer.DeserializeObject(s) as Dictionary<string, object> ?? new Dictionary<string, object>(); }
            catch (Exception) { return new Dictionary<string, object>(); }
        }
        public static object Get(this Dictionary<string, object> d, params string[] names)
        {
            foreach (var n in names) if (d != null && d.TryGetValue(n, out var v) && v != null) return v;
            return null;
        }
        public static string Str(this Dictionary<string, object> d, params string[] names) => Convert.ToString(d.Get(names), CultureInfo.InvariantCulture) ?? "";
        public static double Num(this Dictionary<string, object> d, double otherwise, params string[] names)
            => double.TryParse(d.Str(names), NumberStyles.Float, CultureInfo.InvariantCulture, out var n) ? n : otherwise;
    }

    static class Paths
    {
        // read from the environment and not from Windows' API, like the mod's DLL and Python do: all three must agree
        public static string Local => Environment.GetEnvironmentVariable("LOCALAPPDATA") ?? Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        // the mod's data folder keeps its first name, so that nobody loses their conversations
        public static string Data => Path.Combine(Local, "BettyAI");
        public static string InData(string name) => Path.Combine(Data, name);

        public static string ReadText(string file)
        {
            try { using (var f = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) using (var r = new StreamReader(f, Encoding.UTF8)) return r.ReadToEnd(); }
            catch (Exception) { return ""; }
        }

        // to change a file: only a missing one counts as empty, or a moment's lock would wipe the rest of it
        public static string ReadToChange(string file)
        {
            for (int i = 0; ; i++)
                try { using (var f = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) using (var r = new StreamReader(f, Encoding.UTF8)) return r.ReadToEnd(); }
                catch (FileNotFoundException) { return ""; }
                catch (DirectoryNotFoundException) { return ""; }
                catch (IOException) when (i < 20) { System.Threading.Thread.Sleep(50); }
        }

        // "name = value" files, the ones the mod uses (settings.txt, engines.txt)
        public static Dictionary<string, string> ReadPairs(string file) => Pairs(ReadText(file));
        public static Dictionary<string, string> Pairs(string text)
        {
            var d = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            foreach (var l in text.Split('\n'))
            {
                var line = l.Trim(); int i = line.IndexOf('=');
                if (i > 0 && line[0] != '#') d[line.Substring(0, i).Trim()] = line.Substring(i + 1).Trim();
            }
            return d;
        }

        // changes one value and leaves the rest of the file as it is
        public static void SetPair(string file, string name, string value)
        {
            var lines = ReadToChange(file).Replace("\r", "").Split('\n').Where(l => l.Length > 0).ToList();
            int at = lines.FindIndex(l => l.TrimStart().StartsWith(name) && l.TrimStart().Substring(name.Length).TrimStart().StartsWith("="));
            if (at >= 0) lines[at] = name + " = " + value; else lines.Add(name + " = " + value);
            WriteText(file, string.Join("\n", lines) + "\n");
        }

        // the game may be reading the file at this very moment; written apart first, so that it is never left half done
        public static void WriteText(string file, string text)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(file));
            var part = file + ".new";
            for (int i = 0; ; i++)
                try
                {
                    File.WriteAllText(part, text, new UTF8Encoding(false));
                    if (File.Exists(file)) File.Replace(part, file, null); else File.Move(part, file);
                    return;
                }
                catch (IOException) when (i < 20) { System.Threading.Thread.Sleep(50); }
        }

        public static long Size(string folder)
        {
            long n = 0;
            try { foreach (var f in new DirectoryInfo(folder).EnumerateFiles("*", SearchOption.AllDirectories)) try { n += f.Length; } catch (IOException) { } }
            catch (Exception) { }
            return n;
        }

        public static double FreeGb(string folder)
        {
            try { return new DriveInfo(Path.GetPathRoot(Path.GetFullPath(folder))).AvailableFreeSpace / 1073741824.0; } catch (Exception) { return 9999; }
        }
    }

    static class Net
    {
        static Net()
        {
            System.Net.ServicePointManager.SecurityProtocol |= System.Net.SecurityProtocolType.Tls12;
            System.Net.ServicePointManager.DefaultConnectionLimit = 8;
        }
        public static HttpClient Client(double seconds)
        {
            var c = new HttpClient { Timeout = TimeSpan.FromSeconds(seconds) };
            c.DefaultRequestHeaders.TryAddWithoutValidation("User-Agent", "OpenCommsLauncher");
            return c;
        }
        public static string Why(Exception e)
        {
            while (e.InnerException != null) e = e.InnerException;
            return e is System.Threading.Tasks.TaskCanceledException ? Lang.T("no answer in time", "no respondió a tiempo") : e.Message;
        }
    }
}
