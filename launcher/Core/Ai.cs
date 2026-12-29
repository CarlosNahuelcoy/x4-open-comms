using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Net.Http;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using static OpenComms.Lang;

namespace OpenComms
{
    class AiService { public string Id, Name, Url, Model, Spare, Page; public Dictionary<string, object> Extra; public int Limit; }

    // The AI that writes what they say: Player2 or any service with an OpenAI-style /chat/completions. The same list and rules as
    // the mod (AI, in betty_ai.lua), so that a test here means that it will work in the game.
    static class Ai
    {
        static Dictionary<string, object> One(string key, object value) => new Dictionary<string, object> { [key] = value };
        public static readonly AiService[] All =
        {
            new AiService { Id = "player2", Name = "Player2", Page = "https://player2.game" },
            new AiService { Id = "gemini", Name = "Gemini", Url = "https://generativelanguage.googleapis.com/v1beta/openai", Model = "gemini-3.5-flash-lite", Spare = "gemini-flash-latest", Extra = One("reasoning_effort", "minimal"), Page = "https://aistudio.google.com/apikey" },
            new AiService { Id = "openai", Name = "OpenAI", Url = "https://api.openai.com/v1", Model = "gpt-6-luna", Extra = One("reasoning_effort", "none"), Page = "https://platform.openai.com/api-keys" },
            new AiService { Id = "openrouter", Name = "OpenRouter", Url = "https://openrouter.ai/api/v1", Model = "openrouter/free", Extra = One("reasoning", One("effort", "low")), Limit = 4000, Page = "https://openrouter.ai/settings/keys" },
            new AiService { Id = "groq", Name = "Groq", Url = "https://api.groq.com/openai/v1", Model = "openai/gpt-oss-120b", Extra = One("reasoning_effort", "low"), Page = "https://console.groq.com/keys" },
            new AiService { Id = "deepseek", Name = "DeepSeek", Url = "https://api.deepseek.com", Model = "deepseek-flash", Extra = One("thinking", One("type", "disabled")), Page = "https://platform.deepseek.com/api_keys" },
            new AiService { Id = "local", Name = "Ollama / LM Studio", Extra = One("reasoning_effort", "none") },
            new AiService { Id = "custom", Name = "" },
        };
        public static AiService Now => All.FirstOrDefault(s => s.Id == Settings.Get("ai_service")) ?? All[0];
        public static string Title(AiService s) => s.Id != "custom" ? s.Name
            : Regex.Match(Settings.Get("ai_url_custom"), @"^\s*https?://([^/\s]+)") is Match m && m.Success ? m.Groups[1].Value : T("Other AI service", "Otro servicio de IA");
        public static string KeyName(string id) => id == "openai" ? "openaichat" : id;
        static string Key(AiService s)
        {
            var k = Settings.Key(KeyName(s.Id));
            return k == "" && s.Id == "openai" && Settings.Get("openai_url").StartsWith("https://api.openai.com") ? Settings.Key("openai") : k;
        }
        static string Chosen(string key) { var v = Regex.Replace(Settings.Get(key), @"\s+", ""); return v == "" || v == "auto" || v == "none" || v == "https://" ? null : v; }
        static string Url(AiService s)
        {
            if (s.Url != null) return s.Url;
            var u = Chosen("ai_url_" + s.Id); if (u == null) return null;
            if (!Regex.IsMatch(u, "^https?://")) u = "http://" + u;
            return Regex.Replace(Regex.Replace(u.TrimEnd('/'), "/chat/completions$", ""), "^(https?://)localhost", "${1}127.0.0.1");
        }

        // what is missing, in words; null = nothing
        public static string Missing()
        {
            var s = Now;
            if (s.Id == "player2") return Player2.Connected ? null : T("Connect Player2 first.", "Conecta primero Player2.");
            if (s.Id == "custom") return Url(s) == null ? T("Write the address of your service in Settings.", "Escribe la dirección de tu servicio en Ajustes.")
                : Chosen("ai_model_custom") == null ? T("Write the name of its model in Settings.", "Escribe el nombre de su modelo en Ajustes.") : null;
            return s.Id != "local" && Key(s) == "" ? T("{0} needs a key: save it in Settings.", "{0} necesita una clave: guárdala en Ajustes.", s.Name) : null;
        }

