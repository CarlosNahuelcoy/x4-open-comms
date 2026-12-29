using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using static OpenComms.Lang;

namespace OpenComms
{
    class Step { public string Text; public double Part = -1; public Step(string t, double p = -1) { Text = t; Part = p; } }

    class Gpu
    {
        public string Name = ""; public int Mb;
        public static Gpu Find()
        {
            try
            {
                var psi = new ProcessStartInfo("nvidia-smi", "--query-gpu=name,memory.total --format=csv,noheader,nounits") { UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true };
                using (var p = Process.Start(psi))
                {
                    var parts = p.StandardOutput.ReadToEnd().Split('\n')[0].Split(',');
                    if (parts.Length == 2 && int.TryParse(parts[1].Trim(), out var mb)) return new Gpu { Name = parts[0].Trim(), Mb = mb };
                }
            }
            catch (Exception) { }
            return new Gpu();
        }
    }

    // The programs that clone the game's voices: Pocket TTS (processor) and OmniVoice (NVIDIA card). One that is already on
    // this computer is used as it is. Otherwise it is installed in a folder of its own, with its own Python: nothing is added
    // to Windows, to the PATH or to the registry.
    static class Engines
    {
        public static readonly string[] All = { "pocket", "omnivoice" };
        public static string Title(string e) => e == "pocket" ? "Pocket TTS" : "OmniVoice";
        static string Package(string e) => e == "pocket" ? "pocket_tts" : "omnivoice";
        static string ListFile => Paths.InData("engines.txt");
        public static double DownloadGb(string e) => e == "pocket" ? 0.9 : 6.5;
        public static double DiskGb(string e) => e == "pocket" ? 3 : 14;

        // ---- looking for one that is already installed: the same places as the mod, folder names only
        static string Home(string python)
        {
            var h = Path.GetDirectoryName(python);
            return string.Equals(Path.GetFileName(h), "Scripts", StringComparison.OrdinalIgnoreCase) ? Path.GetDirectoryName(h) : h;
        }
        public static bool Has(string python, string engine)
        {
            try { return !string.IsNullOrEmpty(python) && python.EndsWith(".exe") && File.Exists(python) && File.Exists(Path.Combine(Home(python), @"Lib\site-packages", Package(engine), "__init__.py")); }
            catch (Exception) { return false; }
        }
        static string Inside(string dir, string engine)
            => new[] { @"venv\Scripts", @".venv\Scripts", @"env\Scripts", "Scripts", "python", "" }.Select(s => Path.Combine(dir, s, "python.exe")).FirstOrDefault(p => Has(p, engine));
        static string[] Folders(string dir) { try { return Directory.GetDirectories(dir); } catch (Exception) { return new string[0]; } }

        public static string Find(string engine)
        {
            var mine = Settings.Get(engine == "omnivoice" ? "omnivoice_python" : "python").Trim('"').Replace('/', '\\');   // what the player wrote wins, like in the game
            if (Has(mine, engine)) return mine;
            if (Paths.ReadPairs(ListFile).TryGetValue(engine, out var saved) && Has(saved.Replace('/', '\\'), engine)) return saved.Replace('/', '\\');
            var user = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            var places = new List<string> { Paths.InData("pocket"), Paths.InData("omnivoice"), Path.Combine(Paths.Local, @"Programs\Python"), user, Paths.Local, Path.Combine(user, "Documents"),
                Path.Combine(user, "Desktop"), Path.Combine(user, "Downloads"), Path.Combine(user, @"miniconda3\envs"), Path.Combine(user, @"anaconda3\envs") };
            places.AddRange(DriveInfo.GetDrives().Where(d => d.DriveType == DriveType.Fixed && d.IsReady).Select(d => d.Name));
            foreach (var p in (Environment.GetEnvironmentVariable("PATH") ?? "").Split(';').Where(p => p.Trim().Length > 0 && p.IndexOfAny(Path.GetInvalidPathChars()) < 0))
                if (Has(Path.Combine(p.Trim(), "python.exe"), engine)) return Path.Combine(p.Trim(), "python.exe");
            foreach (var place in places)
            {
                var r = Inside(place, engine); if (r != null) return r;
                foreach (var f in Folders(place))
                {
                    r = Inside(f, engine); if (r != null) return r;
                    if (!Regex.IsMatch(Path.GetFileName(f), "tts|omni|pocket|voice", RegexOptions.IgnoreCase)) continue;
                    foreach (var g in Folders(f)) { r = Inside(g, engine); if (r != null) return r; }
                }
            }
            return null;
        }
        public static void Remember(string engine, string python) => Paths.SetPair(ListFile, engine, python.Replace('\\', '/'));

