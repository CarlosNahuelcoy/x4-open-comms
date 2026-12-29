using System;
using System.IO;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Windows.Forms;

namespace OpenComms
{
    // OpenCommsLauncher.exe                         the window
    //   --report [file]                             the checkup as text
    //   --install                                   installs or updates the mod
    //   --remove                                    takes the mod out; conversations and settings stay
    //   --voice pocket|omnivoice [--folder <dir>]   installs a voice engine
    //   --say <text> [--page <n>]                   one line with the installed engine (page 0 = Betty)
    //   --ask <text>                                a real answer from the chosen AI
    //   --shot <file.png> [--tab start|settings|voice|help]  a picture of the window
    // Common: --game <folder>  --lang en|es  --out <file>
    static class Program
    {
        public static string Version => Assembly.GetExecutingAssembly().GetName().Version.ToString(3);

        [STAThread]
        static int Main(string[] a)
        {
            string Arg(string name) { int i = Array.IndexOf(a, name); return i < 0 ? null : i + 1 < a.Length && !a[i + 1].StartsWith("--") ? a[i + 1] : ""; }
            Lang.Spanish = Paths.ReadPairs(Paths.InData("launcher.txt")).TryGetValue("language", out var chosen) && chosen == "es";
            if (Arg("--lang") is string l && l != "") Lang.Spanish = l == "es";
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            var game = Arg("--game");
            if (Array.Exists(a, x => x == "--report" || x == "--install" || x == "--remove" || x == "--voice" || x == "--say" || x == "--ask" || x == "--settings-list"))
            {
                var o = new StringBuilder(); int code = 0;
                var file = Arg("--out") ?? Arg("--report");
                void Write(string s) { lock (o) { o.AppendLine(s); if (!string.IsNullOrEmpty(file)) File.WriteAllText(file, o.ToString(), new UTF8Encoding(false)); } }
                try
                {
                    if (Arg("--settings-list") != null)
                    {
                        foreach (var s in Settings.All()) Write(s.Kind + "|" + s.Key + "|" + s.Label + "|" + Settings.Get(s.Key ?? "") + "|" + string.Join(",", System.Linq.Enumerable.Select(s.Options ?? new string[0][], x => x[0])));
                        return 0;
                    }
                    if (!string.IsNullOrEmpty(game)) game = Game.Normalize(game) ?? throw new Problem("no X4.exe in " + game);
                    var c = Checkup.Run(game, game == null ? null : new[] { game });
                    if (c.Game == null) { Write(c.Text("")); return 2; }
                    string last = "";
                    void Step(Step s) { var t = s.Text.Split(new[] { "  " }, StringSplitOptions.None)[0]; if (t != last) Write(last = t); }
                    if (Arg("--install") != null) { Mod.Install(c.Game, Write); Write("installed " + Mod.Version); }
                    if (Arg("--remove") != null) { Mod.Remove(c.Game); Write("removed"); }
                    if (Arg("--voice") is string v) Write("engine: " + Engines.Install(v, Arg("--folder"), Step, CancellationToken.None).GetAwaiter().GetResult());
                    if (Arg("--ask") is string q) { var r = Ai.Talk(Mod.ClientId(c.Game), q, CancellationToken.None).GetAwaiter().GetResult(); Write(string.Format("answer in {0:0.0} s: {1}", r.Item2, r.Item1)); }
                    if (Arg("--say") is string text)
                    {
                        c = Checkup.Run(c.Game, new[] { c.Game });
                        using (var s = new Speaker())
                        {
                            s.Start(c.Game, c.Voice, c.Engine[c.Voice], Step, CancellationToken.None).GetAwaiter().GetResult();
                            int.TryParse(Arg("--page"), out var page);
                            var r = s.Say(page, false, text, CancellationToken.None).GetAwaiter().GetResult();
                            Engines.Finished(s.PythonExe);
                            Write(string.Format("{0}, cloning {1}, loaded in {2:0.0} s, spoke {3:0.0} s in {4:0.0} s: {5}", s.Engine, s.Cloning, s.LoadSeconds, r.Item2, r.Item3, r.Item1));
                        }
                    }
                    if (Arg("--report") != null) Write(Checkup.Run(c.Game, new[] { c.Game }).Text(""));
                }
                catch (Exception e) { Write("ERROR: " + (e is Problem ? e.Message : e.ToString())); code = 1; }
                return code;
            }
            Application.ThreadException += (s, e) => MessageBox.Show(e.Exception.Message, "Open Comms");
            Application.Run(new UI.MainForm(game, Arg("--tab") ?? "start", Arg("--shot"), Arg("--updated") != null));
            return 0;
        }
    }
}