        public static async Task<Tuple<string, double>> Talk(string id, string text, CancellationToken stop)
        {
            var s = Now; if (s.Id == "player2") return await Player2.Talk(id, text, stop).ConfigureAwait(false);
            var missing = Missing(); if (missing != null) throw new Problem(missing);
            string url = Url(s), key = Key(s), model = Chosen("ai_model_" + s.Id) ?? s.Model;
            if (s.Id == "local" && (url == null || model == null))
            {
                var found = await Local(url, stop).ConfigureAwait(false);
                if (found == null) throw new Problem(T("There is no model on this PC: open Ollama or LM Studio with one loaded, or write its address in Settings.", "No hay un modelo en esta PC: abre Ollama o LM Studio con uno cargado, o escribe su dirección en Ajustes."));
                url = found[0]; model = model ?? found[1];
            }
            bool extra = s.Extra != null, strict = false; int limit = s.Limit, tries = 0;
            for (; ; )
            {
                var system = Player2.TestSystem;
                var body = new Dictionary<string, object> { ["model"] = model, ["stream"] = false, ["messages"] = strict
                    ? new object[] { Turn("user", system + "\n\n" + text) } : new object[] { Turn("system", system), Turn("user", text) } };
                if (extra) foreach (var p in s.Extra) body[p.Key] = p.Value;
                if (limit > 0) body["max_tokens"] = limit;
                var clock = Stopwatch.StartNew(); int code; string answer;
                try
                {
                    using (var http = Net.Client(120)) using (var r = new HttpRequestMessage(HttpMethod.Post, url + "/chat/completions"))
                    {
                        if (key != "") r.Headers.TryAddWithoutValidation("Authorization", "Bearer " + key);
                        r.Content = new StringContent(Json.Write(body), Encoding.UTF8, "application/json");
                        using (var a = await http.SendAsync(r, stop).ConfigureAwait(false)) { code = (int)a.StatusCode; answer = await a.Content.ReadAsStringAsync().ConfigureAwait(false); }
                    }
                }
                catch (Exception e) when (!stop.IsCancellationRequested) { throw new Problem(T("{0} cannot be reached: {1}", "No se llega a {0}: {1}", Title(s), Net.Why(e))); }
                if (code == 200)
                {
                    var choice = (Json.Read(answer).Get("choices") as object[])?.FirstOrDefault() as Dictionary<string, object>;
                    var said = Player2.Said(choice);
                    if (said != "") return Tuple.Create(said, clock.Elapsed.TotalSeconds);
                    if (choice.Str("finish_reason") == "length" && limit > 0 && limit < 12000) { limit = 12000; continue; }
                    throw new Problem(T("{0} answered with nothing. Try again or choose another model.", "{0} respondió vacío. Inténtalo de nuevo o elige otro modelo.", Title(s)));
                }
                bool badKey = code == 401 || code == 403 || code == 400 && Regex.IsMatch(answer, "api[ _]key", RegexOptions.IgnoreCase);
                if (!badKey && (code == 400 || code == 422) && extra) { extra = false; continue; }
                if (!badKey && (code == 400 || code == 422) && !strict) { strict = true; continue; }
                if (code == 404 && s.Spare != null && model == s.Model && Chosen("ai_model_" + s.Id) == null) { model = s.Spare; continue; }
                if (code >= 500 && tries++ < 1) { await Task.Delay(1500, stop).ConfigureAwait(false); continue; }
                throw new Problem((badKey ? T("{0} does not accept the key.", "{0} no acepta la clave.", Title(s))
                    : code == 402 ? T("Your {0} account has no credit left.", "Tu cuenta de {0} se quedó sin crédito.", Title(s))
                    : code == 429 ? T("{0} has reached its limit of messages for now. Wait a little, or choose another model.", "{0} llegó a su límite de mensajes por ahora. Espera un poco, o elige otro modelo.", Title(s))
                    : code == 404 ? T("{0} does not know that model or address.", "{0} no reconoce ese modelo o esa dirección.", Title(s))
                    : T("{0} is having trouble (HTTP {1}).", "{0} tiene problemas (HTTP {1}).", Title(s), code)) + (code == 401 ? "" : Reason(answer, key)));
            }
        }
        static Dictionary<string, object> Turn(string role, string text) => new Dictionary<string, object> { ["role"] = role, ["content"] = text };

        // the service's own words, short and never with the key
        static string Reason(string body, string key)
        {
            var m = Regex.Match(body, "\"message\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\""); if (!m.Success) return "";
            var t = Regex.Replace(m.Groups[1].Value, @"\\.", " "); if (key != "") t = t.Replace(key, "<key>");
            return " (" + (t.Length > 160 ? t.Substring(0, 160) + "..." : t) + ")";
        }

        static async Task<string[]> Local(string url, CancellationToken stop)
        {
            foreach (var u in url != null ? new[] { url } : new[] { "http://127.0.0.1:11434/v1", "http://127.0.0.1:1234/v1" })
                try
                {
                    using (var http = Net.Client(6)) using (var a = await http.GetAsync(u + "/models", stop).ConfigureAwait(false))
                    {
                        if (!a.IsSuccessStatusCode) continue;
                        var list = Json.Read(await a.Content.ReadAsStringAsync().ConfigureAwait(false)).Get("data") as object[] ?? new object[0];
                        var name = list.OfType<Dictionary<string, object>>().Select(m => m.Str("id")).FirstOrDefault(n => n != "" && n.IndexOf("embed", StringComparison.OrdinalIgnoreCase) < 0);
                        if (name != null) return new[] { u, name };
                    }
                }
                catch (Exception) when (!stop.IsCancellationRequested) { }
            return null;
        }
    }
}
