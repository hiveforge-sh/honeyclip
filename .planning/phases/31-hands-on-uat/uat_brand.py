"""Phase 31 UAT driver (run from repo root): python uat_brand.py order|watermark|caption|enhance|voice

order      19-2 intro/outro order (class a)
watermark  19-1 prepared output + objective pixel pre-check (class b)
caption    19-3 prepared output + objective pixel pre-check (class b)
enhance    22-3 ffmpeg and neural enhance outputs + loudness pre-check (class b)
voice      23-1 / 23-2 Piper outputs + ducking pre-check (class b)
"""
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT))
from tests.batch_e2e.harness import (copy_app, copy_testsrc, duration, find_ffmpeg,  # noqa: E402
                                     find_ffprobe, frame_rgb, make_color_clip,
                                     make_logo, make_tripwire, noffmpeg_env,
                                     region_rgb, size)

PKG = ROOT / "build" / "uat31" / "user-package"
VOICES = ROOT / "build" / "uat31" / "voices"
HOME = Path(os.environ.get("USERPROFILE") or Path.home())


def avg(path, t):
    w, h, d = frame_rgb(path, t)
    n = w * h
    return tuple(sum(d[i::3]) / n for i in range(3))


def order():
    work = ROOT / "build" / "uat31" / "19-2"
    shutil.rmtree(work, ignore_errors=True)
    inp, out, tpld = work / "in", work / "out", work / "tpl"
    main = copy_testsrc("main.mp4", inp)
    w, h = size(main)
    dmain = duration(main)
    # rate/audio of the main clip are not forced; intro/outro match size and use 25 fps
    make_color_clip(tpld / "intro.mp4", "red", f"{w}x{h}", 25, 2.0, "mono44")
    make_color_clip(tpld / "outro.mp4", "blue", f"{w}x{h}", 25, 2.0, "mono44")
    tpl = tpld / "t.toml"
    tpl.write_text('edit = "none"\noutputSuffix = "_b"\n[brand.introOutro]\n'
                   'introPath = "intro.mp4"\noutroPath = "outro.mp4"\n', encoding="utf-8")
    app = copy_app(work / "app dir")
    trip, marker = make_tripwire(work / "tripwire")
    env = noffmpeg_env(os.environ.copy(), trip)
    print(f"main duration {dmain:.3f}s size {w}x{h}")
    print("ffmpeg-hc beside app copy:", (app.parent / "ffmpeg-hc.exe").exists())
    print("PATH during run:", env["PATH"])
    r = subprocess.run([str(app), "batch", str(inp), "--template", str(tpl), "-o", str(out), "-j", "1"],
                       env=env, stdin=subprocess.DEVNULL, capture_output=True, encoding="utf-8",
                       errors="replace", timeout=600)
    print("--- batch stdout ---\n" + r.stdout + "--- batch stderr ---\n" + r.stderr)
    print("batch exit:", r.returncode)
    tool = "no external ffmpeg/ffprobe call (tripwire marker absent); brand step used ffmpeg-hc/in-process"
    if marker.exists():
        return f"FAIL external ffmpeg called: {marker.read_text(errors='replace')}"
    print("brand-step tool:", tool)
    if r.returncode != 0:
        return "FAIL batch exit nonzero"
    o = out / "main_b.mp4"
    if not o.exists():
        return "FAIL output missing"
    total = duration(o)
    want = 2.0 + dmain + 2.0
    c1, c2, c3 = avg(o, 1.0), avg(o, 2.0 + dmain / 2), avg(o, total - 1.0)
    print(f"t=1.0 intro  rgb={tuple(round(x) for x in c1)}")
    print(f"t={2.0 + dmain / 2:.2f} main   rgb={tuple(round(x) for x in c2)}")
    print(f"t={total - 1.0:.2f} outro  rgb={tuple(round(x) for x in c3)}")
    print(f"duration out={total:.3f} want={want:.3f} diff={abs(total - want):.3f}")
    red = lambda c: c[0] > 150 and c[1] < 90 and c[2] < 90
    blue = lambda c: c[2] > 150 and c[0] < 90 and c[1] < 90
    if not red(c1):
        return "FAIL intro not red at 1.0s"
    if red(c2) or blue(c2):
        return "FAIL main section looks like intro/outro colour"
    if not blue(c3):
        return "FAIL outro not blue near end"
    if abs(total - want) > 0.15:
        return f"FAIL duration {total:.3f} != {want:.3f}"
    return "PASS"