        // an install of this launcher (or of install.bat), and not one the player already had
        static string Own(string python)
        {
            var dir = python == null ? null : Path.GetDirectoryName(Path.GetDirectoryName(python));
            return dir != null && (File.Exists(Path.Combine(dir, "open_comms.txt")) || dir.StartsWith(Paths.Data + "\\", StringComparison.OrdinalIgnoreCase)) ? dir : null;
        }
        public static bool Unfinished(string python) { var o = Own(python); return o != null && File.Exists(Path.Combine(o, "installing.txt")); }

        // ---- can it be installed here?
        public static string FolderIn(string picked, string engine) => Path.Combine(string.IsNullOrEmpty(picked) ? Paths.Data : Path.Combine(picked, "OpenCommsVoice"), engine);
        public static string Obstacle(string folder, string engine, Gpu gpu)
        {
            if (folder.Length > 90) return T("That folder's path is too long for PyTorch ({0} letters). Choose a shorter one, like D:\\", "La ruta de esa carpeta es demasiado larga para PyTorch ({0} letras). Elige una más corta, como D:\\", folder.Length);
            var free = Paths.FreeGb(folder);
            if (free < DiskGb(engine)) return T("It needs {0} GB free on that drive and there are {1:0.#}. Choose another folder.", "Necesita {0} GB libres en ese disco y quedan {1:0.#}. Elige otra carpeta.", DiskGb(engine), free);
            if (engine == "omnivoice" && gpu.Name == "") return T("OmniVoice needs an NVIDIA graphics card, and this PC has none. Pocket TTS works on any PC.", "OmniVoice necesita una tarjeta NVIDIA y esta PC no tiene. Pocket TTS funciona en cualquier PC.");
            if (engine == "omnivoice" && gpu.Mb < 5900) return T("OmniVoice needs at least 6 GB of video memory and this card has {0:0.#}. Use Pocket TTS.", "OmniVoice necesita al menos 6 GB de memoria de video y esta tarjeta tiene {0:0.#}. Usa Pocket TTS.", gpu.Mb / 1024.0);
            return null;
        }
        // Windows 11's Smart App Control blocks libraries that are not signed, PyTorch's among them, and has no exceptions
        public static bool SmartAppControl()
        {
            try { using (var k = Microsoft.Win32.Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Control\CI\Policy")) return Convert.ToInt32(k?.GetValue("VerifiedAndReputablePolicyState") ?? 0) == 1; }
            catch (Exception) { return false; }
        }

        // ---- installing
        const string PythonUrl = "https://www.python.org/ftp/python/3.11.9/python-3.11.9-embed-amd64.zip", PythonSha = "009d6bf7e3b2ddca3d784fa09f90fe54336d5b60f0e0f305c37f400bf83cfd3b";
        const string PipUrl = "https://files.pythonhosted.org/packages/3f/06/3e4420302363fbb71be3c7f35ce042f54bfca330e3e66b3a2e3c4cca579f/pip-26.2.2-py3-none-any.whl", PipSha = "fd7f4dfa8190e014013b9f08f3e973f4e4c26ffd179a204895533a7254813a70";
        static readonly string[] Hosts = { "https://www.python.org/", "https://pypi.org/simple/pip/", "https://files.pythonhosted.org/", "https://download.pytorch.org/whl/", "https://huggingface.co/" };

        // each server on its own, so that a failure has a name before gigabytes are downloaded
        public static async Task<List<string>> Unreachable()
        {
            using (var http = Net.Client(15))
            {
                var tests = Hosts.Select(async h =>
                {
                    for (int i = 0; i < 2; i++)
                        try { using (await http.SendAsync(new HttpRequestMessage(HttpMethod.Get, h), HttpCompletionOption.ResponseHeadersRead).ConfigureAwait(false)) return null; }   // any answer will do
                        catch (Exception) { }
                    return new Uri(h).Host;
                });
                return (await Task.WhenAll(tests).ConfigureAwait(false)).Where(h => h != null).ToList();
            }
        }

        static async Task Fetch(string url, string file, string sha, CancellationToken stop)
        {
            for (int attempt = 1; ; attempt++)
                try
                {
                    using (var http = Net.Client(300)) using (var r = await http.GetAsync(url, stop).ConfigureAwait(false))
                    {
                        r.EnsureSuccessStatusCode();
                        var data = await r.Content.ReadAsByteArrayAsync().ConfigureAwait(false);
                        using (var h = SHA256.Create())
                            if (BitConverter.ToString(h.ComputeHash(data)).Replace("-", "").ToLowerInvariant() != sha) throw new Problem(T("The download from {0} is not the expected file.", "La descarga de {0} no es el archivo esperado.", new Uri(url).Host));
                        File.WriteAllBytes(file, data);
                        return;
                    }
                }
                catch (Exception e) when (!stop.IsCancellationRequested)
                {
                    if (attempt == 3) throw e is Problem ? e : new Problem(T("This PC cannot reach {0} ({1}).", "Esta PC no llega a {0} ({1}).", new Uri(url).Host, Net.Why(e)));
                    await Task.Delay(3000, stop).ConfigureAwait(false);
                }
        }

        static void Unzip(string zip, string to)
        {
            using (var z = ZipFile.OpenRead(zip))
                foreach (var e in z.Entries.Where(e => e.Name != ""))
                {
                    var file = Path.Combine(to, e.FullName.Replace('/', '\\'));
                    Directory.CreateDirectory(Path.GetDirectoryName(file));
                    e.ExtractToFile(file, true);
                }
        }

        public static ProcessStartInfo Python(string python, string arguments)
        {
            var i = new ProcessStartInfo(python, arguments) { UseShellExecute = false, CreateNoWindow = true, RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true,
                StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8, WorkingDirectory = Path.GetDirectoryName(python) };
            // UTF-8 for everything: with a Windows user name in Cyrillic or Greek the paths arrived garbled
            i.EnvironmentVariables["PYTHONUTF8"] = "1"; i.EnvironmentVariables["PYTHONIOENCODING"] = "utf-8"; i.EnvironmentVariables["PYTHONNOUSERSITE"] = "1";
            i.EnvironmentVariables["HF_HUB_DISABLE_XET"] = "1"; i.EnvironmentVariables["USE_HUB_KERNELS"] = "NO";
            // HF_HOME is left to tts_engine.py: what is tried here has to run exactly as it does in the game
            return i;
        }
        // the models of our own installs live next to their Python, on the drive the player chose
        static string Models(string python) => Path.Combine(Path.GetDirectoryName(Path.GetDirectoryName(python)), "models");
        public static string ModelFolder(string python)
        {
            var m = Models(python); var set = Environment.GetEnvironmentVariable("HF_HOME");
            return !string.IsNullOrEmpty(set) ? set : Directory.Exists(Path.Combine(m, "hub")) ? m : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), @".cache\huggingface");
        }

