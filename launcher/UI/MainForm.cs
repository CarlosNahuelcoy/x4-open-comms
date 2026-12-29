using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Media;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using static OpenComms.Lang;

namespace OpenComms.UI
{
    class MainForm : Form
    {
        readonly Page page = new Page(); readonly Panel side = new Panel();
        readonly string shot; string tab, game; Checkup c;
        readonly Speaker[] speaker = new Speaker[1]; readonly SoundPlayer player = new SoundPlayer();
        // what is going on, by its place on the page, and how each thing ended
        readonly Dictionary<string, Step> busy = new Dictionary<string, Step>();
        readonly Dictionary<string, KeyValuePair<Mood, string>> result = new Dictionary<string, KeyValuePair<Mood, string>>();
        readonly Dictionary<string, Row> bars = new Dictionary<string, Row>();
        CancellationTokenSource stop = new CancellationTokenSource();
        readonly System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer { Interval = 60 };
        bool stale; int drawn;
        Release update; readonly Dictionary<string, List<OnlineVoice>> online = new Dictionary<string, List<OnlineVoice>>();
        readonly bool updated;
        string voiceFolder = "", line, ask, folderFile = Paths.InData("launcher.txt");

        public MainForm(string game, string tab, string shot, bool updated)
        {
            this.updated = updated;
            this.game = game ?? (Paths.ReadPairs(folderFile).TryGetValue("game", out var g) ? g : null); this.tab = tab; this.shot = shot;
            Task.Run(() => Release.Clean());
            using (var x = CreateGraphics()) Look.Scale = x.DpiX / 96;
            line = "Good to see you, Captain. All systems are ready."; ask = T("Betty, are we ready to leave?", "Betty, ¿estamos listos para salir?");
            Text = "Open Comms"; Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
            Font = Look.F(10); BackColor = Look.Back; ForeColor = Look.Text; StartPosition = FormStartPosition.CenterScreen;
            var area = Screen.FromPoint(Cursor.Position).WorkingArea;
            ClientSize = new Size(Math.Min(Look.S(1000), area.Width - 60), Math.Min(Look.S(720), area.Height - 80)); MinimumSize = new Size(Look.S(720), Look.S(480));
            side.Dock = DockStyle.Left; side.Width = Look.S(210); side.BackColor = Look.Side;
            Controls.Add(page); Controls.Add(side);
            page.Resize += (s, e) => page.Fit(); page.HandleCreated += (s, e) => Look.DarkBars(page); HandleCreated += (s, e) => Look.Dark(this);
            timer.Tick += (s, e) =>
            {
                if (stale && Environment.TickCount - drawn > 250) Draw();
                foreach (var b in bars.Where(b => busy.ContainsKey(b.Key) && busy[b.Key].Part < 0)) b.Value.Invalidate();
            };
            timer.Start();
            // back from the game or from a folder: look again
            Activated += (s, e) => { if (c != null && busy.Count == 0) Look_(); };
            Shown += async (s, e) =>
            {
                Draw(); await Refresh_();
                if (shot != null) { await Shoot(); return; }
                // this is the new version, just arrived: the mod it brings goes in, if it was here already
                if (updated && c.Mod != null && c.Mod.Installed && !c.Mod.Current && !c.Mod.Vortex && !c.Running) InstallMod();
                update = await Task.Run(() => Release.Check()); if (update != null && !IsDisposed) Draw();
            };
            FormClosing += (s, e) =>
            {
                if (busy.ContainsKey("pocket") || busy.ContainsKey("omnivoice"))
                    if (MessageBox.Show(T("The voice is still being installed. Close anyway? Next time it goes on from where it was.", "La voz todavía se está instalando. ¿Cerrar igual? La próxima vez sigue desde donde iba."), "Open Comms", MessageBoxButtons.YesNo) == DialogResult.No) { e.Cancel = true; return; }
                stop.Cancel(); Quiet();
            };
        }

        async void Look_() { try { await Refresh_(); } catch (Exception) { } }
        async Task Refresh_()
        {
            var before = c?.Text(""); var g = game;
            var now = await Task.Run(() => Checkup.Run(g, g == null ? null : new[] { g }));
            c = now; if (c.Game != null) game = c.Game;
            if (before != c.Text("")) Draw();
        }
        async Task Shoot()
        {
            await Task.Delay(700);
            using (var b = new Bitmap(Width, Height)) { DrawToBitmap(b, new Rectangle(Point.Empty, Size)); b.Save(shot); }
            Close();
        }
        void Quiet() { speaker[0]?.Dispose(); speaker[0] = null; }

        // runs something and shows how it goes in its own row
        async void Do(string place, string starting, Func<Action<Step>, CancellationToken, Task<KeyValuePair<Mood, string>>> work)
        {
            if (busy.ContainsKey(place)) return;
            result.Remove(place); busy[place] = new Step(starting); Draw();
            KeyValuePair<Mood, string> r; var token = stop.Token;
            try { r = await Task.Run(() => work(s => { if (!IsDisposed && IsHandleCreated) BeginInvoke((Action)(() => { if (busy.ContainsKey(place)) { busy[place] = s; stale = true; } })); }, token)); }
            catch (OperationCanceledException) { r = Ended(Mood.Warn, T("Stopped. It goes on from where it was the next time.", "Detenido. La próxima vez sigue desde donde iba.")); }
            catch (Problem e) { r = Ended(Mood.Bad, e.Message); }
            catch (Exception e) { r = Ended(Mood.Bad, Engines.Explain(e.Message)); }
            if (IsDisposed) return;
            busy.Remove(place); if (r.Value != null) result[place] = r;
            try { await Refresh_(); } catch (Exception) { }
            Draw();
        }
        static KeyValuePair<Mood, string> Ended(Mood m, string s) => new KeyValuePair<Mood, string>(m, s);
        void Cancel() { stop.Cancel(); stop = new CancellationTokenSource(); }