def _noffmpeg_run(work, argv_tail):
    """Run the app copy with no ffmpeg on PATH (Phase 30 path); return (result, marker)."""
    app = copy_app(work / "app dir")
    trip, marker = make_tripwire(work / "tripwire")
    env = noffmpeg_env(os.environ.copy(), trip)
    print("PATH during run:", env["PATH"])
    r = subprocess.run([str(app), *map(str, argv_tail)], env=env, stdin=subprocess.DEVNULL,
                       capture_output=True, encoding="utf-8", errors="replace", timeout=900)
    print("--- stdout ---\n" + r.stdout + "--- stderr ---\n" + r.stderr)
    print("exit:", r.returncode)
    return r, marker


def watermark():
    work = ROOT / "build" / "uat31" / "19-1"
    shutil.rmtree(work, ignore_errors=True)
    inp, out, tpld = work / "in", work / "out", work / "tpl"
    PKG.mkdir(parents=True, exist_ok=True)
    make_color_clip(inp / "main.mp4", "blue", "640x360", 25, 4.0, "mono44")
    make_logo(tpld / "logo.png", "red", "64x64")
    tpl = tpld / "t.toml"
    tpl.write_text('edit = "none"\noutputSuffix = "_wm"\n[brand.watermark]\nenabled = true\n'
                   'imagePath = "logo.png"\nposition = "bottom-right"\nscale = 0.2\n'
                   'opacity = 0.8\n', encoding="utf-8")
    print("template: position=bottom-right scale=0.2 opacity=0.8, logo 64x64 red, main 640x360 blue")
    r, marker = _noffmpeg_run(work, ["batch", inp, "--template", tpl, "-o", out, "-j", "1"])
    if marker.exists():
        return "FAIL external ffmpeg called: " + marker.read_text(errors="replace")
    o = out / "main_wm.mp4"
    if r.returncode != 0 or not o.exists():
        return "FAIL batch exit nonzero or output missing"
    shutil.copyfile(o, PKG / "19-1-watermark.mp4")
    w, h = size(o)
    # logo = 20 % of width = 128 px wide, 128 px high (square), bottom-right
    bw = round(0.2 * w)
    found = None
    for margin in (10, 20, 30, 40):
        cx, cy = w - margin - bw // 2, h - margin - bw // 2
        rr, g, b = region_rgb(o, 1.0, cx - 12, cy - 12, 24, 24)
        print(f"logo centre guess margin {margin}: ({round(rr)},{round(g)},{round(b)})")
        if rr > 150 and b < 120:
            found = margin
            break
    tl = region_rgb(o, 1.0, 10, 10, 24, 24)
    print(f"top-left (opposite corner): ({round(tl[0])},{round(tl[1])},{round(tl[2])})")
    print(f"output size {w}x{h}, logo width {bw} px, bottom-right margin about {found} px")
    if found is None:
        return "FAIL logo colour not found at bottom-right"
    if not (tl[2] > 150 and tl[0] < 100):
        return "FAIL opposite corner is not plain blue"
    return "PASS"


def _white_pixels(path, t, band_frac=1 / 3):
    """Count near-white pixels (all channels > 200) in the lower third at time t."""
    w, h, d = frame_rgb(path, t)
    y0 = h - int(h * band_frac)
    n = 0
    for y in range(y0, h):
        row = d[y * w * 3:(y + 1) * w * 3]
        for x in range(0, w * 3, 3):
            if row[x] > 200 and row[x + 1] > 200 and row[x + 2] > 200:
                n += 1
    return n


def caption():
    work = ROOT / "build" / "uat31" / "19-3"
    shutil.rmtree(work, ignore_errors=True)
    PKG.mkdir(parents=True, exist_ok=True)
    clip = make_color_clip(work / "blue.mp4", "blue", "1280x720", 25, 8.0, "mono44")
    words = "This caption is drawn with no external ffmpeg on the path".split()
    ws = [{"text": t, "start_ms": i * 450, "end_ms": i * 450 + 440, "confidence": 0.9, "speaker": 0}
          for i, t in enumerate(words)]
    end_ms = ws[-1]["end_ms"]
    tr = work / "t.json"
    tr.write_text(json.dumps({"language": "en", "duration_ms": 8000, "words": ws}), encoding="utf-8")
    o = work / "19-3-caption.mp4"
    print(f"transcript: {len(ws)} words, speech 0.00-{end_ms / 1000:.2f} s, nothing after; clip 8.0 s 1280x720 blue")
    r, marker = _noffmpeg_run(work, ["caption", "burn", "-i", clip, "-t", tr, "-o", o])
    if marker.exists():
        return "FAIL external ffmpeg called: " + marker.read_text(errors="replace")
    if r.returncode != 0 or not o.exists():
        return "FAIL caption burn exit nonzero or output missing"
    shutil.copyfile(o, PKG / "19-3-caption.mp4")
    inside = _white_pixels(o, 1.0)
    outside = _white_pixels(o, 6.5)
    print(f"white pixels in lower third: t=1.0 s (words on screen) {inside}; t=6.5 s (after last word) {outside}")
    if inside < 200:
        return "FAIL no caption-colour pixels at a subtitle time"
    if outside > 0:
        return "FAIL caption-colour pixels outside subtitle times"
    return "PASS"


