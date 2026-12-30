# Open Comms - local voice engine. Plain Python: read it before running it if you like.
# The mod's DLL starts it hidden and talks to it with one JSON line at a time over stdin/stdout. It opens no ports.
#   {"op": "setup", "engine": "pocket"|"omnivoice", "language": "en", "quality": "high", "steps": 4, "cache": "<folder>"}
#                                                        -> {"ok": true, "engine": ..., "cloning": true|false}
#   {"op": "voice_betty", "id": "betty"}                 -> clones Betty's voice from a few of her own lines, read from
#                                                           this computer's game files (nothing of it ships with the mod)
#   {"op": "voice_page", "id": "npc_10101", "page": 10101, "female": false} -> the same for a crew member's voice
#   {"op": "say", "id": "betty", "text": ..., "out": "<wav>", "fallback": "betty"} -> {"ok": true, "seconds": 2.4}
# Engines: Pocket TTS (Kyutai, runs on the CPU, so the graphics card is all for the game) and OmniVoice (k2-fsa, needs an
# NVIDIA card). Everything else it prints goes to stderr.
import json
import os
import sys
import time
import warnings
import wave

warnings.filterwarnings("ignore")
# Hugging Face's newer downloader (Xet) breaks halfway for some people ("CAS Client Error"): the plain one resumes. And
# "kernels" would load a speed-up that needs triton, which Windows does not have ("Failed to load OmniVoice on device=cuda").
os.environ.setdefault("HF_HUB_DISABLE_XET", "1")
os.environ.setdefault("USE_HUB_KERNELS", "NO")
# an install that keeps the models next to its Python (the launcher's, Capri's) uses that folder. A Hugging Face session
# opened in the usual place still counts.
_base = os.path.dirname(os.path.dirname(os.path.abspath(sys.executable)))
for _name in ("models", "modelos"):
    if "HF_HOME" not in os.environ and os.path.isdir(os.path.join(_base, _name, "hub")):
        os.environ["HF_HOME"] = os.path.join(_base, _name)
        _token = os.path.join(os.path.expanduser("~"), ".cache", "huggingface", "token")
        if os.path.isfile(_token) and not os.path.isfile(os.path.join(_base, _name, "token")):
            os.environ.setdefault("HF_TOKEN_PATH", _token)
cfg = {"engine": "pocket", "language": "en", "quality": "high", "steps": 4, "cache": ""}
engine = None

# small libraries the installer adds for an engine that was already on this computer, without touching that engine
EXTRA = os.path.join(os.environ.get("LOCALAPPDATA", ""), "BettyAI", "pylibs")
if os.path.isdir(EXTRA):
    sys.path.append(EXTRA)


def log(text):
    print(text, file=sys.stderr, flush=True)


class Pocket:
    LANGUAGES = {"en": "english", "es": "spanish", "fr": "french", "de": "german", "it": "italian", "pt": "portuguese"}
    # catalogue voices for installs without the cloning model (it asks for a free Hugging Face account)
    FEMALE = ["alba", "anna", "vera", "fantine", "eponine", "azelma", "mary", "jane", "eve", "caro_davy"]
    MALE = ["marius", "javert", "jean", "charles", "paul", "george", "michael", "bill_boerst", "peter_yearsley", "stuart_bell"]

    def __init__(self):
        from pocket_tts import TTSModel
        name = self.LANGUAGES.get(cfg["language"][:2].lower())
        if not name:
            raise RuntimeError(f"Pocket TTS does not speak this language: {cfg['language']}")
        # "high": the 24-layer model except in English (there it is slower than real time on a CPU)
        variants = [name] if cfg["quality"] == "fast" else (
            ["english_2026-09_24l", name] if name == "english" and cfg["quality"] == "max" else
            ([name] if name == "english" else [name + "_24l", name]))
        error = None
        for v in variants:
            try:
                t = time.time()
                self.model, self.variant = TTSModel.load_model(language=v, sampler_decode_steps=cfg["steps"]), v
                log(f"Pocket {v} loaded in {time.time() - t:.1f} s")
                break
            except Exception as e:  # noqa: BLE001
                error = e
                log(f"Pocket {v} did not load: {e}")
        else:
            raise error
        self.cloning = bool(getattr(self.model, "has_voice_cloning", True))
        self.voices = {}

    def clone(self, vid, sample, _text, female, number):
        from pathlib import Path
        if not self.cloning:
            names = self.FEMALE if female else self.MALE
            self.voices[vid] = self.model.get_state_for_audio_prompt(names[number % len(names)])
            return
        from pocket_tts.models.model_state import export_model_state
        saved = f"{os.path.splitext(sample)[0]}.{self.variant}.safetensors"
        if os.path.exists(saved):
            try:
                self.voices[vid] = self.model.get_state_for_audio_prompt(saved)
                return
            except Exception as e:  # noqa: BLE001
                log(f"{saved} is damaged, cloning again: {e}")
        state = self.model.get_state_for_audio_prompt(Path(sample))
        part = f"{os.path.splitext(sample)[0]}.part.safetensors"   # the game may close, and this with it, halfway
        try:
            export_model_state(state, part)
            os.replace(part, saved)
        except Exception as e:  # noqa: BLE001
            log(f"could not save {saved}: {e}")
        self.voices[vid] = state

    def say(self, vid, text, out):
        import numpy as np
        audio = self.model.generate_audio(self.voices[vid], text).numpy()
        return write_wav(out, np.asarray(audio), self.model.sample_rate)


