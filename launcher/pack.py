"""Makes payload.zip (the mod and the exact library versions) for the launcher, and icon.ico the first time.
Usage: python pack.py [folder with betty_ai, llm_bridge.dll inside it, and installer]   (default: the repository's root)"""
import os, sys, struct, zipfile, zlib
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(HERE)

def png(n):
    """A speech bubble with a sound wave, drawn by hand: no borrowed art."""
    rows = b""
    for y in range(n):
        rows += b"\0"
        for x in range(n):
            u, v = (x + .5) / n, (y + .5) / n
            dx, dy = max(abs(u - .5) - .28, 0), max(abs(v - .44) - .2, 0)
            bubble = (dx * dx + dy * dy) ** .5 < .16 or (.72 < v < .95 and .26 < u < .26 + (.95 - v) * .9)
            wave = any(abs(u - c) < .032 and abs(v - .44) < h for c, h in ((.26, .07), (.38, .17), (.5, .24), (.62, .13), (.74, .06)))
            rows += bytes((9, 15, 22, 255) if bubble and wave else (94, 196, 226, 255) if bubble else (0, 0, 0, 0))
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">2I5B", n, n, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b"")

if not os.path.isfile(HERE + "/icon.ico"):
    images = [(n, png(n)) for n in (16, 32, 48, 256)]
    head, body, at = struct.pack("<3H", 0, 1, len(images)), b"", 6 + 16 * len(images)
    for n, d in images:
        head += struct.pack("<4B2H2I", n % 256, n % 256, 0, 0, 1, 32, len(d), at + len(body)); body += d
    open(HERE + "/icon.ico", "wb").write(head + body)

if not os.path.isfile(os.path.join(ROOT, "betty_ai", "llm_bridge.dll")): sys.exit("Build src/llm_bridge.dll first and copy it into betty_ai.")
with zipfile.ZipFile(HERE + "/payload.zip", "w", zipfile.ZIP_DEFLATED) as z:
    for base in ("betty_ai", "installer"):
        for folder, dirs, names in os.walk(os.path.join(ROOT, base)):
            dirs[:] = [d for d in dirs if d not in ("__pycache__", "libraries")]
            for n in sorted(names):
                p = os.path.join(folder, n)
                if n.startswith("subst_01") or base == "installer" and not n.endswith(".txt"): continue   # nothing made from the game's files
                z.write(p, os.path.relpath(p, ROOT).replace("\\", "/"))
    print("payload.zip:", len(z.namelist()), "files")