        static async Task Pip(string python, string what, string arguments, Action<Step> step, CancellationToken stop, bool old = false)
        {
            step(new Step(what));
            var tail = new Queue<string>();
            var current = "";
            var psi = Python(python, "-m pip install --disable-pip-version-check --no-warn-script-location --no-input --timeout 30 --retries 10 " + (old ? "--progress-bar off " : "--resume-retries 10 --progress-bar raw ") + arguments);
            using (var p = Process.Start(psi)) using (stop.Register(() => { try { p.Kill(); } catch (Exception) { } }))
            {
                p.StandardInput.Close();
                var moved = DateTime.UtcNow;
                void Read(string l)
                {
                    if (l == null) return;
                    moved = DateTime.UtcNow;
                    var m = Regex.Match(l, @"^Progress (\d+) of (\d+)");
                    if (m.Success)
                    {
                        double a = double.Parse(m.Groups[1].Value), b = double.Parse(m.Groups[2].Value);
                        if (b > 5e6) step(new Step(what + "  " + current + string.Format("  {0:0}/{1:0} MB", a / 1048576, b / 1048576), a / b));
                        return;
                    }
                    m = Regex.Match(l, @"^\s*(?:Downloading|Collecting) (?:\S*/)?([A-Za-z0-9_.]+)");
                    if (m.Success) { current = m.Groups[1].Value; step(new Step(what + "  " + current)); }
                    else if (l.StartsWith("Installing collected")) step(new Step(what + "  " + T("unpacking (a few minutes)", "desempaquetando (unos minutos)")));
                    lock (tail) { tail.Enqueue(l); while (tail.Count > 12) tail.Dequeue(); }
                }
                p.OutputDataReceived += (s, e) => Read(e.Data); p.ErrorDataReceived += (s, e) => Read(e.Data);
                p.BeginOutputReadLine(); p.BeginErrorReadLine();
                while (!p.WaitForExit(500))
                {
                    if ((DateTime.UtcNow - moved).TotalMinutes > 15) { p.Kill(); throw new Problem(T("Nothing has moved for 15 minutes. Try again: it goes on from where it was.", "Nada se mueve desde hace 15 minutos. Inténtalo de nuevo: sigue desde donde iba.")); }
                    await Task.Delay(100).ConfigureAwait(false);
                }
                p.WaitForExit();
                stop.ThrowIfCancellationRequested();
                if (p.ExitCode != 0) lock (tail) throw new Problem(Explain(string.Join(" ", tail.Where(l => l.Contains("ERROR") || l.Contains("Error")).DefaultIfEmpty(tail.Count > 0 ? tail.Last() : "exit code " + p.ExitCode))));
            }
        }

