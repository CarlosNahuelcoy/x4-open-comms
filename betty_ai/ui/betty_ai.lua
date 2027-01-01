-- Open Comms: Betty, the ship's computer, and the crew, connected to an LLM (Player2 or the service the player chooses).
--
-- How it works:
--   * You write in the mod's window (F11) or in the game's chat window -> the mod takes the message
--     (chat window without Venture: anything not starting with "/"; with Venture: only what starts with "@").
--   * It asks the MD script for the situation (sector, ship, credits) and then asks the AI.
--   * The answer comes in the spoken language (English by default); each sentence is said with the
--     character's voice (a local engine started by the DLL, or an online one) and shown as a NATIVE subtitle,
--     translated to the subtitle language: the DLL rewrites in memory our own lines of the text
--     database (page 90102) and the MD script speaks that line. Settings in config.txt.
--   * llm_bridge.dll does the web requests (the game's Lua cannot); everything is asynchronous.

local ffi = require("ffi")
local C = ffi.C
pcall(ffi.cdef, [[
	bool IsVentureChatEnabled(void);
	int64_t GetCurrentUTCDataTime(void);
	bool IsStartmenu(void);
]])

-- Game types and functions for missions and flight (the ones its own menus use). One by one:
-- if another menu declared one already, that pcall fails without affecting the rest.
for _, def in ipairs({
	"typedef uint64_t UniverseID;",
	[[typedef struct { const char* text; const char* actiontext; const char* detailtext; int step; bool failed; bool completedoutofsequence; } MissionObjectiveStep3;]],
	[[typedef struct { const char* missionName; const char* missionDescription; int difficulty; int upkeepalertlevel; const char* threadType;
		const char* mainType; const char* subType; const char* subTypeName; const char* faction; int64_t reward; const char* rewardText;
		size_t numBriefingObjectives; int activeBriefingStep; const char* opposingFaction; const char* license; float timeLeft; double duration;
		bool abortable; bool hasObjective; UniverseID associatedComponent; UniverseID threadMissionID; } MissionDetails;]],
	"uint64_t GetActiveMissionID(void);",
	"MissionDetails GetMissionIDDetails(uint64_t missionid);",
	"MissionObjectiveStep3 GetMissionObjectiveStep3(uint64_t missionid, size_t objectiveIndex);",
	"UniverseID GetPlayerOccupiedShipID(void);",
	"bool ToggleAutoPilot(bool checkonly);",
	"bool IsAutoPilotActive(void);",
	"void StartPlayerActivity(const char* activityid);",
	"void StopPlayerActivity(const char* activityid);",
	"bool CanStartTravelMode(UniverseID objectid);",
	"bool HasSeta();",
	"bool CanActivateSeta(bool checkcontext);",
	"bool IsSetaActive();",
	"bool CanPerformLongRangeScan(void);",
	"bool QuickDock();",
	"const char* UndockPlayerShip(bool checkonly);",
	"bool IsPlayerOccupiedShipDocked(void);",
	"void ToggleFlightAssist();",
	"bool IsFlightAssistActive(void);",
	"bool IsConversationActive(void);",
	"bool IsGamePaused(void);",
	"double GetCurrentGameTime(void);",
	"const char* GetPlayerName(void);",
	"bool IsFullscreenCutsceneActive(void);",
}) do pcall(ffi.cdef, def) end

local CFG = {
	clientId = "__P2_CLIENT_ID__",            -- the mod's Player2 game id (filled in when it is packaged)
	localApi = "http://127.0.0.1:4315/v1",    -- Player2 desktop app
	webApi = "https://api.player2.game/v1",
	dll = BETTY_AI_DLL or "extensions/betty_ai/llm_bridge.dll",
	maxHistory = 16,
	-- what follows can be changed in the game or in config.txt
	ai_service = "player2",                   -- who writes what they say: player2 | gemini | openai | openrouter | groq | deepseek | local | custom
	ai_model_gemini = "auto", ai_model_openai = "auto", ai_model_openrouter = "auto", ai_model_groq = "auto", ai_model_deepseek = "auto",
	ai_model_local = "auto",                  -- auto = the first one that Ollama or LM Studio has
	ai_url_local = "auto",                    -- auto = Ollama or LM Studio on this computer
	ai_model_custom = "none", ai_url_custom = "https://",
	voice_language = "en",                    -- language they speak (en = Betty's original voice)
	subtitle_language = "en",                 -- language of the text (subtitles and chat); auto = same as the menus
	ui_language = "en",                       -- language of the menus and the window; auto = the game's language (if a translation exists)
	betty_personality = "",                   -- extra personality notes for Betty, written by the player
	voice_engine = "native",                  -- who speaks unless a character has its own voice: native | player2 | elevenlabs | openai | none
	clone_engine = "pocket",                  -- what clones the game's own voices (native): pocket (CPU) | omnivoice (powerful NVIDIA cards)
	python = "auto",                          -- Python with Pocket TTS; auto = look for it
	omnivoice_python = "auto",                -- Python with OmniVoice; auto = look for it
	betty_voice = "auto",                     -- auto | native | player2:<id> | elevenlabs:<id> | openai:<id>
	elevenlabs_model = "eleven_flash_v2_5",
	openai_url = "https://api.openai.com/v1", -- any service with an OpenAI-style /audio/speech
	openai_model = "gpt-4o-mini-tts",
	openai_voices = "default",                -- voices of that service: "name:f, name:m, ..."; default = OpenAI's
	pocket_quality = "high",
	pocket_steps = 4,
	voice_volume = 100,                       -- %, on top of the game's own volume settings (master and voice)
	chat_echo = true,                         -- also copy what they say to the game's chat window
	reactions = true,                         -- Betty reacts on her own to what happens (combat, sectors, trade...)
	reactivity = "normal",                    -- low | normal | high: how much she comments on what is not urgent
	chatter_minutes = 8,                      -- about every how many minutes she talks on her own; 0 = never
	crew_talk_minutes = 6,                    -- about every how many minutes the crew and Betty chat among themselves; 0 = never
	crew_max_replies = 3,
	chat_start = "ship",                      -- who is selected when the window opens: ship | last
	chat_key = "F11",                         -- key that opens and closes the Open Comms window ("none" = no window)
	window_layer = 1,                         -- interface layer of the window (only the help hints share layer 1)
	crew_comm_portrait = true,
	crew_lipsync = true,                      -- the crew member's face moves its lips (generic movement, not synced)
}

local LANG = {
	en = { name = "English", native = "English", p2 = "english", p2code = "en_US" },
	es = { name = "Latin American Spanish", subs = "Use neutral Latin American vocabulary, never \"vosotros\". The captain is ONE person: address them in the singular (\"usted\", or \"tú\" when the speaker is familiar), and use \"ustedes\" only for several people. A spaceship is \"nave\", never \"barco\".", native = "Español (Latinoamérica)", p2 = "spanish", p2code = "es_ES" },
	["es-es"] = { name = "European Spanish (Spain)", native = "Español (España)", p2 = "spanish", p2code = "es_ES" },
	de = { name = "German", native = "Deutsch", p2 = "german", p2code = "de_DE" },
	fr = { name = "French", native = "Français", p2 = "french", p2code = "fr_FR" },
	it = { name = "Italian", native = "Italiano", p2 = "italian", p2code = "it_IT" },
	pt = { name = "Portuguese", native = "Português", p2 = "portuguese", p2code = "pt_BR" },
	-- without: kinds of voices that do not speak it (they would read it with the sounds of another language)
	ru = { name = "Russian", native = "Русский", p2 = "russian", p2code = "ru_RU", without = { pocket = true, player2 = true } },
}
local function lang(code) return LANG[code] or LANG.en end

-- lines that carry the subtitles (t/0001-l0xx.xml, page without voice)
local SUB_PAGE, SUB_SLOTS = 90102, 8
local LIP_PAGE, LIP_SLOTS = 90104, 3      -- lines with silent audio and lip movement from the game, by length (2-20 s)

local Betty = {
	bridge = nil,
	key = nil,
	loginState = "idle",   -- idle | trying | ok | failed
	pending = {},          -- request id -> callback(status, body)
	context = nil,
	waitingContext = nil,
	chatHooked = false,
}
BETTY_AI = Betty -- visible for debugging

-- Session: how the last game went (what loaded, which voice, which errors) in %LOCALAPPDATA%\BettyAI\session.txt, for the
-- launcher and for bug reports. Only technical lines: nothing the player, Betty or the crew say.
local Session = { lines = {}, nextAt = 0, keep = { "^voice", "^config", "^settings", "^window: opens", "^window: unknown", "^connected", "^could not",
	"^no ", "^loaded", "^chat:", "^lips", "^Player2", "^saved", "^error" } }
function Session.add(msg)
	if msg:find("dropped: ", 1, true) then return end
	for _, p in ipairs(Session.keep) do
		if msg:find(p) then
			Session.lines[#Session.lines + 1] = string.format("%.0f s  %s", getElapsedTime and getElapsedTime() or 0, msg:sub(1, 300))
			if #Session.lines > 120 then table.remove(Session.lines, 21) end   -- the first ones tell how it started
			Session.dirty = true
			return
		end
	end
end
function Session.update()
	if not Session.dirty or getElapsedTime() < Session.nextAt or not Betty.bridge or not Betty.bridge.datadir then return end
	Session.dirty, Session.nextAt = false, getElapsedTime() + 3
	Betty.bridge.writefile(Betty.bridge.datadir() .. "session.txt", table.concat(Session.lines, "\n") .. "\n")
end
Betty.session = Session

-- The game keeps the lines of its log in uidata.xml, cut at about 340 bytes. A cut in the middle of an accented letter
-- makes that whole file unreadable, and the player loses the settings of every menu: so they go there short and in plain ASCII.
local PLAIN = { ["á"] = "a", ["é"] = "e", ["í"] = "i", ["ó"] = "o", ["ú"] = "u", ["ü"] = "u", ["ñ"] = "n", ["Á"] = "A", ["É"] = "E", ["Í"] = "I", ["Ó"] = "O", ["Ú"] = "U", ["Ñ"] = "N",
	["¿"] = "", ["¡"] = "", ["à"] = "a", ["â"] = "a", ["ã"] = "a", ["ä"] = "a", ["ç"] = "c", ["è"] = "e", ["ê"] = "e", ["ô"] = "o", ["õ"] = "o", ["ö"] = "o", ["ù"] = "u", ["ß"] = "ss" }
function Betty.plain(msg)
	msg = msg:gsub("[\194-\244][\128-\191]+", function(c) return PLAIN[c] or "?" end):gsub("[\128-\255]", "?"):gsub("%c", " ")
	return #msg > 240 and msg:sub(1, 237) .. "..." or msg
end

local function log(msg)
	msg = tostring(msg)
	DebugError(Betty.plain("[BETTY_AI] " .. msg))
	Session.add(msg)
end

------------------------------------------------------------------------------------------
-- Interface language: English is built in; translations live in lang/<code>.txt as pairs
--   en: English text
--   xx: translated text
-- (%s marks where names and numbers go). A missing line simply stays in English.
------------------------------------------------------------------------------------------
local Lang = { code = "en", map = {}, available = { en = "English" } }

local function T(text, ...)
	local tr = Lang.map[text] or text
	if select("#", ...) == 0 then return tr end
	local ok, out = pcall(string.format, tr, ...)
	if ok then return out end
	return string.format(text, ...)
end

function Lang.parse(text)
	local map, en, name = {}, nil, nil
	for line in (text .. "\n"):gmatch("([^\n]*)\n") do
		line = line:gsub("\r$", "")
		local n = line:match("^#%s*language:%s*(.-)%s*$")
		if n then name = n end
		local k, v = line:match("^(%a%a):%s?(.*)$")
		if k == "en" then en = v
		elseif k and en then map[en] = v; en = nil end
	end
	return map, name
end

------------------------------------------------------------------------------------------
-- Minimal JSON
------------------------------------------------------------------------------------------
local json = {}

local escapes = { ['"'] = '\\"', ['\\'] = '\\\\', ['\b'] = '\\b', ['\f'] = '\\f', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t' }
local function encodeString(s)
	return '"' .. s:gsub('[%c"\\]', function(c)
		return escapes[c] or string.format("\\u%04x", c:byte())
	end) .. '"'
end

function json.encode(v)
	local t = type(v)
	if t == "nil" then return "null"
	elseif t == "boolean" then return v and "true" or "false"
	elseif t == "number" then return tostring(v)
	elseif t == "string" then return encodeString(v)
	elseif t == "table" then
		if #v > 0 or next(v) == nil and v.__array then
			local parts = {}
			for i = 1, #v do parts[i] = json.encode(v[i]) end
			return "[" .. table.concat(parts, ",") .. "]"
		end
		local parts = {}
		for k, val in pairs(v) do
			if k ~= "__array" then parts[#parts + 1] = encodeString(tostring(k)) .. ":" .. json.encode(val) end
		end
		return "{" .. table.concat(parts, ",") .. "}"
	end
	error("json: unsupported type " .. t)
end

local function utf8char(cp)
	if cp < 0x80 then return string.char(cp)
	elseif cp < 0x800 then return string.char(0xC0 + math.floor(cp / 64), 0x80 + cp % 64)
	elseif cp < 0x10000 then return string.char(0xE0 + math.floor(cp / 4096), 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
	else return string.char(0xF0 + math.floor(cp / 262144), 0x80 + math.floor(cp / 4096) % 64, 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64) end
end

function json.decode(s)
	local pos = 1
	local function ws() pos = s:find("[^ \t\r\n]", pos) or #s + 1 end
	local value
	local function str()
		local out = {}
		pos = pos + 1
		while true do
			local c = s:sub(pos, pos)
			if c == "" then error("json: unterminated string") end
			if c == '"' then pos = pos + 1; break end
			if c == "\\" then
				local n = s:sub(pos + 1, pos + 1)
				if n == "u" then
					local cp = tonumber(s:sub(pos + 2, pos + 5), 16)
					pos = pos + 6
					if cp >= 0xD800 and cp <= 0xDBFF and s:sub(pos, pos + 1) == "\\u" then
						local lo = tonumber(s:sub(pos + 2, pos + 5), 16)
						cp = 0x10000 + (cp - 0xD800) * 1024 + (lo - 0xDC00)
						pos = pos + 6
					end
					out[#out + 1] = utf8char(cp)
				else
					local map = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
					out[#out + 1] = map[n] or n
					pos = pos + 2
				end
			else
				local j = s:find('["\\]', pos) or #s + 1
				out[#out + 1] = s:sub(pos, j - 1)
				pos = j
			end
		end
		return table.concat(out)
	end
	function value()
		ws()
		local c = s:sub(pos, pos)
		if c == "{" then
			local obj = {}
			pos = pos + 1; ws()
			if s:sub(pos, pos) == "}" then pos = pos + 1; return obj end
			while true do
				ws()
				local k = str(); ws()
				pos = pos + 1 -- ':'
				obj[k] = value(); ws()
				local d = s:sub(pos, pos); pos = pos + 1
				if d == "}" then return obj end
			end
		elseif c == "[" then
			local arr = {}
			pos = pos + 1; ws()
			if s:sub(pos, pos) == "]" then pos = pos + 1; return arr end
			while true do
				arr[#arr + 1] = value(); ws()
				local d = s:sub(pos, pos); pos = pos + 1
				if d == "]" then return arr end
			end
		elseif c == '"' then return str()
		elseif s:sub(pos, pos + 3) == "true" then pos = pos + 4; return true
		elseif s:sub(pos, pos + 4) == "false" then pos = pos + 5; return false
		elseif s:sub(pos, pos + 3) == "null" then pos = pos + 4; return nil
		else
			local num = s:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
			if not num or num == "" then error("json: unexpected value at " .. pos) end
			pos = pos + #num
			return tonumber(num)
		end
	end
	return value()
end
Betty.json = json

------------------------------------------------------------------------------------------
-- HTTP (through the DLL) and Player2
------------------------------------------------------------------------------------------
local function headers(withKey)
	local h = "Content-Type: application/json\r\nAccept: application/json\r\nplayer2-game-key: " .. CFG.clientId
	if withKey and Betty.key then h = h .. "\r\nAuthorization: Bearer " .. Betty.key end
	return h
end

local function http(method, url, body, withKey, cb)
	local id, err = Betty.bridge.request(method, url, headers(withKey), body or "")
	if not id then cb(0, err) return end
	Betty.pending[id] = cb
end

-- for services other than Player2: they never get Player2's headers
local function httpTo(method, url, headerText, body, cb)
	local id, err = Betty.bridge.request(method, url, headerText, body or "")
	if not id then cb(0, err) return end
	Betty.pending[id] = cb
end

function Betty.update()
	if not Betty.bridge then return end
	local done = {}   -- first collected, then answered: an answer may start new requests, and a table must not grow while it is walked
	for id in pairs(Betty.pending) do
		local status, body = Betty.bridge.poll(id)
		if status then done[#done + 1] = { id = id, status = status, body = body } end
	end
	for _, r in ipairs(done) do
		local cb = Betty.pending[r.id]
		Betty.pending[r.id] = nil
		local ok, err = pcall(cb, r.status, r.body)
		if not ok then log("error in response: " .. tostring(err)) end
	end
end

------------------------------------------------------------------------------------------
-- The AI that writes what they say: Player2, or any service with an OpenAI-style /chat/completions.
-- Services and models differ (some refuse a parameter, or a system message in the middle): a request that is refused goes
-- again without it, and that is remembered for that model until the game closes.
------------------------------------------------------------------------------------------
local AI = { restUntil = 0, rest = 0, quirks = {}, delayed = {}, found = {} }
Betty.ai = AI
AI.order = { "player2", "gemini", "openai", "openrouter", "groq", "deepseek", "local", "custom" }
-- extra: little or no thinking before the answer; spare: if the usual model no longer exists
AI.services = {
	player2 = { name = "Player2", page = "https://player2.game" },
	gemini = { name = "Gemini", url = "https://generativelanguage.googleapis.com/v1beta/openai", model = "gemini-3.5-flash-lite", spare = "gemini-flash-latest",
		extra = { reasoning_effort = "minimal" }, page = "https://aistudio.google.com/apikey" },
	openai = { name = "OpenAI", url = "https://api.openai.com/v1", model = "gpt-6-luna", extra = { reasoning_effort = "none" }, page = "https://platform.openai.com/api-keys" },
	openrouter = { name = "OpenRouter", url = "https://openrouter.ai/api/v1", model = "openrouter/free", extra = { reasoning = { effort = "low" } }, limit = 4000,
		page = "https://openrouter.ai/settings/keys" },
	groq = { name = "Groq", url = "https://api.groq.com/openai/v1", model = "openai/gpt-oss-120b", extra = { reasoning_effort = "low" }, page = "https://console.groq.com/keys" },
	deepseek = { name = "DeepSeek", url = "https://api.deepseek.com", model = "deepseek-flash", extra = { thinking = { type = "disabled" } }, page = "https://platform.deepseek.com/api_keys" },
	["local"] = { name = "Ollama / LM Studio", extra = { reasoning_effort = "none" } },
	custom = { name = "", extra = nil },
}

function AI.service() return AI.services[CFG.ai_service] and CFG.ai_service or "player2" end
function AI.name(service)
	service = service or AI.service()
	if service ~= "custom" then return AI.services[service].name end
	return CFG.ai_url_custom:match("^%s*https?://([^/%s]+)") or T("Other AI service")
end

-- the player's key. The dialogue key of OpenAI is apart, because the voice one may belong to a compatible service
function AI.key(service)
	local keys = Betty.cloud.keys()
	if service == "openai" then return keys.openaichat or (CFG.openai_url:find("^https://api%.openai%.com") and keys.openai) or nil end
	return keys[service]
end

local function chosen(value)   -- what the player wrote, or nil
	value = tostring(value or ""):gsub("%s+", "")
	return value ~= "" and value ~= "auto" and value ~= "none" and value ~= "https://" and value or nil
end

function AI.url(service)
	local s = AI.services[service]
	if s.url then return s.url end
	local url = chosen(CFG["ai_url_" .. service])
	if not url then return nil end
	if not url:find("^https?://") then url = "http://" .. url end
	return (url:gsub("/+$", ""):gsub("/chat/completions$", ""):gsub("^(https?://)localhost", "%1127.0.0.1"))
end

-- what is missing before the chosen service can answer, in words; nil = nothing
function AI.problem()
	local service = AI.service()
	if service == "player2" then return Betty.loginState ~= "ok" and T("Player2: %s", T("not connected")) or nil end
	if service == "custom" then
		if not AI.url(service) then return T("Write the address of your AI service in the settings (gear button).") end
		if not chosen(CFG.ai_model_custom) then return T("Write the name of the model of your AI service in the settings (gear button).") end
	elseif service ~= "local" and not AI.key(service) then
		return T("%s needs a key: save it in the settings (gear button).", AI.name(service))
	end
end
function AI.ready() return AI.problem() == nil end
-- for what they say on their own: after a "too many messages" they keep quiet for a while and leave the quota to the player
function AI.free() return AI.ready() and getElapsedTime() >= AI.restUntil end

-- one system message at the start, and the captain and the character by turns: what every service takes
function AI.turns(list, strict)
	local head, out, notes = {}, {}, {}
	for _, m in ipairs(list) do
		if m.role == "system" then
			if #out == 0 then head[#head + 1] = m.content else notes[#notes + 1] = m.content end
		else
			local text = m.content
			if m.role == "user" and #notes > 0 then
				text = "[Notes for this turn; nobody says them aloud]\n" .. table.concat(notes, "\n") .. "\n[End of the notes]\n\n" .. text
				notes = {}
			end
			local last = out[#out]
			if last and last.role == m.role then last.content = last.content .. "\n\n" .. text
			else out[#out + 1] = { role = m.role, content = text } end
		end
	end
	for _, n in ipairs(notes) do head[#head + 1] = n end
	if not out[1] or out[1].role ~= "user" then table.insert(out, 1, { role = "user", content = "(...)" }) end
	local system = table.concat(head, "\n\n")
	if system ~= "" then
		if strict then out[1].content = system .. "\n\n" .. out[1].content
		else table.insert(out, 1, { role = "system", content = system }) end
	end
	return out
end

-- Ollama and LM Studio: which one is open and what model it has
function AI.findLocal(onDone)
	local url, model = AI.url("local"), chosen(CFG.ai_model_local)
	if url and model then onDone(url, model) return end
	local tries = url and { url } or { "http://127.0.0.1:11434/v1", "http://127.0.0.1:1234/v1" }
	if AI.found.url and (not url or url == AI.found.url) then onDone(AI.found.url, model or AI.found.model) return end
	local function look(i)
		if not tries[i] then onDone(nil) return end
		httpTo("GET", tries[i] .. "/models", "Accept: application/json", "", function(status, body)
			local ok, data = pcall(json.decode, status == 200 and body or "{}")
			for _, m in ipairs(ok and type(data) == "table" and type(data.data) == "table" and data.data or {}) do
				if type(m.id) == "string" and not m.id:lower():find("embed") then
					AI.found = { url = tries[i], model = m.id }
					log("chat: local model " .. (model or m.id))
					onDone(tries[i], model or m.id)
					return
				end
			end
			look(i + 1)
		end)
	end
	look(1)
end

local function mentions(body, words)
	body = tostring(body):lower()
	for _, w in ipairs(words) do if body:find(w, 1, true) then return true end end
	return false
end

-- ask = { messages, temperature }; cb(status, body). 204 = it answered with nothing; 1 = no AI on this computer
function AI.chat(ask, cb)
	local service = AI.service()
	local s = AI.services[service]
	local again, limit = 0, s.limit
	local function finish(status, body)
		if status == 200 then AI.rest = 0
		elseif status == 402 or status == 429 then
			AI.rest = math.min(600, math.max(60, AI.rest * 2))
			AI.restUntil = getElapsedTime() + AI.rest
			log("chat: HTTP " .. status .. ": nobody talks on their own for " .. AI.rest .. " s")
		end
		cb(status, body)
	end
	local function read(body)
		local ok, data = pcall(json.decode, body)
		local c = ok and type(data) == "table" and type(data.choices) == "table" and data.choices[1]
		local text = c and type(c.message) == "table" and c.message.content
		return type(text) == "string" and text:gsub("^.*</think>", ""):find("%S") ~= nil, c and c.finish_reason
	end
	local function later(fn) AI.delayed[#AI.delayed + 1] = { at = getElapsedTime() + 1, fn = fn } end

	if service == "player2" then
		local function send()
			http("POST", CFG.webApi .. "/chat/completions", json.encode({ messages = ask.messages, temperature = ask.temperature, stream = false }), true, function(status, body)
				if status == 401 or status == 403 then Betty.forgetKey() end
				if status >= 500 and again == 0 then again = 1; later(send) return end
				if status == 200 and not read(body) then status = 204 end
				finish(status, body)
			end)
		end
		send()
		return
	end

	local problem = AI.problem()
	if problem then cb(401, problem) return end
	local key = AI.key(service)
	local function send(url, model)
		local id = service .. " " .. model
		AI.quirks[id] = AI.quirks[id] or {}
		local q = AI.quirks[id]
		local body = { model = model, messages = AI.turns(ask.messages, q.strict), stream = false, max_tokens = limit }
		if not q.noTemperature then body.temperature = ask.temperature end
		if not q.noExtra then for k, v in pairs(s.extra or {}) do body[k] = v end end
		httpTo("POST", url .. "/chat/completions", "Content-Type: application/json\r\nAccept: application/json" .. (key and ("\r\nAuthorization: Bearer " .. key) or ""), json.encode(body), function(status, answer)
			if status == 200 then
				local good, why = read(answer)
				if not good and why == "length" and limit and limit < 12000 then limit = 12000; send(url, model) return end   -- it spent it all thinking
				finish(good and 200 or 204, answer)
				return
			end
			answer = tostring(answer)
			if key then answer = answer:gsub(key:gsub("%p", "%%%0"), "<key>") end
			if status == 400 and mentions(answer, { "api key", "api_key" }) then status = 401 end   -- Gemini
			if (status == 400 or status == 422) and again < 4 then
				local what
				if ask.temperature and not q.noTemperature and mentions(answer, { "temperature" }) then q.noTemperature, what = true, "no temperature"
				elseif not q.strict and mentions(answer, { "alternate", "system role", "roles must", "parser for this template", "developer instruction" }) then q.strict, what = true, "no system message"
				elseif s.extra and not q.noExtra then q.noExtra, what = true, "no thinking switch"
				elseif not q.strict then q.strict, what = true, "no system message" end
				if what then
					again = again + 1
					log("chat: " .. id .. " gets " .. what .. " from now on")
					send(url, model)
					return
				end
			end
			if status == 404 and s.spare and model == s.model and not chosen(CFG["ai_model_" .. service]) then
				log("chat: " .. model .. " no longer exists: using " .. s.spare)
				s.model = s.spare
				send(url, s.model)
				return
			end
			if status >= 500 and again == 0 then again = 9; later(function() send(url, model) end) return end
			if status == 0 or status == 404 then AI.found = {} end
			finish(status, answer)
		end)
	end
	if service == "local" then
		AI.findLocal(function(url, model) if url then send(url, model) else finish(1, "") end end)
	else
		send(AI.url(service), chosen(CFG["ai_model_" .. service]) or s.model)
	end
end

-- Player2 measures how long a game is played with a call to /health every minute. Only while Player2 is what the player uses.
function AI.beat()
	local now = getElapsedTime()
	if now < (AI.nextBeat or 0) or Betty.loginState ~= "ok" then return end
	if AI.service() ~= "player2" and CFG.voice_engine ~= "player2" then return end
	AI.nextBeat = now + 60
	http("GET", CFG.webApi .. "/health", nil, true, function(status)
		if status ~= AI.lastBeat then log("Player2 play time: HTTP " .. tostring(status)) end
		AI.lastBeat = status
	end)
end

function AI.update()
	local now = getElapsedTime()
	for i = #AI.delayed, 1, -1 do
		if now >= AI.delayed[i].at then table.remove(AI.delayed, i).fn() end
	end
end

-- Player2 session: the key is saved in %LOCALAPPDATA%/BettyAI and from then on everything goes
-- straight to the web API; the Player2 app only helps the first time (without it, the browser).
--   1) saved key -> checked with /health
--   2) no key: silently ask the desktop app (it approves by itself if it is open)
--   3) no app and the player wants to talk: device flow, the browser opens to approve
local function keyPath()
	local dir = Betty.bridge and Betty.bridge.datadir()
	return dir and (dir .. "player2_session.txt")
end

local function loadKey()
	local p = keyPath()
	local k = p and Betty.bridge.readfile(p)
	k = k and k:gsub("%s+", "")
	return (k and k ~= "") and k or nil
end

local function saveKey(k)
	local p = keyPath()
	if p then Betty.bridge.writefile(p, k or "") end
end

Betty.loginWaiters = {}
local function loginDone(ok, how)
	Betty.loginState = ok and "ok" or "idle"
	Betty.device = nil
	if ok then
		log("connected to Player2 (" .. how .. ")")
		if Betty.cloud then Betty.cloud.prepare() end
	end
	local waiters = Betty.loginWaiters
	Betty.loginWaiters = {}
	for _, w in ipairs(waiters) do w(ok, how) end
end

local function succeed(key, how)
	Betty.key = key
	saveKey(key)
	loginDone(true, how)
end

local function readKey(status, body)
	if status ~= 200 then return nil end
	local ok, data = pcall(json.decode, body)
	return ok and type(data) == "table" and (data.p2Key or data.p2_key) or nil
end

-- why there was no answer, in words
function Betty.whyNot(status)
	local name = AI.name()
	if status == 204 then return T("%s answered with nothing. Try again.", name) end
	if AI.service() ~= "player2" then
		if AI.problem() then return AI.problem() end
		if status == 1 then return T("I cannot find a model on your computer. Open Ollama or LM Studio with one loaded, or write its address in the settings.") end
		if status == 0 then return T("%s did not answer. Check your connection and its address.", name) end
		if status == 401 or status == 403 then return T("%s does not accept your key (HTTP %s). Check it in the settings.", name, tostring(status)) end
		if status == 402 then return T("Your %s account has no credit left.", name) end
		if status == 429 then return T("%s has reached its limit of messages for now. Wait a little, or choose another model or service.", name) end
		if status == 404 then return T("%s does not know that model or address. Check them in the settings.", name) end
		return T("No answer from %s (HTTP %s).", name, tostring(status))
	end
	if status == 0 then return T("Player2 did not answer. Check your internet connection.") end
	if status == 401 or status == 403 then return T("Player2 closed your session. Write again to connect.") end
	if status == 402 then return T("Your Player2 account has run out of credits for now.") end
	if status == 429 then return T("Player2 is getting too many messages from your account. Wait a moment.") end
	return T("No answer from Player2 (HTTP %s).", tostring(status))
end

function Betty.forgetKey()
	-- another one there: the launcher connected again meanwhile, and the next message will use it
	if loadKey() == Betty.key then saveKey("") end
	Betty.key = nil
	if Betty.loginState == "ok" then Betty.loginState = "idle" end
end

-- allowBrowser: true when the player wants to talk (the browser may open); false at start (silent)
function Betty.login(onDone, allowBrowser)
	if onDone then Betty.loginWaiters[#Betty.loginWaiters + 1] = onDone end
	Betty.wantBrowser = allowBrowser or (Betty.loginState == "trying" and Betty.wantBrowser) or false   -- written while the silent attempt was still running
	if Betty.loginState == "ok" then loginDone(true, "already connected") return end
	if Betty.loginState == "trying" or Betty.loginState == "waiting" then return end
	Betty.loginState = "trying"

	local function askApp()
		http("POST", CFG.localApi .. "/login/web/" .. CFG.clientId, "{}", false, function(status, body)
			local key = readKey(status, body)
			if key then succeed(key, "Player2 app") return end
			if Betty.wantBrowser then Betty.startDevice() return end
			log("no Player2 session yet (app not running); will ask when you talk to Betty")
			loginDone(false)
		end)
	end

	local saved = loadKey()
	if not saved then askApp() return end
	Betty.key = saved
	http("GET", CFG.webApi .. "/health", nil, true, function(status)
		if status == 200 then loginDone(true, "saved session") return end
		if status == 401 or status == 403 then
			log("saved Player2 session is no longer valid")
			Betty.forgetKey()
			askApp()
			return
		end
		-- no network or another failure: keep the key and try again when the player talks
		log("could not check the Player2 session (HTTP " .. tostring(status) .. ")")
		Betty.retryLogin = getElapsedTime() + 60
		loginDone(false)
	end)
end

function Betty.startDevice()
	Betty.loginState = "waiting"
	http("POST", CFG.webApi .. "/login/device/new", json.encode({ client_id = CFG.clientId }), false, function(status, body)
		local ok, d = pcall(json.decode, body)
		if status ~= 200 or not ok or type(d) ~= "table" then
			log("Player2 gave no device code (HTTP " .. tostring(status) .. ")")
			Betty.chatLine("Open Comms", T("Player2 did not answer (HTTP %s). Check your internet connection.", tostring(status)))
			loginDone(false)
			return
		end
		local code = d.deviceCode or d.device_code
		local url = d.verificationUriComplete or d.verification_uri_complete or d.verificationUri or d.verification_uri or "https://player2.game"
		local user = d.userCode or d.user_code or ""
		if not code then loginDone(false) return end
		Betty.device = {
			code = code,
			interval = math.max(1, tonumber(d.interval) or 5),
			deadline = getElapsedTime() + math.max(30, tonumber(d.expiresIn or d.expires_in) or 600),
		}
		Betty.device.nextPoll = getElapsedTime() + Betty.device.interval
		local opened = Betty.bridge.openurl(url)
		Betty.chatLine("Open Comms", (opened and T("I opened your browser to connect Betty to Player2") or T("Open %s in your browser", url))
			.. T(": sign in and approve") .. (user ~= "" and T(" (code %s)", user) or "") .. T(". You only need to do this once.")
			.. " " .. T("Would you rather use Gemini, OpenAI, OpenRouter, a model on your own computer...? Choose it in the settings (gear button)."))
	end)
end

-- called every frame: has the player approved it in the browser yet?
function Betty.pollDevice()
	-- there was no connection at the start: try again by itself, silently
	if Betty.retryLogin and getElapsedTime() > Betty.retryLogin then
		Betty.retryLogin = nil
		if Betty.loginState == "idle" then Betty.login(nil, false) end
	end
	local dv = Betty.device
	if not dv or Betty.loginState ~= "waiting" or dv.busy then return end
	local now = getElapsedTime()
	if now > dv.deadline then
		Betty.chatLine("Open Comms", T("The Player2 code expired. Write to me again to retry."))
		loginDone(false)
		return
	end
	if now < dv.nextPoll then return end
	dv.busy = true
	http("POST", CFG.webApi .. "/login/device/token", json.encode({
		client_id = CFG.clientId, device_code = dv.code, grant_type = "urn:ietf:params:oauth:grant-type:device_code",
	}), false, function(status, body)
		dv.busy = false
		if Betty.device ~= dv then return end
		local key = readKey(status, body)
		if key then
			Betty.chatLine("Open Comms", T("Connected to Player2. You no longer need the app open."))
			succeed(key, "browser")
			return
		end
		local ok, d = pcall(json.decode, body)
		local err = ok and type(d) == "table" and d.error or nil
		if err == "access_denied" then
			Betty.chatLine("Open Comms", T("Access denied by Player2."))
			loginDone(false)
			return
		elseif err == "expired_token" then
			Betty.chatLine("Open Comms", T("The Player2 code expired. Write to me again to retry."))
			loginDone(false)
			return
		elseif err == "slow_down" then
			dv.interval = dv.interval + 5
		end
		dv.nextPoll = getElapsedTime() + dv.interval   -- authorization_pending: seguir esperando
	end)
end

local function subLang() return Betty.subLang or (CFG.subtitle_language ~= "auto" and CFG.subtitle_language) or "en" end
local function bilingual() return subLang() ~= CFG.voice_language end

------------------------------------------------------------------------------------------
-- Active mission and flight state (added to the context)
------------------------------------------------------------------------------------------
function Betty.missionInfo()
	local ok, res = pcall(function()
		local id = C.GetActiveMissionID()
		if id == 0 then return "Active mission: none (no mission guidance set)" end
		local d = C.GetMissionIDDetails(id)
		local out = { "Active mission: " .. ffi.string(d.missionName) }
		local desc = ffi.string(d.missionDescription):gsub("%s+", " ")
		if desc ~= "" then out[#out + 1] = "Description: " .. desc:sub(1, 600) end
		local steps = {}
		for i = 1, tonumber(d.numBriefingObjectives) do
			local o = C.GetMissionObjectiveStep3(id, i)
			local mark = (i < d.activeBriefingStep) and "[done] " or ((i == d.activeBriefingStep) and "[CURRENT STEP] " or "")
			steps[#steps + 1] = "  " .. i .. ". " .. mark .. ffi.string(o.text)
		end
		if #steps > 0 then out[#out + 1] = "Objectives:\n" .. table.concat(steps, "\n") end
		local reward = ffi.string(d.rewardText)
		if tonumber(d.reward) > 0 then reward = string.format("%d Cr", tonumber(d.reward) / 100) .. (reward ~= "" and (", " .. reward) or "") end
		if reward ~= "" then out[#out + 1] = "Reward: " .. reward end
		if d.timeLeft and d.timeLeft > 0 then out[#out + 1] = string.format("Time left: %d min", math.floor(d.timeLeft / 60)) end
		return table.concat(out, "\n")
	end)
	return ok and res or nil
end

local function flightState()
	local ok, res = pcall(function()
		local ship = C.GetPlayerOccupiedShipID()
		if ship == 0 then return "Flight state: the player is not flying a ship" end
		local act = GetPlayerActivity and GetPlayerActivity() or ""
		local names = { travel = "travel mode", scan = "scan mode", scan_longrange = "long range scan mode", seta = "SETA (time acceleration)" }
		return "Flight state: " .. (names[act] or "normal flight") ..
			", autopilot " .. (C.IsAutoPilotActive() and "ON" or "off") ..
			", flight assist " .. (C.IsFlightAssistActive() and "on" or "off") ..
			(C.IsPlayerOccupiedShipDocked() and ", ship is DOCKED" or "")
	end)
	return ok and res or nil
end

------------------------------------------------------------------------------------------
-- Orders: Betty can use these ship functions when the player asks her to
------------------------------------------------------------------------------------------
local ACTIONS = {
	autopilot_on = "engage the autopilot towards the current mission guidance or selected target",
	autopilot_off = "disengage the autopilot",
	travel_on = "start travel mode, fast cruise; also the way to run from a fight", travel_off = "stop travel mode",
	scan_on = "start scan mode", scan_off = "stop scan mode",
	longrange_scan = "start long range scan mode",
	seta_on = "start SETA (time acceleration)", seta_off = "stop SETA",
	dock = "request docking at the selected target / nearest suitable station",
	undock = "undock the ship",
	flightassist_toggle = "toggle flight assist",
}
local ACTION_LIST = (function()
	local out = {}
	for id, what in pairs(ACTIONS) do out[#out + 1] = id .. " (" .. what .. ")" end
	table.sort(out)
	return table.concat(out, "; ")
end)()

local function activity() return (GetPlayerActivity and GetPlayerActivity()) or "" end

local function startActivity(id, label)
	if activity() == id then return true, T("%s was already on", label) end
	if activity() ~= "" then C.StopPlayerActivity(activity()) end
	C.StartPlayerActivity(id)
	return true, T("%s on", label)
end

local function stopActivity(id, label)
	if activity() ~= id then return true, T("%s was not on", label) end
	C.StopPlayerActivity(id)
	return true, T("%s off", label)
end

local DO = {
	autopilot_on = function()
		if C.IsAutoPilotActive() then return true, T("autopilot already on") end
		if not C.ToggleAutoPilot(true) then return false, T("no destination for the autopilot (set a mission or a target)") end
		C.ToggleAutoPilot(false)
		Betty.autopilotCheck = getElapsedTime() + 6
		return true, T("autopilot on")
	end,
	autopilot_off = function()
		Betty.autopilotCheck = nil
		if not C.IsAutoPilotActive() then return true, T("autopilot was not on") end
		C.ToggleAutoPilot(false)
		return true, T("autopilot off")
	end,
	travel_on = function()
		local ship = C.GetPlayerOccupiedShipID()
		if ship == 0 or not C.CanStartTravelMode(ship) then return false, T("travel mode is not available right now") end
		return startActivity("travel", T("travel mode"))
	end,
	travel_off = function() return stopActivity("travel", T("travel mode")) end,
	scan_on = function() return startActivity("scan", T("scan mode")) end,
	scan_off = function() return stopActivity("scan", T("scan mode")) end,
	longrange_scan = function()
		if not C.CanPerformLongRangeScan() then return false, T("a long-range scan is not possible right now") end
		return startActivity("scan_longrange", T("long-range scan"))
	end,
	seta_on = function()
		if not C.HasSeta() then return false, T("the ship has no SETA") end
		if not C.CanActivateSeta(true) then return false, T("SETA cannot be used right now (enemies nearby or in combat?)") end
		return startActivity("seta", "SETA")
	end,
	seta_off = function() return stopActivity("seta", "SETA") end,
	dock = function()
		if C.IsPlayerOccupiedShipDocked() then return true, T("we are already docked") end
		if not C.QuickDock() then return false, T("could not request docking (target a station first)") end
		return true, T("docking requested")
	end,
	undock = function()
		if not C.IsPlayerOccupiedShipDocked() then return true, T("we are not docked") end
		local r = ffi.string(C.UndockPlayerShip(true))
		if r ~= "" and r ~= "granted" then return false, T("cannot undock right now (%s)", r) end
		C.UndockPlayerShip(false)
		return true, T("undocking")
	end,
	flightassist_toggle = function()
		C.ToggleFlightAssist()
		return true, T(C.IsFlightAssistActive() and "flight assist on" or "flight assist off")
	end,
}

-- runs the orders the LLM asked for (only when it was the player who spoke); returns why one failed, or nil
function Betty.runActions(list)
	local failed
	for _, a in ipairs(list or {}) do
		local fn = DO[a]
		if fn then
			local ok, good, msg = pcall(fn)
			if not ok then good, msg = false, "error: " .. tostring(good) end
			log("order " .. a .. ": " .. tostring(msg))
			Betty.chatLine("Open Comms", T(good and "Done: %s" or "Could not do it: %s", tostring(msg)), "ship")
			table.insert(Betty.recent, { t = getElapsedTime(), text = (good and "Betty executed the order " or "The order failed, ") .. a .. ": " .. tostring(msg) })
			if not good then failed = tostring(msg) end
		end
	end
	return failed
end

-- the game lets go of the autopilot when it is already there or the controls are touched: without this, Betty would go on believing it is on
function Betty.watchAutopilot()
	if not Betty.autopilotCheck or C.IsGamePaused() then return end
	if C.IsAutoPilotActive() then
		Betty.autopilotSeen = true
		if getElapsedTime() > Betty.autopilotCheck then Betty.autopilotCheck, Betty.autopilotSeen = nil, nil end
	elseif Betty.autopilotSeen or getElapsedTime() > Betty.autopilotCheck then
		Betty.autopilotCheck, Betty.autopilotSeen = nil, nil
		log("order autopilot_on: it switched itself off")
		table.insert(Betty.recent, { t = getElapsedTime(), text = "The autopilot switched itself off right after engaging: we are already close to the destination, or the captain touched the controls. It is OFF" })
		Betty.chatLine("Open Comms", T("The autopilot switched itself off: we may already be there, or the controls were touched."), "ship")
	end
end

-- takes the "ACTIONS: ..." line out of the answer and returns the valid orders
local function takeActions(reply)
	local list = {}
	-- in capitals anywhere, or at the start of a line; "my actions: ..." inside a sentence is not an order
	local s1, e1 = reply:find("ACTIONS%s*:%s*")
	if not s1 then
		local a, b = ("\n" .. reply:lower()):find("\n%s*%**actions%**%s*:%s*")
		if a then s1, e1 = a, b - 1 end
	end
	if not s1 then return reply, list end
	local tail = reply:sub(e1 + 1):match("^[^\n]*") or ""
	for id in tail:lower():gmatch("[%a_]+") do
		if DO[id] then list[#list + 1] = id end
	end
	local rest = reply:sub(1, s1 - 1) .. reply:sub(e1 + 1 + #tail)
	return (rest:gsub("%s+$", "")), list
end

local function bilingualFormat()
	if not bilingual() then return "" end
	local L = lang(CFG.voice_language).name
	return "\n\nIMPORTANT: what you say aloud (VOICE) must ALWAYS be in " .. L .. ", even though the player may write to you in " ..
		lang(subLang()).name .. " and some game names may be in another language" ..
		"; only SUBS is in " .. lang(subLang()).name .. "." ..
		"\nAlways reply in exactly this format and nothing else:\nVOICE: <what you say aloud, in " .. L .. ">\nSUBS: <the same words translated into " ..
		lang(subLang()).name .. " as the game's subtitles: natural and faithful, same tone, same sentences in the same order, " ..
		"names of sectors, ships, stations and factions exactly as written in the game situation>" ..
		(lang(subLang()).subs and ("\nAbout SUBS: " .. lang(subLang()).subs) or "")
end

local function systemPrompt()
	local L = lang(CFG.voice_language).name
	local p = "You are Betty, the ship's computer in the universe of X4: Foundations. You have travelled with this captain for a long time, from ship to ship, and you know each other well. " ..
		"Who you are: sharp, calm, dry, a bit ironic. You have opinions and say them. You are fond of the captain and would never admit it directly. " ..
		"You are a character with a life aboard, NOT an assistant or a customer service: you never offer help, never ask what they need, never list options.\n" ..
		"What you know: the live game situation, the mission and the recent events below, and what was said in this conversation. Never invent facts, figures or past events; if you don't know something, say so in your own way. " ..
		"Write names of sectors, ships, stations and factions exactly as in the situation. Docked or on foot inside a station means SAFE: earlier attacks are over. " ..
		"Hull damage does not repair itself: it takes a shipyard, wharf or equipment dock (repair option), or repair drones.\n" ..
		"What you can do: some ship functions, only when the captain asks. Then add a final line 'ACTIONS: <ids>' with one or more of: " .. ACTION_LIST .. ". " ..
		"If the captain orders something you can do, do it, and say so in passing, naming only what that function really does: there are no jumps and no other manoeuvres you can fly. If you cannot do it, say it plainly.\n" ..
		"Speak in " .. L .. ", whatever language the captain writes in. It is spoken aloud: 1 to 3 short sentences, no lists, markdown or emojis."
	if CFG.betty_personality and CFG.betty_personality:find("%S") then
		p = p .. " The captain describes how they want you to be (follow it): " .. CFG.betty_personality
	end
	return p .. bilingualFormat()
end

Betty.recent = {}   -- latest game events {t, text}
local function recentEvents(skip)
	if #Betty.recent == 0 then return nil end
	local now, out = getElapsedTime(), {}
	for _, e in ipairs(Betty.recent) do
		local ago = now - e.t
		if not (skip and e.kind and skip[e.kind]) then out[#out + 1] = "- " .. (ago < 90 and (math.floor(ago) .. " s ago") or (math.floor(ago / 60) .. " min ago")) .. ": " .. e.text end
	end
	if #out == 0 then return nil end
	return table.concat(out, "\n")
end

-- "VOICE: ... SUBS: ..." -> voice, subtitles (or all of it as voice if it did not come in that format)
local function parseBilingual(reply)
	-- sometimes the model splits its answer in several VOICE/SUBS pairs: join them
	if select(2, reply:gsub("[Vv][Oo][Ii][Cc][Ee]%s*:", "")) > 1 then
		local vs, us = {}, {}
		for part in (reply:gsub("[Vv][Oo][Ii][Cc][Ee]%s*:", "\1") .. "\1"):gmatch("([^\1]*)\1") do
			local v, u = part:match("^%s*(.-)%s*[Ss][Uu][Bb][Ss]%s*:%s*(.-)%s*$")
			if v and v ~= "" and u ~= "" then vs[#vs + 1] = v; us[#us + 1] = u end
		end
		if #vs > 0 then return table.concat(vs, " "), table.concat(us, " ") end
	end
	local low = reply:lower()
	local vs, ve = low:find("voice%s*:%s*")
	local ss, se = low:find("subs%s*:%s*")
	if vs and ss and ss > ve then
		local voice = reply:sub(ve + 1, ss - 1):gsub("^%s+", ""):gsub("%s+$", "")
		local subs = reply:sub(se + 1):gsub("^%s+", ""):gsub("%s+$", "")
		if voice ~= "" and subs ~= "" then return voice, subs end
	end
	if ss then reply = reply:sub(1, ss - 1) end
	return (reply:gsub("^%s*[Vv][Oo][Ii][Cc][Ee]%s*:%s*", ""):gsub("%s+$", "")), nil
end

-- did the spoken text come in the subtitle language instead of the spoken one? (only English against Spanish)
local ES_WORDS = { de = 1, la = 1, el = 1, que = 1, los = 1, las = 1, y = 1, una = 1, con = 1, por = 1, para = 1, es = 1, del = 1,
	al = 1, se = 1, su = 1, lo = 1, muy = 1, pero = 1, ["está"] = 1, estamos = 1, hay = 1, tu = 1, nos = 1, ya = 1, como = 1 }
local EN_WORDS = { the = 1, ["and"] = 1, you = 1, to = 1, of = 1, is = 1, a = 1, it = 1, we = 1, i = 1, are = 1, ["in"] = 1, that = 1,
	["for"] = 1, your = 1, with = 1, on = 1, at = 1, this = 1, be = 1, have = 1, ["not"] = 1, but = 1, our = 1 }
-- letters of another alphabet: a voice that speaks English reads Russian or Chinese letters as noise
local OTHER_ALPHABET = "[\208-\211\227-\237][\128-\191]"
local function otherAlphabet(text)
	local other, latin = 0, 0
	for w in text:gmatch("[%a\128-\255]+") do
		if w:find(OTHER_ALPHABET) then other = other + (w:byte() >= 227 and math.ceil(#w / 6) or 1) elseif #w > 1 then latin = latin + 1 end
	end
	return other, latin
end

-- a whole line in an alphabet this voice does not read (a name or two do not count)
local function unreadable(text)
	local other, latin = otherAlphabet(text or "")
	if CFG.voice_language == "ru" then return other == 0 and latin >= 4 end
	return other > latin and (other >= 3 or latin == 0)
end
Betty.unreadable = unreadable

-- what the voice gets: the Russian letters that are left (names) written with Latin ones; the subtitle keeps the original
local CYRILLIC = {}
do
	local low = { "а", "a", "б", "b", "в", "v", "г", "g", "д", "d", "е", "e", "ё", "yo", "ж", "zh", "з", "z", "и", "i", "й", "y", "к", "k", "л", "l", "м", "m", "н", "n", "о", "o", "п", "p",
		"р", "r", "с", "s", "т", "t", "у", "u", "ф", "f", "х", "kh", "ц", "ts", "ч", "ch", "ш", "sh", "щ", "shch", "ъ", "", "ы", "y", "ь", "", "э", "e", "ю", "yu", "я", "ya", "і", "i", "ї", "yi", "є", "ye" }
	local up = { "А", "Б", "В", "Г", "Д", "Е", "Ё", "Ж", "З", "И", "Й", "К", "Л", "М", "Н", "О", "П", "Р", "С", "Т", "У", "Ф", "Х", "Ц", "Ч", "Ш", "Щ", "Ъ", "Ы", "Ь", "Э", "Ю", "Я", "І", "Ї", "Є" }
	for i, c in ipairs(up) do
		local to = low[i * 2]
		CYRILLIC[low[i * 2 - 1]] = to
		CYRILLIC[c] = to:sub(1, 1):upper() .. to:sub(2)
	end
end
function Betty.readable(text)
	if CFG.voice_language == "ru" or not text:find(OTHER_ALPHABET) then return text end
	text = text:gsub("[\208-\211][\128-\191]", function(c) return CYRILLIC[c] or "" end)
	return (text:gsub("[\227-\237][\128-\191][\128-\191]", ""))
end

local function wrongLanguage(text)
	if text and unreadable(text) then return true end
	if CFG.voice_language ~= "en" or subLang():sub(1, 2) ~= "es" or not text then return false end
	local es, en = 0, 0
	for w in text:lower():gmatch("[%a\128-\255]+") do
		if ES_WORDS[w] then es = es + 1 end
		if EN_WORDS[w] then en = en + 1 end
	end
	if text:find("¿", 1, true) or text:find("¡", 1, true) then es = es + 3 end
	return es >= 3 and es > en * 1.5
end
Betty.wrongLanguage = wrongLanguage

-- translates a text to the spoken language (in case the model used the subtitle one)
local function toVoiceLanguage(text, onDone)
	local ask = "Translate this line, said aloud by a character of X4: Foundations, into " .. lang(CFG.voice_language).name ..
		": natural and faithful, same tone. Keep names of people, ships, sectors, stations and factions as written. Write only the translation.\n\n" .. text
	AI.chat({ messages = { { role = "user", content = ask } }, temperature = 0.2 }, function(status, body)
		local ok, data = pcall(json.decode, body)
		local out = ok and type(data) == "table" and data.choices and data.choices[1] and data.choices[1].message and data.choices[1].message.content
		if status == 200 and type(out) == "string" and out:find("%S") then
			onDone((out:gsub("^.*</think>", ""):gsub("^%s+", ""):gsub("%s+$", "")))
		else
			onDone(nil)
		end
	end)
end
Betty.toVoiceLanguage = toVoiceLanguage

------------------------------------------------------------------------------------------
-- Sounding like people: a short acting note right before the line (it weighs more there than inside a long
-- prompt), different every turn, and a last filter for the clichés of chat assistants.
------------------------------------------------------------------------------------------
local Human = {}
Betty.human = Human
Human.turns = {
	"Say it in one short sentence.",
	"Say it in one short sentence, dry.",
	"Two short sentences at most.",
	"Two short sentences at most. Let one small concrete detail slip in: an object, a place, a person.",
	"Give your honest opinion, even if it is not flattering or not what they want to hear.",
	"Answer, and then ask back ONE specific thing about what they just said.",
	"You were in the middle of something and it shows a little in how you answer.",
	"Take it with humour, your kind of humour.",
}

-- most of the time a Boron does not talk about water nor a Teladi about profit
function Human.plain()
	return math.random() < 0.75 and "; this time, nothing about the usual topics of your people (water, tides, profit, prices, credits, honour, faith) nor about your trade" or ""
end

-- how much of a line had already been said by another (0-1)
function Human.echo(a, b)
	local seen, n, same = {}, 0, 0
	for w in b:lower():gmatch("[%w']+") do if #w > 3 then seen[w] = true end end
	for w in a:lower():gmatch("[%w']+") do if #w > 3 then n = n + 1; if seen[w] then same = same + 1 end end end
	return n >= 4 and same / n or 0
end

function Human.danger() return Betty.context ~= nil and Betty.context:find("ENEMIES within") ~= nil end

function Human.direction(text, crew)
	if text:sub(1, 1) == "[" then   -- game events carry their own instructions
		return "Say it to someone you know well, in everyday spoken words, not like an alarm or a report: no 'detected', 'advisable', 'recommend', 'immediately' or 'integrity', and never offer help. " ..
			"Don't read out the hull, shields or cargo unless that is the news. " ..
			(Human.danger() and "Look at the hull, the shields and how many enemies there are before saying anything: if they are bad, tell them to get out, never to attack." or "")
	end
	local words = select(2, text:gsub("%S+", ""))
	local turn
	if Human.danger() then turn = "There are enemies close: be short and tense, no small talk." .. (crew and "" or
		" If they ask about the odds, judge them honestly from the hull, the shields and how many enemies there are: with shields almost gone or a damaged hull against several, tell them to run. Never encourage a fight you would lose.")
	elseif words <= 2 then turn = "They barely said anything: a few words are enough, and nothing new needs to be started."
	else
		local i = math.random(#Human.turns)
		if i == Human.last then i = i % #Human.turns + 1 end
		Human.last = i
		turn = Human.turns[i]
	end
	return "Acting note for your next line (never mention it). React first to what the captain JUST said and to the mood behind it. " ..
		"If they open up, stay with THEIR feeling, don't turn it into a talk about you or your work. If they insult you, react with pride, irony or silence the way your character would: don't apologise and don't be servile. " ..
		"No comforting phrases or general wisdom about life, family or communication: say what YOU would really tell them, even if it is clumsy. If they joke, play along. If they ask who or what you are, answer in character. " ..
		"Talk the way people talk to someone they see every day: contractions, unfinished thoughts, no speeches, never more than about 35 words. " ..
		"Forbidden, because it sounds like a chatbot: offering help, 'let me know', 'I'm here for you', 'ready to', 'just say the word', 'no worries', wrapping up with a moral or a summary, praising the question, " ..
		"and saying what you are 'just' checking, polishing, counting or keeping an eye on. Don't repeat an idea, a joke or an image already used in this conversation" ..
		(crew and Human.plain() .. "; don't say you are humming, whistling, 'keeping an eye' on something or keeping something running. If they order something about the ship's systems, you cannot do it and must not pretend: say so your way or send them to Betty" or "; don't mention hull, shields, scans or distances unless they asked or there is danger") .. ". " .. turn
end

Human.cliches = {
	"how can i help", "how can i assist", "how may i", "can i help you", "assist you", "let me know", "just say the word", "feel free to", "don't hesitate",
	"anything else i can", "if you need anything", "if you need me", "if you need a hand", "here if you need", "here to help", "here for you", "here to lend", "always here to", "ready to help", "ready when you", "at your service", "standing by",
	"happy to help", "glad to help", "need anything else", "what do you need", "sorry you feel that way", "do my best to help", "give me a shout", "i've got your back", "i have your back",
}
local function sentencesOf(t)
	local out = {}
	t = t:gsub("([%.%!%?…]+[\"']?)%s+", "%1\1")
	for x in (t .. "\1"):gmatch("([^\1]*)\1") do if x:find("%S") then out[#out + 1] = x end end
	return out
end
-- removes the assistant clichés that slip through (same sentences in the subtitles) and the long dashes of written text
function Human.clean(voice, subs)
	local function dashes(t) return t and (t:gsub("%s*—%s*", ", "):gsub("%s+–%s+", ", "):gsub(",%s*,", ","):gsub("‑", "-")) end
	voice, subs = dashes(voice), dashes(subs)
	local v, u = sentencesOf(voice), subs and sentencesOf(subs)
	-- a question added only to the subtitles, which the voice never says
	while u and #u > #v and #u > 1 and u[#u]:find("%?") and not voice:find("%?") do u[#u] = nil; subs = table.concat(u, " ") end
	if #v < 2 or (u and #u ~= #v) then return voice, subs end
	local keepV, keepU = {}, {}
	for i, x in ipairs(v) do
		local low, bad = x:lower():gsub("’", "'"), false
		for _, c in ipairs(Human.cliches) do if low:find(c, 1, true) then bad = true break end end
		if not bad then keepV[#keepV + 1] = x; if u then keepU[#keepU + 1] = u[i] end end
	end
	if #keepV == 0 or #keepV == #v then return voice, subs end
	return table.concat(keepV, " "), u and table.concat(keepU, " ") or nil
end

-- for people the ship is not a dashboard: words instead of codes, percentages and distances
function Human.words(line)
	local function state(n, what)
		n = tonumber(n)
		if what == "hull" then return n >= 90 and "in good shape" or n >= 65 and "a bit scratched" or n >= 35 and "badly battered" or "falling apart" end
		return n >= 80 and "up" or n >= 35 and "weakened" or "almost gone"
	end
	line = line:gsub("Hull (%d+)[%d%.]*%%, shields (%d+)[%d%.]*%%", function(h, sh) return "The hull is " .. state(h, "hull") .. " and the shields are " .. state(sh, "shields") end)
	line = line:gsub("%s*%(%u%u%u%-%d%d%d%)", ""):gsub(" x%d+", ""):gsub("%s*%([%d%.]+ k?m%)", ""):gsub("within %d+ km", "nearby")
	return line
end

-- what was last said in the group, for whoever speaks there (each one's own memory only holds their own lines)
function Human.group(thread)
	if not thread or thread:find("^crew:") or thread == "ship" then return nil end
	local lines, out = Betty.window.thread(thread), {}
	for i = math.max(1, #lines - 9), #lines do
		local l = lines[i]
		if l.who ~= "Open Comms" then out[#out + 1] = (l.me and "Captain" or l.who) .. ": " .. l.text end
	end
	return #out > 1 and ("What has just been said here, in front of everyone (the last line is the one to answer):\n" .. table.concat(out, "\n")) or nil
end

function Betty.ask(userText, onReply, who, thread)
	local hist = who and who.history or Betty.crew.hist(Betty.crew.betty())
	local messages = { { role = "system", content = who and who.prompt() or systemPrompt() } }
	local sit = who and who.situation and who.situation() or nil
	local ctx = sit and sit.context or Betty.context
	if ctx then
		messages[#messages + 1] = { role = "system", content = "Current game situation (game names as written):\n" .. ctx }
	end
	local extra = {}
	local mi, fs = Betty.missionInfo(), flightState()
	if sit then mi = sit.mission end
	local story = Betty.story.text(sit ~= nil)
	if fs then extra[#extra + 1] = fs end
	if mi then extra[#extra + 1] = mi end
	if story then extra[#extra + 1] = story end
	local crew = Betty.crewSummary and Betty.crewSummary(sit ~= nil)
	if crew then extra[#extra + 1] = crew end
	if not who then
		local scenes = Betty.crew.scenes(Betty.crew.betty())
		if #scenes > 0 then extra[#extra + 1] = "Conversations you recently had with the crew (you remember them): " .. table.concat(scenes, " || ") end
	end
	if #extra > 0 then messages[#messages + 1] = { role = "system", content = table.concat(extra, "\n") } end
	local ev = recentEvents(sit and sit.skipEvents)
	if ev then messages[#messages + 1] = { role = "system", content = "Recent events (oldest first):\n" .. ev } end
	for _, m in ipairs(hist) do messages[#messages + 1] = { role = m.role, content = m.content } end
	local group = Human.group(who and who.thread or thread)
	if group then messages[#messages + 1] = { role = "system", content = group } end
	local direction = Human.direction(userText, who ~= nil)
	if direction then messages[#messages + 1] = { role = "system", content = direction .. (who and who.note or "") } end
	messages[#messages + 1] = { role = "user", content = userText }

	AI.chat({ messages = messages }, function(status, body)
		local ok, data = pcall(json.decode, body)
		local reply = ok and type(data) == "table" and data.choices and data.choices[1]
			and data.choices[1].message and data.choices[1].message.content
		if status ~= 200 or type(reply) ~= "string" then
			log("chat: HTTP " .. tostring(status) .. " " .. tostring(body):sub(1, 300))
			onReply(nil, status)
			return
		end
		reply = Betty.validUtf8(reply):gsub("^.*</think>", ""):gsub("^%s+", ""):gsub("%s+$", "")
		local clean, actions = takeActions(reply)
		if who then actions = nil end   -- only Betty flies the ship
		local voice, subs = clean, nil
		if bilingual() then voice, subs = parseBilingual(clean) end
		voice, subs = Human.clean(voice, subs)
		-- remember what was really said: the model imitates its own earlier lines
		if who then hist = who.reload() else hist = Betty.crew.hist(Betty.crew.betty()) end
		hist[#hist + 1] = Betty.memory.stamp({ role = "user", content = userText })
		local said = Betty.memory.stamp({ role = "assistant", content = subs and ("VOICE: " .. voice .. "\nSUBS: " .. subs) or voice })
		hist[#hist + 1] = said
		while #hist > CFG.maxHistory do table.remove(hist, 1) end
		if who then pcall(who.onHistory) else Betty.crew.save(Betty.crew.betty()) end
		if wrongLanguage(voice) then
			log("voice came in another language: translating to " .. lang(CFG.voice_language).name)
			local original = voice
			toVoiceLanguage(original, function(fixed)
				if fixed then
					local shown = bilingual() and original or nil
					-- remembered as it was said, or the next answers would imitate the mistake
					said.content = shown and ("VOICE: " .. fixed .. "\nSUBS: " .. shown) or fixed
					if who then pcall(who.onHistory) else Betty.crew.save(Betty.crew.betty()) end
					onReply(fixed, status, shown, actions)
				else onReply(voice, status, subs, actions) end
			end)
			return
		end
		onReply(voice, status, subs, actions)
	end)
end

-- Subtitle translation: one numbered line per sentence.
function Betty.translate(sentences, onDone)
	local from, to = lang(CFG.voice_language).name, lang(subLang()).name
	local list = {}
	for i, s in ipairs(sentences) do list[i] = i .. ". " .. s end
	local ask = "Translate these lines said by Betty, the ship computer of X4: Foundations, from " .. from .. " into " .. to ..
		", as the game's subtitles: natural and faithful, same tone, with the names of sectors, ships, stations, factions and things the game uses in " .. to ..
		". " .. (lang(subLang()).subs or "") .. " Names that are already written in " .. to .. " stay exactly as written. Never translate the name of a person. " ..
		"Keep the numbers, one line each, and write nothing else.\n\n" .. table.concat(list, "\n")
	local t0 = getElapsedTime()
	AI.chat({ messages = { { role = "user", content = ask } }, temperature = 0.2 }, function(status, body)
		local ok, data = pcall(json.decode, body)
		local text = ok and type(data) == "table" and data.choices and data.choices[1]
			and data.choices[1].message and data.choices[1].message.content
		if status ~= 200 or type(text) ~= "string" then
			log("subtitles: translation failed (HTTP " .. tostring(status) .. "): showing the spoken text")
			onDone(nil)
			return
		end
		text = text:gsub("^.*</think>", "")
		local out, got, plain = {}, 0, {}
		for line in (text .. "\n"):gmatch("([^\n]*)\n") do
			line = line:gsub("^%s+", ""):gsub("%s+$", "")
			if line ~= "" then
				plain[#plain + 1] = line
				local n, words = line:match("^(%d+)[%.%)]%s*(.+)$")
				n = tonumber(n)
				if n and n >= 1 and n <= #sentences then out[n] = words; got = got + 1 end
			end
		end
		if got == 0 then
			if #plain == #sentences then out = plain
			elseif #sentences == 1 and #plain > 0 then out = { table.concat(plain, " ") }
			else log("subtitles: could not read the translation: " .. text:sub(1, 200)); onDone(nil); return end
		end
		log(string.format("subtitles: %d sentences translated in %.1f s", #sentences, getElapsedTime() - t0))
		onDone(out)
	end)
end

------------------------------------------------------------------------------------------
-- Local voice engine (Pocket TTS or OmniVoice), started by the DLL and closed with the game
------------------------------------------------------------------------------------------
local Voice = { proc = nil, state = "off", waiting = {}, nextTag = 1, dir = nil }
Betty.voice = Voice

local function engineSend(op, cb)
	if not Voice.proc then if cb then cb({ ok = false, error = "engine off" }) end return end
	local tag = Voice.nextTag
	Voice.nextTag = tag + 1
	op.tag = tag
	Voice.waiting[tag] = cb or function() end
	local ok, err = Betty.bridge.send(Voice.proc, json.encode(op))
	if not ok then
		Voice.waiting[tag] = nil
		if cb then cb({ ok = false, error = err }) end
	end
end

-- Find a voice engine that is already installed, so nobody has to install it twice. Order: the path in the settings, the
-- one the installer (or an earlier search) left in engines.txt, and then the usual places. Only looks at folder names.
local Detect = { package = { pocket = "pocket_tts", omnivoice = "omnivoice" }, found = {} }
Betty.detect = Detect

function Detect.has(python, engine)
	local b = Betty.bridge
	python = tostring(python or ""):gsub("\\", "/")
	if not python:find("%.exe$") or not b.exists(python) then return false end
	local home = python:match("^(.*)/[^/]+$"):gsub("/[Ss]cripts$", "")
	return b.exists(home .. "/Lib/site-packages/" .. Detect.package[engine] .. "/__init__.py")
end

function Detect.inside(dir, engine)
	for _, sub in ipairs({ "/venv/Scripts", "/.venv/Scripts", "/env/Scripts", "/Scripts", "/python", "" }) do
		local python = dir .. sub .. "/python.exe"
		if Detect.has(python, engine) then return python end
	end
end

function Detect.search(engine)
	local b = Betty.bridge
	local function names(dir) return b.folders(dir):gmatch("[^\n]+") end
	local data = b.datadir():gsub("/$", "")
	local localApp = data:gsub("/[^/]+$", "")
	local user = localApp:gsub("/[^/]+/[^/]+$", "")
	local places = { data .. "/pocket", data .. "/omnivoice", localApp .. "/Programs/Python", user, localApp, user .. "/Documents", user .. "/Desktop", user .. "/Downloads",
		user .. "/miniconda3/envs", user .. "/anaconda3/envs" }
	for drive in names() do places[#places + 1] = (drive:gsub("/$", "")) end
	for _, place in ipairs(places) do
		local python = Detect.inside(place, engine)
		if python then return python end
		for name in names(place) do
			local dir = place .. "/" .. name
			python = Detect.inside(dir, engine)
			if python then return python end
			local low = name:lower()
			if low:find("tts") or low:find("omni") or low:find("pocket") or low:find("voice") then
				for deeper in names(dir) do
					python = Detect.inside(dir .. "/" .. deeper, engine)
					if python then return python end
				end
			end
		end
	end
end

function Detect.saved()
	local out = {}
	for k, v in (Betty.bridge.readfile(Betty.bridge.datadir() .. "engines.txt") or ""):gmatch("([%w_]+)%s*=%s*([^\r\n]+)") do out[k] = v end
	return out
end

function Detect.python(engine)
	if Detect.found[engine] ~= nil then return Detect.found[engine] or nil end
	local mine = engine == "omnivoice" and CFG.omnivoice_python or CFG.python
	local saved = Detect.saved()
	local python
	for _, p in ipairs({ mine, saved[engine] or "" }) do
		if not python and Detect.has(p, engine) then python = p end
	end
	if not python then
		if mine ~= "auto" then log("voice: " .. engine .. " is not at " .. mine .. ", looking for it") end
		python = Detect.search(engine)
		if python then
			saved[engine] = python
			local lines = {}
			for k, v in pairs(saved) do lines[#lines + 1] = k .. " = " .. v end
			Betty.bridge.writefile(Betty.bridge.datadir() .. "engines.txt", table.concat(lines, "\n") .. "\n")
		end
	end
	log("voice: " .. engine .. (python and (" found at " .. python) or " is not installed"))
	Detect.found[engine] = python or false
	return python
end

-- the chosen language is not spoken by this kind of voice (pocket, player2)
function Voice.mute(kind)
	local without = lang(CFG.voice_language).without
	return without and without[kind] or false
end

function Voice.sayMute()
	if Voice.mutedNote == CFG.voice_language then return end
	Voice.mutedNote = CFG.voice_language
	log("voice: nothing in use speaks " .. lang(CFG.voice_language).name)
	Betty.chatLine("Open Comms", T("Pocket TTS and Player2 have no voices in %s. Use OmniVoice, ElevenLabs or OpenAI voices, or another voice language. Until then, only subtitles.", lang(CFG.voice_language).native))
end

function Voice.start()
	if Voice.state ~= "off" then return end
	Voice.state = "failed"
	local dir = Betty.bridge.moddir()
	if not Voice.dir then log("voice: no temp folder") return end
	local engine = (CFG.clone_engine == "omnivoice" or Voice.mute("pocket")) and "omnivoice" or "pocket"
	local python = Detect.python(engine)
	if not python and Voice.mute("pocket") then
		Betty.bridge.stop("tts-pocket")
		Voice.sayMute()
		return
	end
	if not python then
		engine = engine == "pocket" and "omnivoice" or "pocket"
		python = Detect.python(engine)
	end
	if not python then
		log("voice: no local voice engine: falling back to the Player2 voices")
		Betty.chatLine("Open Comms", T("No voice engine found (Pocket TTS or OmniVoice). Run the mod's installer, or choose another voice in the settings."))
		return
	end
	local cmd = '"' .. python .. '" -I "' .. dir .. 'voz/tts_engine.py"'
	-- the engine survives loading a save or /reloadui: with a key, a running one is used again
	Betty.bridge.stop("tts-" .. (engine == "pocket" and "omnivoice" or "pocket"))   -- the other one, if it was in use before
	local id, reused = Betty.bridge.spawn(cmd, dir .. "voz", "tts-" .. engine)
	if not id then log("voice: engine did not start: " .. tostring(reused)) return end
	Voice.proc, Voice.state, Voice.engine = id, "starting", engine
	Voice.started = getElapsedTime()
	-- tags from a random number, so late answers meant for the previous Lua are not taken for ours
	Voice.nextTag = math.random(100000, 900000)
	log(reused == 1 and "voice: reusing the running engine" or "voice: starting " .. engine)
	engineSend({ op = "setup", engine = engine, language = CFG.voice_language, quality = CFG.pocket_quality, steps = CFG.pocket_steps,
		cache = Betty.bridge.datadir() .. "voces" }, function(r)
		if not r.ok then Voice.state = "failed"; log("voice: setup failed: " .. tostring(r.error)) return end
		if r.cloning == false then
			log("voice: Pocket has no cloning model: using its catalogue voices")
			Betty.chatLine("Open Comms", T("Pocket TTS cannot clone the game's voices yet, so it uses its own. The installer explains how to enable cloning."))
		end
	end)
	-- right behind, without waiting for the answer: whatever Betty says meanwhile must find her voice made
	engineSend({ op = "voice_betty", id = "betty" }, function(r2)
		if not r2.ok then
			if Voice.state ~= "failed" then log("voice: could not clone the voice: " .. tostring(r2.error)) end
			Voice.state = "failed"
			return
		end
		-- a first line to warm up (the first one is always slow)
		engineSend({ op = "say", id = "betty", text = "Systems online.", out = Voice.dir .. "warmup.wav" }, function(r3)
			Voice.state = r3.ok and "ready" or "failed"
			log(string.format("voice: %s %s in %.1f s", engine, r3.ok and "ready" or "failed", getElapsedTime() - Voice.started))
		end)
	end)
end

-- the engine is no longer there: nobody waits for it, and its voices will have to be loaded again
function Voice.forget(state)
	local waiting = Voice.waiting
	Voice.proc, Voice.waiting = nil, {}
	for _, cb in pairs(waiting) do pcall(cb, { ok = false, error = "engine closed" }) end
	Betty.crew.voices = {}
	Voice.state = state
end

-- voices turned off in the settings: give the memory back
function Voice.stop()
	Betty.bridge.stop("tts-pocket"); Betty.bridge.stop("tts-omnivoice")
	if Voice.proc then log("voice: engine closed, voices are off") end
	Voice.forget("off")
end

function Voice.update()
	if not Voice.proc then return end
	for _ = 1, 20 do
		local line, err = Betty.bridge.recv(Voice.proc)
		if not line then
			if err then
				local worked = Voice.state == "ready"
				log("voice: the engine closed")
				Voice.forget("failed")
				-- it was working: the next thing they say starts it again, but not forever
				Voice.closed = (Voice.closed or 0) + 1
				if worked and Voice.closed <= 2 then Voice.state = "off" end
			end
			return
		end
		local ok, r = pcall(json.decode, line)
		if ok and type(r) == "table" and r.tag and Voice.waiting[r.tag] then
			local cb = Voice.waiting[r.tag]
			Voice.waiting[r.tag] = nil
			local ok2, e = pcall(cb, r)
			if not ok2 then log("voice: error in response: " .. tostring(e)) end
		end
	end
end

function Voice.usable() return Voice.state == "ready" or Voice.state == "starting" end

------------------------------------------------------------------------------------------
-- Voices from online services: Player2, ElevenLabs and anything with an OpenAI-style /audio/speech.
-- The player's own keys live in %LOCALAPPDATA%\\BettyAI\\api_keys.txt, never in settings.txt nor in the log.
------------------------------------------------------------------------------------------
local Cloud = { lists = {}, waiting = {}, jobs = {}, running = 0, names = { player2 = "Player2", elevenlabs = "ElevenLabs", openai = "OpenAI" } }
Betty.cloud = Cloud
Cloud.order = { "player2", "elevenlabs", "openai" }
local OPENAI_VOICES = "nova:f, coral:f, sage:f, shimmer:f, marin:f, ash:m, onyx:m, echo:m, ballad:m, verse:m, cedar:m, fable:m, alloy:n"

function Cloud.keys()
	if not Cloud.saved then
		Cloud.saved = {}
		for k, v in (Betty.bridge.readfile(Betty.bridge.datadir() .. "api_keys.txt") or ""):gmatch("(%w+)%s*=%s*(%S+)") do Cloud.saved[k] = v end
	end
	return Cloud.saved
end

function Cloud.setKey(service, key)
	key = tostring(key or ""):gsub("%s+", "")
	Cloud.keys()[service] = key ~= "" and key or nil
	local lines = {}
	for k, v in pairs(Cloud.keys()) do lines[#lines + 1] = k .. " = " .. v end
	Betty.bridge.writefile(Betty.bridge.datadir() .. "api_keys.txt", table.concat(lines, "\n") .. "\n")
	Cloud.lists[service] = nil
	log("settings: " .. service .. " key " .. (key ~= "" and "saved" or "removed"))
end

-- can this service be used? (Player2: with its session; the others: with a key; a server on this computer needs none)
function Cloud.available(service)
	if service == "player2" then return Betty.key ~= nil and Betty.loginState == "ok" end
	if service == "elevenlabs" then return Cloud.keys().elevenlabs ~= nil end
	return Cloud.keys().openai ~= nil or CFG.openai_url:find("^http://127%.0%.0%.1") ~= nil or CFG.openai_url:find("^http://localhost") ~= nil
end

local function plainHeaders(service)
	local h, key = "Content-Type: application/json", Cloud.keys()[service]
	if key then h = h .. (service == "elevenlabs" and "\r\nxi-api-key: " or "\r\nAuthorization: Bearer ") .. key end
	return h
end

local function genderOf(g)
	g = tostring(g or ""):lower():sub(1, 1)
	return (g == "f" or g == "m") and g or "n"
end

-- fn(list): the voices of a service, { id, name, gender = f|m|n }; empty if they could not be read
function Cloud.list(service, fn)
	fn = fn or function() end
	if Cloud.lists[service] then fn(Cloud.lists[service]) return end
	if not Cloud.available(service) then fn({}) return end
	local waiting = Cloud.waiting[service]
	if waiting then waiting[#waiting + 1] = fn return end
	Cloud.waiting[service] = { fn }
	local function done(list)
		if #list > 0 then Cloud.lists[service] = list; log("voices: " .. service .. " has " .. #list) end
		local fns = Cloud.waiting[service]
		Cloud.waiting[service] = nil
		for _, f in ipairs(fns or {}) do f(list) end
	end
	if service == "openai" then
		local list = {}
		for name, g in ((CFG.openai_voices == "default" and OPENAI_VOICES or CFG.openai_voices) .. ","):gmatch("%s*([^,:]+):?(%a?)%s*,") do
			name = name:gsub("%s+$", "")
			list[#list + 1] = { id = name, name = name, gender = genderOf(g) }
		end
		done(list)
		return
	end
	local function read(status, body)
		local ok, data = pcall(json.decode, status == 200 and body or "{}")
		local list, any = {}, {}
		if ok and type(data) == "table" and type(data.voices) == "table" then
			local want = lang(CFG.voice_language).p2
			if Voice.mute(service) then done({}) return end
			for _, v in ipairs(data.voices) do
				local id = v.id or v.voice_id
				if id then
					local item = { id = id, name = tostring(v.name or id), gender = genderOf(v.gender or (type(v.labels) == "table" and v.labels.gender)) }
					any[#any + 1] = item
					if service ~= "player2" or tostring(v.language):lower():find(want, 1, true) then list[#list + 1] = item end
				end
			end
		else log("voices: " .. service .. ": HTTP " .. tostring(status)) end
		done(#list > 0 and list or any)
	end
	if service == "player2" then http("GET", CFG.webApi .. "/tts/voices", nil, true, read)
	else httpTo("GET", "https://api.elevenlabs.io/v1/voices", plainHeaders(service), "", read) end
end

-- n bytes of a uint8_t buffer as a string. Not with ffi.string(buffer, n): the game's own ignores n and stops at the first zero
local function bytes(buf, n)
	local t, c = {}, {}
	for at = 0, n - 1, 4096 do
		local k = math.min(4096, n - at)
		for i = 1, k do c[i] = buf[at + i - 1] end
		t[#t + 1] = string.char(unpack(c, 1, k))
	end
	return table.concat(t)
end

local B64 = ffi.new("uint8_t[256]")
do
	local abc = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
	for i = 1, #abc do B64[abc:byte(i)] = i - 1 end
end
local function unbase64(s)
	s = s:gsub("[^%w%+/]", "")
	local n = math.floor(#s * 3 / 4)
	local out = ffi.new("uint8_t[?]", n + 4)
	local o = 0
	for i = 1, #s, 4 do
		local a, b, c, d = s:byte(i, i + 3)
		local v = B64[a] * 262144 + B64[b or 65] * 4096 + B64[c or 65] * 64 + B64[d or 65]
		out[o], out[o + 1], out[o + 2] = math.floor(v / 65536), math.floor(v / 256) % 256, v % 256
		o = o + 3
	end
	return bytes(out, n)
end

local function le(n, bytes)
	local t = {}
	for i = 1, bytes do t[i] = string.char(n % 256); n = math.floor(n / 256) end
	return table.concat(t)
end
local function readLe(s, at, bytes)
	local n = 0
	for i = bytes, 1, -1 do n = n * 256 + (s:byte(at + i - 1) or 0) end
	return n
end

-- audio as it came (WAV, or bare 16-bit samples at `rate`) -> a WAV Windows can play, and its seconds.
-- The header is always written anew: services that stream do not know the length and leave a wrong one.
local function toWav(audio, rate)
	local channels, bits, pcm = 1, 16, audio
	if audio:sub(1, 4) == "RIFF" then
		local at, format = 13, 1
		pcm = nil
		while at + 8 <= #audio do
			local name, size = audio:sub(at, at + 3), readLe(audio, at + 4, 4)
			if name == "fmt " then
				format, channels, rate, bits = readLe(audio, at + 8, 2), readLe(audio, at + 10, 2), readLe(audio, at + 12, 4), readLe(audio, at + 22, 2)
			elseif name == "data" then
				pcm = audio:sub(at + 8, math.min(#audio, at + 7 + size))
				break
			end
			at = at + 8 + size + size % 2
		end
		if not pcm or bits ~= 16 or (format ~= 1 and format ~= 65534) then return nil, "unsupported WAV" end
	elseif audio:sub(1, 3) == "ID3" or audio:sub(1, 1) == "\255" or audio:sub(1, 1) == "{" or audio:sub(1, 4) == "OggS" then
		return nil, "the service did not send WAV audio"
	end
	local block = channels * 2
	pcm = pcm:sub(1, #pcm - #pcm % block)
	if #pcm < block * 100 then return nil, "empty audio" end
	return "RIFF" .. le(36 + #pcm, 4) .. "WAVEfmt " .. le(16, 4) .. le(1, 2) .. le(channels, 2) .. le(rate, 4) .. le(rate * block, 4) .. le(block, 2) .. le(16, 2) ..
		"data" .. le(#pcm, 4) .. pcm, #pcm / (rate * block)
end
Cloud.toWav, Cloud.unbase64 = toWav, unbase64

-- The mod plays its own audio, apart from the game's: it has to follow the game's volume by itself
function Cloud.volume()
	local v = math.max(0, math.min(200, CFG.voice_volume)) / 100
	for _, name in ipairs({ "master", "voice" }) do
		local ok, x = pcall(function() return GetVolumeOption(name) end)
		if ok and type(x) == "number" then v = v * math.max(0, math.min(1, x)) end
	end
	local ok, on = pcall(function() return GetSoundOption() end)
	if ok and on == false then v = 0 end
	return v
end

-- a WAV of ours with every voice at the loudness of the game's own lines (about -19 dB), times the volume
local LOUDNESS = 0.11
function Cloud.level(wav, volume)
	local at = wav:find("data", 13, true)
	if wav:sub(1, 4) ~= "RIFF" or not at or readLe(wav, 35, 2) ~= 16 then return nil end
	local head, n = at + 7, math.floor((#wav - at - 7) / 2)
	if n < 400 then return nil end
	local s, out = ffi.new("int16_t[?]", n), ffi.new("uint8_t[?]", n * 2)
	for i = 0, n - 1, 2048 do
		local b = { wav:byte(head + i * 2 + 1, head + math.min(n, i + 2048) * 2) }
		for k = 1, #b, 2 do
			local x = b[k] + b[k + 1] * 256
			s[i + (k - 1) / 2] = x > 32767 and x - 65536 or x
		end
	end
	-- only the pieces with voice count, not the silences
	local sum, used, peak = 0, 0, 1
	for i = 0, n - 400, 400 do
		local e = 0
		for k = i, i + 399 do local x = s[k]; e = e + x * x; if x < 0 then x = -x end; if x > peak then peak = x end end
		e = e / 400
		if e > 10000 then sum, used = sum + e, used + 1 end
	end
	local gain = used > 0 and LOUDNESS * 32768 / math.sqrt(sum / used) or 1
	gain = math.max(0.1, math.min(3, gain)) * volume
	gain = math.min(gain, 32000 / peak)   -- never distorted
	for i = 0, n - 1 do
		local x = math.floor(s[i] * gain + 0.5) % 65536
		out[i * 2], out[i * 2 + 1] = x % 256, math.floor(x / 256)
	end
	return wav:sub(1, head) .. bytes(out, n * 2)
end

function Cloud.play(path)
	local volume = Cloud.volume()
	if volume <= 0.001 then return end
	local ok, new = pcall(function()
		local wav = Cloud.level(Betty.bridge.readfile(path) or "", volume)
		Cloud.turn = ((Cloud.turn or 0) + 1) % 4
		local out = Voice.dir .. "play_" .. Cloud.turn .. ".wav"
		return wav and Betty.bridge.writefile(out, wav) and out
	end)
	if not ok and not Cloud.levelFailed then Cloud.levelFailed = true; log("voice: could not set the volume: " .. tostring(new)) end
	return Betty.bridge.play(ok and new or path)
end

-- cb({ ok, seconds, error }). Two at a time: the free plans refuse more
function Cloud.say(service, id, text, out, cb)
	Cloud.jobs[#Cloud.jobs + 1] = { service = service, id = id, text = text, out = out, cb = cb }
	Cloud.next()
end

function Cloud.next()
	if Cloud.running >= 2 or not Cloud.jobs[1] then return end
	local j = table.remove(Cloud.jobs, 1)
	Cloud.running = Cloud.running + 1
	local function done(status, body)
		Cloud.running = Cloud.running - 1
		local ok, r = pcall(function()
			if status ~= 200 then return { ok = false, error = j.service .. ": HTTP " .. tostring(status) .. " " .. tostring(body):sub(1, 200) } end
			if j.service == "player2" then body = unbase64((body:match('"data"%s*:%s*"([^"]*)"') or ""):gsub("^data:[^,]*,", "")) end
			local wav, seconds = toWav(body, 24000)
			if not wav then return { ok = false, error = j.service .. ": " .. seconds } end
			if not Betty.bridge.writefile(j.out, wav) then return { ok = false, error = "could not write the audio" } end
			return { ok = true, seconds = seconds }
		end)
		j.cb(ok and r or { ok = false, error = tostring(r) })
		Cloud.next()
	end
	if j.service == "player2" then
		http("POST", CFG.webApi .. "/tts/speak", json.encode({ text = j.text, play_in_app = false, speed = 1.0, audio_format = "wav", voice_ids = { j.id } }), true, done)
	elseif j.service == "elevenlabs" then
		httpTo("POST", "https://api.elevenlabs.io/v1/text-to-speech/" .. j.id .. "?output_format=pcm_24000", plainHeaders(j.service),
			json.encode({ text = j.text, model_id = CFG.elevenlabs_model }), done)
	else
		httpTo("POST", CFG.openai_url:gsub("/+$", "") .. "/audio/speech", plainHeaders(j.service),
			json.encode({ model = CFG.openai_model, input = j.text, voice = j.id, response_format = "wav" }), done)
	end
	Cloud.next()
end

------------------------------------------------------------------------------------------
-- Who has which voice. Each character's choice is "auto", "native" (the game's own voice, cloned) or "<service>:<voice id>";
-- m = nil is Betty. "auto" follows the voice_engine setting and, with a service, gives everyone a voice of their own.
------------------------------------------------------------------------------------------
local Cast = { auto = {} }
Betty.cast = Cast

function Cast.choice(m)
	if m then return Betty.crew.data(m).voice or "auto" end
	return CFG.betty_voice
end

function Cast.pick(m, service, list)
	local who = m and m.key or "betty"
	local saved = m and Betty.crew.data(m).autoVoice
	Cast.auto[service] = Cast.auto[service] or {}
	local given = Cast.auto[service]
	if not given[who] and type(saved) == "table" and saved[service] then
		for _, v in ipairs(list) do if v.id == saved[service] then given[who] = v.id end end
	end
	if given[who] then return given[who] end
	local gender, fits, taken = (m and not m.female) and "m" or "f", {}, {}
	if m and not given.betty then Cast.pick(nil, service, list) end   -- Betty chooses first
	for _, id in pairs(given) do taken[id] = true end
	for _, c in ipairs(Betty.crew.list) do
		local own = Betty.crew.data(c)
		local id = Cast.choice(c):match("^" .. service .. ":(.+)$") or (type(own.autoVoice) == "table" and own.autoVoice[service])
		if c ~= m and id then taken[id] = true end
	end
	for _, v in ipairs(list) do if v.gender == gender then fits[#fits + 1] = v end end
	if #fits == 0 then fits = list end
	if #fits == 0 then return nil end
	local start = m and (tonumber(m.key:sub(-6)) or #m.key) or 0
	local id
	for i = 0, #fits - 1 do
		local v = fits[(start + i) % #fits + 1]
		if not taken[v.id] then id = v.id break end
	end
	id = id or fits[start % #fits + 1].id
	given[who] = id
	if m then
		local d = Betty.crew.data(m)
		d.autoVoice = type(d.autoVoice) == "table" and d.autoVoice or {}
		d.autoVoice[service] = id
		Betty.crew.save(m)
	end
	return id
end

-- fn(kind, id): "native", or a service and its voice id, or nil = no voice
function Cast.resolve(m, fn)
	local choice = Cast.choice(m)
	if CFG.voice_engine == "none" then fn(nil) return end
	local service, id = choice:match("^(%w+):(.+)$")
	if service and Cloud.names[service] and Cloud.available(service) and not Voice.mute(service) then fn(service, id) return end
	local source = choice == "native" and "native" or CFG.voice_engine
	if not Cloud.names[source] or not Cloud.available(source) or Voice.mute(source) then source = "native" end
	if source == "native" then
		Voice.start()
		if Voice.usable() then fn("native") return end
		source = "player2"
		if not Cloud.available(source) or Voice.mute(source) then fn(nil) return end
	end
	Cloud.list(source, function(list)
		local pick = Cast.pick(m, source, list)
		if pick then fn(source, pick) else fn(nil) end
	end)
end

-- cb({ ok, seconds, error })
function Cast.say(m, text, out, cb)
	local function native()
		engineSend({ op = "say", id = m and Betty.crew.voiceId(m) or "betty", fallback = "betty", text = text, out = out }, cb)
	end
	Cast.resolve(m, function(kind, id)
		if not kind then cb({ ok = false, error = "no voice available" })
		elseif kind == "native" then native()
		else
			Cloud.say(kind, id, text, out, function(r)
				if not r.ok and Voice.usable() then log("voice: " .. tostring(r.error) .. "; using the native voice"); native() else cb(r) end
			end)
		end
	end)
end

-- at start and after connecting: have ready what is going to be used
function Cloud.prepare()
	local wanted = { [CFG.voice_engine] = true, [CFG.betty_voice:match("^%w+") or ""] = true }
	if CFG.voice_engine ~= "none" and (wanted.native or CFG.betty_voice == "native") then Voice.start()
	elseif CFG.voice_engine == "none" or Voice.state == "off" then Voice.stop() end   -- one from before only takes up memory
	for _, service in ipairs(Cloud.order) do if wanted[service] then Cloud.list(service) end end
end

------------------------------------------------------------------------------------------
-- Game: chat window and what they say (voice + native subtitles, sentence by sentence)
------------------------------------------------------------------------------------------
local function chatMenu()
	return Helper and Helper.getMenu and Helper.getMenu("ChatWindow")
end

-- Show new lines in the game's chat window. Never call its functions from here: it asks for the online user name,
-- which the game forbids to code started by a mod, and the window was left half open (an error every frame).
-- Instead we only set its state, and the game redraws it by itself on its next frame (the "stop fading" path of its onUpdate).
-- open = false: only redraw it if it is in use. The game's chat takes the keyboard when it opens (the space bar presses its
-- buttons instead of firing), so it never opens by itself because somebody spoke.
function Betty.refreshChat(open)
	if Betty.window and Betty.window.shown then return end
	local m = chatMenu()
	if not m then return end
	m.messagesOutdated = true
	if m.typing or m.dragging then return end
	if open == false then
		if m.shown and m.active and not m.fadefactor then m.settoprow, m.fadefactor = nil, 1 end   -- redrawn on its next frame; it still fades at its time
		return
	end
	m.settoprow = nil
	m.lastInteraction = getElapsedTime()
	m.shown, m.active, m.fadefactor = true, true, 1
	m.fadetoprow = m.fadetoprow or 3   -- the game only sets it when a full window fades; without it, a message drawn in the faded one is an error every frame
	Helper.setChatUpdateHandler(m)
	Betty.chatCheck = getElapsedTime() + 1
end

-- safety net: if the chat window could not be drawn, put it back to closed instead of leaving it failing every frame
function Betty.checkChat()
	if not Betty.chatCheck or getElapsedTime() < Betty.chatCheck then return end
	Betty.chatCheck = nil
	local m = chatMenu()
	if m and m.shown and not m.chatFrame then
		log("chat window did not open: closing it")
		Helper.clearChatUpdateHandler()
		m.cleanup()
	end
end

local function validUtf8(t)
	t = tostring(t or ""):gsub("[%z\1-\8\11\12\14-\31]", "")
	local out, i, n = {}, 1, #t
	while i <= n do
		local c = t:byte(i)
		local len = c < 0x80 and 1 or (c >= 0xC2 and c <= 0xDF) and 2 or (c >= 0xE0 and c <= 0xEF) and 3 or (c >= 0xF0 and c <= 0xF4) and 4 or 0
		local ok = len > 0 and i + len - 1 <= n
		for k = 1, len - 1 do
			if ok then
				local b = t:byte(i + k)
				local lo, hi = 0x80, 0xBF
				-- second byte: no overlong forms nor surrogates (D800-DFFF), nor beyond U+10FFFF
				if k == 1 then
					if c == 0xE0 then lo = 0xA0 elseif c == 0xED then hi = 0x9F
					elseif c == 0xF0 then lo = 0x90 elseif c == 0xF4 then hi = 0x8F end
				end
				ok = b >= lo and b <= hi
			end
		end
		if ok then out[#out + 1] = t:sub(i, i + len - 1); i = i + len else i = i + 1 end
	end
	return table.concat(out)
end
Betty.validUtf8 = validUtf8

-- The game does not draw its chat if it has more announcement lines in a row than fit in the window (they are rows
-- that cannot be selected, and it would fail every frame): only the latest ones stay there. All of them are in our window.
function Betty.trimChat()
	local list = __CORE_CHAT_WINDOW.announcements
	local size = __CORE_CHAT_WINDOW.size
	local room = (size == "small" and 6 or size == "large" and 15 or 9) - 1
	local width = 400 * (size == "small" and 2 / 3 or size == "large" and 5 / 3 or 1)
	local function count(a)
		local chars = #(a.prefix or ""):gsub("\27%b##", ""):gsub("\27.", "") + 6
		local ok, lines = pcall(function()
			local fs = Helper.scaleFont(Helper.standardFont, Helper.standardFontSize)
			return #GetTextLines(a.text, Helper.standardFont, fs, Helper.scaleX(width) - chars * fs * 0.6 - 2 * Helper.scrollbarWidth)
		end)
		return ok and lines or math.ceil(#a.text / math.max(10, width / 7 - chars)) + 1
	end
	local used, newest = 0, true
	for i = #list, 1, -1 do
		local a = list[i]
		if a.betty_ai then
			local n = used <= room and count(a) or room
			if newest and n > room then
				-- too long even alone: its beginning
				while n > room and #a.text > 40 do
					a.text = Betty.validUtf8(a.text:sub(1, math.floor(#a.text * 0.85))):gsub("%s+%S*$", "") .. "..."
					n = count(a)
				end
			end
			if not newest and used + n > room then table.remove(list, i); used = room + 1 else used = used + n end
			newest = false
		end
	end
end

function Betty.chatLine(who, text, thread)
	-- (the game saves its chat too: no control characters, which its files cannot hold)
	who, text = validUtf8(who), validUtf8(text):gsub("[%z\1-\8\11-\26\28-\31]", "")
	if Betty.window then Betty.window.add(who, text, thread) end
	local prefix = ((ColorText and ColorText["text_chat_message_server"]) or "") .. who .. ": \27X"
	if __CORE_CHAT_WINDOW and __CORE_CHAT_WINDOW.announcements then
		-- the game sorts by this time, in whole seconds: lines of the same second need different ones to keep their order
		local stamp = C.GetCurrentUTCDataTime() * 1000
		if Betty.lastStamp and stamp <= Betty.lastStamp then stamp = Betty.lastStamp + 1 end
		Betty.lastStamp = stamp
		table.insert(__CORE_CHAT_WINDOW.announcements, {
			text = text, prefix = prefix,
			timestamp = tostring(stamp),
			announcement = true, teammessageoftheday = false, betty_ai = true,
		})
		Betty.trimChat()
		-- it opens for the answers to what the player wrote in it, and for the mod's own notices (connecting, no voice engine...)
		Betty.refreshChat(getElapsedTime() - (Betty.lastSentAt or -1000) < 30 or (who == "Open Comms" and not thread))
	else
		log("chat not available; " .. who .. ": " .. text)
	end
end

local function splitSentences(text)
	local out = {}
	text = text:gsub("%s+", " ")
	for s in (text .. " "):gmatch("(.-[%.%!%?]+[\"\']?)%s") do
		s = s:gsub("^%s+", "")
		if s ~= "" then
			-- very short sentences join the previous one ("Yes. Of course.")
			if #out > 0 and (#s < 12 or #out[#out] < 12) then out[#out] = out[#out] .. " " .. s
			else out[#out + 1] = s end
		end
	end
	local rest = text:gsub("^.*[%.%!%?]+[\"\']?%s", "")
	if #out == 0 then out[1] = text
	elseif rest ~= text and rest:find("%S") and not rest:find("[%.%!%?]%s*$") then out[#out + 1] = rest end
	return out
end
Betty.splitSentences = splitSentences

-- A subtitle cannot have brackets or braces (they are comments and references in the text database)
local function cleanSubtitle(s)
	return (s:gsub("[%(%)]", ","):gsub("[{}]", ""):gsub("%s+,", ","):gsub(",,+", ","))
end

-- running cutscenes that are not ours: id -> { t = since when, key = name }
local GameTalk = { cutscenes = {} }
Betty.gameTalk = GameTalk

local function cfn(name)
	local ok, v = pcall(function() return C[name]() end)
	return ok and v or false
end

-- what the MD reports about voices without a cutscene (repeated twice a second while it lasts):
-- 3 = mission dialogue, 2 = someone else is saying a line, 1 = a mission asks for no small talk
function GameTalk.level()
	if not GameTalk.voice then return 0 end
	local now = getElapsedTime()
	if cfn("IsGamePaused") then GameTalk.voiceAt = now end   -- the notices stop with the game, the dialogue does not end
	if now - GameTalk.voiceAt > 3 then GameTalk.voice = nil return 0 end
	return GameTalk.voice
end

-- true while a mission does not want small talk (at most 5 minutes in a row, in case it forgets to say it is over)
function GameTalk.discreet()
	return GameTalk.level() == 1 and getElapsedTime() - (GameTalk.discreetSince or 0) < 300
end

-- true while the game has the floor: a cutscene, someone on the monitor, a mission dialogue or a conversation with an NPC
function GameTalk.active()
	if cfn("IsFullscreenCutsceneActive") or cfn("IsConversationActive") then return true end
	local now = getElapsedTime()
	if GameTalk.level() >= 2 then return true end
	if now < (GameTalk.quietUntil or 0) then return true end   -- story characters talk in several cutscenes in a row
	for id, c in pairs(GameTalk.cutscenes) do
		if now - c.t > 240 then GameTalk.cutscenes[id] = nil else return true end   -- in case the end notice is lost
	end
	return false
end

local Speech = { items = {}, playing = nil, nextAt = 0, slot = 0, gen = 0 }
Betty.speech = Speech

local function estimate(text) return math.max(2.0, #text / 14) end

function Speech.stop()
	Speech.gen = Speech.gen + 1
	Speech.items, Speech.playing = {}, nil
	if Betty.bridge then Betty.bridge.play() end
end

-- the lip movement is made on the player's computer, from their game (lips/make_lips.ps1); without it they talk all the same
function Speech.lipsReady()
	if Speech.lips == nil then
		Speech.lips = Betty.bridge.exists(Betty.bridge.moddir() .. "subst_01.cat")
		if not Speech.lips then log("lips: not made yet, faces will not move them. Run extensions/betty_ai/lips/make_lips.bat with the game closed") end
	end
	return Speech.lips
end

function Speech.update()
	local now = getElapsedTime()
	if Speech.playing and now < Speech.nextAt then return end
	Speech.playing = nil
	local item = Speech.items[1]
	if not item then
		-- nobody is talking any more: take the face off the monitor
		if Speech.portrait and now > Speech.nextAt + 1.5 then
			Speech.portrait = nil
			AddUITriggeredEvent("betty_ai", "portrait_off", 0)
		end
		return
	end
	if GameTalk.active() then
		if not Speech.held then Speech.held = true; log("voice: the game is talking (" .. (GameTalk.why or "cutscene or conversation") .. "), waiting") end
		return
	end
	if Speech.held then
		Speech.held = nil
		-- what waited for long is no longer relevant, except answers to the player
		local keep = {}
		for _, it in ipairs(Speech.items) do
			if it.reply or now - it.created < 60 then keep[#keep + 1] = it end
		end
		if #keep < #Speech.items then log("voice: dropped " .. (#Speech.items - #keep) .. " stale lines after the cutscene") end
		Speech.items = keep
		item = Speech.items[1]
		if not item then return end
	end
	-- wait for its audio and its subtitle (or for them to give up)
	if not item.audioDone or not item.subDone then
		if now - item.created < 25 then return end
		log("voice: line stuck, saying it without waiting longer")
	end
	table.remove(Speech.items, 1)
	Speech.slot = Speech.slot % SUB_SLOTS + 1
	local sub = cleanSubtitle((item.who and (item.who .. ": ") or "") .. (item.sub or item.text))
	-- crew member with a face on the monitor: a lip line as long as their sentence
	local lip
	if (item.speaker or -1) >= 0 and CFG.crew_lipsync and CFG.crew_comm_portrait and Speech.lipsReady() then
		local secs = item.seconds or estimate(sub)
		Speech.lipSlot = (Speech.lipSlot or 0) % LIP_SLOTS + 1
		lip = math.max(2, math.min(20, math.floor(secs + 0.3))) * 10 + Speech.lipSlot
	end
	local n, err
	if lip then n, err = Betty.bridge.settext(LIP_PAGE, lip, sub) end
	if not n then lip = nil; n, err = Betty.bridge.settext(SUB_PAGE, Speech.slot, sub) end
	if n then
		AddUITriggeredEvent("betty_ai", "speaker", item.speaker or -1)
		Speech.portrait = (item.speaker or -1) >= 0 or nil
		if lip then
			AddUITriggeredEvent("betty_ai", "lipline", lip)
		else
			AddUITriggeredEvent("betty_ai", "line", Speech.slot)
		end
	else
		log("subtitle: " .. tostring(err))
	end
	local seconds = item.seconds
	if item.wav then
		Cloud.play(item.wav)
	end
	Speech.playing = item
	Speech.nextAt = now + (seconds or estimate(sub)) + 0.25
end

-- shares the subtitle sentences among the spoken ones (when there are more or fewer)
local function alignSubs(n, subs)
	if #subs == n then return subs end
	local out = {}
	if #subs == 0 then return out end
	if #subs > n then
		for j, s in ipairs(subs) do
			local i = math.min(n, math.floor((j - 1) * n / #subs) + 1)
			out[i] = out[i] and (out[i] .. " " .. s) or s
		end
	else
		for i = 1, n do out[i] = subs[math.floor((i - 1) * #subs / n) + 1] end
	end
	return out
end

local function speaking() return Speech.playing ~= nil or #Speech.items > 0 end

-- text: what is said; subsText: its subtitle, already translated (optional);
-- opts.interrupt = false: does not cut what is being said (returns false if someone was talking)
-- opts.member: the crew member who speaks (nil = Betty); opts.name: their name (shown in the subtitle if it is not Betty);
-- opts.queue = true: said after what is playing instead of cutting it
function Betty.say(text, subsText, opts)
	opts = opts or {}
	text, subsText = validUtf8(text), subsText and validUtf8(subsText)
	if opts.interrupt == false and speaking() then return false end
	if opts.queue and #Speech.items > 12 then log("voice: queue full, dropped: " .. text:sub(1, 80)) return false end
	if not opts.queue then Speech.stop() end
	local gen = Speech.gen
	Speech.n = (Speech.n or 0) + 1
	local n = Speech.n
	local name = opts.name or "Betty"
	local who = (name ~= "Betty" or opts.showName) and name or nil
	log("says " .. name .. ": " .. text:sub(1, 200) .. (subsText and (" | subs: " .. subsText:sub(1, 120)) or " | no subs"))
	local sentences = splitSentences(text)
	local items = {}
	for i, s in ipairs(sentences) do
		items[i] = { text = s, who = who, speaker = opts.speaker, created = getElapsedTime(), audioDone = false, subDone = false,
			reply = getElapsedTime() - (Betty.lastPlayerAt or -1000) < 40 }
		Speech.items[#Speech.items + 1] = items[i]
	end
	-- subtitles: translated if they are not in the spoken language
	if bilingual() and subsText then
		local subs = alignSubs(#items, splitSentences(subsText))
		for i, it in ipairs(items) do it.sub = subs[i]; it.subDone = true end
		if CFG.chat_echo then Betty.chatLine(name, subsText, opts.thread) end
	elseif bilingual() then
		Betty.translate(sentences, function(subs)
			if gen ~= Speech.gen then return end
			for i, it in ipairs(items) do it.sub = subs and subs[i] or nil; it.subDone = true end
			if CFG.chat_echo then
				local all = {}
				for i, it in ipairs(items) do all[i] = it.sub or it.text end
				Betty.chatLine(name, table.concat(all, " "), opts.thread)
			end
		end)
	else
		for _, it in ipairs(items) do it.subDone = true end
		if CFG.chat_echo then Betty.chatLine(name, text, opts.thread) end
	end
	-- voice, sentence by sentence: each one is heard as soon as it is ready
	for i, it in ipairs(items) do
		local out = Voice.dir .. "say_" .. (n % 50) .. "_" .. i .. ".wav"
		local spoken = (CFG.voice_language == "ru" or not unreadable(it.text)) and Betty.readable(it.text) or ""
		if CFG.voice_engine == "none" or not spoken:find("%w") and not spoken:find("[\195\208\209]") then it.audioDone = true
		else
			Cast.say(opts.member, spoken, out, function(r)
				if r.ok then it.wav, it.seconds = out, r.seconds
				else log("voice: " .. tostring(r.error)) end
				it.audioDone = true
			end)
		end
	end
	return true
end

-- asks the MD script for the situation; fn(fresh): fresh = false if it did not answer
-- (main menu or game paused), and the last known one is used
local function withContext(fn)
	local first = Betty.waitingContext == nil
	Betty.waitingContext = Betty.waitingContext or {}
	table.insert(Betty.waitingContext, fn)
	if first then
		AddUITriggeredEvent("betty_ai", "context", "")
		Betty.contextDeadline = getElapsedTime() + 1.5
	end
end

function Betty.onContext(_, ctx, timedOut)
	if not timedOut and ctx then Betty.context = ctx end
	local fns = Betty.waitingContext or {}
	Betty.waitingContext = nil
	for _, fn in ipairs(fns) do
		local ok, err = pcall(fn, not timedOut)
		if not ok then log("error: " .. tostring(err)) end
	end
end

------------------------------------------------------------------------------------------
-- Crew: everyone aboard is a character with a name, a post, a race, skills,
-- a personality of their own (from their seed in the game), memory and the voice of their actor in the game
------------------------------------------------------------------------------------------
local Crew = { list = {}, ship = nil, history = {}, apart = {}, voices = {} }
local Scene = { busy = false }   -- conversations among the crew and Betty
local Story = { lines = {}, people = {}, past = {}, unread = 0, unsaved = 0 }   -- the mission as those aboard know it (see below)
Betty.crew = Crew

local TRAITS = {
	"warm and talkative, loves telling stories from their past postings and asking the captain questions.",
	"gruff and laconic, a man or woman of few words, but fiercely loyal; dry, blunt humour.",
	"nervous and a bit anxious, worries about pirates and Xenon, but is very good at the job and tries hard.",
	"cheerful optimist with a big laugh, always sees the bright side and cracks jokes, sometimes bad ones.",
	"cynical veteran who has seen it all; complains a lot about pay, food and bureaucracy, but always delivers.",
	"curious and enthusiastic, fascinated by new sectors, ships and technology; asks lots of questions.",
	"calm, polite and very professional; speaks formally and calls the player 'Captain' with respect.",
	"ambitious and proud, wants to be promoted and to prove themselves; a little competitive.",
	"superstitious spacer with odd rituals and sayings for good luck; friendly and a bit eccentric.",
	"sarcastic and witty, teases the captain and the crew, but cares about them under the jokes.",
	"homesick, often mentions family and their home station, gentle and kind.",
	"greedy but charming, always thinking about credits, trade deals and how to get rich.",
}

local ACCENTS = { ["á"] = "a", ["é"] = "e", ["í"] = "i", ["ó"] = "o", ["ú"] = "u", ["ü"] = "u", ["ñ"] = "n",
	["Á"] = "a", ["É"] = "e", ["Í"] = "i", ["Ó"] = "o", ["Ú"] = "u", ["Ü"] = "u", ["Ñ"] = "n" }
local function fold(s)
	s = tostring(s or "")
	for a, b in pairs(ACCENTS) do s = s:gsub(a, b) end
	return s:lower()
end

local function seedNum(key)
	return tonumber(tostring(key):gsub("%D", ""):sub(-7)) or #tostring(key)
end

-- the MD script sends "SHIP|name" and a line per person: seed|name|post|race|female|skill|page|kind
function Betty.onCrew(_, data)
	local list, ship = {}, nil
	for line in (tostring(data or "") .. "\n"):gmatch("([^\n]*)\n") do
		local f = {}
		for x in (line .. "|"):gmatch("([^|]*)|") do f[#f + 1] = x end
		if f[1] == "SHIP" then
			ship = f[2]
			Crew.aboard = f[3] == "1"
		elseif #f >= 8 and f[2] ~= "" then
			local dup = false
			for _, m in ipairs(list) do if m.name == f[2] then dup = true end end
			if not dup then
				local key = f[1]:gsub("%D", "")
				list[#list + 1] = {
					key = key ~= "" and key or f[2]:gsub("%W", ""), name = f[2], first = f[2]:match("^(%S+)") or f[2],
					role = f[3], race = f[4], female = f[5] == "1", skill = tonumber(f[6]) or 0,
					page = tonumber(f[7]), kind = f[8], skills = f[9], index = tonumber(f[10]), post = f[11] or "other",
				}
			end
		end
	end
	Crew.ship = ship
	local names = {}
	for _, m in ipairs(list) do names[#names + 1] = m.name .. " (" .. m.role .. ", voice " .. tostring(m.page) .. ")" end
	local sig = (ship or "-") .. ": " .. table.concat(names, ", ")
	local changed = sig ~= Crew.sig
	if changed then
		Crew.sig = sig
		log("crew of " .. sig)
		-- who is aboard, for the launcher's "voice of each character"
		local dir, who = Betty.bridge and Betty.bridge.datadir and Betty.bridge.datadir(), {}
		for _, m in ipairs(list) do who[#who + 1] = { key = m.key, name = m.name, role = m.role, female = m.female, page = m.page or 0 } end
		if dir and ship then Betty.bridge.writefile(dir .. "aboard.json", json.encode({ ship = ship, crew = who })) end
	end
	Crew.list = list
	if changed and Betty.window and Betty.window.shown and Betty.window.mode == "chat" then Betty.window.dirty = true end
end

function Betty.crewSummary(short)
	if not Crew.ship then return nil end
	if #Crew.list == 0 then return "Crew aboard " .. Crew.ship .. ": nobody besides the player (and Betty)." end
	local t = {}
	for _, m in ipairs(Crew.list) do
		t[#t + 1] = m.name .. " (" .. (m.role ~= "" and m.role or "crew") .. ", " .. (m.female and "female " or "male ") .. m.race .. (short and "" or (", " .. (m.skill >= 70 and "a veteran" or m.skill >= 40 and "competent" or "still green"))) .. ")"
	end
	if #t > 12 then local more = #t - 12; while #t > 12 do table.remove(t) end; t[#t + 1] = "and " .. more .. " more" end
	if short then return "Your crewmates aboard " .. Crew.ship .. ": " .. table.concat(t, "; ") .. "." end
	return "Crew aboard " .. Crew.ship .. " (the player can talk to them by starting a message with their name, with their post such as 'marine' or 'tripulante' (the most skilled one answers; in plural several answer), or with 'tripulación' for everyone): " .. table.concat(t, "; ") .. "."
end

------------------------------------------------------------------------------------------
-- Which memories belong to the save being played. Every time a save is loaded, a mark is added to a chain that travels
-- inside the save ("mark:game time;mark:game time;..."), and each memory carries the mark and the game time it was made with.
-- So a save remembers exactly what happened on the way to it: not what came after, nor what was played from an older save.
------------------------------------------------------------------------------------------
local Memory = { parts = { "history", "scenes", "chat" }, chain = {} }
Betty.memory = Memory

function Memory.now()
	local ok, t = pcall(function() return tonumber(C.GetCurrentGameTime()) end)
	return ok and t or 0
end

-- the MD script answers with the chain saved in this game
function Betty.onMemory(_, saved)
	if Memory.mark then return end
	saved = tostring(saved or "")
	local list = {}
	for mark, from in saved:gmatch("(%w+):(%d+)") do list[#list + 1] = { mark = mark, from = tonumber(from) } end
	local mark = {}
	for i = 1, 6 do local n = math.random(36); mark[i] = ("0123456789abcdefghijklmnopqrstuvwxyz"):sub(n, n) end
	Memory.mark = table.concat(mark)
	local now = math.floor(Memory.now())
	list[#list + 1] = { mark = Memory.mark, from = now }
	Memory.game = list[1].mark
	Memory.chain = {}
	for i, c in ipairs(list) do Memory.chain[c.mark] = list[i + 1] and list[i + 1].from or math.huge end
	AddUITriggeredEvent("betty_ai", "memory_add", Memory.mark .. ":" .. now .. ";")
	log("memory: game " .. Memory.game .. ", " .. #list .. " sessions")
	Crew.history, Crew.apart = {}, {}   -- whatever was read before knowing which game this is
	Story.loaded, Story.past = nil, {}
	if Betty.window and Betty.window.shown then Betty.window.dirty = true end
end

function Memory.stamp(e) e.k, e.t = Memory.mark, math.floor(Memory.now()); return e end
-- memories without a mark come from versions that did not have them
function Memory.valid(e)
	if type(e) ~= "table" or not e.k then return true end
	local till = Memory.chain[e.k]
	return till ~= nil and (tonumber(e.t) or 0) <= till
end
function Memory.split(list)
	if not Memory.mark then return list, {} end
	local mine, apart = {}, {}
	for _, e in ipairs(list) do local to = Memory.valid(e) and mine or apart; to[#to + 1] = e end
	return mine, apart
end

-- asks for the chain once the game is running
function Memory.update()
	if Memory.mark or getElapsedTime() < (Memory.nextAsk or 0) then return end
	Memory.nextAsk = getElapsedTime() + 3
	local ok, menu = pcall(function() return C.IsStartmenu() end)
	if ok and menu then return end
	AddUITriggeredEvent("betty_ai", "memory_get", "")
end

local function crewFile(m)
	local dir = Betty.bridge.datadir()
	return dir and (dir .. "crew_" .. m.key .. ".json")
end

function Crew.data(m)
	if not Crew.history[m.key] then
		local d = { history = {} }
		local f = crewFile(m)
		local text = f and Betty.bridge.readfile(f)
		if text then
			local ok, data = pcall(json.decode, text)
			if ok and type(data) == "table" then
				if data.history then d = data else d.history = data end
			elseif text:find("%S") then
				log("could not read " .. m.key .. "'s memory: kept as .bad")
				Betty.bridge.writefile(f .. ".bad", text)
			end
		end
		-- what belongs to a future or to another game this save knows nothing about is set aside, not lost
		d.apart = nil
		local apart = {}
		for _, part in ipairs(Memory.parts) do
			if type(d[part]) == "table" then d[part], apart[part] = Memory.split(d[part]) end
		end
		Crew.apart[m.key] = apart
		Crew.history[m.key] = d
	end
	return Crew.history[m.key]
end
function Crew.hist(m) return Crew.data(m).history end
function Crew.save(m)
	local f = crewFile(m)
	if not f then return end
	local d, out = Crew.data(m), {}
	for k, v in pairs(d) do out[k] = v end
	for part, list in pairs(Crew.apart[m.key] or {}) do
		if #list > 0 then
			local all = {}
			for i = math.max(1, #list - 59), #list do all[#all + 1] = list[i] end
			for _, x in ipairs(d[part] or {}) do all[#all + 1] = x end
			out[part] = all
		end
	end
	Betty.bridge.writefile(f, json.encode(out))
end
-- Betty remembers like the rest, one memory per game
function Crew.betty() return { key = "betty" .. (Memory.game and ("-" .. Memory.game) or "") } end
function Crew.scenes(m)
	local out = {}
	for _, s in ipairs(Crew.data(m).scenes or {}) do out[#out + 1] = type(s) == "table" and s.text or s end
	return out
end

local RACES = {
	argon = "Argon are humans, descendants of Earth colonists; practical, democratic, no special religion. " ..
		"Their states are the Argon Federation and the Antigone Republic. Many Argon remember the old war with the Terrans and still distrust them; the Boron are old friends.",
	terran = "Terrans are humans from the Solar System; disciplined, proud of their technology and very distrustful of artificial intelligence. " ..
		"Their states are the Terran Protectorate and the Segaris Pioneers. Many look down on the Argon and still resent the old war with them.",
	boron = "Boron are peaceful, gentle aquatic aliens with no legs (they have tentacles, breathe liquid and move around ships in water-filled suits or bubbles); " ..
		"polite, kind, slightly formal, sometimes use water metaphors. Their realm is the Queendom of Boron; they are old friends of the Argon and dislike violence.",
	paranid = "Paranid are three-eyed aliens, deeply religious and convinced of their own superiority; they speak grandly and value mathematics and faith. " ..
		"Their people split into rival factions, the Godrealm of the Paranid and the Holy Order of the Pontifex, and each considers the other heretics.",
	split = "Split are aggressive, proud, honour-obsessed aliens organised in rival families; blunt and impatient. " ..
		"The Zyarth Patriarchy and the Free Families are bitter enemies.",
	teladi = "Teladi are lizard-like aliens obsessed with profit; they speak politely, love bargains and say things like 'profit be with you'. " ..
		"Their factions are the Teladi Company and the Ministry of Finance; they hate pirates who hurt business.",
}
local COMMON_LORE = "Everybody fears the Xenon, hostile machines that attack all organic life."

local SKILLS = { "piloting", "management", "morale", "engineering", "boarding" }
local SKILL_WORDS = { "no training at all", "poor", "so-so", "decent", "very good", "outstanding, among the best" }
local function skillText(m)
	if not m.skills or m.skills == "" then return nil end
	local t, i = {}, 0
	for v in (m.skills .. "/"):gmatch("([^/]*)/") do
		i = i + 1
		local n = tonumber(v)
		if SKILLS[i] and n then t[#t + 1] = SKILLS[i] .. ": " .. SKILL_WORDS[math.min(5, math.floor(n / 3)) + 1] end
	end
	if #t == 0 then return nil end
	return "What you are good and bad at (private knowledge about yourself): " .. table.concat(t, "; ") ..
		". Let it show the way a real person would: confidence where you are good, honest doubt where you are not " ..
		"(in your own words, the way people casually admit they are bad at something or proud of a knack). Bring it up only when it matters to the conversation, and " ..
		"NEVER mention stars, ratings, levels, scores or numbers about your skills."
end

-- fixed profile: made up once (from the real data of the game) and saved with their history
function Crew.profile(m, onDone)
	local d = Crew.data(m)
	if d.profile then onDone() return end
	local trait = TRAITS[seedNum(m.key) % #TRAITS + 1]
	local facts = m.name .. ", " .. (m.female and "female" or "male") .. " " .. (m.race ~= "" and m.race or "human") ..
		", works as " .. (m.role ~= "" and m.role or "crew member") .. " on the player's ship. " .. (skillText(m) or "") ..
		" Basic personality: " .. trait .. " " .. (RACES[fold(m.race)] or "") .. " " .. COMMON_LORE
	local ask = "Create a short, fixed character profile for this generic crew member of the game X4: Foundations, so they feel like a real person. " ..
		"Facts that must not change: " .. facts .. "\nWrite in English, at most 90 words, as compact notes: home (a faction or kind of place of their race), " ..
		"family, one defining memory, a habit or quirk, a personal goal, their opinion of other races or factions, and the rhythm of their speech (no catchphrase, no fixed sayings). Give them one contradiction or flaw. " ..
		"Do not invent events of the current game, famous characters or the player's past. Notes only, no introduction."
	AI.chat({ messages = { { role = "user", content = ask } } }, function(status, body)
		local ok, data = pcall(json.decode, body)
		local text = ok and type(data) == "table" and data.choices and data.choices[1] and data.choices[1].message and data.choices[1].message.content
		if status == 200 and type(text) == "string" and text:find("%S") then
			d.profile = text:gsub("^.*</think>", ""):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 900)
			Crew.save(m)
			log("profile created for " .. m.name)
		else
			log("profile of " .. m.name .. ": HTTP " .. tostring(status))
		end
		onDone()
	end)
end

-- what a crew member sees: the ship and what happens around it, not the captain's accounts or fleet
local CREW_SKIP_EVENTS = { money = true, trade = true, research = true, licence = true, relation = true, built = true, owned_attacked = true, alert = true, lost = true }
local function crewSituation()
	local out = {}
	for line in ((Betty.context or "") .. "\n"):gmatch("([^\n]*)\n") do
		if line:find("^Captain:") then
			out[#out + 1] = (line:gsub("%. Credits:.*$", ""))
		elseif line ~= "" and not line:find("^Player fleet") then
			out[#out + 1] = Betty.human.words(line)
		end
	end
	local mission
	local name, step = Betty.story.mission, Betty.story.step
	if name and name ~= "" then
		mission = "The captain is on a mission called '" .. name .. "'" .. (step ~= "" and (", now at: " .. step) or "") ..
			". That much is known aboard; you don't know the pay or other details unless the captain tells you."
	end
	return { context = table.concat(out, "\n"), mission = mission, skipEvents = CREW_SKIP_EVENTS }
end

local function crewPrompt(m)
	local L = lang(CFG.voice_language).name
	local trait = TRAITS[seedNum(m.key) % #TRAITS + 1]
	local level = m.skill >= 70 and "a seasoned veteran" or (m.skill >= 40 and "competent and experienced" or "still fairly green")
	local d = Crew.data(m)
	return "You are " .. m.name .. ", a " .. (m.race ~= "" and m.race or "human") .. " " .. (m.female and "woman" or "man") ..
		" living and working as " .. (m.role ~= "" and m.role or "crew member") .. " aboard the captain's ship" .. (Crew.ship and (" " .. Crew.ship) or "") ..
		" in the universe of X4: Foundations. You are " .. level .. " at your job. " ..
		(RACES[fold(m.race)] and (RACES[fold(m.race)] .. " ") or "") .. COMMON_LORE .. "\n" ..
		(d.profile and ("Who you are: " .. d.profile) or ("Who you are: " .. trait)) .. "\n" ..
		(skillText(m) and (skillText(m) .. "\n") or "") ..
		"All of that is background: it colours how you see things, but you do not recite it. Your goal, your habits, your family or your trade come up only when the talk leads there, " ..
		"never twice in the same way, and you have no catchphrase.\n" ..
		((d.scenes and #d.scenes > 0) and ("You remember these recent conversations aboard: " .. table.concat(Crew.scenes(m), " || ") .. "\n") or "") ..
		(Crew.aboard and "" or "Right now the captain is NOT aboard: you are talking over the comm link.\n") ..
		"Betty is the ship's computer, not you: only she and the captain operate the ship's systems. You know what someone aboard would know: the situation and events below and what you are told; " ..
		"you know nothing about the captain's money or fleet. You may make up small things about your own life that fit you, and you stay consistent with what you already said. Never invent game events, ships, enemies or repairs.\n" ..
		"Speak in " .. L .. ", whatever language the captain writes in. It is spoken aloud: 1 to 3 short sentences, no lists, markdown, emojis or stage directions, and don't start with your own name." .. bilingualFormat()
end

function Crew.ask(m, text, onReply, note, thread)
	Crew.profile(m, function()
		Betty.ask(text, onReply, {
			prompt = function() return crewPrompt(m) end,
			note = note, thread = thread,
			history = Crew.hist(m), reload = function() return Crew.hist(m) end,
			situation = crewSituation,
			onHistory = function() Crew.save(m) end,
		})
	end)
end

-- the voice of their actor in the game (cloned the first time and then kept); nil = no voice of their own
function Crew.voiceId(m)
	if not m.page or m.page <= 0 or not Voice.usable() then return nil end
	local id = "npc_" .. m.page
	if not Crew.voices[id] then
		Crew.voices[id] = true
		log("voice: preparing voice " .. m.page .. " for " .. m.name)
		engineSend({ op = "voice_page", id = id, page = m.page, female = m.female }, function(r)
			if r.ok then log(string.format("voice: voice %d ready (%.1f s)", m.page, r.seconds or 0))
			else log("voice: could not prepare voice " .. m.page .. ": " .. tostring(r.error)) end
		end)
	end
	return id
end

function Crew.say(m, voice, subs, queue, thread)
	return Betty.say(voice, subs, { member = m, name = m.name, queue = queue, thread = thread,
		speaker = (CFG.crew_comm_portrait and m.index) or nil })
end

-- who is the player talking to? "Betty, ..." / "crew, ..." / "<name>, ..."
local GROUP = { "tripulacion", "todos", "todas", "crew", "everyone", "equipo", "chicos", "muchachos" }
-- by post: in singular the most skilled one answers; in plural, several
local POSTS = {
	pilot = { label = "pilot", one = { "piloto", "pilota", "pilot" }, many = { "pilotos", "pilots" } },
	service = { label = "service crewman",
		one = { "tripulante", "ingeniero", "ingeniera", "mecanico", "mecanica", "tecnico", "tecnica", "crewman", "crewwoman", "engineer", "mechanic" },
		many = { "tripulacion de servicio", "tripulantes", "ingenieros", "ingenieras", "mecanicos", "tecnicos", "servicio", "service crew", "engineers", "mechanics" } },
	marine = { label = "marine", one = { "marine", "soldado", "infante", "marino", "marina" },
		many = { "marines", "soldados", "infantes", "marinos", "marinas" } },
}
local function startsWithWord(f, w)
	return f:sub(1, #w) == w and not f:sub(#w + 1, #w + 1):find("[%w\128-\255]")
end
local function bySkill(post)
	local out = {}
	for _, m in ipairs(Crew.list) do if m.post == post then out[#out + 1] = m end end
	table.sort(out, function(a, b) return a.skill > b.skill end)
	return out
end

-- two-letter words that start many sentences: not taken as a crew member's short name (Nu, Bo...)
local SHORT = {}
for w in ("al el la lo le me mi te tu se si su ya yo no ni un es en de da va ve he ha is it in on at to do go we my so or if as by be am an up us ok oh ah eh hi"):gmatch("%S+") do SHORT[w] = true end

-- returns nil (Betty), a crew member, a list of them, or { none = "<post>" } if nobody has that post
function Crew.addressee(text)
	local f = fold(text):gsub("^[%s@]+", ""):gsub("^oye%s+", ""):gsub("^hey%s+", ""):gsub("^hola%s+", "")
		:gsub("^el%s+", ""):gsub("^la%s+", ""):gsub("^los%s+", ""):gsub("^las%s+", "")
	if startsWithWord(f, "betty") then return nil end
	for _, m in ipairs(Crew.list) do
		if startsWithWord(f, fold(m.name)) then return m end
	end
	for post, w in pairs(POSTS) do
		for _, word in ipairs(w.many) do
			if startsWithWord(f, word) then
				local list = bySkill(post)
				if #list == 0 then return { none = w.label } end
				return { many = list }
			end
		end
	end
	for post, w in pairs(POSTS) do
		for _, word in ipairs(w.one) do
			if startsWithWord(f, word) then
				local list = bySkill(post)
				if #list == 0 then return { none = w.label } end
				return list[1]
			end
		end
	end
	for _, w in ipairs(GROUP) do
		if startsWithWord(f, w) then return "all" end
	end
	for _, m in ipairs(Crew.list) do
		local first = fold(m.first)
		if (#first >= 3 or (#first == 2 and not SHORT[first])) and startsWithWord(f, first) then return m end
	end
	-- also the surname alone ("Lawrence, ...")
	for _, m in ipairs(Crew.list) do
		local last = fold(m.name:match("(%S+)$") or "")
		if #last >= 3 and last ~= fold(m.first) and startsWithWord(f, last) then return m end
	end
	return nil
end

-- talking to several at once: up to crew_max_replies answer, one after another
-- (pool: a list already in order, such as the marines by skill; without it, the whole crew at random)
function Crew.round(text, pool, who, thread)
	thread = thread or "all"
	if Crew.roundBusy and getElapsedTime() - Crew.roundBusy < 60 then
		log("crew round already running: ignored")
		Betty.chatLine("Open Comms", T("They are still answering. Try again in a moment."), thread)
		return
	end
	Crew.roundBusy = getElapsedTime()
	if not pool then
		pool = {}
		for _, m in ipairs(Crew.list) do pool[#pool + 1] = m end
		for i = #pool, 2, -1 do local j = math.random(i); pool[i], pool[j] = pool[j], pool[i] end
	end
	who = who or "the whole crew"
	local most = math.max(1, CFG.crew_max_replies or 3)
	if most > 2 and #pool > 2 then most = math.random(2, most) end   -- not everybody always has something to say
	local said = {}
	local names = {}
	for i = 1, math.min(most, #pool) do names[#names + 1] = pool[i].first end
	local function nextOne(i)
		local m = pool[i]
		if not m or i > most then
			Crew.roundBusy = nil
			Betty.window.wait(thread)
			return
		end
		Betty.window.wait(thread, m.first)
		local others = {}
		for _, n in ipairs(names) do if n ~= m.first then others[#others + 1] = n end end
		local group = "\nThis is a GROUP conversation: the captain asked " .. who .. " at once, and " ..
			(#others > 0 and (table.concat(others, " and ") .. " are right there with you and will answer too. ") or "the others are listening. ")
		local note = #said == 0 and (group .. "You speak first, for yourself only.")
			or (group .. "They already answered the captain: " .. table.concat(said, " ") ..
				" Do not repeat, sum up or go round the table: come in from a different side, like in a real group. You can contradict one of them, tease them, " ..
				"finish their sentence or just drop a few words. Shorter than what they said.")
		Crew.ask(m, text, function(voice, status, subs)
			for _, l in ipairs(said) do
				if voice and Betty.human.echo(voice, l) > 0.5 then
					log("group: " .. m.first .. " only repeated what was said: dropped")
					return nextOne(i + 1)
				end
			end
			if voice then
				Crew.say(m, voice, subs, i > 1, thread)
				said[#said + 1] = m.first .. ': "' .. voice .. '"'
			elseif i == 1 then
				Betty.chatLine("Open Comms", Betty.whyNot(status), thread)
			end
			nextOne(i + 1)
		end, note, thread)
	end
	nextOne(1)
end

------------------------------------------------------------------------------------------
-- The mission as those aboard know it: what its characters have said, the objective and a short memory of how it went.
-- Marked like every other memory, so that loading an older save does not bring back what has not happened yet.
------------------------------------------------------------------------------------------
Betty.story = Story

local function storyFile()
	local dir = Betty.bridge and Betty.bridge.datadir()
	return dir and Memory.game and (dir .. "story_" .. Memory.game .. ".json")
end

function Story.load()
	if Story.loaded or not Betty.bridge or not Memory.game then return end
	Story.loaded = true
	local f = storyFile()
	local text = f and Betty.bridge.readfile(f)
	local ok, data = pcall(json.decode, text or "")
	local good = {}
	for _, p in ipairs(ok and type(data) == "table" and data or {}) do
		if type(p) == "table" and type(p.notes) == "string" then good[#good + 1] = p end
	end
	Story.past, Story.apart = Memory.split(good)
end

function Story.notes() return Story.past[#Story.past] and Story.past[#Story.past].notes end

-- "page|line|player's gender (2 = woman)|aboard|who|gender and race": a character of the mission has just said that line of the game's texts
function Betty.onSaid(_, param)
	local page, line, gender, aboard, who, what = tostring(param or ""):match("^(%d+)|([^|]*)|(%d)|(%d)|([^|]*)|?(.*)$")
	line = line and tonumber(line:match("(%d+)%D*$"))
	if not line then return end
	local text = ReadText(tonumber(page), line)
	if type(text) ~= "string" or text:find("^ReadText") then return end
	-- words that change with the player's gender: [mp:man|fp:woman]
	text = text:gsub("%[mp:([^|%]]*)|fp:([^%]]*)%]", gender == "2" and "%2" or "%1")
	text = Betty.validUtf8(text:gsub("\27%b##", ""):gsub("\27.", ""):gsub("%s+", " ")):gsub("^ ", ""):gsub(" $", "")
	if not text:find("%w") then return end
	local now = getElapsedTime()
	for i = math.max(1, #Story.lines - 5), #Story.lines do
		if Story.lines[i].text == text and Story.lines[i].who == who then return end
	end
	if what ~= "" then Story.people[who] = what end
	table.insert(Story.lines, { t = now, who = who, text = text, aboard = aboard == "1" })
	while #Story.lines > 90 do table.remove(Story.lines, 1) end
	Story.unread, Story.unsaved = Story.unread + 1, Story.unsaved + 1
	log("mission: " .. who .. ": " .. text:sub(1, 160))
end

-- seconds since the last line of a mission character (nil = none yet)
function Story.age()
	local l = Story.lines[#Story.lines]
	return l and getElapsedTime() - l.t or nil
end

local function transcript(from, crew, most)
	local out, size = {}, 0
	for i = #Story.lines, math.max(1, from), -1 do
		local l = Story.lines[i]
		if not crew or l.aboard then
			size = size + #l.text
			if size > (most or 2500) and #out > 0 then break end
			table.insert(out, 1, l.who .. ": " .. l.text)
		end
	end
	if #out == 0 then return nil end
	local people, seen = {}, {}
	for _, l in ipairs(Story.lines) do
		if Story.people[l.who] and not seen[l.who] then seen[l.who] = true; people[#people + 1] = l.who .. " is " .. Story.people[l.who] end
	end
	return (#people > 0 and ("(" .. table.concat(people, "; ") .. ". They are talking to the captain or among themselves: 'you', 'explorer', 'pilot' and the like is usually the captain.)\n") or "") .. table.concat(out, "\n")
end

-- for the prompts. crew = true: only the dialogue heard aboard (the rest they know roughly, word gets around)
function Story.text(crew)
	Story.load()
	local out = {}
	if Story.notes() then
		out[#out + 1] = (crew and "What you have heard aboard about how the captain's missions have gone so far (hearsay: you followed it by comm or were told, you were not out there): "
			or "How the captain's missions have gone so far, as you remember it: ") .. Story.notes()
	end
	local age = Story.age()
	if age and age < 1200 then
		local t = transcript(#Story.lines - 19, crew)
		if t then
			out[#out + 1] = "Mission dialogue " .. (crew and "you overheard" or "you heard") .. " (the last line " .. (age < 90 and "a moment" or math.floor(age / 60) .. " min") .. " ago, oldest first):\n" .. t
		end
	end
	if #out == 0 then return nil end
	return table.concat(out, "\n") .. "\nTalk about it in your own words; have an opinion about those people and what they want. " ..
		(crew and "You only heard voices or were told: never claim to have seen, scanned or visited anything of it. " or "") ..
		"You only know what is written here: never reveal or hint at what comes later or at secrets not yet told, even if you know this game's story."
end

-- something of the mission is still in the air: small talk should turn to it
function Story.fresh() local a = Story.age() return a ~= nil and a < 900 end

function Story.nudge()
	return Story.fresh() and " The mission is on everyone's mind: prefer to talk about something concrete that was said or happened in it, if you have not already." or ""
end

-- short memory of what happened, rewritten after each dialogue
function Story.remember()
	Story.load()
	local ask = "You keep the private log of a ship's crew in the game X4: Foundations. Rewrite the notes so they include what is new. " ..
		"Keep who each person is and what they want, what was agreed or found out, and what is pending. Drop greetings and what no longer matters. " ..
		"Write in English, plain text, at most 170 words, names exactly as written. Use ONLY what is here: no guesses, nothing you know about the game's story.\n" ..
		"Notes until now: " .. (Story.notes() or "(none)") .. "\n" .. (Betty.missionInfo() or "") .. "\nNew dialogue:\n" .. (transcript(#Story.lines - Story.unsaved + 1, false, 8000) or "")
	local many = Story.unsaved
	Story.busy = true
	AI.chat({ messages = { { role = "user", content = ask } } }, function(status, body)
		Story.busy = false
		Story.retryAt = getElapsedTime() + 60
		local ok, data = pcall(json.decode, body)
		local text = ok and type(data) == "table" and data.choices and data.choices[1] and data.choices[1].message and data.choices[1].message.content
		if status ~= 200 or type(text) ~= "string" or not text:find("%S") then log("mission notes: HTTP " .. tostring(status)) return end
		Story.unsaved = math.max(0, Story.unsaved - many)
		table.insert(Story.past, Memory.stamp({ notes = (text:gsub("^.*</think>", ""):gsub("%s+", " "):sub(1, 1600)) }))
		Story.past[#Story.past].notes = Betty.validUtf8(Story.past[#Story.past].notes)
		while #Story.past > 12 do table.remove(Story.past, 1) end
		local f = storyFile()
		local all = {}
		for i = math.max(1, #(Story.apart or {}) - 11), #(Story.apart or {}) do all[#all + 1] = Story.apart[i] end
		for _, p in ipairs(Story.past) do all[#all + 1] = p end
		if f then Betty.bridge.writefile(f, json.encode(all)) end
		log("mission notes updated")
	end)
end

function Story.update()
	local now = getElapsedTime()
	if now < (Story.nextCheck or 0) then return end
	Story.nextCheck = now + 1
	-- the objective of the active mission changed
	if now >= (Story.nextMission or 0) then
		Story.nextMission = now + 4
		local ok, name, step = pcall(function()
			local id = C.GetActiveMissionID()
			if id == 0 then return "", "" end
			local d = C.GetMissionIDDetails(id)
			local i = tonumber(d.activeBriefingStep)
			local s = i >= 1 and i <= tonumber(d.numBriefingObjectives) and ffi.string(C.GetMissionObjectiveStep3(id, i).text) or ""
			return ffi.string(d.missionName), s
		end)
		if ok then
			local before = Story.mission
			Story.mission, Story.step = name, step
			local key = name .. "\1" .. step
			if before and key ~= Story.key and name ~= "" then
				Betty.onGameEvent(nil, "mission|1|" .. (name ~= before and ("The captain is now on the mission '" .. name .. "'") or ("The mission '" .. name .. "' moves on")) ..
					(step ~= "" and (". Objective now: " .. step) or ""))
			end
			Story.key = key
		end
	end
	local age = Story.age()
	if not age or GameTalk.active() then return end
	-- the dialogue is over: sometimes someone comments on it
	if Story.unread > 0 and age > 3 then
		local many = Story.unread
		Story.unread = 0
		if many >= 2 and now - (Story.lastComment or -1000) > 120 and math.random() < (({ low = 0, normal = 0.65, high = 0.9 })[CFG.reactivity] or 0.65) then
			Story.lastComment = now
			Betty.onGameEvent(nil, "dialogue|2|A mission conversation has just ended (it is in the mission dialogue)")
		end
	end
	if Story.unsaved >= 2 and age > 10 and not Story.busy and now >= (Story.retryAt or 0) and AI.free() then Story.remember() end
end

------------------------------------------------------------------------------------------
-- Reactions: Betty speaks on her own when something happens (MD events) and now and then
------------------------------------------------------------------------------------------
local React = { pending = {}, busy = false, lastSpoke = -1000, lastKind = {} }
Betty.react = React
local COOLDOWN = { [1] = 75, [2] = 40, [3] = 20 }          -- seconds between reactions of the same kind
local GAP = { low = 1e9, normal = 45, high = 20 }          -- least silence before a comment that is not urgent
local CHANCE = { low = 0, normal = 0.5, high = 0.85 }      -- chance of commenting on ordinary things

function Betty.onGameEvent(_, param)
	local kind, prio, text = tostring(param):match("^([^|]*)|(%d)|(.*)$")
	prio = tonumber(prio)
	if not kind then return end
	local now = getElapsedTime()
	if kind == "docked" then
		-- safe now: earlier combat warnings are out of date
		local keep = {}
		for _, e in ipairs(Betty.recent) do if not e.danger then keep[#keep + 1] = e end end
		Betty.recent = keep
		local p = {}
		for _, r in ipairs(React.pending) do if r.prio < 3 then p[#p + 1] = r end end
		React.pending = p
	end
	table.insert(Betty.recent, { t = now, text = text, kind = kind, danger = (prio == 3) or nil })
	while #Betty.recent > 15 do table.remove(Betty.recent, 1) end
	log("event: " .. kind .. " (" .. prio .. ") " .. text)
	if not CFG.reactions or not AI.free() or prio < 1 then return end
	if prio < 3 and now - (React.lastKind[kind] or -1000) < COOLDOWN[prio] then return end
	if prio == 1 and math.random() > (CHANCE[CFG.reactivity] or 0.5) then return end
	React.pending[#React.pending + 1] = { kind = kind, prio = prio, text = text, t = now }
	-- a short wait joins what arrives at once (undocking + changing sector, for instance)
	local at = now + (prio == 3 and 0.4 or 2.5)
	React.flushAt = React.flushAt and math.min(React.flushAt, at) or at
end

function React.speakFrom(prompt, urgent)
	React.busy = true
	withContext(function(fresh)
		if not fresh and not urgent then React.busy = false return end
		Betty.ask(prompt, function(voice, status, subs)
			React.busy = false
			if not voice then return end
			if Betty.say(voice, subs, { interrupt = urgent }) ~= false then React.lastSpoke = getElapsedTime() end
		end)
	end)
end

local function nextChatter(now)
	return now + CFG.chatter_minutes * 60 * (0.7 + math.random() * 0.6)
end

-- an answer that never came (or broke halfway) must not leave them silent for the rest of the game
function React.unblock()
	local now = getElapsedTime()
	for _, x in ipairs({ React, Scene }) do
		x.busySince = x.busy and (x.busySince or now) or nil
		if x.busySince and now - x.busySince > 240 then
			log("an answer never came: carrying on")
			x.busy, x.busySince = false, nil
		end
	end
end

function React.update()
	if React.busy or not AI.free() then return end
	local now = getElapsedTime()
	if GameTalk.active() then
		-- no comments while the game is talking; old warnings are forgotten
		for i = #React.pending, 1, -1 do
			if now - React.pending[i].t > 30 then table.remove(React.pending, i) end
		end
		React.quietUntil = math.max(React.quietUntil or 0, now + (GameTalk.level() == 2 and 3 or 12))
		return
	end
	if now < (React.quietUntil or 0) then return end
	if GameTalk.discreet() then
		-- only urgent warnings
		for i = #React.pending, 1, -1 do
			if React.pending[i].prio < 3 then table.remove(React.pending, i) end
		end
		if #React.pending == 0 then React.flushAt = nil return end
	end
	if #React.pending > 0 and now >= (React.flushAt or 0) then
		local top = 0
		for _, e in ipairs(React.pending) do top = math.max(top, e.prio) end
		if top < 3 and (speaking() or now - React.lastSpoke < (GAP[CFG.reactivity] or 45)) then
			-- wait for silence; if it gets old it is dropped (it stays in the recent events)
			if now - React.pending[1].t > 20 then React.pending, React.flushAt = {}, nil end
			return
		end
		local lines, onlyDialogue, dialogue = {}, true, false
		for _, e in ipairs(React.pending) do
			if e.kind == "dialogue" then dialogue = true elseif e.kind ~= "mission" then onlyDialogue = false end
			lines[#lines + 1] = "- " .. e.text
			React.lastKind[e.kind] = now
		end
		React.pending, React.flushAt = {}, nil
		if dialogue and top < 3 then
			local prompt = "[GAME EVENT, not said by the player]\n" .. table.concat(lines, "\n") .. "\nYou heard that conversation. Say to the captain, in 1 or 2 short sentences, what you make of it: " ..
				"react to something concrete that was said (a person, a request, something that does not add up). Do not summarise it and do not repeat their words."
			if onlyDialogue and Crew.aboard and #Crew.list > 0 and Betty.story.text(true) and math.random() < 0.5 then
				local m = Crew.list[math.random(#Crew.list)]
				React.busy = true
				Crew.ask(m, prompt, function(voice, status, subs)
					React.busy = false
					if voice and Crew.say(m, voice, subs, false, "crew:" .. m.key) then React.lastSpoke = getElapsedTime() end
				end)
			else
				React.speakFrom(prompt, false)
			end
			return
		end
		React.speakFrom("[GAME EVENT, not said by the player]\n" .. table.concat(lines, "\n") .. "\n" ..
			(top == 3 and "This is urgent: warn the player right now in ONE short, direct sentence (what, where, and what to do if it is obvious)."
				or "React in character with a short natural comment (1 or 2 sentences): useful information, advice or a dry remark. Do not just repeat the event."), top == 3)
		return
	end
	if (CFG.crew_talk_minutes or 0) > 0 and #Crew.list > 0 and Crew.aboard then
		React.nextScene = React.nextScene or (now + CFG.crew_talk_minutes * 60 * (0.5 + math.random() * 0.5))
		if now >= React.nextScene and not Scene.busy then
			React.nextScene = now + CFG.crew_talk_minutes * 60 * (0.7 + math.random() * 0.6)
			if not speaking() and now - React.lastSpoke >= 60 and Scene.calm() then
				Scene.start()
				return
			end
		end
	end
	if (CFG.chatter_minutes or 0) > 0 then
		React.nextChatter = React.nextChatter or nextChatter(now)
		if now >= React.nextChatter then
			React.nextChatter = nextChatter(now)
			if speaking() or now - React.lastSpoke < 120 then return end
			if #Crew.list > 0 and Crew.aboard and math.random() < 0.4 then
				local m = Crew.list[math.random(#Crew.list)]
				React.busy = true
				withContext(function(fresh)
					if not fresh then React.busy = false return end
					Crew.ask(m, "[NO EVENT: you decide to speak to the captain on your own] Say something spontaneous in 1 or 2 sentences: " ..
						"a comment about the current situation, your work, a question for the captain or a bit of small talk. Do not repeat topics you already talked about." .. Betty.story.nudge(),
						function(voice, status, subs)
							React.busy = false
							if voice and Crew.say(m, voice, subs, false, "crew:" .. m.key) then React.lastSpoke = getElapsedTime() end
						end)
				end)
				return
			end
			React.speakFrom("[NO EVENT: you decide to speak on your own] Say something spontaneous in 1 or 2 sentences, based on the current situation " ..
				"and the recent events: an observation, a suggestion, a question for the player or light banter. Do not repeat topics you already talked about." .. Betty.story.nudge(), false)
		end
	end
end

------------------------------------------------------------------------------------------
-- Spontaneous conversations: 2-3 crew members (and sometimes Betty) chat; the captain listens
------------------------------------------------------------------------------------------
function Scene.calm()
	local now = getElapsedTime()
	for _, e in ipairs(Betty.recent) do
		if e.danger and now - e.t < 120 then return false end
	end
	return not (Betty.context and Betty.context:find("ENEMIES within"))
end

local function remember(m, text)
	local d = Crew.data(m)
	d.scenes = d.scenes or {}
	d.scenes[#d.scenes + 1] = Memory.stamp({ text = text })
	while #d.scenes > 3 do table.remove(d.scenes, 1) end
	Crew.save(m)
end

function Scene.start(topic, asked)
	if not Crew.aboard then return end
	Scene.asked = asked
	local pool = {}
	for _, m in ipairs(Crew.list) do pool[#pool + 1] = m end
	for i = #pool, 2, -1 do local j = math.random(i); pool[i], pool[j] = pool[j], pool[i] end
	local cast = { pool[1], pool[2] }
	local t = fold(topic or "")
	local withBetty = #pool == 1 or math.random() < 0.5 or t:find("betty") or t:find("computadora") or t:find("computer") or t:find("%f[%a]ia%f[%A]") ~= nil
	Scene.busy = true
	-- everyone needs a profile before the scene is written
	local function ready(i)
		if cast[i] then return Crew.profile(cast[i], function() ready(i + 1) end) end
		withContext(function(fresh)
			if not fresh and not asked then Scene.busy = false return end
			Scene.write(cast, withBetty, topic)
		end)
	end
	ready(1)
end

-- what they are talking about when nobody chose a topic: small everyday things, not the ship
Scene.motives = {
	"one of them has been using something that belongs to the other", "what they would give anything to eat right now", "someone slept badly and is in a mood",
	"an unpaid bet between them", "what they really think of the captain's flying", "a smell in the corridor that nobody admits to", "an old crewmate one of them still thinks about",
	"what they would do if they left this job tomorrow", "a card game and who cheats", "whether the ship is haunted or just old", "a message from home that one of them has not answered",
	"music, and why the other one's taste is terrible", "a small thing one did wrong today and hopes nobody noticed", "the worst station they ever slept in",
	"what scares them, said half as a joke", "one asks the other a favour they don't want to do", "a stupid argument about something that doesn't matter", "how each of them ended up on this ship",
	"whether Betty listens to everything they say", "a birthday or date one of them would rather forget",
}

function Scene.write(cast, withBetty, topic)
	local L = lang(CFG.voice_language).name
	local people, names = {}, {}
	for _, m in ipairs(cast) do
		names[#names + 1] = m.name
		people[#people + 1] = "- " .. m.name .. ": " .. (m.female and "female" or "male") .. " " .. m.race .. ", " .. m.role .. ". " ..
			(RACES[fold(m.race)] or "") .. " " .. (skillText(m) or "") .. " Profile: " .. (Crew.data(m).profile or TRAITS[seedNum(m.key) % #TRAITS + 1]):gsub("%s+", " ")
	end
	if withBetty then
		names[#names + 1] = "Betty"
		people[#people + 1] = "- Betty: the ship's computer AI (a voice, no body). Professional, efficient, dry subtle humour; she knows them well and has opinions, but she does not read out figures or status reports."
	end
	local last = {}
	for _, m in ipairs(cast) do for _, sc in ipairs(Crew.scenes(m)) do last[#last + 1] = sc end end
	local sit = crewSituation()
	local story = Betty.story.text(true)
	if not topic and Betty.story.fresh() and math.random() < 0.6 then
		topic = "the captain's mission: something concrete that was said or happened in it, what they make of those people, a doubt, a suspicion or a joke about it"
	end
	local prompt = "Write a short spontaneous conversation that happens aboard the player's ship" .. (Crew.ship and (" " .. Crew.ship) or "") ..
		" in X4: Foundations, between: " .. table.concat(names, ", ") .. ". The captain (the player) is not talking, just overhearing it.\n" ..
		"Characters:\n" .. table.concat(people, "\n") .. "\n" .. COMMON_LORE .. "\n" ..
		"Current situation:\n" .. (sit.context or "") .. (sit.mission and ("\n" .. sit.mission) or "") .. "\n" .. (story and (story .. "\n") or "") ..
		(#last > 0 and ("Earlier conversations (do not repeat them; you may refer back to them): " .. table.concat(last, " || ") .. "\n") or "") ..
		"What it is about: " .. (topic or (Betty.human.danger() and "the danger they are in right now: short, tense lines" or Scene.motives[math.random(#Scene.motives)])) .. ".\n" ..
		"How to write it: like people who live together and are used to each other. It starts in the middle, without greetings or introducing the subject. 3 to 6 lines in " .. L .. ", of very uneven length: " ..
		"some are just two or three words. They answer what the other really said, interrupt, dodge, disagree, tease. They want different things. It ends without a conclusion. " ..
		"The usual topics of their peoples (water, profit, honour, faith) come up at most once in the whole scene. Their profiles are background: don't recite their goals, jobs, habits or family, and no catchphrases. Nobody reports what they checked, fixed or calibrated, and nobody says numbers. " ..
		"Never invent game events, enemies, ships or repairs. No narration, stage directions, markdown or long dashes.\n" ..
		"Format, one line per turn and nothing else:\n<Name>: <what they say, in " .. L .. ">" ..
		(bilingual() and ("\nSUBS: <the same line translated into " .. lang(subLang()).name .. ", natural and faithful>" .. (lang(subLang()).subs and ("\nAbout SUBS: " .. lang(subLang()).subs) or "")) or "")
	AI.chat({ messages = { { role = "user", content = prompt } } }, function(status, body)
		Scene.busy = false
		local ok, data = pcall(json.decode, body)
		local text = ok and type(data) == "table" and data.choices and data.choices[1] and data.choices[1].message and data.choices[1].message.content
		if status ~= 200 or type(text) ~= "string" then
			log("scene: HTTP " .. tostring(status))
			Betty.window.wait("all")
			if Scene.asked then Betty.chatLine("Open Comms", Betty.whyNot(status), "all") end
			return
		end
		text = text:gsub("^.*</think>", "")
		local lines = Scene.parse(text, cast, withBetty)
		local pending = 0
		for _, l in ipairs(lines) do
			if wrongLanguage(l.voice) then
				pending = pending + 1
				local original = l.voice
				toVoiceLanguage(original, function(fixed)
					if fixed then l.voice, l.subs = fixed, bilingual() and original or nil end
					pending = pending - 1
					if pending == 0 then Scene.play(lines, cast, withBetty) end
				end)
			end
		end
		if pending == 0 then Scene.play(lines, cast, withBetty) end
	end)
end

function Scene.parse(text, cast, withBetty)
	local lines = {}
	for raw in (text .. "\n"):gmatch("([^\n]*)\n") do
		local line = raw:gsub("^%s*[%-%*]*%s*", ""):gsub("%*%*", "")
		local sub = line:match("^[Ss][Uu][Bb][Ss]%s*:%s*(.+)$")
		if sub and #lines > 0 then
			lines[#lines].subs = sub
		else
			local who, said = line:match("^([^:]+):%s*(.+)$")
			if who then
				local f = fold(who):gsub("^%s+", ""):gsub("%s+$", "")
				local speaker
				if withBetty and f:find("betty") then speaker = "Betty" end
				for _, m in ipairs(cast) do
					if f == fold(m.name) or f == fold(m.first) or f == fold(m.name:match("(%S+)$") or "") then speaker = m end
				end
				if speaker then lines[#lines + 1] = { who = speaker, voice = said } end
			end
		end
	end
	return lines
end

function Scene.play(lines, cast, withBetty)
	if #lines == 0 then log("scene: reply not in the expected format") Betty.window.wait("all") return end
	for _, l in ipairs(lines) do l.voice, l.subs = Betty.human.clean(l.voice, l.subs) end
	-- sometimes the model repeats "Name:" inside the line or its translation
	for _, l in ipairs(lines) do
		local names = l.who == "Betty" and { "Betty" } or { l.who.name, l.who.first }
		for _, n in ipairs(names) do
			local pat = "^%s*" .. n:gsub("%p", "%%%0") .. "%s*:%s*"
			l.voice = l.voice:gsub(pat, "")
			if l.subs then l.subs = l.subs:gsub(pat, "") end
		end
	end
	for i = #lines, 1, -1 do   -- Betty reading out percentages, again
		if lines[i].who == "Betty" and lines[i].voice:find("%d%s*%%") and #lines > 2 then table.remove(lines, i) end
	end
	if speaking() then log("scene: dropped, someone is talking") Betty.window.wait("all") return end
	local transcript = {}
	for i, l in ipairs(lines) do
		local name = l.who == "Betty" and "Betty" or l.who.name
		transcript[#transcript + 1] = name .. ': "' .. l.voice .. '"'
		if l.who == "Betty" then
			Betty.say(l.voice, l.subs, { name = "Betty", showName = true, queue = i > 1, thread = "all" })
		else
			Crew.say(l.who, l.voice, l.subs, i > 1)
		end
	end
	local t = table.concat(transcript, " ")
	log("scene: " .. t:sub(1, 300))
	for _, m in ipairs(cast) do remember(m, t) end
	if withBetty then remember(Crew.betty(), t) end
	React.lastSpoke = getElapsedTime()
end
Betty.scene = Scene

-- Which conversation a message belongs to, given who it is for (see Crew.addressee)
local function threadOf(to)
	if to == "all" then return "all" end
	if type(to) ~= "table" or to.none then return "ship" end
	return to.many and ("post:" .. to.many[1].post) or ("crew:" .. to.key)
end

-- Who a message is for. target: the contact selected in the window (nil or "ship": decided by how the message starts)
function Crew.recipient(text, target)
	if not target or target == "ship" then return Crew.addressee(text) end
	local key, post = target:match("^crew:(.+)$"), target:match("^post:(.+)$")
	if key then
		for _, m in ipairs(Crew.list) do if m.key == key then return m end end
		return { gone = true }
	elseif post then
		local list = bySkill(post)
		return #list > 0 and { many = list } or { none = POSTS[post].label }
	end
	-- everyone: a name at the start asks just that person, in front of the rest
	local to = Crew.addressee(text)
	if to == nil and startsWithWord(fold(text):gsub("^[%s@]+", ""), "betty") then return nil end
	return type(to) == "table" and not to.none and to or "all"
end

function Betty.handlePlayerText(text, target)
	Betty.lastPlayerAt = getElapsedTime()
	local plain = text:lower()
	local general = not target or target == "ship" or target == "all"
	-- "charlen" / "conversen" / "chat" (optional: "about <subject>"): the crew talks now
	local f = fold(text)
	local topic = general and (f:match("^%s*charlen%f[%W]%s*(.*)$") or f:match("^%s*conversen%f[%W]%s*(.*)$") or f:match("^%s*chat%f[%W]%s*(.*)$")) or nil
	local thread = topic and "all" or (target and target ~= "ship" and target) or threadOf(Crew.addressee(text))
	Betty.chatLine(T("You"), text, thread)
	-- written to the ship but meant for someone ("marine, ..."): the window moves to that conversation
	if target == "ship" and thread ~= "ship" then Betty.window.select(thread) end
	-- "prueba voz": Betty says a fixed line (no LLM), to try voice + subtitles
	if general and (plain:find("^%s*prueba voz") or plain:find("^%s*test voice")) then
		Betty.say("All systems nominal, Commander. This is my own voice, and the subtitles below are translated live.", nil, { thread = thread })
		return
	end
	if topic and AI.ready() then
		if Scene.busy then return end
		topic = text:gsub("^%s*%S+%s*", ""):gsub("^[Ss]obre%s+", ""):gsub("^[Aa]bout%s+", "")
		withContext(function()
			if #Crew.list == 0 then Betty.chatLine("Open Comms", T("There is no crew aboard to chat."), thread) return end
			if not Crew.aboard then Betty.chatLine("Open Comms", T("Your crew is on %s: you cannot hear them chat from here. You can still talk to each of them by name.", Crew.ship or T("your ship")), thread) return end
			Betty.window.wait(thread, T("The crew"))
			Scene.start(topic ~= "" and topic or nil, true)
		end)
		return
	end
	local function noAnswer(status)
		Betty.chatLine("Open Comms", Betty.whyNot(status), thread)
	end
	local function go()
		withContext(function()
			local to = Crew.recipient(text, target)
			if not target or target == "ship" then thread = threadOf(to) end
			if to == "all" and #Crew.list > 0 then
				Crew.round(text, nil, nil, thread)
				React.lastSpoke = getElapsedTime()
				return
			elseif type(to) == "table" and to.gone then
				Betty.chatLine("Open Comms", T("%s is not aboard right now.", Betty.window.title(target)), thread)
				return
			elseif type(to) == "table" and to.none then
				Betty.chatLine("Open Comms", T("There is no %s aboard %s.", T(to.none), Crew.ship or T("your ship")), thread)
				return
			elseif type(to) == "table" and to.many then
				Crew.round(text, to.many, "all the " .. (to.many[1].post == "marine" and "marines" or (to.many[1].post == "pilot" and "pilots" or "service crew")) .. " aboard", thread)
				React.lastSpoke = getElapsedTime()
				return
			elseif type(to) == "table" then
				Betty.window.wait(thread, to.first)
				Crew.ask(to, text, function(reply, status, subs)
					if reply then
						Crew.say(to, reply, subs, false, thread)
						React.lastSpoke = getElapsedTime()
					else
						noAnswer(status)
					end
				end, nil, thread)
				return
			end
			Betty.window.wait(thread, "Betty")
			Betty.ask(text, function(reply, status, subs, actions)
				if reply then
					local failed = Betty.runActions(actions)
					React.lastSpoke = getElapsedTime()
					if not failed then Betty.say(reply, subs, { thread = thread }) return end
					-- she answered before knowing the order would fail ("autopilot engaged!"): that answer is dropped and she tells what happened
					local hist = Crew.hist(Crew.betty())
					for i = #hist, 1, -1 do if hist[i].role == "user" and hist[i].content == text then table.remove(hist, i + 1); table.remove(hist, i) break end end
					Betty.window.wait(thread, "Betty")
					Betty.ask(text .. "\n(The ship's systems could not do it: " .. failed .. ". Tell the captain so in one or two short sentences, and what is missing if it is known. Do not say it is done, and give no more orders.)", function(reply2, _, subs2)
						if reply2 then reply, subs = reply2, subs2 end
						Betty.say(reply, subs, { thread = thread })
						React.lastSpoke = getElapsedTime()
					end, nil, thread)
				else
					noAnswer(status)
				end
			end, nil, thread)
		end)
	end
	if AI.ready() then
		go()
	elseif AI.service() ~= "player2" then
		Betty.chatLine("Open Comms", AI.problem(), thread)
	else
		Betty.login(function(ok)
			if ok then go() elseif Betty.loginState ~= "waiting" then
				Betty.chatLine("Open Comms", T("I could not connect to Player2. Check your connection and write again."))
			end
		end, true)
	end
end

local function isOurs(text)
	if type(text) ~= "string" or text == "" or text:sub(1, 1) == "/" then return false end
	local okV, venture = pcall(function() return C.IsVentureChatEnabled() end)
	if okV and venture then
		return text:sub(1, 1) == "@"   -- with Venture on, only marked messages are for the crew
	end
	return true
end

function Betty.hookChat()
	local m = chatMenu()
	if not m or not m.editboxSendMessage then return false end
	if m.betty_ai_hooked then return true end
	local original = m.editboxSendMessage
	m.editboxSendMessage = function(widget, text, textchanged, isconfirmed, wastableclick)
		if not wastableclick and isOurs(text) then
			m.typing = nil
			m.editboxstate = { text = "" }
			local now = getElapsedTime()
			if text == Betty.lastSent and now - (Betty.lastSentAt or -100) < 8 then
				log("repeated message ignored: " .. text:sub(1, 80))
				return
			end
			Betty.lastSent, Betty.lastSentAt = text, now
			log("player: " .. text:sub(1, 200))
			local clean = text:gsub("^@%s*", "")
			local ok, err = pcall(Betty.handlePlayerText, clean)
			if not ok then log("error: " .. tostring(err)) end
			Betty.refreshChat()
			return
		end
		return original(widget, text, textchanged, isconfirmed, wastableclick)
	end
	m.betty_ai_hooked = true
	log("chat window hooked")
	return true
end

-- if Betty or someone of the crew was talking, they stop; the sentence is said again from its beginning later
function GameTalk.cut()
	if Speech.playing then
		table.insert(Speech.items, 1, Speech.playing)
		Speech.playing, Speech.nextAt = nil, 0
		if Betty.bridge then Betty.bridge.play() end
	end
	if Speech.portrait then
		Speech.portrait = nil
		AddUITriggeredEvent("betty_ai", "portrait_off", 0)
	end
end

function Betty.onGameTalk(_, param)
	local kind, id, full, key = tostring(param or ""):match("^(%a+)|([^|]*)|?([^|]*)|?(.*)$")
	if not kind or id == "" then return end
	if kind == "on" then
		GameTalk.cutscenes[id] = { t = getElapsedTime(), key = key }
		log("game: cutscene starts " .. tostring(key) .. (full == "1" and " (fullscreen)" or " (monitor)") .. ", silence")
		GameTalk.cut()
	elseif kind == "talk" then
		local now, before, level = getElapsedTime(), GameTalk.level(), tonumber(id) or 0
		GameTalk.voice, GameTalk.voiceAt, GameTalk.why = level, now, level >= 2 and key or nil
		if level == 1 and before ~= 1 then GameTalk.discreetSince = now end
		if level == 3 and before ~= 3 then
			log("game: characters are talking (" .. tostring(key) .. "), silence")
			GameTalk.cut()
		elseif before == 3 and level ~= 3 then
			log("game: characters finished talking")
			GameTalk.quietUntil = now + 3
		elseif before == 2 and level < 2 then
			GameTalk.quietUntil = math.max(GameTalk.quietUntil or 0, now + 0.5)
		end
	elseif kind == "line" then
		GameTalk.quietUntil = getElapsedTime() + 4   -- their next line usually follows
	elseif GameTalk.cutscenes[id] then
		GameTalk.cutscenes[id] = nil
		GameTalk.quietUntil = getElapsedTime() + 3
		log("game: cutscene ends " .. tostring(id))
	end
end

------------------------------------------------------------------------------------------
-- Own window (F11): a contact list on the left (the ship, everyone aboard, each person) and one
-- conversation per contact. Same widget system as the game's chat.
------------------------------------------------------------------------------------------
local VK = { TAB = 0x09, PAUSE = 0x13, PAGEUP = 0x21, PAGEDOWN = 0x22, END = 0x23, HOME = 0x24, INSERT = 0x2D,
	ESC = 0x1B, LBUTTON = 0x01, RBUTTON = 0x02,
	SCROLL = 0x91, ["º"] = 0xDC, OEM5 = 0xDC, ["ª"] = 0xDC, ["¡"] = 0xDD, OEM6 = 0xDD }
for i = 1, 12 do VK["F" .. i] = 0x6F + i end
for i = 0, 9 do VK[tostring(i)] = 0x30 + i end
for c = 65, 90 do VK[string.char(c)] = c end
local function keyCode(name)
	name = tostring(name or ""):gsub("%s", "")
	if name == "" or name:lower() == "none" then return nil end
	if name:match("^0[xX]%x+$") then return tonumber(name) end
	return VK[name:upper()] or VK[name]
end

local Win = { name = "BettyAIWindow", shown = false, text = "", mode = "chat", target = "ship",
	threads = {}, unread = {}, drafts = {}, waiting = {}, names = {} }
Betty.window = Win
local function whoColor(who) return (who == T("You") and "\27W") or (who == "Betty" and "\27C") or (who == "Open Comms" and "\27R") or "\27Y" end

-- Conversations: "ship" (Betty), "all", "post:<post>" and "crew:<key>". A person's conversation is saved with
-- their profile, so it is still there next time.
function Win.thread(id)
	local key = id:match("^crew:(.+)$") or (id == "ship" and Crew.betty().key)
	if key then
		local d = Crew.data({ key = key })
		d.chat = d.chat or {}
		for _, l in ipairs(d.chat) do if l.who == "Betty AI" then l.who = "Open Comms" end end   -- the mod's first name
		return d.chat, key
	end
	Win.threads[id] = Win.threads[id] or {}
	return Win.threads[id]
end

function Win.add(who, text, id)
	local me = who == T("You")
	id = id or (who == "Open Comms" and Win.target) or ((me or who == "Betty") and "ship") or "all"
	local lines, key = Win.thread(id)
	lines[#lines + 1] = Betty.memory.stamp({ who = who, me = me or nil, text = text })
	while #lines > 60 do table.remove(lines, 1) end
	if key then Crew.save({ key = key }) end
	if not me then
		Win.waiting[id] = nil
		if not Win.shown or id ~= Win.target or Win.mode ~= "chat" then Win.unread[id] = (Win.unread[id] or 0) + 1 end
	end
	if Win.shown and Win.mode == "chat" and id == Win.target then Win.dirty = true end
end

-- "... is answering" above the text box
function Win.wait(id, name) Win.waiting[id] = name and { name = name, t = getElapsedTime() } or nil end
function Win.status()
	local w = Win.waiting[Win.target]
	if w and getElapsedTime() - w.t < 45 then return T("%s is answering...", w.name) end
	return ""
end

local POST_ORDER = { "pilot", "marine", "service", "other" }
local POST_NAMES = { marine = "All marines", service = "All service crew", pilot = "All pilots" }

-- what the list on the left shows, in order
function Win.contacts()
	local out = { { id = "ship", label = T("Ship (Betty)"), big = true, tip = T("Betty, the ship's AI") } }
	if #Crew.list > 0 then out[2] = { id = "all", label = T("Everyone aboard"), big = true, tip = T("The whole crew hears you and several answer") } end
	for _, post in ipairs(POST_ORDER) do
		local people = {}
		for _, m in ipairs(Crew.list) do if m.post == post or (post == "other" and not POSTS[m.post]) then people[#people + 1] = m end end
		table.sort(people, function(a, b) if a.skill ~= b.skill then return a.skill > b.skill end return a.name < b.name end)
		local group = #people > 1 and POST_NAMES[post]
		if group then out[#out + 1] = { id = "post:" .. post, label = T(group) .. " (" .. #people .. ")", space = true } end
		for i, m in ipairs(people) do
			out[#out + 1] = { id = "crew:" .. m.key, label = m.name, indent = group and true or nil, space = (i == 1 and not group) or nil,
				tip = m.name .. "\n" .. m.role .. (m.race ~= "" and (" - " .. m.race) or "") }
			Win.names["crew:" .. m.key] = m.name
		end
	end
	return out
end

function Win.title(id)
	if id == "ship" then return "Betty" end
	if id == "all" then return T("Everyone aboard") end
	local post = id:match("^post:(.+)$")
	return post and T(POST_NAMES[post] or post) or Win.names[id] or "?"
end

function Win.subtitle(id)
	if id == "ship" then return T("The ship's AI. You can also start with a name or a post: \"marine, ...\"") end
	if id == "all" then return T("Several answer. Start with a name to ask just one of them in front of the rest") end
	if id:find("^post:") then return T("Several answer, the most skilled first") end
	for _, m in ipairs(Crew.list) do
		if "crew:" .. m.key == id then return m.role .. (m.race ~= "" and (" - " .. m.race) or "") end
	end
	return T("Not aboard right now")
end

function Win.saveDraft() Win.drafts[Win.target] = Win.text ~= "" and Win.text or nil end

function Win.select(id)
	Win.pendingClose = nil
	if id ~= Win.target then
		Win.saveDraft()
		Win.target, Win.text = id, Win.drafts[id] or ""
	end
	Win.unread[id] = nil
	if Win.shown then Win.dirty, Win.activate = true, true end
end

-- Page Up / Page Down: previous / next contact without leaving the keyboard
function Win.step(by)
	local list, at = Win.contacts(), 1
	for i, c in ipairs(list) do if c.id == Win.target then at = i end end
	Win.select(list[(at - 1 + by) % #list + 1].id)
end

function Win.letThemChat()
	if Scene.busy or not AI.ready() then return end
	Win.wait("all", T("The crew"))
	withContext(function() if #Crew.list > 0 and Crew.aboard then Scene.start(nil, true) else Win.wait("all") end end)
	Win.activate = true
end

local function splitRows(text, max)
	local out = {}
	while #text > max do
		local cut = text:sub(1, max):match("^.*()%s") or max
		-- never cut in the middle of a UTF-8 character
		while cut > 1 and (text:byte(cut + 1) or 0) >= 0x80 and (text:byte(cut + 1) or 0) < 0xC0 do cut = cut - 1 end
		out[#out + 1] = text:sub(1, cut)
		text = text:sub(cut + 1)
	end
	out[#out + 1] = text
	return out
end
Win.splitRows = splitRows

function Win.display()
	if Win.mode == "settings" then return Win.displaySettings() end
	if Win.mode == "voices" then return Win.displayVoices() end
	local layer = CFG.window_layer
	-- keep the contact list where the player scrolled it
	local listTop = Win.listTable and GetTopRow(Win.listTable) or nil
	Win.listTable, Win.unread[Win.target] = nil, nil
	Helper.clearDataForRefresh(Win, layer)
	local width, listWidth, gap = Helper.scaleX(880), Helper.scaleX(240), Helper.borderSize * 2
	local height = math.floor(Helper.viewHeight * 0.58)
	local btn = Helper.scaleY(Helper.standardButtonHeight)
	Win.frame = Helper.createFrameHandle(Win, {
		layer = layer,
		x = Helper.scaleX(60),
		y = math.floor(Helper.viewHeight * 0.24),
		width = width,
		height = height,
		standardButtons = {},
		startAnimation = false,
		blurBackground = false,
		playerControls = false,
		viewHelperType = "Chat",
	})
	Win.frame:setBackground("solid", { color = Color["frame_background_semitransparent"] })

	-- title bar
	local head = Win.frame:addTable(3, { tabOrder = 4, x = 0, y = 0, width = width, highlightMode = "off", reserveScrollBar = false })
	head:setColWidth(2, btn, false)
	head:setColWidth(3, btn, false)
	local row = head:addRow(true, { fixed = true })
	local where = Crew.ship and (T(Crew.aboard and "aboard %s" or "away from %s", Crew.ship)) or ""
	row[1]:createText("Open Comms" .. (where ~= "" and ("  -  " .. where) or ""), { font = Helper.standardFontBold, fontsize = Helper.headerRow1FontSize })
	row[2]:createButton({ height = Helper.standardButtonHeight, mouseOverText = T("Settings") }):setIcon("menu_options")
	row[2].handlers.onClick = function() Win.pendingClose = nil; Win.saveDraft(); Win.mode = "settings"; Win.display() end
	row[3]:createButton({ height = Helper.standardButtonHeight }):setIcon("widget_cross_01")
	row[3].handlers.onClick = function() Win.close() end
	local top = head:getFullHeight() + gap

	-- contacts: the ship, everyone, and each person (grouped by post)
	local list = Win.frame:addTable(1, { tabOrder = 3, x = 0, y = top, width = listWidth, highlightMode = "off" })
	for _, c in ipairs(Win.contacts()) do
		row = list:addRow(true, {})
		if c.space then list.rows[#list.rows].properties.paddingTop = gap * 2 end
		local id = c.id
		row[1]:createButton({ height = c.big and math.floor(Helper.standardButtonHeight * 1.3) or Helper.standardButtonHeight, mouseOverText = c.tip or "",
			bgColor = (id == Win.target) and Color["row_background_selected"] or nil })
			:setText(c.label, { halign = "left", x = c.indent and 16 or 6, font = c.big and Helper.standardFontBold or Helper.standardFont })
			:setText2(function() local n = Win.unread[id]; return n and ("\27Y(" .. n .. ")\27X") or "" end, { halign = "right", x = 6 })
		row[1].handlers.onClick = function() Win.select(id) end
	end
	list.properties.maxVisibleHeight = height - top
	if listTop and listTop > 0 then list:setTopRow(listTop) end

	-- text box, always at the bottom, with "... is answering" above it
	local x, w = listWidth + gap, width - listWidth - gap
	local input = Win.frame:addTable(1, { tabOrder = 1, x = x, width = w, reserveScrollBar = false })
	row = input:addRow(false, { fixed = true })
	row[1]:createText(Win.status, { color = Color["text_inactive"], fontsize = Helper.standardFontSize - 1 })
	row = input:addRow(true, { fixed = true })
	local cell = row[1]
	cell:createEditBox({ height = Helper.standardButtonHeight, description = T("Message for Open Comms"), defaultText = T("Write to %s...", Win.title(Win.target)), maxChars = 255, selectTextOnActivation = false }):setText(Win.text, {})
	Win.editbox = cell   -- activated by its id once the game has created the window (as the game's map does)
	cell.handlers.onTextChanged = function(_, text) if cell == Win.editbox then Win.text = text end end
	cell.handlers.onEditBoxDeactivated = function(_, text, _, isconfirmed, wastableclick)
		if cell ~= Win.editbox then return end
		if wastableclick then
			-- a click inside the window (contact, message, scroll bar) also arrives as "confirmed": it must not send the text
			Win.activate = true
		elseif isconfirmed then
			Win.activate = true
			if text and text:find("%S") then
				Win.text, Win.drafts[Win.target] = "", nil
				Win.dirty = true
				Win.send(text)
			end
		elseif not Betty.bridge.key(VK.ESC) and (Betty.bridge.key(VK.LBUTTON) or Betty.bridge.key(VK.RBUTTON)) then
			Win.focused = false                   -- click outside: the window stays open and the player can go on flying
		else
			Win.pendingClose = getElapsedTime()   -- Esc
		end
	end
	input.properties.y = height - input:getFullHeight() - gap

	-- conversation with the selected contact. Rows must be selectable: the game does not draw a table
	-- whose non-selectable rows in a row do not fit whole.
	local t = Win.frame:addTable(2, { tabOrder = 2, x = x, y = top, width = w, highlightMode = "off" })
	t:setColWidth(2, Helper.scaleX(170), false)
	row = t:addRow(true, { fixed = true })
	local group = Win.target == "all" and #Crew.list > 0 and Crew.aboard
	if not group then row[1]:setColSpan(2) end
	row[1]:createText(Win.title(Win.target), { font = Helper.standardFontBold })
	if group then
		row[2]:createButton({ height = Helper.standardButtonHeight, mouseOverText = T("The crew talks among themselves and you listen") }):setText(T("Let them chat"), { halign = "center" })
		row[2].handlers.onClick = function() Win.letThemChat() end
	end
	row = t:addRow(true, { fixed = true })
	row[1]:setColSpan(2):createText(Win.subtitle(Win.target), { color = Color["text_inactive"], fontsize = Helper.standardFontSize - 1 })
	local lines = Win.thread(Win.target)
	if #lines == 0 then
		row = t:addRow(true, {})
		row[1]:setColSpan(2):createText(T("(no messages yet)"), { color = Color["text_inactive"] })
	end
	for i = math.max(1, #lines - 39), #lines do
		local l = lines[i]
		local name = l.me and T("You") or l.who
		for n, part in ipairs(splitRows(l.text, 240)) do
			row = t:addRow(true, {})
			row[1]:setColSpan(2):createText((n == 1 and (whoColor(name) .. name .. ":\27X ") or "") .. part, { wordwrap = true })
		end
	end
	t.properties.maxVisibleHeight = input.properties.y - top - gap
	t:setTopRow(#t.rows)
	t:setSelectedRow(#t.rows)

	Win.frame:display()
end

------------------------------------------------------------------------------------------
-- Settings (gear button in the window). Saved to %LOCALAPPDATA%\BettyAI\settings.txt, which
-- overrides config.txt and survives mod updates.
------------------------------------------------------------------------------------------
local Settings = {}
Betty.settings = Settings

local function choices(list)
	local out = {}
	for _, v in ipairs(list) do out[#out + 1] = { id = tostring(v[1]), text = v[2], icon = "", displayremoveoption = false } end
	return out
end
local function langChoices(withAuto)
	local out = withAuto and { { "auto", T("Same as the menus") } } or {}
	for _, c in ipairs({ "en", "es", "es-es", "de", "fr", "it", "pt", "ru" }) do out[#out + 1] = { c, LANG[c] and LANG[c].native or c } end
	return out
end
local function minutes(list)
	local out = {}
	for _, m in ipairs(list) do out[#out + 1] = { m, m == 0 and T("Never") or T("About every %s min", m) } end
	return out
end
local function keyChoices()
	local out = { { "none", T("No key") } }
	for _, k in ipairs({ "F7", "F8", "F10", "F11", "F12", "INSERT", "HOME", "END", "PAGEUP", "PAGEDOWN", "PAUSE" }) do out[#out + 1] = { k, k } end
	return out
end

function AI.about()
	local s = AI.service()
	if s == "player2" then return T("Free to start and no key to copy: write to Betty and approve it in your browser. The model is chosen on Player2's website.") end
	if s == "gemini" then return T("Google. Its key has a free tier.") end
	if s == "openrouter" then return T("Hundreds of models with one key, some of them free. With auto it uses a free one: they are limited to a few messages a day.") end
	if s == "openai" or s == "deepseek" then return T("Pay as you go, with your own account.") end
	if s == "groq" then return T("Very fast. Its key has a free plan with limits.") end
	if s == "local" then return T("Free and without internet. The model shares the graphics card with X4: better a small one that answers directly.") end
	return T("Any service with an OpenAI-style address: Mistral, xAI, a server of your own...")
end

-- only the rows of the chosen service
function AI.settings()
	local service = AI.service()
	local s, out = AI.services[service], {}
	if service == "player2" then return out end
	if service == "local" or service == "custom" then
		out[1] = { key = "ai_url_" .. service, label = T("Address of the AI"), kind = "text", max = 200,
			note = service == "local" and T("auto = looks for Ollama and LM Studio.") or T("For example: https://api.mistral.ai/v1") }
	end
	if service ~= "local" then
		out[#out + 1] = { secret = service == "openai" and "openaichat" or service, label = T("%s key", AI.name(service)) }
		if s.page then out[#out + 1] = { button = T("Get a key (opens your browser)"), open = s.page } end
	end
	out[#out + 1] = { key = "ai_model_" .. service, label = T("Model"), kind = "text", max = 100,
		note = s.model and T("auto = %s", s.model) or service == "local" and T("auto = the first one it has.") or nil }
	return out
end

-- what the settings screen shows, section by section
function Settings.layout()
	local ui = { { "auto", T("Game language") } }
	for code, name in pairs(Lang.available) do ui[#ui + 1] = { code, name } end
	table.sort(ui, function(a, b) return a[1] == "auto" or (b[1] ~= "auto" and a[2] < b[2]) end)
	local all = {
		{ section = T("Language") },
		{ key = "voice_language", label = T("Voice: what they say"), kind = "choice", options = langChoices(false),
			note = T("English uses Betty's original voice.") },
		{ key = "subtitle_language", label = T("Text: subtitles and chat"), kind = "choice", options = langChoices(true) },
		{ key = "ui_language", label = T("Menus: this window"), kind = "choice", options = ui },
		{ section = T("Artificial intelligence") },
		{ key = "ai_service", label = T("Who writes what they say"), kind = "choice", options = {
			{ "player2", T("Player2 (recommended to start)") }, { "gemini", "Gemini" }, { "openai", "OpenAI" }, { "openrouter", "OpenRouter" }, { "groq", "Groq" }, { "deepseek", "DeepSeek" },
			{ "local", T("On my computer (Ollama, LM Studio)") }, { "custom", T("Other, compatible with OpenAI") } }, note = AI.about() },
	}
	for _, it in ipairs(AI.settings()) do all[#all + 1] = it end
	for _, it in ipairs({
		{ section = T("Betty") },
		{ key = "reactions", label = T("Reacts to what happens"), kind = "bool" },
		{ key = "reactivity", label = T("How much she comments"), kind = "choice",
			options = { { "low", T("Only important things") }, { "normal", T("Normal") }, { "high", T("A lot") } } },
		{ key = "chatter_minutes", label = T("Talks on her own"), kind = "choice", options = minutes({ 0, 4, 8, 15, 30 }) },
		{ key = "betty_personality", label = T("Personality notes"), kind = "text", max = 400,
			note = T("Optional. For example: more sarcastic, calls me Boss.") },
		{ section = T("Crew") },
		{ key = "crew_talk_minutes", label = T("Crew chats among themselves"), kind = "choice", options = minutes({ 0, 3, 6, 10, 20 }) },
		{ key = "crew_max_replies", label = T("Max answers when you ask several"), kind = "choice",
			options = { { 1, "1" }, { 2, "2" }, { 3, "3" }, { 4, "4" }, { 5, "5" } } },
		{ key = "crew_comm_portrait", label = T("Show their face on the monitor"), kind = "bool" },
		{ key = "crew_lipsync", label = T("Move their lips (generic)"), kind = "bool" },
		{ section = T("Voice") },
		{ key = "voice_engine", label = T("Voices"), kind = "choice",
			options = { { "native", T("The game's own voices, cloned") }, { "player2", "Player2" }, { "elevenlabs", "ElevenLabs" }, { "openai", T("OpenAI or compatible") }, { "none", T("No voice (subtitles only)") } },
			note = T("Pocket and OmniVoice are free and run on your computer. Online voices use your own account and may cost money.") },
		{ key = "clone_engine", label = T("Clone them with"), kind = "choice", restart = true,
			options = { { "pocket", T("Pocket TTS (recommended)") }, { "omnivoice", T("OmniVoice (powerful NVIDIA card)") } } },
		{ key = "voice_volume", label = T("Volume of these voices"), kind = "choice", options = { { 25, "25 %" }, { 50, "50 %" }, { 75, "75 %" }, { 100, "100 %" }, { 125, "125 %" }, { 150, "150 %" } },
			note = T("They also follow the game's own volume: Settings, Sound, master and voice.") },
		{ button = T("Voice of each character..."), mode = "voices" },
		{ secret = "elevenlabs", label = T("ElevenLabs key") },
		{ secret = "openai", label = T("OpenAI (or compatible) key") },
		{ key = "openai_url", label = T("Compatible service address"), kind = "text", max = 200 },
		{ key = "openai_model", label = T("Its voice model"), kind = "text", max = 100 },
		{ key = "openai_voices", label = T("Its voices"), kind = "text", max = 400, note = T("default, or a list such as: nova:f, onyx:m") },
		{ section = T("Window and chat") },
		{ key = "chat_key", label = T("Key for this window"), kind = "choice", options = keyChoices() },
		{ key = "chat_start", label = T("When the window opens, talk to"), kind = "choice", options = { { "ship", T("The ship (Betty)") }, { "last", T("The last conversation") } } },
		{ key = "chat_echo", label = T("Also copy lines to the game chat"), kind = "bool" },
	}) do all[#all + 1] = it end
	return all
end

function Settings.value(key) return CFG[key] end
function Settings.file() return Betty.bridge and Betty.bridge.datadir and (Betty.bridge.datadir() .. "settings.txt") end

function Settings.save()
	local f = Settings.file()
	if not f then return false end
	local out = { "# Open Comms settings (written by the in-game settings screen; overrides config.txt)" }
	-- what this screen does not show and the player changed by hand or in the launcher
	for _, key in ipairs({ "betty_voice", "python", "omnivoice_python", "elevenlabs_model", "pocket_quality", "pocket_steps", "window_layer" }) do
		if CFG[key] ~= (Settings.base or {})[key] then out[#out + 1] = key .. " = " .. tostring(CFG[key]) end
	end
	local shown = {}
	for _, it in ipairs(Settings.layout()) do
		if it.key then shown[it.key] = true; out[#out + 1] = it.key .. " = " .. tostring(CFG[it.key]):gsub("[\r\n]+", " ") end
	end
	-- those of the AI services that are not in use now
	for _, service in ipairs(AI.order) do
		for _, key in ipairs({ "ai_model_" .. service, "ai_url_" .. service }) do
			if CFG[key] and not shown[key] and CFG[key] ~= (Settings.base or {})[key] then out[#out + 1] = key .. " = " .. tostring(CFG[key]) end
		end
	end
	local text = table.concat(out, "\n") .. "\n"
	local ok = Betty.bridge.writefile(f, text)
	if ok then Settings.seen = text else log("settings: could not write " .. f) end
	return ok
end

-- what a changed setting needs to take effect now
function Settings.apply(key)
	if key == "ui_language" or key == "subtitle_language" then Lang.apply()
	elseif key:find("^openai") then Cloud.lists.openai, Cast.auto.openai = nil, nil
	elseif key == "voice_engine" or key == "betty_voice" then Cloud.prepare()
	elseif key == "voice_language" then
		Cloud.lists.player2, Cast.auto.player2 = nil, nil
		if Voice.state ~= "off" then Voice.forget("off") end   -- the engine loads the new language
		Cloud.prepare()
	elseif key:find("^ai_") then
		AI.found, AI.restUntil, AI.rest = {}, 0, 0
		if AI.service() == "player2" and Betty.loginState == "idle" then Betty.login(nil, false) end
	elseif key == "chat_key" then Win.vk = Betty.bridge.key and keyCode(CFG.chat_key) end
	for _, it in ipairs(Settings.layout()) do
		if it.key == key and it.restart then Settings.restartNote = true end
	end
end

-- a setting changed: store, save and apply what can be applied now
function Settings.set(key, value)
	local old = CFG[key]
	if type(old) == "number" then value = tonumber(value) or old
	elseif type(old) == "boolean" then value = value and true or false end
	if value == old then return end
	CFG[key] = value
	log("settings: " .. key .. " = " .. ((key == "betty_personality" or key:find("_url")) and "(changed)" or tostring(value)))   -- what the player wrote stays out of the log
	Settings.save()
	Settings.apply(key)
end

-- forget what Betty and the crew remember of past conversations (profiles stay)
function Settings.forget() withContext(Settings.forgetNow) end   -- first, who is aboard
function Settings.forgetNow()
	Win.threads, Win.unread = {}, {}
	local n = #Crew.list
	local all = { Crew.betty() }
	for _, m in ipairs(Crew.list) do all[#all + 1] = m end
	for key in pairs(Crew.history) do if key ~= all[1].key then all[#all + 1] = { key = key } end end   -- those of other ships spoken to in this session
	for _, m in ipairs(all) do
		local d = Crew.data(m)
		d.history, d.scenes, d.chat = {}, {}, {}
		Crew.apart[m.key] = nil
		Crew.save(m)
	end
	log("settings: conversations forgotten (Betty and " .. n .. " crew)")
	Betty.chatLine("Open Comms", T("Conversations forgotten: Betty and %s crew members start fresh.", n))
end

function Win.displaySettings()
	local layer = CFG.window_layer
	Helper.clearDataForRefresh(Win, layer)
	local width = Helper.scaleX(620)
	local btn = Helper.scaleY(Helper.standardButtonHeight)
	Win.frame = Helper.createFrameHandle(Win, {
		layer = layer, x = Helper.scaleX(60), y = math.floor(Helper.viewHeight * 0.15),
		width = width, height = math.floor(Helper.viewHeight * 0.75),
		standardButtons = {}, startAnimation = false, blurBackground = false, playerControls = false, viewHelperType = "Chat",
	})
	Win.frame:setBackground("solid", { color = Color["frame_background_semitransparent"] })
	local t = Win.frame:addTable(3, { tabOrder = 1, x = 0, width = width, highlightMode = "off", reserveScrollBar = true })
	t:setColWidthPercent(2, 50)
	t:setColWidth(3, btn, false)
	local row = t:addRow(true, { fixed = true })
	row[1]:setColSpan(2):createText("Open Comms  -  " .. T("Settings"), { font = Helper.standardFontBold, fontsize = Helper.headerRow1FontSize })
	row[3]:createButton({ height = Helper.standardButtonHeight }):setIcon("widget_cross_01")
	row[3].handlers.onClick = function() Win.close() end

	for _, it in ipairs(Settings.layout()) do
		if it.section then
			row = t:addRow(false, {})
			row[1]:setColSpan(3):createText(it.section, { font = Helper.standardFontBold })
		elseif it.button then
			row = t:addRow(true, {})
			row[2]:setColSpan(2):createButton({ height = Helper.standardButtonHeight }):setText(it.button, { halign = "center" })
			row[2].handlers.onClick = function() if it.open then Betty.bridge.openurl(it.open) else Win.mode = it.mode; Win.display() end end
		elseif it.secret then
			row = t:addRow(true, {})
			row[1]:createText(it.label, { wordwrap = true })
			row[2]:setColSpan(2):createEditBox({ height = Helper.standardButtonHeight, description = it.label, maxChars = 255, selectTextOnActivation = false,
				defaultText = Cloud.keys()[it.secret] and T("(saved; write - to delete it)") or T("(none)") }):setText("", {})
			row[2].handlers.onEditBoxDeactivated = function(_, text, textchanged)
				if textchanged and text and text:find("%S") then
					Cloud.setKey(it.secret, text:find("^%s*%-%s*$") and "" or text)
					Win.dirty = true
				end
			end
		else
			row = t:addRow(true, {})
			row[1]:createText(it.label .. (it.restart and " *" or ""), { wordwrap = true })
			local key = it.key
			if it.kind == "bool" then
				row[2]:createCheckBox(CFG[key] == true, { height = Helper.standardButtonHeight, width = Helper.standardButtonHeight })
				row[2].handlers.onClick = function(_, checked) Settings.set(key, checked) end
			elseif it.kind == "choice" then
				local cur = tostring(CFG[key])
				local opts = choices(it.options)
				local found = false
				for _, o in ipairs(opts) do if o.id == cur then found = true end end
				if not found then table.insert(opts, 1, { id = cur, text = cur, icon = "", displayremoveoption = false }) end
				row[2]:setColSpan(2):createDropDown(opts, { startOption = cur, height = Helper.standardButtonHeight }):setTextProperties({ halign = "left" })
				row[2].handlers.onDropDownConfirmed = function(_, id) Settings.set(key, id); Win.display() end
			else
				row[2]:setColSpan(2):createEditBox({ height = Helper.standardButtonHeight, description = it.label, maxChars = it.max or 255, selectTextOnActivation = false })
					:setText(tostring(CFG[key] or ""), {})
				row[2].handlers.onEditBoxDeactivated = function(_, text, textchanged)
					if textchanged then Settings.set(key, text or "") end
				end
			end
			if it.note then
				row = t:addRow(false, {})
				row[1]:setColSpan(3):createText(it.note, { color = Color["text_inactive"], fontsize = Helper.standardFontSize - 2, wordwrap = true })
			end
		end
	end
	row = t:addRow(false, {})
	row[1]:setColSpan(3):createText((AI.service() == "player2" and T("Player2: %s", Betty.loginState == "ok" and T("connected") or T("not connected")) or AI.problem() or T("AI: %s", AI.name())) ..
		(Settings.restartNote and ("   " .. T("* applies after reloading the game or save")) or ""), { color = Color["text_inactive"], wordwrap = true })
	row = t:addRow(true, {})
	row[1]:createButton({ height = Helper.standardButtonHeight }):setText(T("Forget all conversations"), { halign = "center" })
	row[1].handlers.onClick = function() Settings.forget() end
	row[2]:setColSpan(2):createButton({ height = Helper.standardButtonHeight }):setText(T("Back to chat"), { halign = "center" })
	row[2].handlers.onClick = function() Win.mode = "chat"; Win.activate = true; Win.display() end
	t.properties.maxVisibleHeight = math.floor(Helper.viewHeight * 0.72)
	Win.frame.properties.height = t:getVisibleHeight() + Helper.borderSize * 2
	Win.editbox = nil
	Win.frame:display()
end

-- A voice for each character: Betty and whoever is aboard
function Win.displayVoices()
	local layer = CFG.window_layer
	Helper.clearDataForRefresh(Win, layer)
	for _, service in ipairs(Cloud.order) do
		if not Cloud.lists[service] and Cloud.available(service) and not Win.asked[service] then
			Win.asked[service] = true
			Cloud.list(service, function() if Win.mode == "voices" then Win.dirty = true end end)
		end
	end
	local width, btn = Helper.scaleX(760), Helper.scaleY(Helper.standardButtonHeight)
	Win.frame = Helper.createFrameHandle(Win, {
		layer = layer, x = Helper.scaleX(60), y = math.floor(Helper.viewHeight * 0.15),
		width = width, height = math.floor(Helper.viewHeight * 0.75),
		standardButtons = {}, startAnimation = false, blurBackground = false, playerControls = false, viewHelperType = "Chat",
	})
	Win.frame:setBackground("solid", { color = Color["frame_background_semitransparent"] })
	local t = Win.frame:addTable(3, { tabOrder = 1, x = 0, width = width, highlightMode = "off", reserveScrollBar = true })
	t:setColWidthPercent(2, 50)
	t:setColWidth(3, btn * 3, false)
	local row = t:addRow(true, { fixed = true })
	row[1]:setColSpan(2):createText("Open Comms  -  " .. T("Voices"), { font = Helper.standardFontBold, fontsize = Helper.headerRow1FontSize })
	row[3]:createButton({ height = Helper.standardButtonHeight }):setText(T("Back"), { halign = "center" })
	row[3].handlers.onClick = function() Win.mode = "settings"; Win.display() end
	local people = { false }
	for _, m in ipairs(Crew.list) do people[#people + 1] = m end
	for _, m in ipairs(people) do
		local who, gender, cur = m or nil, (m and not m.female) and "m" or "f", Cast.choice(m or nil)
		local opts, found = { { "auto", T("Automatic") }, { "native", T("Original, from the game") } }, cur == "auto" or cur == "native"
		for _, service in ipairs(Cloud.order) do
			for pass = 1, 2 do   -- voices of their own gender first
				for _, v in ipairs(Cloud.lists[service] or {}) do
					if (v.gender == gender) == (pass == 1) then
						local id = service .. ":" .. v.id
						if id == cur then found = true end
						opts[#opts + 1] = { id, Cloud.names[service] .. ": " .. v.name }
					end
				end
			end
		end
		if not found then opts[#opts + 1] = { cur, cur } end
		row = t:addRow(true, {})
		row[1]:createText(m and (m.name .. (m.role ~= "" and (" (" .. m.role .. ")") or "")) or "Betty", { wordwrap = true })
		row[2]:createDropDown(choices(opts), { startOption = cur, height = Helper.standardButtonHeight }):setTextProperties({ halign = "left" })
		row[2].handlers.onDropDownConfirmed = function(_, id) Cast.set(who, id) end
		row[3]:createButton({ height = Helper.standardButtonHeight }):setText(T("Listen"), { halign = "center" })
		row[3].handlers.onClick = function() Cast.listen(who) end
	end
	row = t:addRow(true, {})
	row[1]:setColSpan(3):createText(T("Automatic gives everyone a different voice. To see more voices here, connect Player2 or save a key in the settings."),
		{ color = Color["text_inactive"], fontsize = Helper.standardFontSize - 2, wordwrap = true })
	t.properties.maxVisibleHeight = math.floor(Helper.viewHeight * 0.72)
	Win.frame.properties.height = t:getVisibleHeight() + Helper.borderSize * 2
	Win.editbox = nil
	Win.frame:display()
end

function Cast.set(m, choice)
	log("voices: " .. (m and m.name or "Betty") .. " = " .. choice)
	if m then
		Crew.data(m).voice = choice ~= "auto" and choice or nil
		Crew.save(m)
	else
		CFG.betty_voice = choice
		Settings.save()
	end
	if choice == "native" then Voice.start() end
end

function Cast.listen(m)
	local en = CFG.voice_language == "en"
	local text = m and (en and "This is how I sound, Captain." or T("This is how I sound, Captain.")) or (en and "This is how I sound, Commander." or T("This is how I sound, Commander."))
	Voice.preview = (Voice.preview or 0) + 1
	local mine, out = Voice.preview, Voice.dir .. "preview_" .. (Voice.preview % 5) .. ".wav"
	Cast.say(m, text, out, function(r)
		if r.ok then if mine == Voice.preview then Cloud.play(out) end
		else log("voices: " .. tostring(r.error)); Betty.chatLine("Open Comms", T("That voice did not work: %s", tostring(r.error):sub(1, 150))) end
	end)
end

function Win.viewCreated(layer, ...)
	if layer == CFG.window_layer then Win.listTable = select(2, ...) end
end

function Win.open()
	if Win.shown then return end
	Win.shown, Win.activate, Win.focused, Win.mode = true, true, true, "chat"
	Win.asked = {}
	Win.openedAt = getElapsedTime()
	if CFG.chat_start ~= "last" then Win.select("ship") else Win.select(Win.target) end
	Win.dirty = nil
	withContext(function() end)   -- refresh who is aboard; the list is redrawn only if it changed
	local ok, err = pcall(Win.display)
	if not ok then Win.shown = false; log("window: could not open: " .. tostring(err)) end
end

function Win.close()
	if not Win.shown then return end
	Win.saveDraft()
	Win.shown, Win.activate, Win.dirty, Win.focused = false, nil, nil, nil
	pcall(Helper.clearFrame, Win, CFG.window_layer)
	Win.frame, Win.listTable, Win.editbox = nil, nil, nil
end

function Win.onCloseElement(dueToClose, layer) Win.close() end

function Win.send(text)
	local now = getElapsedTime()
	local mark = Win.target .. "|" .. text
	if mark == Win.lastSent and now - (Win.lastSentAt or -100) < 2 then return end   -- the same Enter arriving twice
	Win.lastSent, Win.lastSentAt = mark, now
	log("player (window, " .. Win.target:gsub("%d+", "#") .. "): " .. text:sub(1, 200))
	local ok, err = pcall(Betty.handlePlayerText, (text:gsub("^@%s*", "")), Win.target)
	if not ok then log("error: " .. tostring(err)) end
end

function Win.update()
	if Win.pendingClose and getElapsedTime() - Win.pendingClose > 0.2 then Win.pendingClose = nil; Win.close() end
	if not Win.vk then return end
	local down = Betty.bridge.key(Win.vk)
	if down and not Win.keyDown then
		if Win.shown then Win.close() else Win.open() end
	end
	Win.keyDown = down
	if not Win.shown then return end
	local now = getElapsedTime()
	if Win.mode == "chat" then
		local step = (Win.vk ~= VK.PAGEUP and Betty.bridge.key(VK.PAGEUP) and -1) or (Win.vk ~= VK.PAGEDOWN and Betty.bridge.key(VK.PAGEDOWN) and 1) or nil
		if step and not Win.stepDown then Win.step(step) end
		Win.stepDown = step ~= nil
	end
	if Win.dirty and not Betty.bridge.key(VK.LBUTTON) then   -- never rebuild the window under a pressed mouse button
		Win.dirty = nil
		if Win.focused then Win.activate = true end
		local ok, err = pcall(Win.display)
		if not ok then log("window: " .. tostring(err)) end
	end
	-- the text box is activated once, when the game has created it and the key that opened the window is up
	-- (if the key still reaches the game, it could take the focus away)
	if Win.activate and Win.mode ~= "chat" then Win.activate = nil end
	if Win.frame and now >= (Win.nextRefresh or 0) then
		Win.nextRefresh = now + 0.25
		pcall(Win.frame.update, Win.frame)   -- unread counters and "... is answering"
	end
	if Win.activate and not Betty.bridge.key(VK.LBUTTON) then
		if Win.keyDown then Win.activateFrom = nil end
		Win.activateFrom = Win.activateFrom or (not Win.keyDown and now) or nil
		if Win.activateFrom and Win.editbox and Win.editbox.id and now - Win.activateFrom >= (now - Win.openedAt < 1 and 0.1 or 0.03) then
			Win.activate, Win.activateFrom, Win.focused = nil, nil, true
			local ok, err = pcall(ActivateEditBox, Win.editbox.id)
			log(ok and ("window: text box activated (id " .. tostring(Win.editbox.id) .. ")") or ("window: could not activate the text box: " .. tostring(err)))
		elseif Win.activateFrom and now - Win.activateFrom > 2 then
			log("window: the text box was never created")
			Win.activate, Win.activateFrom, Win.tries = nil, nil, nil
		end
	end
end

------------------------------------------------------------------------------------------
-- Start
------------------------------------------------------------------------------------------
local STEPS = {
	{ "answers", function() Betty.update(); AI.update(); AI.beat() end }, { "memory", function() Memory.update() end }, { "session", function() Session.update() end },
	{ "settings", function() Settings.watch() end }, { "login", function() Betty.pollDevice() end }, { "voice", function() Voice.update() end },
	{ "speech", function() Speech.update() end },
	{ "chat", function() if not Betty.chatHooked then Betty.chatHooked = Betty.hookChat() end end },
	{ "context", function()
		if Betty.waitingContext and Betty.contextDeadline and getElapsedTime() > Betty.contextDeadline then Betty.onContext(nil, nil, true) end
	end },
	{ "autopilot", function() Betty.watchAutopilot() end }, { "story", function() Story.update() end },
	{ "reactions", function() React.unblock(); React.update() end }, { "window", function() Win.update() end }, { "chat check", function() Betty.checkChat() end },
}
-- each part on its own: if one fails, the others go on, and the log is not flooded
local failed = {}
local function onUpdate()
	for _, s in ipairs(STEPS) do
		local ok, err = pcall(s[2])
		if not ok then
			failed[s[1]] = (failed[s[1]] or 0) + 1
			if failed[s[1]] <= 3 then log("error in " .. s[1] .. ": " .. tostring(err)) end
		end
	end
end

-- config.txt and then settings.txt (the in-game settings screen): "key = value" lines, "#" comments
local function readSettings(text)
	for line in (text .. "\n"):gmatch("([^\n]*)\n") do
		line = line:gsub("^%s*#.*$", ""):gsub("%s#%s.*$", ""):gsub("^%s+", ""):gsub("%s+$", "")
		local k, v = line:match("^([%w_]+)%s*=%s*(.-)$")
		if k and CFG[k] ~= nil and (v ~= "" or k == "betty_personality") then
			if type(CFG[k]) == "number" then CFG[k] = tonumber(v) or CFG[k]
			elseif type(CFG[k]) == "boolean" then CFG[k] = (v:lower() == "true" or v == "1" or v:lower() == "si" or v:lower() == "sí")
			else CFG[k] = (k:find("language") and v:lower() or v) end
		end
	end
end

-- interface language: setting, or the game's own language (t files say which one, page 90105)
function Lang.apply()
	local code = CFG.ui_language
	if code == "auto" then
		local ok, g = pcall(ReadText, 90105, 1)
		code = (ok and type(g) == "string" and g:match("^%a%a$")) and g or "en"
	end
	local wanted = code   -- subtitles can be in a language the interface is not translated to: the AI writes them
	Lang.map = {}
	if code ~= "en" then
		local text = Betty.bridge.readfile(Betty.bridge.moddir() .. "lang/" .. code .. ".txt")
		if text then Lang.map = Lang.parse(text) else code = "en" end
	end
	Lang.code = code
	if CFG.subtitle_language == "auto" then Betty.subLang = (LANG[wanted] and wanted) or "en" else Betty.subLang = CFG.subtitle_language end
end

-- which translations exist (lang/<code>.txt with a "# language: Name" line)
function Lang.scan()
	for _, c in ipairs({ "es", "de", "fr", "it", "pt", "ru", "pl", "zh", "ja", "ko" }) do
		local text = Betty.bridge.readfile(Betty.bridge.moddir() .. "lang/" .. c .. ".txt")
		if text then
			local _, name = Lang.parse(text)
			Lang.available[c] = name or c
		end
	end
end

local function loadConfig()
	local text = Betty.bridge.readfile(Betty.bridge.moddir() .. "config.txt")
	if text then readSettings(text) else log("no config.txt: using defaults") end
	local f = Betty.bridge.datadir and (Betty.bridge.datadir() .. "settings.txt")
	Settings.base = {}
	for k, v in pairs(CFG) do Settings.base[k] = v end
	local own = f and Betty.bridge.readfile(f)
	Settings.seen = own
	if own then readSettings(own); log("settings: loaded " .. f) end
	-- names used before there were more kinds of voices
	if CFG.voice_engine == "pocket" or CFG.voice_engine == "omnivoice" then CFG.clone_engine, CFG.voice_engine = CFG.voice_engine, "native" end
	Lang.scan()
	Lang.apply()
	log("config: voice " .. CFG.voice_language .. " (" .. CFG.voice_engine .. "), subtitles " .. subLang() .. ", interface " .. Lang.code)
end

-- the launcher (or a text editor) changed settings.txt or the keys while the game is open: they are taken at once
function Settings.watch()
	if getElapsedTime() < (Settings.nextLook or 0) or not Betty.bridge or not Betty.bridge.datadir or not Settings.base then return end
	Settings.nextLook = getElapsedTime() + 2
	local keys = Betty.bridge.readfile(Betty.bridge.datadir() .. "api_keys.txt") or ""
	if Settings.keysSeen and keys ~= Settings.keysSeen then
		Cloud.saved = nil
		Cloud.lists = {}
		Cloud.prepare()
	end
	Settings.keysSeen = keys
	local text = Betty.bridge.readfile(Settings.file())
	if not text or text == Settings.seen or not text:find("\n$") then return end   -- no news, or half written
	Settings.seen = text
	local before = {}
	for k, v in pairs(CFG) do before[k] = v end
	readSettings(text)
	local n = 0
	for k, v in pairs(before) do if CFG[k] ~= v then n = n + 1; Settings.apply(k) end end
	log("settings: " .. n .. " changed outside the game")
	if n > 0 and Win.mode ~= "chat" then Win.dirty = true end
end

local function init()
	-- the MD script asks after loading a save, and tells the player if nobody answers (see StartCheck)
	RegisterEvent("betty_ai.ping", function() AddUITriggeredEvent("betty_ai", "pong", Betty.bridge and "ok" or package and "nodll" or "protected") end)
	if not package then log("Protected UI Mode is on: the game does not allow the DLL") return end
	local loaded, f, err = pcall(function() return package.loadlib(CFG.dll, "luaopen_llm_bridge") end)
	if not loaded then f, err = nil, f end
	if not f then
		log("could not load the DLL: " .. tostring(err))
		return
	end
	Betty.bridge = f()
	pcall(function() math.randomseed(tonumber(C.GetCurrentUTCDataTime()) % 100000 + math.floor(getElapsedTime() * 1000)) end)
	loadConfig()
	RegisterEvent("betty_ai.context", Betty.onContext)
	RegisterEvent("betty_ai.event", Betty.onGameEvent)
	RegisterEvent("betty_ai.crew", Betty.onCrew)
	RegisterEvent("betty_ai.busy", Betty.onGameTalk)
	RegisterEvent("betty_ai.said", Betty.onSaid)
	RegisterEvent("betty_ai.memory", Betty.onMemory)
	-- ventana propia
	Win.vk = Betty.bridge.key and keyCode(CFG.chat_key)
	if Win.vk then
		Menus = Menus or {}
		table.insert(Menus, Win)
		if Helper then Helper.registerMenu(Win) end
		log("window: opens with " .. CFG.chat_key)
	elseif (CFG.chat_key or ""):lower() ~= "none" then
		log("window: unknown key in config.txt: " .. tostring(CFG.chat_key))
	end
	SetScript("onUpdate", onUpdate)
	log("loaded")
	Voice.dir = Betty.bridge.tempdir()
	Cloud.prepare()
	if AI.service() == "player2" or loadKey() then Betty.login(nil, false) end   -- with another AI, only for Player2's voices
end

init()
