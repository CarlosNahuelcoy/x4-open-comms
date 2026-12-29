using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using static OpenComms.Lang;

namespace OpenComms
{
    // Player2: the AI recommended to start (the others, in Ai.cs). The key is kept in the same file the mod uses, and it is only sent to Player2.
    static class Player2
    {
        const string Web = "https://api.player2.game/v1", App = "http://127.0.0.1:4315/v1";
        static string KeyFile => Paths.InData("player2_session.txt");
        public static string Key => Paths.ReadText(KeyFile).Trim();
        public static bool Connected => Key.Length > 0;

        static async Task<KeyValuePair<int, string>> Send(HttpMethod method, string url, string id, string key, object body, double seconds, CancellationToken stop)
        {
            using (var http = Net.Client(seconds)) using (var r = new HttpRequestMessage(method, url))
            {
                r.Headers.TryAddWithoutValidation("player2-game-key", id);
                if (!string.IsNullOrEmpty(key)) r.Headers.TryAddWithoutValidation("Authorization", "Bearer " + key);
                if (body != null) r.Content = new StringContent(Json.Write(body), Encoding.UTF8, "application/json");
                using (var a = await http.SendAsync(r, stop).ConfigureAwait(false)) return new KeyValuePair<int, string>((int)a.StatusCode, await a.Content.ReadAsStringAsync().ConfigureAwait(false));
            }
        }
        static string KeyIn(string body) => Json.Read(body).Str("p2Key", "p2_key");
        static void Save(string key) => Paths.WriteText(KeyFile, key);

        // The desktop app approves by itself if it is open; without it, the browser. show: the page and the code to approve.
        public static async Task Connect(string id, Action<string, string> show, CancellationToken stop)
        {
            if (id == null) throw new Problem(T("This build does not have the mod's Player2 id: use the published one.", "Esta compilación no tiene el id de Player2 del mod: usa la publicada."));
            try
            {
                var a = await Send(HttpMethod.Post, App + "/login/web/" + id, id, "", new Dictionary<string, object>(), 4, stop).ConfigureAwait(false);
                if (a.Key == 200 && KeyIn(a.Value).Length > 0) { Save(KeyIn(a.Value)); return; }
            }
            catch (Exception) when (!stop.IsCancellationRequested) { }
            KeyValuePair<int, string> r;
            try { r = await Send(HttpMethod.Post, Web + "/login/device/new", id, "", new Dictionary<string, object> { ["client_id"] = id }, 20, stop).ConfigureAwait(false); }
            catch (HttpRequestException e) { throw new Problem(T("Player2 cannot be reached: {0}", "No se llega a Player2: {0}", Net.Why(e))); }
            var d = Json.Read(r.Value); var code = d.Str("deviceCode", "device_code");
            if (r.Key != 200 || code == "") throw new Problem(T("Player2 did not answer as expected (HTTP {0}).", "Player2 no respondió como se esperaba (HTTP {0}).", r.Key));
            var url = d.Str("verificationUriComplete", "verification_uri_complete", "verificationUri", "verification_uri");
            show(url.StartsWith("https://") ? url : "https://player2.game", d.Str("userCode", "user_code"));
            double every = Math.Max(1, d.Num(5, "interval")); var end = DateTime.UtcNow.AddSeconds(Math.Max(30, d.Num(600, "expiresIn", "expires_in")));
            while (DateTime.UtcNow < end)
            {
                await Task.Delay(TimeSpan.FromSeconds(every), stop).ConfigureAwait(false);
                try { r = await Send(HttpMethod.Post, Web + "/login/device/token", id, "", new Dictionary<string, object> { ["client_id"] = id, ["device_code"] = code, ["grant_type"] = "urn:ietf:params:oauth:grant-type:device_code" }, 20, stop).ConfigureAwait(false); }
                catch (Exception) when (!stop.IsCancellationRequested) { continue; }
                if (r.Key == 200 && KeyIn(r.Value).Length > 0) { Save(KeyIn(r.Value)); return; }
                var error = Json.Read(r.Value).Str("error");
                if (error == "access_denied") throw new Problem(T("Access denied in Player2.", "Acceso denegado en Player2."));
                if (error == "expired_token") break;
                if (error == "slow_down") every += 5;
            }
            throw new Problem(T("The code expired. Try again.", "El código venció. Inténtalo de nuevo."));
        }

        // As long as what the mod sends in the game: with another mod, a short test passed and the real thing failed.
        static readonly string Situation = string.Concat(Enumerable.Range(1, 40).Select(i =>
            "Contact " + i + ": " + new[] { "Argon freighter, neutral, carrying energy cells", "Teladi miner, friendly, full of ore", "Paranid patrol frigate, neutral, on its route", "unknown fighter, far away, not hostile" }[i % 4] + ", " + (i * 1.7).ToString("0.0", System.Globalization.CultureInfo.InvariantCulture) + " km from the ship.\n"));

        public static string TestSystem => "You are Betty, the computer of the player's spaceship in the game X4: Foundations: calm, precise, dry humour. This is a test before the game starts: the ship is docked and everything is quiet. Answer in English, in one or two short sentences, only with what you say aloud.\nWhat the ship sees now:\n" + Situation;
        public static string Said(Dictionary<string, object> choice)
        {
            var answer = System.Text.RegularExpressions.Regex.Replace((choice.Get("message") as Dictionary<string, object>).Str("content"), "(?s)^.*</think>", "").Trim();
            return System.Text.RegularExpressions.Regex.Replace(answer, "^Betty:\\s*", "").Trim('"', ' ');
        }

        public static async Task<Tuple<string, double>> Talk(string id, string text, CancellationToken stop)
        {
            if (!Connected) throw new Problem(T("Connect Player2 first.", "Conecta primero Player2."));
            var body = new Dictionary<string, object>
            {
                ["stream"] = false,
                ["messages"] = new object[]
                {
                    new Dictionary<string, object> { ["role"] = "system", ["content"] = TestSystem },
                    new Dictionary<string, object> { ["role"] = "user", ["content"] = text },
                },
            };
            for (int attempt = 1; ; attempt++)
            {
                var clock = Stopwatch.StartNew(); KeyValuePair<int, string> r;
                try { r = await Send(HttpMethod.Post, Web + "/chat/completions", id ?? "", Key, body, 60, stop).ConfigureAwait(false); }
                catch (Exception e) when (!stop.IsCancellationRequested) { throw new Problem(T("Player2 cannot be reached: {0}", "No se llega a Player2: {0}", Net.Why(e))); }
                if (r.Key >= 500 && attempt < 3) { await Task.Delay(2000, stop).ConfigureAwait(false); continue; }
                if (r.Key == 401 || r.Key == 403) throw new Problem(T("Player2 no longer accepts this session: connect again.", "Player2 ya no acepta esta sesión: conéctate de nuevo."));
                if (r.Key == 402 || r.Key == 429) throw new Problem(T("Player2 says there is no credit left, or too many requests. Look at your account in player2.game.", "Player2 dice que no queda crédito o que hay demasiadas peticiones. Mira tu cuenta en player2.game."));
                var answer = Said((Json.Read(r.Value).Get("choices") as object[])?.FirstOrDefault() as Dictionary<string, object>);
                if (r.Key != 200 || answer == "") throw new Problem(T("Player2 is having trouble (HTTP {0}). Try later.", "Player2 tiene problemas (HTTP {0}). Prueba más tarde.", r.Key));
                return Tuple.Create(answer, clock.Elapsed.TotalSeconds);
            }
        }
    }
}
