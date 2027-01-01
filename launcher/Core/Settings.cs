using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using static OpenComms.Lang;

namespace OpenComms
{
    enum Kind { Section, Choice, Bool, Text, Secret, Voices }

    class Setting
    {
        public Kind Kind; public string Key, Label, Note, Page; public string[][] Options; public int Max = 400;
        public Func<bool> Shown = () => true;
    }

    // The same settings as the gear button in the game, in the same file (settings.txt). The game looks at it every two
    // seconds, so a change here is heard at once. herramientas\ajustes_prueba.py checks that both lists stay alike.
    static class Settings
    {
        static string File_ => Paths.InData("settings.txt");
        static Dictionary<string, string> defaults;
        static Dictionary<string, string> Defaults
        {
            get
            {
                if (defaults != null) return defaults;
                defaults = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase) { ["betty_voice"] = "auto" };
                foreach (var l in Encoding.UTF8.GetString(Mod.Payload()["betty_ai/config.txt"]).Split('\n').Select(l => l.Trim()).Where(l => l.Length > 0 && l[0] != '#' && l.Contains("=")))
                    defaults[l.Substring(0, l.IndexOf('=')).Trim()] = l.Substring(l.IndexOf('=') + 1).Trim();
                return defaults;
            }
        }
        public static string Get(string key)
        {
            Paths.ReadPairs(File_).TryGetValue(key, out var v);
            Defaults.TryGetValue(key, out var d);
            return string.IsNullOrEmpty(v) && key != "betty_personality" ? d ?? "" : v ?? "";
        }
        public static void Set(string key, string value) => Paths.SetPair(File_, key, Regex.Replace(value, @"\s+", " ").Trim());

        static string[] O(string id, string text) => new[] { id, text };
        static string[][] Minutes(params int[] list) => list.Select(m => O(m.ToString(), m == 0 ? T("Never", "Nunca") : T("About every {0} min", "Cada {0} min aprox.", m))).ToArray();
        static readonly string[][] Languages = { O("en", "English"), O("es", "Español (Latinoamérica)"), O("es-es", "Español (España)"), O("de", "Deutsch"), O("fr", "Français"), O("it", "Italiano"), O("pt", "Português"), O("ru", "Русский") };