        // ------------------------------------------------------------------ drawing
        void Draw()
        {
            // do not take the text box away from someone who is writing
            if (ActiveControl is TextBox && page.Contains(ActiveControl) && busy.Count > 0 && stale) { drawn = Environment.TickCount; stale = false; return; }
            stale = false; drawn = Environment.TickCount;
            var at = page.AutoScrollPosition;
            SuspendLayout(); page.SuspendLayout();
            foreach (Control x in page.Controls.Cast<Control>().ToList()) x.Dispose();
            page.Controls.Clear(); bars.Clear(); DrawSide();
            if (update != null) UpdateRow();
            if (tab == "voice") VoicePage(); else if (tab == "settings") SettingsPage(); else if (tab == "help") HelpPage(); else StartPage();
            page.ResumeLayout(); ResumeLayout(); page.Fit();
            page.AutoScrollPosition = new Point(-at.X, -at.Y);
        }

        void DrawSide()
        {
            foreach (Control x in side.Controls.Cast<Control>().ToList()) x.Dispose();
            side.Controls.Clear();
            side.Controls.Add(new Label { Text = "Open Comms", Font = Look.F(16, true), ForeColor = Look.Text, Location = new Point(Look.S(20), Look.S(22)), AutoSize = true });
            side.Controls.Add(new Label { Text = T("Mod for X4: Foundations", "Mod para X4: Foundations"), Font = Look.F(9), ForeColor = Look.Soft, Location = new Point(Look.S(21), Look.S(54)), AutoSize = true });
            int y = Look.S(96);
            foreach (var t in new[] { new[] { "start", T("Get ready", "Preparar") }, new[] { "settings", T("Settings", "Ajustes") }, new[] { "voice", T("Voices", "Voces") }, new[] { "help", T("Help", "Ayuda") } })
            {
                var name = t[0]; bool on = tab == name;
                var b = new Btn(t[1], () => Go(name)) { Location = new Point(Look.S(12), y), Size = new Size(side.Width - Look.S(24), Look.S(38)), TextAlign = ContentAlignment.MiddleLeft, Padding = new Padding(Look.S(8), 0, 0, 0) };
                b.BackColor = on ? Look.Card : Look.Side; b.ForeColor = on ? Look.Accent : Look.Text; b.FlatAppearance.BorderColor = on ? Look.Edge : Look.Side;
                side.Controls.Add(b); y += Look.S(44);
            }
            var lang = new Btn(Spanish ? "English" : "Español", () => { Spanish = !Spanish; Paths.SetPair(folderFile, "language", Spanish ? "es" : "en"); result.Clear(); ask = T("Betty, are we ready to leave?", "Betty, ¿estamos listos para salir?"); Draw(); }) { Anchor = AnchorStyles.Left | AnchorStyles.Bottom };
            lang.Location = new Point(Look.S(12), side.Height - Look.S(82)); lang.BackColor = Look.Side; side.Controls.Add(lang);
            side.Controls.Add(new Label { Text = "Launcher " + Program.Version, Font = Look.F(8), ForeColor = Look.Soft, AutoSize = true, Anchor = AnchorStyles.Left | AnchorStyles.Bottom, Location = new Point(Look.S(14), side.Height - Look.S(42)) });
        }

        // a row that shows what is happening in its place, or how it ended, instead of its usual text
        void Add(string place, string title, string detail, Mood mood, params Control[] buttons)
        {
            if (busy.TryGetValue(place, out var s))
            {
                var stoppable = place == "pocket" || place == "omnivoice" || place == "player2" || place == "talk";
                bars[place] = new Row(title, s.Text, Mood.Busy, stoppable ? new Control[] { new Btn(T("Stop", "Detener"), Cancel) } : new Control[0]).Bar(s.Part);
                page.Controls.Add(bars[place]); return;
            }
            if (result.TryGetValue(place, out var r)) { detail = r.Value; mood = r.Key; }
            page.Controls.Add(new Row(title, detail, mood, buttons));
        }
        void Open(string what) { try { Process.Start(new ProcessStartInfo(what) { UseShellExecute = true }); } catch (Exception e) { MessageBox.Show(e.Message, "Open Comms"); } }