def _ff(*args):
    r = subprocess.run([find_ffmpeg(), "-hide_banner", "-nostdin", "-y", *map(str, args)],
                       stdin=subprocess.DEVNULL, capture_output=True, encoding="utf-8",
                       errors="replace", timeout=600)
    return r


def _mean_db(path, ss, to, af=None):
    """Mean volume in dB via volumedetect over [ss, to] of the first audio stream."""
    chain = (af + "," if af else "") + "volumedetect"
    r = _ff("-ss", ss, "-to", to, "-i", path, "-vn", "-af", chain, "-f", "null", "-")
    for ln in r.stderr.splitlines():
        if "mean_volume" in ln:
            return float(ln.split("mean_volume:")[1].split("dB")[0])
    return None


def _lufs(path):
    r = _ff("-i", path, "-vn", "-af", "ebur128=peak=true", "-f", "null", "-")
    last = None
    for ln in r.stderr.splitlines():
        if ln.strip().startswith("I:"):
            last = ln.strip()
    return last


def enhance():
    src = ROOT / "build" / "uat31" / "22-1" / "noisy.mp4"
    if not src.exists():
        return "FAIL missing input build/uat31/22-1/noisy.mp4 (made by 31-06 item 22-1)"
    PKG.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(src, PKG / "22-3-noisy-original.mp4")
    exe = ROOT / "honeyclip.exe"
    env = os.environ.copy()
    dfn = HOME / "honeyclip-uat31" / "dfn-venv" / "Scripts"
    for label, backend, extra_path in (("ffmpeg", "ffmpeg", None), ("neural", "local", dfn)):
        o = PKG / f"22-3-enhanced-{label}.mp4"
        e = env.copy()
        if extra_path:
            e["PATH"] = str(extra_path) + os.pathsep + e["PATH"]
        if backend == "local" and not dfn.exists():
            print("neural backend not run: DeepFilterNet venv missing")
            continue
        cmd = [str(exe), "enhance", str(PKG / "22-3-noisy-original.mp4"), f"--backend={backend}", "-o", str(o)]
        print("command:", " ".join(c.replace(str(ROOT), ".").replace(str(HOME), "%USERPROFILE%") for c in cmd))
        r = subprocess.run(cmd, env=e, stdin=subprocess.DEVNULL, capture_output=True,
                           encoding="utf-8", errors="replace", timeout=1800)
        print(r.stdout.strip(), r.stderr.strip()[-300:])
        print("exit:", r.returncode)
        if r.returncode != 0 or not o.exists():
            return f"FAIL enhance {backend} exit {r.returncode}"
    res = "PASS"
    for name in ("22-3-noisy-original.mp4", "22-3-enhanced-ffmpeg.mp4", "22-3-enhanced-neural.mp4"):
        p = PKG / name
        if not p.exists():
            continue
        speech = _mean_db(p, 0.3, 5.8)
        noise = _mean_db(p, 6.9, 8.3)
        gap = None if speech is None or noise is None else speech - noise
        print(f"{name}: duration {duration(p):.3f} s; speech mean {speech} dB; noise-only tail mean {noise} dB; gap {gap:.1f} dB; {_lufs(p)}")
    for name in ("22-3-enhanced-ffmpeg.mp4", "22-3-enhanced-neural.mp4"):
        p = PKG / name
        if p.exists():
            l = _lufs(p)
            v = float(l.split("I:")[1].split("LUFS")[0])
            if abs(v + 16) > 1.0:
                res = f"FAIL {name} integrated loudness {v} LUFS, expected about -16"
    return res


