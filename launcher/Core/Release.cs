using System;
using System.IO;
using System.Reflection;
using System.Security.Cryptography;
using System.Threading;
using System.Threading.Tasks;
using static OpenComms.Lang;

namespace OpenComms
{
    // New versions come from the project's GitHub releases. Each one has an update.json with its number, size and SHA-256.
    // The new program takes this one's place only if it is exactly that file; the mod travels inside it.
    class Release
    {
        public const string Repo = "https://github.com/CarlosNahuelcoy/x4-open-comms";
        public static string Page => Repo + "/releases/latest";
        public string Version, Mod, Sha; public long Size;

        static string Base
        {
            get
            {
#if TESTUPDATE
                return Environment.GetEnvironmentVariable("OPENCOMMS_TEST_UPDATE") + "/";
#else
                return Repo + "/releases/latest/download/";
#endif
            }
        }
        public static string Exe => Assembly.GetEntryAssembly().Location;
        static string Old => Path.ChangeExtension(Exe, ".old");
        static string New => Exe + ".new";

        // null: nothing newer, or no way to know (offline, no releases yet). It is never a reason to bother anyone.
        public static async Task<Release> Check()
        {
            try
            {
                using (var http = Net.Client(15))
                {
                    var d = Json.Read(await http.GetStringAsync(Base + "update.json").ConfigureAwait(false));
                    var u = new Release { Version = d.Str("launcher"), Mod = d.Str("mod"), Sha = d.Str("sha256").ToLowerInvariant(), Size = (long)d.Num(0, "size") };
                    return System.Version.TryParse(u.Version, out var v) && v > System.Version.Parse(Program.Version) && u.Sha.Length == 64 && u.Size > 0 ? u : null;
                }
            }
            catch (Exception) { return null; }
        }

        public async Task Install(Action<Step> step, CancellationToken stop)
        {
            var text = T("Downloading version {0}...", "Descargando la versión {0}...", Version);
            step(new Step(text, 0));
            try
            {
                using (var http = Net.Client(600))
                using (var r = await http.GetAsync(Base + "OpenCommsLauncher.exe", System.Net.Http.HttpCompletionOption.ResponseHeadersRead, stop).ConfigureAwait(false))
                {
                    r.EnsureSuccessStatusCode();
                    using (var from = await r.Content.ReadAsStreamAsync().ConfigureAwait(false)) using (var to = File.Create(New))
                    {
                        var b = new byte[81920]; int n; long done = 0;
                        while ((n = await from.ReadAsync(b, 0, b.Length, stop).ConfigureAwait(false)) > 0)
                        {
                            to.Write(b, 0, n); done += n;
                            if (done > Size) break;
                            step(new Step(text, (double)done / Size));
                        }
                    }
                }
            }
            catch (UnauthorizedAccessException) { throw new Problem(T("This folder cannot be written. Download the new version and put it in place of this one.", "No se puede escribir en esta carpeta. Descarga la versión nueva y ponla en lugar de esta.")); }
            catch (Exception e) when (!stop.IsCancellationRequested && !(e is Problem)) { throw new Problem(T("It could not be downloaded ({0}). This version keeps working.", "No se pudo descargar ({0}). Esta versión sigue funcionando.", Net.Why(e))); }
            using (var h = SHA256.Create())
                if (new FileInfo(New).Length != Size || BitConverter.ToString(h.ComputeHash(File.ReadAllBytes(New))).Replace("-", "").ToLowerInvariant() != Sha)
                {
                    File.Delete(New);
                    throw new Problem(T("The download is not the published file, so it was thrown away. This version keeps working.", "Lo descargado no es el archivo publicado, así que lo descarté. Esta versión sigue funcionando."));
                }
            // Windows lets a running program be renamed, though not deleted
            if (File.Exists(Old)) File.Delete(Old);
            File.Move(Exe, Old);
            try { File.Move(New, Exe); } catch (Exception) { File.Move(Old, Exe); throw; }
        }

        // what the last update left, once that program has closed
        public static void Clean()
        {
            for (int i = 0; i < 20; i++)
                try { File.Delete(Old); File.Delete(New); return; } catch (Exception) { Thread.Sleep(300); }
        }
    }
}