        void StartPage()
        {
            page.Controls.Add(new Heading(T("Get ready", "Preparar"), T("Go down the list. When everything has a check mark, start the game as always: you do not need this program to play.",
                "Sigue la lista de arriba abajo. Cuando todo tenga su marca, abre el juego como siempre: no necesitas este programa para jugar.")));
            if (c == null) { page.Controls.Add(new Row(T("Looking around...", "Revisando..."), T("Looking for the game and the voices on this PC.", "Busco el juego y las voces en esta PC."), Mood.Busy)); return; }

            var pick = new Btn(T("Choose the folder...", "Elegir la carpeta..."), PickGame);
            if (c.Game == null) { Add("game", T("1. X4 was not found", "1. No encontré X4"), T("Choose the folder that has X4.exe. If the game is open, I find it on my own.", "Elige la carpeta que tiene X4.exe. Si el juego está abierto, lo encuentro solo."), Mood.Bad, pick); return; }
            Control other = null;
            if (c.Games.Count > 1)
            {
                other = new Drop(c.Games.Select(g => new[] { g, g }).ToArray(), c.Game, Look.S(430), g => { game = g; Paths.SetPair(folderFile, "game", game); Quiet(); result.Clear(); Look_(); }) { AccessibleName = T("Copy of the game", "Copia del juego") };
            }
            bool old = c.GameVersion > 0 && c.GameVersion < Checkup.Needs;
            Add("game", T("1. The game", "1. El juego"), c.Game + "  -  " + T("version", "versión") + " " + (c.GameVersion / 100.0).ToString("0.00", System.Globalization.CultureInfo.InvariantCulture)
                + (old ? T(". The mod needs 9.00: update the game.", ". El mod necesita la 9.00: actualiza el juego.") : "") + (c.Games.Count > 1 ? T(". There are several copies: choose which one to prepare.", ". Hay varias copias: elige cuál preparar.") : ""), old ? Mood.Bad : Mood.Ok, other, pick);

            var m = c.Mod;
            bool theirs = m.Vortex && m.Bad.Count > 0;   // only Vortex can put this right
            var install = theirs ? null : new Btn(m.Vortex && m.Lips ? T("Make the lips again", "Crear los labios de nuevo") : m.Vortex ? T("Make the lip movement", "Crear el movimiento de labios") : !m.Installed ? T("Install", "Instalar") : m.Current && m.Lips ? T("Install again", "Reinstalar") : T("Update or repair", "Actualizar o reparar"), InstallMod, !(m.Current && m.Lips)) { Enabled = !c.Running };
            var d = !m.Installed ? T("Copies the mod to the game's extensions folder. It downloads nothing.", "Copia el mod en la carpeta de extensiones del juego. No descarga nada.")
                    + (m.VortexGame ? "\n" + T("You use Vortex with this game: install it here or there, not in both.", "Usas Vortex con este juego: instálalo aquí o allí, no en los dos.") : "")
                : theirs ? T("Vortex installed version {0} and {1} of its files are different from this launcher's {2}. Update or reinstall it in Vortex and press Deploy Mods.", "Vortex instaló la versión {0} y {1} de sus archivos son distintos de la {2} de este launcher. Actualízalo o reinstálalo en Vortex y pulsa Deploy Mods.", m.Version, m.Bad.Count, Mod.Version)
                : m.Newer && m.Lips ? T("Version {0}, newer than the one in this launcher ({1}).", "Versión {0}, más nueva que la de este launcher ({1}).", m.Version, Mod.Version)
                : !m.Current ? T("Version {0} installed; this launcher has {1}. {2} files are different or missing.", "Está instalada la versión {0}; este launcher tiene la {1}. {2} archivos son distintos o faltan.", m.Version, Mod.Version, m.Bad.Count)
                : !m.Lips ? T("The mod is there, but the lip movement has not been made yet.", "El mod está, pero falta crear el movimiento de los labios.") : T("Version {0}, with every file in its place.", "Versión {0}, con todos sus archivos.", m.Version);
            if (m.Vortex && !theirs) d += " " + T("Installed with Vortex.", "Instalado con Vortex.");
            if (m.Elsewhere.Count > 0) d += "\n" + T("There is another copy that may clash. Remove it: ", "Hay otra copia que puede chocar con esta. Quítala: ") + string.Join(", ", m.Elsewhere);
            if (c.Disabled) d += "\n" + T("It is switched off in the game: Extensions menu, Open Comms, enable.", "Está desactivado en el juego: menú Extensiones, Open Comms, activar.");
            if (c.Running) d += "\n" + T("X4 is open: close it to install.", "X4 está abierto: ciérralo para instalar.");
            Add("mod", "2. " + T("The mod", "El mod"), d, !m.Installed ? Mood.None : m.Current && m.Lips && m.Elsewhere.Count == 0 && !c.Disabled ? Mood.Ok : Mood.Warn, install);

            Add("ui", "3. " + T("Protected UI Mode off", "Protected UI Mode desactivado"), c.Protected == false ? T("The game lets the mod load.", "El juego deja cargar el mod.")
                : c.Protected == true ? T("It is on, so the game will not load the mod's DLL. In X4: Settings, Extensions, Protected UI Mode, off; then restart the game. Only you can decide this: it lets the extensions you install run their own programs.",
                    "Está activado y el juego no cargará la DLL del mod. En X4: Ajustes, Extensiones, Protected UI Mode, desactivar; luego reinicia el juego. Es una decisión tuya: permite que las extensiones que instales ejecuten sus propios programas.")
                : T("I cannot tell yet: open the game once and come back.", "Todavía no lo sé: abre el juego una vez y vuelve."), c.Protected == false ? Mood.Ok : Mood.Warn);

            var id = Mod.ClientId(c.Game);
            var ai = Ai.Now;
            var others = new Btn(T("Use another AI", "Usar otra IA"), () => Go("settings"));
            if (ai.Id != "player2")
                Add("ai", "4. " + T("The AI: {0}", "La IA: {0}", Ai.Title(ai)), c.AiMissing ?? T("It writes what Betty and the crew say. Try it below: \"Talk\".", "Escribe lo que dicen Betty y la tripulación. Pruébalo abajo: «Hablar»."), c.AiMissing == null ? Mood.Ok : Mood.Warn,
                    new Btn(T("Set it up", "Configurarla"), () => Go("settings"), c.AiMissing != null), new Btn(T("Use Player2", "Usar Player2"), () => { Save("ai_service", "player2"); Look_(); }));
            else Add("player2", "4. " + T("The AI: Player2", "La IA: Player2"), c.Player2 ? T("Connected. It writes what Betty and the crew say.", "Conectado. Escribe lo que dicen Betty y la tripulación.")
                : T("It writes what Betty and the crew say. Recommended to start: free, and your browser opens so that you can approve it. You can also use Gemini, OpenAI, OpenRouter, Groq, DeepSeek or a model on your PC.", "Escribe lo que dicen Betty y la tripulación. Recomendada para empezar: es gratis y se abre tu navegador para que lo apruebes. También puedes usar Gemini, OpenAI, OpenRouter, Groq, DeepSeek o un modelo en tu PC."),
                c.Player2 ? Mood.Ok : Mood.None, new Btn(c.Player2 ? T("Connect again", "Volver a conectar") : T("Connect", "Conectar"), () => Do("player2", T("Asking Player2...", "Consultando a Player2..."), async (step, t) =>
                {
                    await Player2.Connect(id, (url, code) => { Open(url); step(new Step(T("Approve it in the browser", "Apruébalo en el navegador") + (code == "" ? "" : T(" (code {0})", " (código {0})", code)) + T(". I am waiting here.", ". Aquí espero."))); }, t);
                    BeginInvoke((Action)(() => online.Remove("player2")));
                    return Ended(Mood.Ok, null);
                }), !c.Player2), others);

            var v = c.Voice;
            Add("voice", "5. " + T("The voice", "La voz"), v == null ? T("Pocket TTS clones the voices of your own game with the processor, free. You can also use online voices or only subtitles.", "Pocket TTS clona las voces de tu propio juego con el procesador, gratis. También puedes usar voces en línea o solo subtítulos.")
                : Engines.Unfinished(c.Engine[v]) ? T("The installation of {0} was not finished.", "La instalación de {0} no terminó.", Engines.Title(v)) : T("{0} is installed.", "{0} está instalado.", Engines.Title(v)),
                v == null ? Mood.None : Engines.Unfinished(c.Engine[v]) ? Mood.Warn : Mood.Ok, new Btn(v == null ? T("Choose a voice", "Elegir una voz") : T("Listen", "Escuchar"), () => Go("voice"), v == null));

            Box(out var box, ask, x => ask = x, T("What to say to Betty", "Qué decirle a Betty"));
            Add("talk", T("Try everything together", "Probar todo junto"), T("Write something to Betty: the AI answers and she says it with her voice, without opening the game.", "Escríbele algo a Betty: la IA responde y ella lo dice con su voz, sin abrir el juego."), Mood.None,
                box, new Btn(T("Talk", "Hablar"), Talk) { Enabled = c.AiMissing == null && m.Installed });
            Add("play", T("Play", "Jugar"), c.Running ? T("X4 is open.", "X4 está abierto.") : T("Or start the game as always. \"With a log\" helps if you are going to report a problem.", "O abre el juego como siempre. «Con registro» ayuda si vas a informar de un problema."), Mood.None,
                new Btn(T("Play X4", "Jugar X4"), () => Play(false), true) { Enabled = !c.Running }, new Btn(T("Play with a log", "Jugar con registro"), () => Play(true)) { Enabled = !c.Running });
        }