def voice():
    piper = HOME / "honeyclip-uat31" / "piper-venv" / "Scripts" / "piper.exe"
    onnx = VOICES / "en_US-lessac-medium.onnx"
    if not piper.exists() or not onnx.exists():
        print("not run: Piper not installed (DEC-4)")
        return "NOTRUN"
    PKG.mkdir(parents=True, exist_ok=True)
    env = os.environ.copy()
    env["HONEYCLIP_PIPER"] = str(piper)
    env["HONEYCLIP_VOICES_DIR"] = str(VOICES)
    exe = str(ROOT / "honeyclip.exe")

    def hc(*a):
        r = subprocess.run([exe, *map(str, a)], env=env, stdin=subprocess.DEVNULL,
                           capture_output=True, encoding="utf-8", errors="replace", timeout=900)
        return r
    print(f"voice present, not downloaded again: {onnx.stat().st_size} bytes, "
          f"md5 {__import__('hashlib').md5(onnx.read_bytes()).hexdigest()} (24-12 log: expected 2fc642b535197b6305c7c8f92dc8b24f)")
    r = hc("voiceover", "--list-voices")
    inst = [ln for ln in r.stdout.splitlines() if "en_US-lessac-medium" in ln]
    print("list-voices exit", r.returncode, "| lessac line:", inst)
    o1 = PKG / "23-1-voice.wav"
    r = hc("voiceover", ROOT / "tests" / "fixtures" / "voice_sample.txt", "-o", o1)
    print("23-1 voiceover exit", r.returncode, r.stdout.strip(), r.stderr.strip()[-300:])
    if r.returncode != 0 or not o1.exists():
        return "FAIL 23-1 voiceover"
    pr = subprocess.run([find_ffprobe(), "-v", "error", "-show_entries", "stream=sample_rate,channels,duration",
                         "-of", "csv=p=0", str(o1)], capture_output=True, encoding="utf-8")
    print("23-1 WAV size", o1.stat().st_size, "ffprobe sample_rate,channels,duration:", pr.stdout.strip())
    # 23-2: steady 440 Hz bed under the narration so the dip is measurable in a narrow band
    base = ROOT / "build" / "uat31" / "media" / "duck_base.mp4"
    _ff("-stream_loop", "-1", "-i", ROOT / "resources" / "testsrc.mp4", "-f", "lavfi",
        "-i", "sine=frequency=440:sample_rate=44100", "-map", "0:v", "-map", "1:a",
        "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac", "-af", "volume=1.6", "-t", "10", base)
    o2 = PKG / "23-2-duck.mp4"
    r = hc("voiceover", ROOT / "tests" / "fixtures" / "voice_sample.srt", "--video", base,
           "--mix", "duck", "-o", o2)
    print("23-2 voiceover exit", r.returncode, r.stdout.strip(), r.stderr.strip()[-300:])
    if r.returncode != 0 or not o2.exists():
        return "FAIL 23-2 voiceover"
    vd = duration(o2)
    pr = subprocess.run([find_ffprobe(), "-v", "error", "-select_streams", "a:0", "-show_entries",
                         "stream=duration", "-of", "csv=p=0", str(o2)], capture_output=True,
                        encoding="utf-8")
    ad = float(pr.stdout.strip() or 0)
    print(f"23-2 output: video {vd:.3f} s, audio {ad:.3f} s (bed audio is 10 s, cues 0-2.5, 3-5, 6-8 s)")
    band = "bandpass=f=440:width_type=h:w=10"
    ref = _mean_db(base, 5.1, 5.9, band)
    print(f"440 Hz bed, narrow band mean volume, original track alone 5.1-5.9 s: {ref} dB")
    wins = {"cue 1 (0.3-2.2 s)": (0.3, 2.2), "gap after cue 1 (2.6-2.9 s)": (2.6, 2.9),
            "cue 2 (3.2-4.4 s)": (3.2, 4.4), "gap after cue 2 (5.1-5.9 s)": (5.1, 5.9),
            "cue 3 (6.2-7.5 s)": (6.2, 7.5)}
    vals = {k: _mean_db(o2, a_, b_, band) for k, (a_, b_) in wins.items()}
    for k, v in vals.items():
        print(f"  output {k}: {v} dB")
    if None in vals.values() or ref is None:
        return "FAIL volumedetect gave no value"
    gap = max(vals["gap after cue 1 (2.6-2.9 s)"], vals["gap after cue 2 (5.1-5.9 s)"])
    cue = vals["cue 2 (3.2-4.4 s)"]
    print(f"dip: bed in gap {gap} dB vs bed inside cue 2 {cue} dB -> {gap - cue:.1f} dB; gap vs original {gap - ref:.1f} dB")
    if ad < vd - 0.5:
        print(f"NOTE (finding F-10): output audio ends at {ad:.3f} s, video runs {vd:.3f} s; "
              "the original audio stops when the narration ends instead of recovering to the end")
    if gap - cue < 3.0:
        return "FAIL no dip of at least 3 dB under the narration"
    if abs(gap - ref) > 2.0:
        return "FAIL bed did not recover to its original level between cues"
    return "PASS"


if __name__ == "__main__":
    cmds = {"order": order, "watermark": watermark, "caption": caption,
            "enhance": enhance, "voice": voice}
    if len(sys.argv) != 2 or sys.argv[1] not in cmds:
        print("usage: uat_brand.py " + "|".join(cmds))
        sys.exit(2)
    res = cmds[sys.argv[1]]()
    tag = {"watermark": "WATERMARK-PRECHECK", "caption": "CAPTION-PRECHECK",
           "enhance": "ENHANCE-PRECHECK", "voice": "VOICE-PRECHECK", "order": "ORDER"}[sys.argv[1]]
    print(f"{tag}: {res}")
    sys.exit(0 if res in ("PASS", "NOTRUN") else 1)