        public static List<Setting> All()
        {
            Setting S(string title, string note = null) => new Setting { Kind = Kind.Section, Label = title, Note = note };
            Setting C(string key, string label, string[][] options, string note = null) => new Setting { Kind = Kind.Choice, Key = key, Label = label, Options = options, Note = note };
            Setting B(string key, string label, string note = null) => new Setting { Kind = Kind.Bool, Key = key, Label = label, Note = note };
            Setting X(string key, string label, int max, string note = null) => new Setting { Kind = Kind.Text, Key = key, Label = label, Max = max, Note = note };
            Setting K(string service, string label) => new Setting { Kind = Kind.Secret, Key = service, Label = label, Max = 255 };
            var list = new List<Setting>
            {
                S(T("Languages", "Idiomas"), T("Each one is chosen apart: for example, voices in English with text in Spanish.", "Cada uno se elige por separado: por ejemplo, voces en inglés con texto en español.")),
                C("voice_language", T("Voice: what they say", "Voz: lo que dicen"), Languages, T("English uses Betty's original voice. Russian needs OmniVoice, ElevenLabs or OpenAI voices.", "En inglés se usa la voz original de Betty. El ruso necesita OmniVoice, ElevenLabs o las voces de OpenAI.")),
                C("subtitle_language", T("Text: subtitles and chat", "Texto: subtítulos y chat"), new[] { O("auto", T("Same as the menus", "Igual que los menús")) }.Concat(Languages).ToArray()),
                C("ui_language", T("Menus: the window in the game", "Menús: la ventana del juego"), new[] { O("auto", T("Game language", "Idioma del juego")), O("en", "English"), O("es", "Español") }),
                S(T("Artificial intelligence", "Inteligencia artificial")),
                C("ai_service", T("Who writes what they say", "Quién escribe lo que dicen"), new[] { O("player2", T("Player2 (recommended to start)", "Player2 (recomendado para empezar)")), O("gemini", "Gemini"), O("openai", "OpenAI"), O("openrouter", "OpenRouter"), O("groq", "Groq"), O("deepseek", "DeepSeek"),
                    O("local", T("On my computer (Ollama, LM Studio)", "En mi computadora (Ollama, LM Studio)")), O("custom", T("Other, compatible with OpenAI", "Otro, compatible con OpenAI")) }, About(Ai.Now.Id)),
                S(T("Voice", "Voz")),
                C("voice_engine", T("Voices", "Voces"), new[] { O("native", T("The game's own voices, cloned", "Las del propio juego, clonadas")), O("player2", "Player2"), O("elevenlabs", "ElevenLabs"), O("openai", T("OpenAI or compatible", "OpenAI o compatible")), O("none", T("No voice (subtitles only)", "Sin voz (solo subtítulos)")) },
                    T("Pocket and OmniVoice are free and run on your computer. Online voices use your own account and may cost money.", "Pocket y OmniVoice son gratis y funcionan en tu PC. Las voces en línea usan tu propia cuenta y pueden costar dinero.")),
                C("clone_engine", T("Clone them with", "Clonarlas con"), new[] { O("pocket", T("Pocket TTS (recommended)", "Pocket TTS (recomendado)")), O("omnivoice", T("OmniVoice (powerful NVIDIA card)", "OmniVoice (tarjeta NVIDIA potente)")) }, T("If the game is open, this one applies after loading a save.", "Si el juego está abierto, este se aplica al cargar una partida.")),
                K("elevenlabs", T("ElevenLabs key", "Clave de ElevenLabs")),
                K("openai", T("OpenAI (or compatible) key", "Clave de OpenAI (o compatible)")),
                X("openai_url", T("Compatible service address", "Dirección del servicio compatible"), 200),
                X("openai_model", T("Its voice model", "Su modelo de voz"), 100),
                X("openai_voices", T("Its voices", "Sus voces"), 400, T("default, or a list such as: nova:f, onyx:m", "default, o una lista como: nova:f, onyx:m")),
                C("voice_volume", T("Volume of these voices", "Volumen de estas voces"), new[] { 25, 50, 75, 100, 125, 150 }.Select(v => O(v.ToString(), v + " %")).ToArray(), T("In the game, they also follow its own master and voice volume.", "En el juego también siguen su volumen general y el de voces.")),
                new Setting { Kind = Kind.Voices, Label = T("Voice of each character", "Voz de cada personaje") },
                S("Betty"),
                B("reactions", T("Reacts to what happens", "Reacciona a lo que pasa")),
                C("reactivity", T("How much she comments", "Cuánto comenta"), new[] { O("low", T("Only important things", "Solo lo importante")), O("normal", "Normal"), O("high", T("A lot", "Mucho")) }),
                C("chatter_minutes", T("Talks on her own", "Habla por su cuenta"), Minutes(0, 4, 8, 15, 30)),
                X("betty_personality", T("Personality notes", "Notas de personalidad"), 400, T("Optional. For example: more sarcastic, calls me Boss.", "Opcional. Por ejemplo: más sarcástica, me llama Jefe.")),
                S(T("Crew", "Tripulación")),
                C("crew_talk_minutes", T("Crew chats among themselves", "La tripulación charla entre sí"), Minutes(0, 3, 6, 10, 20)),
                C("crew_max_replies", T("Max answers when you ask several", "Máximo de respuestas si hablas a varios"), Enumerable.Range(1, 5).Select(i => O(i.ToString(), i.ToString())).ToArray()),
                B("crew_comm_portrait", T("Show their face on the monitor", "Mostrar su cara en el monitor")),
                B("crew_lipsync", T("Move their lips (generic)", "Mover sus labios (genérico)")),
                S(T("Window and chat", "Ventana y chat")),
                C("chat_key", T("Key that opens the window", "Tecla que abre la ventana"), new[] { O("none", T("No key", "Sin tecla")) }.Concat(new[] { "F7", "F8", "F10", "F11", "F12", "INSERT", "HOME", "END", "PAGEUP", "PAGEDOWN", "PAUSE" }.Select(k => O(k, k))).ToArray()),
                C("chat_start", T("When the window opens, talk to", "Al abrir la ventana, hablar con"), new[] { O("ship", T("The ship (Betty)", "La nave (Betty)")), O("last", T("The last conversation", "La última conversación")) }),
                B("chat_echo", T("Also copy lines to the game chat", "Copiar también las frases al chat del juego")),
            };
            // the rows of the AI service: only those of the chosen one are shown
            int at = list.FindIndex(x => x.Key == "ai_service") + 1;
            foreach (var service in Ai.All.Where(x => x.Id != "player2"))
            {
                var ai = service; var rows = new List<Setting>();
                if (ai.Url == null) rows.Add(X("ai_url_" + ai.Id, T("Address of the AI", "Dirección de la IA"), 200, ai.Id == "local" ? T("auto = looks for Ollama and LM Studio.", "auto = busca Ollama y LM Studio.") : T("For example: https://api.mistral.ai/v1", "Por ejemplo: https://api.mistral.ai/v1")));
                if (ai.Id != "local") { var k = K(Ai.KeyName(ai.Id), T("{0} key", "Clave de {0}", Ai.Title(ai))); k.Page = ai.Page; rows.Add(k); }
                rows.Add(X("ai_model_" + ai.Id, T("Model", "Modelo"), 100, ai.Model != null ? "auto = " + ai.Model : ai.Id == "local" ? T("auto = the first one it has.", "auto = el primero que tenga.") : null));
                foreach (var r in rows) { r.Shown = () => Ai.Now == ai; list.Insert(at++, r); }
            }
            return list;
        }
        public static string About(string s) =>
            s == "player2" ? T("Free to start and no key to copy: connect it in Get ready. The model is chosen on Player2's website.", "Gratis para empezar y sin clave que copiar: conéctalo en Preparar. El modelo se elige en la web de Player2.")
            : s == "gemini" ? T("Google. Its key has a free tier.", "De Google. Su clave tiene un nivel gratuito.")
            : s == "openrouter" ? T("Hundreds of models with one key, some of them free. With auto it uses a free one: they are limited to a few messages a day.", "Cientos de modelos con una sola clave, algunos gratis. Con auto usa uno gratuito: tienen un límite de pocos mensajes al día.")
            : s == "openai" || s == "deepseek" ? T("Pay as you go, with your own account.", "Pagas lo que usas, con tu propia cuenta.")
            : s == "groq" ? T("Very fast. Its key has a free plan with limits.", "Muy rápido. Su clave tiene un plan gratuito con límites.")
            : s == "local" ? T("Free and without internet. The model shares the graphics card with X4: better a small one that answers directly.", "Gratis y sin internet. El modelo comparte la tarjeta gráfica con X4: mejor uno pequeño que responda directamente.")
            : T("Any service with an OpenAI-style address: Mistral, xAI, a server of your own...", "Cualquier servicio con una dirección al estilo de OpenAI: Mistral, xAI, un servidor propio...");