        void Go(string name) { tab = name; page.AutoScrollPosition = Point.Empty; Draw(); }

        void UpdateRow()
        {
            var u = update;
            Add("update", T("A new version is out", "Salió una versión nueva"), T("Version {0} (you have {1}), with version {2} of the mod. One click: it downloads, takes this one's place and opens again.",
                "Versión {0} (tienes la {1}), con la versión {2} del mod. Con un clic se descarga, reemplaza a esta y se vuelve a abrir.", u.Version, Program.Version, u.Mod), Mood.Warn,
                new Btn(T("Update", "Actualizar"), () => Do("update", T("Downloading...", "Descargando..."), async (step, t) =>
                {
                    await u.Install(step, t).ConfigureAwait(false);
                    BeginInvoke((Action)(() => { Quiet(); Process.Start(new ProcessStartInfo(Release.Exe, "--updated --tab " + tab) { UseShellExecute = false }); busy.Clear(); Close(); }));
                    return Ended(Mood.Ok, null);
                }), true) { Enabled = busy.Count == 0 }, new Btn(T("What is new", "Qué trae"), () => Open(Release.Page)));
        }

        void SettingsPage()
        {
            page.Controls.Add(new Heading(T("Settings", "Ajustes"), T("The same ones as the gear button in the game. They are saved right away and, if the game is open, it takes them in a couple of seconds.",
                "Los mismos que el botón del engranaje en el juego. Se guardan al momento y, si el juego está abierto, los toma en un par de segundos.")));
            int wide = Look.S(320);
            foreach (var s in Settings.All().Where(x => x.Shown()))
            {
                var k = s;
                if (s.Kind == Kind.Section) { page.Controls.Add(new Heading(s.Label, s.Note ?? "", 12.5f)); continue; }
                if (s.Kind == Kind.Voices) { VoiceOfEach(); continue; }
                Control control = s.Kind == Kind.Choice ? new Drop(s.Options, Settings.Get(s.Key), wide, v => Save(k.Key, v))
                    : s.Kind == Kind.Bool ? new Switch(Settings.Get(s.Key) == "true", T("On", "Sí"), T("Off", "No"), v => Save(k.Key, v ? "true" : "false"))
                    : s.Kind == Kind.Text ? new Entry(Settings.Get(s.Key), wide, s.Max, v => Save(k.Key, v)) : (Control)null;
                if (s.Kind == Kind.Secret)
                {
                    bool has = Settings.Key(s.Key) != "";
                    var box = new TextBox { Width = Look.S(220), UseSystemPasswordChar = true, MaxLength = s.Max, Font = Look.F(11), BackColor = Look.Side, ForeColor = Look.Text, BorderStyle = BorderStyle.FixedSingle };
                    page.Controls.Add(new Line(s.Label, has ? T("Saved on this computer.", "Guardada en esta PC.") : T("None. It is kept only on this computer.", "Ninguna. Se guarda solo en esta PC."), box,
                        new Btn(T("Save", "Guardar"), () => { if (box.Text.Trim() == "") return; Settings.SetKey(k.Key, box.Text); box.Clear(); online.Remove(k.Key); Draw(); Look_(); }),
                        has ? new Btn(T("Delete", "Borrar"), () => { Settings.SetKey(k.Key, ""); online.Remove(k.Key); Draw(); Look_(); }) : s.Page != null ? new Btn(T("Get one", "Conseguir una"), () => Open(k.Page)) : null));
                    continue;
                }
                page.Controls.Add(new Line(s.Label, s.Note, control));
            }
            page.Controls.Add(new Heading(T("Conversations", "Conversaciones"), "", 12.5f));
            Add("forget", T("Forget all conversations", "Olvidar todas las conversaciones"), T("The crew forgets what you talked about; they keep their personality and voice.", "La tripulación olvida lo que hablaron; conserva su personalidad y su voz.")
                + (c != null && c.Running ? " " + T("With the game open, use the button in its settings.", "Con el juego abierto, usa el botón de sus ajustes.") : ""), Mood.None,
                new Btn(T("Forget", "Olvidar"), () =>
                {
                    if (MessageBox.Show(T("Forget every conversation with the crew? It cannot be undone.", "¿Olvidar todas las conversaciones con la tripulación? No se puede deshacer."), "Open Comms", MessageBoxButtons.YesNo, MessageBoxIcon.Warning) != DialogResult.Yes) return;
                    if (Game.Running) return;
                    result["forget"] = Ended(Mood.Ok, T("{0} crew members start fresh.", "{0} tripulantes empiezan de cero.", Settings.Forget())); Draw();
                }) { Enabled = c != null && !c.Running });
        }
        void Save(string key, string value)
        {
            try { Settings.Set(key, value); } catch (Exception e) { MessageBox.Show(e.Message, "Open Comms"); }
            if (key.StartsWith("ai_")) { result.Remove("talk"); Look_(); }
            if (key == "ai_service") BeginInvoke((Action)Draw);
            if (key.StartsWith("openai") || key == "voice_language") online.Clear();
            // the voice in use here was loaded with the old ones
            if (key == "voice_language" || key == "clone_engine") Quiet();
        }