        // the errors players of another mod ran into, in words one can act on
        public static string Explain(string error)
        {
            var e = error.ToLowerInvariant(); string help = "";
            if (e.Contains("no space") || e.Contains("errno 28") || e.Contains("not enough space")) help = T("The disk is full: choose another folder.", "El disco está lleno: elige otra carpeta.");
            else if (e.Contains("4551") || e.Contains("application control")) help = T("Windows (Smart App Control) blocks PyTorch. Use online voices instead.", "Windows (Control inteligente de aplicaciones) bloquea PyTorch. Usa voces en línea.");
            else if (e.Contains("dll load failed") || e.Contains("winerror 126")) help = T("Install Microsoft's Visual C++ runtime (vc_redist.x64) and try again.", "Instala Visual C++ Redistributable de Microsoft (vc_redist.x64) e inténtalo de nuevo.");
            else if (e.Contains("access is denied") || e.Contains("acceso denegado") || e.Contains("winerror 5") || e.Contains("permission")) help = T("An antivirus may be blocking it: allow the voice's folder and try again.", "Puede que un antivirus lo bloquee: permite la carpeta de la voz e inténtalo de nuevo.");
            else if (e.Contains("out of memory")) help = T("The graphics card is full: close the game and other programs, or use Pocket TTS.", "La tarjeta de video está llena: cierra el juego y otros programas, o usa Pocket TTS.");
            else if (Regex.IsMatch(e, "connection|timed out|resolve|unreachable|proxy|ssl|cas client|reconstruction")) help = T("The connection failed: check a VPN, proxy, firewall or antivirus, and try again. It goes on from where it was.", "Falló la conexión: revisa si hay una VPN, proxy, firewall o antivirus e inténtalo de nuevo. Sigue desde donde iba.");
            return (help + " " + (error.Length > 300 ? error.Substring(0, 300) + "..." : error)).Trim();
        }