        // ---- the player's own keys: only their file, never the report
        static string KeyFile => Paths.InData("api_keys.txt");
        public static IEnumerable<string> Keys => Paths.ReadPairs(KeyFile).Values;
        public static string Key(string service) => Paths.ReadPairs(KeyFile).TryGetValue(service, out var k) ? k : "";
        public static void SetKey(string service, string key)
        {
            var d = Paths.Pairs(Paths.ReadToChange(KeyFile)); key = Regex.Replace(key, @"\s+", "");
            if (key == "") d.Remove(service); else d[service] = key;
            Paths.WriteText(KeyFile, string.Concat(d.Select(p => p.Key + " = " + p.Value + "\n")));
        }

        // ---- memories
        static IEnumerable<string> CrewFiles() => Directory.Exists(Paths.Data) ? Directory.GetFiles(Paths.Data, "crew_*.json") : new string[0];
        public static int Forget()
        {
            int n = 0;
            foreach (var f in CrewFiles())
            {
                var d = Json.Read(Paths.ReadText(f)); if (d.Count == 0) continue;   // not readable: left alone
                foreach (var part in new[] { "history", "scenes", "chat" }) d[part] = new object[0];
                Paths.WriteText(f, Json.Write(d)); n++;
            }
            return n;
        }
    }

    class Person { public string Key, Name, Role, AutoVoice; public bool Female; public int Page; }   // Key = null is Betty
    class OnlineVoice { public string Service, Id, Name; public char Gender; }

    // Who has which voice, and the online services that can give them one. The same rules as the mod.
    static class Voices
    {
        public static readonly string[] Services = { "player2", "elevenlabs", "openai" };
        public static string Title(string s) => s == "player2" ? "Player2" : s == "elevenlabs" ? "ElevenLabs" : "OpenAI";
        static string CrewFile(string key) => Paths.InData("crew_" + key + ".json");

        public static List<Person> People(out string ship)
        {
            var d = Json.Read(Paths.ReadText(Paths.InData("aboard.json"))); ship = d.Str("ship");
            var list = new List<Person> { new Person { Name = "Betty", Role = "", Female = true } };
            foreach (var p in (d.Get("crew") as object[] ?? new object[0]).OfType<Dictionary<string, object>>())
                if (Regex.IsMatch(p.Str("key"), @"^\w+$")) list.Add(new Person { Key = p.Str("key"), Name = p.Str("name"), Role = p.Str("role"), Female = p.Get("female") is bool f && f, Page = (int)p.Num(0, "page") });
            return list;
        }
        public static string Choice(Person p)
        {
            var c = p.Key == null ? Settings.Get("betty_voice") : Json.Read(Paths.ReadText(CrewFile(p.Key))).Str("voice");
            return c == "" ? "auto" : c;
        }
        public static void Choose(Person p, string choice)
        {
            if (p.Key == null) { Settings.Set("betty_voice", choice); return; }
            if (Game.Running) throw new Problem(T("With the game open, change it there: gear button, Voice of each character.", "Con el juego abierto, cámbiala allí: engranaje, Voz de cada personaje."));
            var text = Paths.ReadText(CrewFile(p.Key)); var d = Json.Read(text);
            if (d.Count == 0 && text.Trim().Length > 2) throw new Problem(T("Their file could not be read: change the voice in the game.", "No se pudo leer su archivo: cambia la voz en el juego."));
            if (!d.ContainsKey("history")) d["history"] = new object[0];
            if (choice == "auto") d.Remove("voice"); else d["voice"] = choice;
            Paths.WriteText(CrewFile(p.Key), Json.Write(d));
        }

        static bool Local => Regex.IsMatch(Settings.Get("openai_url"), @"^http://(127\.0\.0\.1|localhost)");
        public static bool Available(string service) => service == "player2" ? Player2.Connected : Settings.Key(service) != "" || service == "openai" && Local;

        static HttpRequestMessage Request(HttpMethod m, string service, string url, string id, object body)
        {
            var r = new HttpRequestMessage(m, url); var key = service == "player2" ? Player2.Key : Settings.Key(service);
            if (service == "player2") r.Headers.TryAddWithoutValidation("player2-game-key", id ?? "");
            if (key != "") r.Headers.TryAddWithoutValidation(service == "elevenlabs" ? "xi-api-key" : "Authorization", service == "elevenlabs" ? key : "Bearer " + key);
            if (body != null) r.Content = new StringContent(Json.Write(body), Encoding.UTF8, "application/json");
            return r;
        }
        static async Task<byte[]> Send(HttpRequestMessage r, string service, CancellationToken stop)
        {
            using (var http = Net.Client(60))
                try
                {
                    using (var a = await http.SendAsync(r, stop).ConfigureAwait(false))
                    {
                        int code = (int)a.StatusCode;
                        if (code == 401 || code == 403) throw new Problem(T("{0} does not accept the key or the session.", "{0} no acepta la clave o la sesión.", Title(service)));
                        if (code == 402 || code == 429) throw new Problem(T("{0}: no credit left, or too many requests.", "{0}: no queda crédito o hay demasiadas peticiones.", Title(service)));
                        if (code != 200) throw new Problem(Title(service) + ": HTTP " + code);
                        return await a.Content.ReadAsByteArrayAsync().ConfigureAwait(false);
                    }
                }
                catch (HttpRequestException e) { throw new Problem(Title(service) + ": " + Net.Why(e)); }
        }

        const string OpenAi = "nova:f, coral:f, sage:f, shimmer:f, marin:f, ash:m, onyx:m, echo:m, ballad:m, verse:m, cedar:m, fable:m, alloy:n";
        static char Gender(string g) => g.Length > 0 && "fm".IndexOf(char.ToLowerInvariant(g[0])) >= 0 ? char.ToLowerInvariant(g[0]) : 'n';

        public static async Task<List<OnlineVoice>> List(string service, string id, CancellationToken stop)
        {
            if (service == "openai")
            {
                var v = Settings.Get("openai_voices");
                return (v == "default" ? OpenAi : v).Split(',').Select(x => x.Trim().Split(':')).Where(x => x[0] != "")
                    .Select(x => new OnlineVoice { Service = service, Id = x[0].Trim(), Name = x[0].Trim(), Gender = Gender(x.Length > 1 ? x[1].Trim() : "") }).ToList();
            }
            var body = await Send(Request(HttpMethod.Get, service, service == "player2" ? "https://api.player2.game/v1/tts/voices" : "https://api.elevenlabs.io/v1/voices", id, null), service, stop).ConfigureAwait(false);
            var all = (Json.Read(Encoding.UTF8.GetString(body)).Get("voices") as object[] ?? new object[0]).OfType<Dictionary<string, object>>().ToList();
            var want = new Dictionary<string, string> { ["es"] = "spanish", ["es-es"] = "spanish", ["de"] = "german", ["fr"] = "french", ["it"] = "italian", ["pt"] = "portuguese", ["ru"] = "russian" }.TryGetValue(Settings.Get("voice_language"), out var w) ? w : "english";
            OnlineVoice Read(Dictionary<string, object> v) => new OnlineVoice { Service = service, Id = v.Str("id", "voice_id"), Name = v.Str("name"), Gender = Gender(v.Get("gender") != null ? v.Str("gender") : (v.Get("labels") as Dictionary<string, object>).Str("gender")) };
            var own = all.Where(v => service != "player2" || v.Str("language").ToLowerInvariant().Contains(want)).Select(Read).Where(v => v.Id != "").ToList();
            return own.Count > 0 || (service == "player2" && want == "russian") ? own : all.Select(Read).Where(v => v.Id != "").ToList();
        }

        // a line in an online voice -> a .wav Windows can play
        public static async Task<string> Say(string service, string voice, string text, string id, CancellationToken stop)
        {
            byte[] a;
            if (service == "player2")
            {
                var b = await Send(Request(HttpMethod.Post, service, "https://api.player2.game/v1/tts/speak", id, new Dictionary<string, object> { ["text"] = text, ["play_in_app"] = false, ["speed"] = 1.0, ["audio_format"] = "wav", ["voice_ids"] = new[] { voice } }), service, stop).ConfigureAwait(false);
                a = Convert.FromBase64String(Regex.Replace(Json.Read(Encoding.UTF8.GetString(b)).Str("data"), "^data:[^,]*,", ""));
            }
            else if (service == "elevenlabs")
                a = await Send(Request(HttpMethod.Post, service, "https://api.elevenlabs.io/v1/text-to-speech/" + Uri.EscapeDataString(voice) + "?output_format=pcm_24000", id, new Dictionary<string, object> { ["text"] = text, ["model_id"] = Settings.Get("elevenlabs_model") }), service, stop).ConfigureAwait(false);
            else
                a = await Send(Request(HttpMethod.Post, service, Settings.Get("openai_url").TrimEnd('/') + "/audio/speech", id, new Dictionary<string, object> { ["model"] = Settings.Get("openai_model"), ["input"] = text, ["voice"] = voice, ["response_format"] = "wav" }), service, stop).ConfigureAwait(false);
            var file = Path.Combine(Path.GetTempPath(), "open_comms_online.wav");
            File.WriteAllBytes(file, Wav(a, 24000));
            return file;
        }

        // The header is written anew: services that stream do not know the length and leave a wrong one.
        static byte[] Wav(byte[] a, int rate)
        {
            int channels = 1, from = 0, size = a.Length;
            string Tag(int i) => Encoding.ASCII.GetString(a, i, 4);
            if (a.Length > 44 && Tag(0) == "RIFF")
            {
                size = 0;
                for (int i = 12; i + 8 <= a.Length;)
                {
                    long n = BitConverter.ToUInt32(a, i + 4);
                    if (Tag(i) == "fmt ") { channels = BitConverter.ToInt16(a, i + 10); rate = BitConverter.ToInt32(a, i + 12); if (BitConverter.ToInt16(a, i + 22) != 16) throw new Problem("WAV"); }
                    if (Tag(i) == "data") { from = i + 8; size = (int)Math.Min(n, a.Length - from); break; }
                    if (i + 8 + n + n % 2 > a.Length) break;
                    i += (int)(8 + n + n % 2);
                }
            }
            size -= size % (channels * 2);
            if (size < 200) throw new Problem(T("The service sent no audio.", "El servicio no envió audio."));
            using (var m = new MemoryStream()) using (var w = new BinaryWriter(m))
            {
                w.Write(Encoding.ASCII.GetBytes("RIFF")); w.Write(36 + size); w.Write(Encoding.ASCII.GetBytes("WAVEfmt ")); w.Write(16); w.Write((short)1); w.Write((short)channels);
                w.Write(rate); w.Write(rate * channels * 2); w.Write((short)(channels * 2)); w.Write((short)16); w.Write(Encoding.ASCII.GetBytes("data")); w.Write(size); w.Write(a, from, size);
                return m.ToArray();
            }
        }
    }
}