        void VoiceOfEach()
        {
            var id = c?.Game == null ? null : Mod.ClientId(c.Game); var people = Voices.People(out var ship);
            var missing = Voices.Services.Where(s => Voices.Available(s) && !online.ContainsKey(s)).ToList();
            foreach (var s in missing)
            {
                var service = s; online[s] = new List<OnlineVoice>();
                Task.Run(async () =>
                {
                    List<OnlineVoice> l; try { l = await Voices.List(service, id, stop.Token).ConfigureAwait(false); } catch (Exception) { l = null; }
                    // no answer: asked again the next time the page is drawn, not never
                    if (l == null) { if (!IsDisposed && IsHandleCreated) BeginInvoke((Action)(() => { online.Remove(service); })); return; }
                    if (l.Count > 0 && !IsDisposed && IsHandleCreated) BeginInvoke((Action)(() => { online[service] = l; if (tab == "settings" && !(ActiveControl is TextBox) && !(ActiveControl is Drop d && d.DroppedDown)) Draw(); }));
                });
            }
            Add("each", T("Voice of each character", "Voz de cada personaje"), people.Count > 1 ? T("Betty and the crew of {0}, your last ship.", "Betty y la tripulación de {0}, tu última nave.", ship)
                : T("Your crew appears here after you have been aboard with them.", "Tu tripulación aparece aquí después de haber estado a bordo con ella."), Mood.None);
            foreach (var p in people)
            {
                var who = p; var gender = p.Female ? 'f' : 'm';
                var options = new List<string[]> { new[] { "auto", T("Automatic", "Automática") }, new[] { "native", T("Original, from the game", "Original, del juego") } };
                options.AddRange(Voices.Services.Where(online.ContainsKey).SelectMany(s => online[s].OrderBy(v => v.Gender == gender ? 0 : 1).Select(v => new[] { s + ":" + v.Id, Voices.Title(s) + ": " + v.Name })));
                page.Controls.Add(new Line(p.Name + (p.Role == "" ? "" : " (" + p.Role + ")"), null, new Drop(options.ToArray(), Voices.Choice(p), Look.S(290), v =>
                {
                    try { Voices.Choose(who, v); } catch (Problem e) { MessageBox.Show(e.Message, "Open Comms"); Draw(); }
                }) { Enabled = p.Key == null || c != null && !c.Running }, new Btn(T("Listen", "Escuchar"), () => Hear(who, id)) { Enabled = !busy.ContainsKey("each") && c?.Mod != null && c.Mod.Installed }));
            }
        }