        public static async Task<string> Install(string engine, string picked, Action<Step> step, CancellationToken stop)
        {
            var dir = FolderIn(picked, engine);
            var obstacle = Obstacle(dir, engine, engine == "omnivoice" ? Gpu.Find() : new Gpu());
            if (obstacle != null) throw new Problem(obstacle);
            step(new Step(T("Checking the servers it downloads from...", "Comprobando los servidores de descarga...")));
            var bad = await Unreachable().ConfigureAwait(false);
            if (bad.Count > 0) throw new Problem(T("This PC cannot reach: {0}. Check a VPN, proxy, firewall or antivirus that may be blocking it.", "Esta PC no llega a: {0}. Revisa si una VPN, proxy, firewall o antivirus lo bloquea.", string.Join(", ", bad)));
            string py = Path.Combine(dir, "python"), exe = Path.Combine(py, "python.exe"), flag = Path.Combine(dir, "installing.txt");
            Directory.CreateDirectory(Path.Combine(dir, @"models\hub"));
            File.WriteAllText(Path.Combine(dir, "open_comms.txt"), "Voice engine installed by the Open Comms launcher. It can be deleted.\r\n");
            File.WriteAllText(flag, "");
            if (!File.Exists(exe) || !File.Exists(Path.Combine(py, "python311.zip")))
            {
                step(new Step("Python 3.11 (python.org, 11 MB)"));
                var zip = Path.Combine(dir, "python.zip");
                await Fetch(PythonUrl, zip, PythonSha, stop).ConfigureAwait(false);
                Unzip(zip, py); File.Delete(zip);
            }
            // this kind of Python ignores installed packages until "import site" is on
            var pth = Directory.GetFiles(py, "python*._pth").First();
            File.WriteAllText(pth, Regex.Replace(File.ReadAllText(pth), @"(?m)^#\s*import site", "import site"));
            if (!File.Exists(Path.Combine(py, @"Lib\site-packages\pip\__init__.py")))
            {
                var zip = Path.Combine(dir, "pip.zip");
                await Fetch(PipUrl, zip, PipSha, stop).ConfigureAwait(false);
                Unzip(zip, Path.Combine(py, @"Lib\site-packages")); File.Delete(zip);
            }
            var list = Path.Combine(dir, engine + ".txt");
            File.WriteAllBytes(list, Mod.Payload()["installer/" + engine + ".txt"]);
            await Pip(exe, "PyTorch", engine == "pocket" ? "torch==2.15.0 --index-url https://download.pytorch.org/whl/cpu" : "torch==2.8.0 torchaudio==2.8.0 --index-url https://download.pytorch.org/whl/cu128", step, stop).ConfigureAwait(false);
            await Pip(exe, Title(engine), "-r \"" + list + "\"", step, stop).ConfigureAwait(false);
            Runtime(py);
            Remember(engine, exe);
            return exe;
        }
        // the voice has spoken: the install is complete
        public static void Finished(string python) { var o = Own(python); if (o != null) File.Delete(Path.Combine(o, "installing.txt")); }

        // Windows without the Visual C++ runtime: PyTorch or numpy bring a copy, which goes next to python.exe
        static void Runtime(string py)
        {
            if (File.Exists(Path.Combine(Environment.SystemDirectory, "msvcp140.dll")) || File.Exists(Path.Combine(py, "msvcp140.dll"))) return;
            var site = Path.Combine(py, @"Lib\site-packages"); var libs = Path.Combine(site, "numpy.libs");
            var dll = new[] { Path.Combine(site, @"torch\lib\msvcp140.dll") }.Concat(Directory.Exists(libs) ? Directory.GetFiles(libs, "msvcp140*.dll") : new string[0]).FirstOrDefault(File.Exists);
            if (dll != null) File.Copy(dll, Path.Combine(py, "msvcp140.dll"));
        }