class OmniVoice:
    """Uses an omnivoice-server that is already running on this computer (another mod may have it open); if there is none,
    loads the model in this process."""
    SERVER = "http://127.0.0.1:8880"
    STEPS = 12   # under 2 s a line while the game runs on a 6 GB card; the default (32) is too slow

    def __init__(self):
        self.cloning, self.voices, self.model = True, {}, None
        self.server = self.alive()
        if self.server:
            log("OmniVoice: using the server that is already open")
            return
        import torch
        from omnivoice import OmniVoice as Model
        if not torch.cuda.is_available():
            raise RuntimeError("OmniVoice needs an NVIDIA graphics card")
        t = time.time()
        self.model = Model.from_pretrained("k2-fsa/OmniVoice", device_map="cuda", dtype=torch.float16)
        log(f"OmniVoice loaded in {time.time() - t:.1f} s")

    def alive(self):
        import urllib.request
        try:
            with urllib.request.urlopen(self.SERVER + "/health", timeout=1) as r:
                return bool(json.load(r).get("ready"))
        except Exception:  # noqa: BLE001
            return False

    def clone(self, vid, sample, text, _female, _number):
        if self.server:
            self.voices[vid] = (sample, text)
        else:
            import torch
            with torch.inference_mode():
                self.voices[vid] = self.model.create_voice_clone_prompt(sample, ref_text=text)
            # cloning leaves the card's memory full, and Windows then moves it to RAM: a line took 30 s instead of 1
            torch.cuda.empty_cache()

    def say(self, vid, text, out):
        import numpy as np
        if self.server:
            return self.say_server(vid, text, out)
        import torch
        with torch.inference_mode():
            audio = self.model.generate(text, language=cfg["language"][:2], voice_clone_prompt=self.voices[vid], num_step=self.STEPS)[0]
        return write_wav(out, np.asarray(audio).reshape(-1), self.model.sampling_rate)

    def say_server(self, vid, text, out):
        import urllib.request
        import uuid
        sample, ref = self.voices[vid]
        mark = uuid.uuid4().hex
        body = b""
        for k, v in (("text", text), ("ref_text", ref), ("language", cfg["language"][:2]), ("num_step", str(self.STEPS)), ("response_format", "wav")):
            body += f'--{mark}\r\nContent-Disposition: form-data; name="{k}"\r\n\r\n{v}\r\n'.encode("utf-8")
        body += (f'--{mark}\r\nContent-Disposition: form-data; name="ref_audio"; filename="ref.wav"\r\n'
                 "Content-Type: audio/wav\r\n\r\n").encode() + open(sample, "rb").read() + f"\r\n--{mark}--\r\n".encode()
        ask = urllib.request.Request(self.SERVER + "/v1/audio/speech/clone", body, {"Content-Type": f"multipart/form-data; boundary={mark}"})
        with urllib.request.urlopen(ask, timeout=60) as r:
            data = r.read()
        with open(out + ".part", "wb") as f:
            f.write(data)
        os.replace(out + ".part", out)
        with wave.open(out, "rb") as w:
            return w.getnframes() / w.getframerate()