        void Hear(Person p, string id)
        {
            var choice = Voices.Choice(p); var text = Settings.Get("voice_language").StartsWith("es") ? "Así sueno, Capitán." : "This is how I sound, Captain."; var native = c.Voice;
            Do("each", T("Preparing the voice...", "Preparando la voz..."), async (step, t) =>
            {
                if (choice == "auto")
                {
                    var general = Settings.Get("voice_engine");
                    if (general == "none") throw new Problem(T("Voices are off: choose which ones to use above.", "Las voces están apagadas: elige arriba cuáles usar."));
                    var first = general == "native" || !Voices.Available(general) ? null : (await Voices.List(general, id, t).ConfigureAwait(false)).OrderBy(v => v.Gender == (p.Female ? 'f' : 'm') ? 0 : 1).FirstOrDefault();
                    choice = first == null ? "native" : first.Service + ":" + first.Id;
                }
                if (choice != "native")
                {
                    var i = choice.IndexOf(':'); if (!Voices.Available(choice.Substring(0, i))) throw new Problem(T("Connect {0} first.", "Conecta primero {0}.", Voices.Title(choice.Substring(0, i))));
                    var wav = await Voices.Say(choice.Substring(0, i), choice.Substring(i + 1), text, id, t).ConfigureAwait(false);
                    player.Stop(); player.SoundLocation = wav; player.Load(); player.Play();
                    return Ended(Mood.Ok, p.Name + ": " + Voices.Title(choice.Substring(0, i)) + ".");
                }
                if (native == null) throw new Problem(T("Install Pocket TTS or OmniVoice in Voices first.", "Instala primero Pocket TTS u OmniVoice en Voces."));
                return Ended(Mood.Ok, p.Name + ": " + await Speak(native, p.Key == null ? 0 : p.Page, p.Female, text, step, t).ConfigureAwait(false));
            });
        }

        void Box(out TextBox box, string text, Action<string> changed, string name)
        {
            box = new TextBox { Text = text, Width = Look.S(430), Font = Look.F(11), BackColor = Look.Side, ForeColor = Look.Text, BorderStyle = BorderStyle.FixedSingle, AccessibleName = name, MaxLength = 400 };
            var b = box; b.TextChanged += (s, e) => changed(b.Text);
        }

        void Play(bool log)
        {
            Quiet();   // the voice's memory is for the game now
            try { Game.Launch(c.Game, log); } catch (Exception e) { MessageBox.Show(e.Message, "Open Comms"); }
        }
        void PickGame()
        {
            using (var f = new OpenFileDialog { Filter = "X4.exe|X4.exe", Title = T("Where is X4.exe?", "¿Dónde está X4.exe?"), CheckFileExists = true })
                if (f.ShowDialog(this) == DialogResult.OK && Game.Normalize(f.FileName) is string g) { game = g; Paths.SetPair(folderFile, "game", g); result.Clear(); Look_(); }
        }
        void InstallMod()
        {
            Quiet(); var g = c.Game;
            Do("mod", T("Installing...", "Instalando..."), (step, t) => { Mod.Install(g, s => step(new Step(s))); return Task.FromResult(Ended(Mood.Ok, null)); });
        }

        readonly SemaphoreSlim starting = new SemaphoreSlim(1);
        async Task<Speaker> Voice(string engine, Action<Step> step, CancellationToken t)
        {
            // one at a time: two buttons of different rows may ask for it at once
            await starting.WaitAsync(t).ConfigureAwait(false);
            try { return await Voice1(engine, step, t).ConfigureAwait(false); } finally { starting.Release(); }
        }
        async Task<Speaker> Voice1(string engine, Action<Step> step, CancellationToken t)
        {
            var s = speaker[0];
            if (s != null && s.Alive && s.Engine == engine) return s;
            Quiet();
            if (engine == "omnivoice" && Game.Running) throw new Problem(T("Close X4 first: the game and OmniVoice do not fit twice in the graphics card.", "Cierra X4 primero: el juego y OmniVoice no caben dos veces en la tarjeta de video."));
            s = speaker[0] = new Speaker();
            try { await s.Start(c.Game, engine, c.Engine[engine], step, t).ConfigureAwait(false); }
            catch (Exception) { Quiet(); throw; }   // alive but without a model: the next try must start it again
            return s;
        }
        async Task<string> Speak(string engine, int who, bool female, string text, Action<Step> step, CancellationToken t)
        {
            var s = await Voice(engine, step, t).ConfigureAwait(false);
            step(new Step(T("Preparing the voice...", "Preparando la voz...")));
            var r = await s.Say(who, female, text, t).ConfigureAwait(false);
            Engines.Finished(s.PythonExe);
            player.Stop(); player.SoundLocation = r.Item1; player.Load(); player.Play();
            return T("{0} spoke for {1:0.0} s and took {2:0.0} s to prepare it.", "{0} habló {1:0.0} s y tardó {2:0.0} s en prepararlo.", Engines.Title(engine), r.Item2, r.Item3)
                + (s.Cloning ? "" : T(" It is one of Pocket's own voices: to clone the game's, connect Hugging Face.", " Es una voz propia de Pocket: para clonar las del juego, conecta Hugging Face."))
                + (r.Item3 > r.Item2 * 2 && r.Item3 > 4 ? T(" That is slow: in the game it will be even slower.", " Es lento: en el juego lo será aún más.") : "");
        }
        void Talk()
        {
            var id = Mod.ClientId(c.Game); var text = ask; var v = c.Voice;
            Do("talk", T("Betty is thinking...", "Betty está pensando..."), async (step, t) =>
            {
                var a = await Ai.Talk(id, text, t).ConfigureAwait(false);
                step(new Step("Betty: " + a.Item1));
                var said = v == null ? T("There is no voice installed yet.", "Todavía no hay una voz instalada.") : await Speak(v, 0, true, a.Item1, step, t).ConfigureAwait(false);
                return Ended(Mood.Ok, "Betty: " + a.Item1 + "\n" + T("The AI answered in {0:0.0} s. ", "La IA respondió en {0:0.0} s. ", a.Item2) + said);
            });
        }