        // an engine that was already here may lack something to read the game's .ogg files: it goes to the mod's folder, not to theirs
        public static async Task AudioReader(string python, Action<Step> step, CancellationToken stop)
        {
            var site = Path.Combine(Home(python), @"Lib\site-packages"); var ours = Paths.InData("pylibs");
            if (Directory.Exists(Path.Combine(site, "av")) || File.Exists(Path.Combine(site, "soundfile.py")) || Directory.Exists(Path.Combine(ours, "av"))) return;
            // their pip may be years old: only what every one understands
            try { await Pip(python, "PyAV", "--no-deps --target \"" + ours + "\" av==18.1.1", step, stop, true).ConfigureAwait(false); }
            catch (Problem e)
            {
                throw new Problem(T("That Python has nothing to read the game's audio with, and it could not be added. Add the package \"av\" to it, or delete it and install the voice here. ", "Ese Python no tiene con qué leer el audio del juego y no se pudo agregar. Agrégale el paquete \"av\", o quítalo e instala la voz aquí. ") + e.Message);
            }
        }

        public static void Delete(string python)
        {
            if (Game.Running) throw new Problem(T("Close X4 first.", "Cierra X4 primero."));
            var o = Own(python);
            if (o == null) throw new Problem(T("This one was not installed by Open Comms: it is left alone.", "Este no lo instaló Open Comms: no lo toco."));
            Directory.Delete(o, true);
        }
        public static bool Ours(string python) => Own(python) != null;

        // Pocket's cloning model asks for a free Hugging Face account. The token goes from the text box to Hugging Face's own
        // program, which keeps it; this one neither saves nor shows it.
        public static async Task HuggingFace(string python, string token)
        {
            var psi = Python(python, "-I -c \"import sys; from huggingface_hub import login; login(token=sys.stdin.readline().strip())\"");
            using (var p = Process.Start(psi))
            {
                var o = p.StandardOutput.ReadToEndAsync(); var e = p.StandardError.ReadToEndAsync();
                p.StandardInput.WriteLine(token); p.StandardInput.Close();
                if (!await Task.Run(() => p.WaitForExit(60000)).ConfigureAwait(false)) { p.Kill(); throw new Problem(T("Hugging Face did not answer.", "Hugging Face no respondió.")); }
                await o.ConfigureAwait(false);
                if (p.ExitCode != 0) throw new Problem((await e.ConfigureAwait(false)).Contains("401") || token.Length < 10 ? T("Hugging Face does not accept that token.", "Hugging Face no acepta ese token.") : T("Hugging Face could not be reached, or it did not accept the token.", "No pude llegar a Hugging Face, o no aceptó el token."));
            }
        }
    }

    // The mod's own voz\tts_engine.py, started the way the game starts it: if it speaks here, it speaks there.
    sealed class Speaker : IDisposable
    {
        Process p; readonly Queue<string> errors = new Queue<string>(); readonly SemaphoreSlim one = new SemaphoreSlim(1);
        readonly HashSet<string> voices = new HashSet<string>();
        public string Engine, PythonExe; public bool Cloning; public double LoadSeconds;

        public string Errors { get { lock (errors) return string.Join("\n", errors); } }

        public async Task Start(string game, string engine, string python, Action<Step> step, CancellationToken stop)
        {
            Engine = engine; PythonExe = python;
            await Engines.AudioReader(python, step, stop).ConfigureAwait(false);
            var script = Path.Combine(Mod.Folder(game), @"voz\tts_engine.py");
            if (!File.Exists(script)) throw new Problem(T("Install the mod first.", "Instala primero el mod."));
            var psi = Engines.Python(python, "-I \"" + script + "\""); psi.WorkingDirectory = Path.GetDirectoryName(script);
            p = Process.Start(psi);
            p.ErrorDataReceived += (s, e) => { if (e.Data != null) lock (errors) { errors.Enqueue(e.Data); while (errors.Count > 40) errors.Dequeue(); } };
            p.BeginErrorReadLine();
            await Line(120, stop).ConfigureAwait(false);
            var clock = Stopwatch.StartNew();
            string lang = Settings.Get("voice_language"), quality = Settings.Get("pocket_quality");
            // the first time it downloads the model: watch its folder grow
            var folder = Engines.ModelFolder(python); long before = Paths.Size(folder), last = before; var moved = DateTime.UtcNow;
            var ask = Ask(new Dictionary<string, object> { ["op"] = "setup", ["engine"] = engine, ["language"] = lang, ["quality"] = quality, ["steps"] = int.TryParse(Settings.Get("pocket_steps"), out var n) ? n : 4, ["cache"] = Paths.InData("voces") }, 7200, stop);
            while (await Task.WhenAny(ask, Task.Delay(1500)).ConfigureAwait(false) != ask)
            {
                long now = Paths.Size(folder);
                if (now != last) { last = now; moved = DateTime.UtcNow; }
                var got = (now - before) / 1048576;
                if (got > 3 && (DateTime.UtcNow - moved).TotalMinutes > 10) { Dispose(); throw new Problem(T("The voice model's download stopped. Try again: it goes on from where it was.", "La descarga del modelo de voz se detuvo. Inténtalo de nuevo: sigue desde donde iba.")); }
                step(new Step(got > 3 ? T("Downloading the voice model: {0} MB", "Descargando el modelo de voz: {0} MB", got) : T("Loading {0}...", "Cargando {0}...", Engines.Title(engine))));
            }
            Cloning = Convert.ToBoolean((await ask.ConfigureAwait(false)).Get("cloning") ?? false);
            LoadSeconds = clock.Elapsed.TotalSeconds;
        }