def write_wav(path, audio, rate):
    import numpy as np
    pcm = (np.clip(audio, -1, 1) * 32767).astype(np.int16)
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    with wave.open(path + ".part", "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(pcm.tobytes())
    os.replace(path + ".part", path)
    return len(pcm) / rate


# ---- the voices of the game, read from its own .cat/.dat files ----
GAME = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
RATE = 24000
_index = None


def cat_index():
    """{path: (.dat file, offset, size)} of the English voices and the English text base."""
    global _index
    if _index is not None:
        return _index
    import glob
    found = {}
    game = glob.escape(GAME)   # folders such as "X4 [GOG]"
    cats = sorted(glob.glob(os.path.join(game, "[0-9][0-9].cat")))
    cats += sorted(glob.glob(os.path.join(game, "extensions", "*", "ext_[0-9][0-9].cat")))
    for cat in cats:
        dat, off = cat[:-4] + ".dat", 0
        try:
            with open(cat, encoding="utf-8", errors="replace") as f:
                for line in f:
                    parts = line.rstrip("\n").rsplit(" ", 3)
                    if len(parts) != 4:
                        continue
                    path, size = parts[0], int(parts[1])
                    low = path.lower()
                    if low.startswith("voice-l044/") or (low == "t/0001-l044.xml" and os.path.dirname(cat) == GAME):
                        found[low] = (dat, off, size)
                    off += size
        except (OSError, ValueError) as e:   # another mod's damaged file
            log(f"{cat}: {e}")
    _index = found
    return _index


def cat_read(path):
    dat, off, size = cat_index()[path]
    with open(dat, "rb") as d:
        d.seek(off)
        return d.read(size)


def page_texts(page):
    import re
    idx = cat_index()
    if "t/0001-l044.xml" not in idx:
        return {}
    s = cat_read("t/0001-l044.xml").decode("utf-8", "replace")
    m = re.search(r'<page id="%d"[^>]*>(.*?)</page>' % page, s, re.S)
    if not m:
        return {}
    return {tid: re.sub(r"\(.*?\)", "", t).strip() for tid, t in re.findall(r'<t id="(\d+)">(.*?)</t>', m.group(1))}


def decode(data):
    import io
    import numpy as np
    try:
        import av
    except ImportError:
        import soundfile
        audio, rate = soundfile.read(io.BytesIO(data), dtype="float32", always_2d=True)
        audio = audio.mean(axis=1)
        if rate != RATE:
            from math import gcd
            from scipy.signal import resample_poly
            g = gcd(RATE, rate)
            audio = resample_poly(audio, RATE // g, rate // g).astype(np.float32)
        return audio
    out = []
    with av.open(io.BytesIO(data)) as c:
        rs = av.AudioResampler(format="flt", layout="mono", rate=RATE)
        for frame in c.decode(audio=0):
            for piece in rs.resample(frame):
                out.append(piece.to_ndarray().reshape(-1))
        for piece in rs.resample(None):
            out.append(piece.to_ndarray().reshape(-1))
    return np.concatenate(out) if out else np.zeros(0, np.float32)


def trim(a, threshold=0.012):
    import numpy as np
    loud = np.nonzero(np.abs(a) > threshold)[0]
    if len(loud) == 0:
        return a[:0]
    pad = int(RATE * 0.08)
    return a[max(0, loud[0] - pad):loud[-1] + pad]


BETTY_PAGE, BETTY_LINES = 10002, ["218", "607", "801", "802", "352"]


def build_sample(page, out_wav, lines=None):
    """A 12-16 s sample of a game voice: a few calm lines of theirs, trimmed, at the same level and with short pauses.
    Their words are saved next to it (<sample>.txt): OmniVoice needs them."""
    import re
    import numpy as np
    prefix = f"voice-l044/{page}/normal/"
    files = {os.path.splitext(p[len(prefix):])[0]: p for p in cat_index() if p.startswith(prefix)}
    if not files:
        raise RuntimeError(f"the game has no voice files for page {page}")
    texts = page_texts(page)
    if lines:
        chosen = [tid for tid in lines if tid in files]
    else:
        alarm = re.compile(r"^(attention|warning|danger|alert|help|die|run)", re.I)
        good = [tid for tid, t in texts.items() if tid in files and t.endswith(".") and "!" not in t
                and "*" not in t and not alarm.match(t) and 5 <= len(t.split()) <= 18]
        if len(good) < 4:
            good = list(files)
        # always the same lines for the same voice, spread over the whole page
        good.sort(key=lambda x: int(x) if x.isdigit() else 0)
        chosen = good[::max(1, len(good) // 40)]
    pieces, said, total = [], [], 0.0
    pause = np.zeros(int(RATE * 0.3), np.float32)
    for tid in chosen:
        try:
            a = trim(decode(cat_read(files[tid])))
        except Exception:  # noqa: BLE001
            continue
        secs = len(a) / RATE
        peak = float(np.max(np.abs(a))) if len(a) else 0
        if not lines and (not (2.0 <= secs <= 7.0 and peak >= 0.05) or total + secs > 15.0):
            continue
        pieces += [a / peak * 0.85, pause]
        said.append(texts.get(tid, ""))
        total += secs
        if not lines and total >= 12.0:
            break
    if total < 4.0:
        raise RuntimeError(f"too few usable lines on page {page}")
    write_wav(out_wav, np.concatenate(pieces[:-1]), RATE)
    words = os.path.splitext(out_wav)[0] + ".txt"
    with open(words + ".part", "w", encoding="utf-8") as f:
        f.write(" ".join(said))
    os.replace(words + ".part", words)
    log(f"sample of voice {page}: {total:.1f} s")


def game_voice(vid, page, name, female, lines=None):
    if engine is None:
        raise RuntimeError("the voice engine did not load")
    if vid in engine.voices:
        return
    sample = os.path.join(cfg["cache"], name + ".wav")
    words = os.path.join(cfg["cache"], name + ".txt")
    if engine.cloning and not (os.path.exists(sample) and os.path.exists(words)):
        build_sample(page, sample, lines)
    engine.clone(vid, sample, open(words, encoding="utf-8").read() if engine.cloning else "", female, page)


def say(ask):
    if engine is None:
        raise RuntimeError("the voice engine did not load")
    vid = ask.get("id") or "betty"
    if vid not in engine.voices:
        vid = ask.get("fallback")
        if vid not in engine.voices:
            raise RuntimeError(f"unknown voice: {ask.get('id')}")
    return {"ok": True, "seconds": round(engine.say(vid, ask["text"], ask["out"]), 3)}


def handle(ask):
    global engine
    op, t = ask.get("op"), time.time()
    if op == "setup":
        new = dict(cfg, engine=ask.get("engine") or "pocket", language=ask.get("language") or "en",
                   quality=ask.get("quality") if ask.get("quality") in ("max", "high", "fast") else "high",
                   steps=max(1, min(8, int(ask.get("steps") or 4))), cache=ask.get("cache") or cfg["cache"])
        if engine is None or new != cfg:
            engine = None   # never two models at once; and if this one fails, the next setup tries again
            import gc
            gc.collect()
            if "torch" in sys.modules and sys.modules["torch"].cuda.is_available():
                sys.modules["torch"].cuda.empty_cache()
            cfg.update(new)
            engine = OmniVoice() if cfg["engine"] == "omnivoice" else Pocket()
        return {"ok": True, "engine": cfg["engine"], "cloning": engine.cloning}
    if op == "say":
        return say(ask)
    if op == "voice_betty":
        game_voice(ask["id"], BETTY_PAGE, "betty", True, BETTY_LINES)
    elif op == "voice_page":
        game_voice(ask["id"], int(ask["page"]), f"npc_{int(ask['page'])}", bool(ask.get("female")))
    else:
        return {"ok": False, "error": f"unknown op: {op}"}
    return {"ok": True, "seconds": round(time.time() - t, 2)}


def main():
    # only the protocol goes to stdout: some libraries print there
    answers = os.fdopen(os.dup(1), "w", encoding="utf-8", newline="\n")
    os.dup2(2, 1)
    sys.stdin.reconfigure(encoding="utf-8", errors="replace")
    print(json.dumps({"ok": True, "ready": True}), file=answers, flush=True)
    for line in sys.stdin:
        line = line.lstrip("\ufeff").strip()
        if not line:
            continue
        ask = {}
        try:
            ask = json.loads(line)
            reply = handle(ask)
        except Exception as e:  # noqa: BLE001
            reply = {"ok": False, "error": str(e)[:500]}
        if "tag" in ask:
            reply["tag"] = ask["tag"]
        print(json.dumps(reply, ensure_ascii=False), file=answers, flush=True)


if __name__ == "__main__":
    main()