        void VoicePage()
        {
            page.Controls.Add(new Heading(T("Voices", "Voces"), T("The voices are made on your PC, from the files of your own game. Here you can install what makes them and listen to them without opening X4.",
                "Las voces se crean en tu PC con los archivos de tu propio juego. Aquí puedes instalar lo que las crea y escucharlas sin abrir X4.")));
            if (c == null) return;
            if (c.Sac) page.Controls.Add(new Row("Smart App Control", T("Windows has it on and it blocks PyTorch, which both voices need. Use online voices (Settings): turning it off cannot always be undone.",
                "Windows lo tiene activado y bloquea PyTorch, que necesitan las dos voces. Usa voces en línea (Ajustes): desactivarlo no siempre se puede deshacer."), Mood.Warn));
            foreach (var e in Engines.All)
            {
                var engine = e; var python = c.Engine[e]; bool half = python != null && Engines.Unfinished(python);
                var about = e == "pocket" ? T("Recommended. It uses the processor, so the graphics card is all for the game.", "Recomendado. Usa el procesador, así la tarjeta de video queda para el juego.")
                    : T("For powerful PCs: it uses the same NVIDIA card as the game.", "Para PC potentes: usa la misma tarjeta NVIDIA que el juego.") + (c.Gpu.Name == "" ? T(" This PC has none.", " Esta PC no tiene.") : " " + c.Gpu.Name + ", " + (c.Gpu.Mb / 1024.0).ToString("0") + " GB" + (c.Gpu.Mb < 10000 ? T(": it will be tight while you play.", ": irá muy justa mientras juegas.") : "."));
                var use = new Btn(T("Use this one", "Usar este"), () => { Paths.SetPair(Paths.InData("settings.txt"), "clone_engine", engine); Quiet(); Look_(); Draw(); });
                if (python != null && !half)
                    Add(e, Engines.Title(e) + (c.Voice == e ? T("  -  in use", "  -  en uso") : ""), about + "\n" + python, Mood.Ok, c.Voice == e ? null : use, Engines.Ours(python) ? new Btn(T("Delete it", "Borrarlo"), () => DeleteEngine(engine, python)) : null);
                else
                {
                    var why = Engines.Obstacle(Engines.FolderIn(voiceFolder, e), e, c.Gpu);
                    Add(e, Engines.Title(e), about + "\n" + T("Download: about {0} GB. Disk: {1} GB, in {2}", "Descarga: unos {0} GB. Disco: {1} GB, en {2}", Engines.DownloadGb(e), Engines.DiskGb(e), Engines.FolderIn(voiceFolder, e)) + (why == null ? "" : "\n" + why), half ? Mood.Warn : Mood.None,
                        new Btn(half ? T("Finish installing", "Terminar de instalar") : T("Install", "Instalar"), () => InstallEngine(engine), e == "pocket") { Enabled = why == null && c.Mod != null && c.Mod.Installed && busy.Count == 0 },
                        new Btn(T("Another folder...", "Otra carpeta..."), PickFolder));
                }
            }
            if (c.Mod == null || !c.Mod.Installed) { page.Controls.Add(new Row(T("The mod is not installed", "El mod no está instalado"), T("Install it first in \"Get ready\": it brings what speaks with these voices.", "Instálalo primero en «Preparar»: trae lo que habla con estas voces."), Mood.Warn)); return; }
            var v = c.Voice; if (v == null) return;

            Box(out var box, line, x => line = x, T("What they say", "Qué dicen"));
            page.Controls.Add(new Row(T("Listen", "Escuchar"), T("Write a line in English (their original language) and choose who says it. The first line of each one takes longer.", "Escribe una frase en inglés (su idioma original) y elige quién la dice. La primera de cada uno tarda más."), Mood.None, box));
            Control Who(string name, int p, bool f) => new Btn(name, () => { var text = line; Do("listen", T("Preparing the voice...", "Preparando la voz..."), async (step, t) => Ended(Mood.Ok, name + ": " + await Speak(v, p, f, text, step, t).ConfigureAwait(false))); }) { Enabled = !busy.ContainsKey("listen") };
            Add("listen", T("Who speaks?", "¿Quién habla?"), T("Press a name.", "Pulsa un nombre."), Mood.None, Who("Betty", 0, true), Who(T("Argon man", "Hombre argón"), 10101, false), Who(T("Argon woman", "Mujer argón"), 10106, true), Who("Boron", 10201, false), Who("Paranid", 10301, false), Who("Split", 10401, false), Who("Teladi", 10501, false));

            if (c.Engine["pocket"] != null && !(speaker[0]?.Cloning ?? false))
            {
                var token = new TextBox { Width = Look.S(300), Font = Look.F(11), UseSystemPasswordChar = true, BackColor = Look.Side, ForeColor = Look.Text, BorderStyle = BorderStyle.FixedSingle, AccessibleName = "Token" };
                var python = c.Engine["pocket"];
                Add("hf", T("Clone with Pocket: Hugging Face", "Clonar con Pocket: Hugging Face"), T("Only needed if Pocket speaks with voices that are not the game's. Its makers ask for a free account: accept their terms, create a token of type Read and paste it here. It goes only to Hugging Face.",
                    "Solo hace falta si Pocket habla con voces que no son las del juego. Sus creadores piden una cuenta gratis: acepta las condiciones, crea un token de tipo Read y pégalo aquí. Solo se envía a Hugging Face."), Mood.None,
                    new Btn(T("1. Terms", "1. Condiciones"), () => Open("https://huggingface.co/kyutai/pocket-tts")), new Btn(T("2. Create a token", "2. Crear un token"), () => Open("https://huggingface.co/settings/tokens")), token,
                    new Btn(T("3. Connect", "3. Conectar"), () =>
                    {
                        var k = token.Text.Trim(); token.Clear(); if (k == "") return;
                        Do("hf", T("Connecting...", "Conectando..."), async (step, t) =>
                        {
                            await Engines.HuggingFace(python, k).ConfigureAwait(false); Quiet();
                            var s = await Voice("pocket", step, t).ConfigureAwait(false);
                            return s.Cloning ? Ended(Mood.Ok, T("Done: Pocket can clone the game's voices.", "Listo: Pocket puede clonar las voces del juego.")) : Ended(Mood.Warn, T("The token works, but the model does not open: accept the terms in step 1 and connect again.", "El token funciona, pero el modelo no se abre: acepta las condiciones del paso 1 y conecta otra vez."));
                        });
                    }));
            }
            page.Controls.Add(new Row(T("Online voices", "Voces en línea"), T("Player2, ElevenLabs, OpenAI or compatible, also one by one for each character.", "Player2, ElevenLabs, OpenAI o compatibles, también una por personaje."), Mood.None, new Btn(T("Open the settings", "Abrir los ajustes"), () => Go("settings"))));
        }