        async Task<Dictionary<string, object>> Line(double seconds, CancellationToken stop)
        {
            var read = p.StandardOutput.ReadLineAsync();
            if (await Task.WhenAny(read, Task.Delay(TimeSpan.FromSeconds(seconds), stop)).ConfigureAwait(false) != read)
            {
                Dispose(); stop.ThrowIfCancellationRequested();
                throw new Problem(T("The voice did not answer in {0} seconds.", "La voz no respondió en {0} segundos.", seconds));
            }
            var l = await read.ConfigureAwait(false);
            if (l == null) { await Task.Delay(300).ConfigureAwait(false); var why = Errors.Split('\n').LastOrDefault(x => x.Trim().Length > 0) ?? ""; Dispose(); throw new Problem(T("The voice engine closed. ", "El motor de voz se cerró. ") + Engines.Explain(why)); }
            return Json.Read(l);
        }

        async Task<Dictionary<string, object>> Ask(Dictionary<string, object> op, double seconds, CancellationToken stop)
        {
            await one.WaitAsync(stop).ConfigureAwait(false);
            try
            {
                var b = Encoding.UTF8.GetBytes(Json.Write(op) + "\n");
                await p.StandardInput.BaseStream.WriteAsync(b, 0, b.Length).ConfigureAwait(false); await p.StandardInput.BaseStream.FlushAsync().ConfigureAwait(false);
                var r = await Line(seconds, stop).ConfigureAwait(false);
                if (!(r.Get("ok") is bool ok && ok)) throw new Problem(Engines.Explain(r.Str("error")));
                return r;
            }
            finally { one.Release(); }
        }

        // page 0 = Betty. Returns the .wav, how long it lasts and how long it took to make
        public async Task<Tuple<string, double, double>> Say(int page, bool female, string text, CancellationToken stop)
        {
            var id = page == 0 ? "betty" : "npc_" + page;
            if (voices.Add(id))
                try { await Ask(new Dictionary<string, object> { ["op"] = page == 0 ? "voice_betty" : "voice_page", ["id"] = id, ["page"] = page, ["female"] = female }, 240, stop).ConfigureAwait(false); }
                catch (Exception) { voices.Remove(id); throw; }
            var wav = Path.Combine(Path.GetTempPath(), "open_comms_" + id + ".wav"); var clock = Stopwatch.StartNew();
            var r = await Ask(new Dictionary<string, object> { ["op"] = "say", ["id"] = id, ["text"] = text, ["out"] = wav.Replace('\\', '/') }, 180, stop).ConfigureAwait(false);
            return Tuple.Create(wav, r.Num(0, "seconds"), clock.Elapsed.TotalSeconds);
        }

        public bool Alive { get { try { return p != null && !p.HasExited; } catch (Exception) { return false; } } }
        public void Dispose()
        {
            var x = p; p = null; if (x == null) return;
            try { x.StandardInput.Close(); if (!x.WaitForExit(1500)) x.Kill(); } catch (Exception) { }
        }
    }
}