        void PickFolder()
        {
            using (var f = new FolderBrowserDialog { Description = T("Where to install the voice. A folder called OpenCommsVoice is made inside.", "Dónde instalar la voz. Dentro se crea una carpeta llamada OpenCommsVoice.") })
                if (f.ShowDialog(this) == DialogResult.OK) { voiceFolder = f.SelectedPath; Draw(); }
        }
        void InstallEngine(string engine)
        {
            Quiet(); var folder = voiceFolder;
            Do(engine, T("Starting...", "Empezando..."), async (step, t) =>
            {
                await Engines.Install(engine, folder, step, t).ConfigureAwait(false);
                c = Checkup.Run(c.Game, new[] { c.Game });
                return Ended(Mood.Ok, T("Installed and tried: ", "Instalado y probado: ") + await Speak(engine, 0, true, "Voice systems online. Welcome aboard, Captain.", step, t).ConfigureAwait(false));
            });
        }
        void DeleteEngine(string engine, string python)
        {
            if (MessageBox.Show(T("Delete {0} and its models from {1}? It would have to be downloaded again.", "¿Borrar {0} y sus modelos de {1}? Habría que descargarlo otra vez.", Engines.Title(engine), Path.GetDirectoryName(Path.GetDirectoryName(python))), "Open Comms", MessageBoxButtons.YesNo, MessageBoxIcon.Warning) != DialogResult.Yes) return;
            Quiet(); Do(engine, T("Deleting...", "Borrando..."), (step, t) => { Engines.Delete(python); return Task.FromResult(Ended(Mood.None, null)); });
        }

        void HelpPage()
        {
            page.Controls.Add(new Heading(T("Help", "Ayuda"), T("If something fails, this report says almost everything needed to fix it.", "Si algo falla, este informe dice casi todo lo necesario para arreglarlo.")));
            if (c == null) return;
            var text = c.Text(string.Join("\r\n", result.Select(r => r.Key + ": " + r.Key switch { "talk" => r.Value.Key == Mood.Ok ? "ok" : r.Value.Value, _ => r.Value.Value })));
            Add("report", T("Report", "Informe"), T("It has no keys, conversations or Windows user name. Read it before you share it.", "No lleva claves, conversaciones ni tu nombre de usuario de Windows. Léelo antes de compartirlo."), Mood.None,
                new Btn(T("Copy", "Copiar"), () => { try { Clipboard.SetText(text); result["report"] = Ended(Mood.Ok, T("Copied.", "Copiado.")); } catch (Exception e) { result["report"] = Ended(Mood.Bad, e.Message); } Draw(); }, true),
                new Btn(T("Open the game's log", "Abrir el registro del juego"), () => { var l = Checkup.LogFile(); if (l != null) Open(l); }) { Enabled = Checkup.LogFile() != null },
                new Btn(T("Open the mod's data", "Abrir los datos del mod"), () => { Directory.CreateDirectory(Paths.Data); Open(Paths.Data); }));
            var t = new TextBox { Text = text, Multiline = true, ReadOnly = true, ScrollBars = ScrollBars.Vertical, Height = Look.S(300), Font = new Font("Consolas", 9), BackColor = Look.Side, ForeColor = Look.Soft, BorderStyle = BorderStyle.FixedSingle, Margin = new Padding(0, 0, 0, Look.S(8)), AccessibleName = T("Report", "Informe") };
            t.HandleCreated += (s, e) => Look.DarkBars(t); page.Controls.Add(t);
            if (c.Mod != null && c.Mod.Installed)
                Add("remove", T("Remove the mod", "Quitar el mod"), T("Your conversations, settings and voices stay in {0}, in case you come back.", "Tus conversaciones, ajustes y voces quedan en {0}, por si vuelves.", Paths.Data), Mood.None, new Btn(T("Remove", "Quitar"), () =>
                {
                    if (MessageBox.Show(T("Remove Open Comms from {0}?", "¿Quitar Open Comms de {0}?", c.Game) + (c.Mod.Vortex ? "\n\n" + T("Vortex installed it: here only the lip movement goes, and then remove the mod in Vortex.", "Lo instaló Vortex: aquí solo se quita el movimiento de labios, y luego quita el mod en Vortex.") : ""), "Open Comms", MessageBoxButtons.YesNo) != DialogResult.Yes) return;
                    Quiet(); var g = c.Game; Do("remove", T("Removing...", "Quitando..."), (step, x) => { Mod.Remove(g); return Task.FromResult(Ended(Mood.None, null)); });
                }) { Enabled = !c.Running });
        }
    }
}
