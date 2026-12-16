"""Shared harness for the Phase 25 `honeyclip batch` end-to-end tests.

Builds every fixture the phase tests need (clips, logos, corrupt files, seeded
engage files) inside a temp folder whose name contains a space. No network, no
keys. The real HOME is left untouched so captions can find ~/.cache/whisper.
"""

import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
RES = ROOT / "resources"

ENGAGE_JSON = {"segments": [
    {"start_ms": 0, "end_ms": 2000, "score": 80.0},
    {"start_ms": 2000, "end_ms": 4000, "score": 10.0}],
    # Matches the seeded templates (noFaces/noTranscript = true) so the batch
    # engage pre-step treats it as fresh (WR-05).
    "analysis": {"no_faces": True, "no_transcript": True}}


def find_binary() -> str:
    for c in (ROOT / "honeyclip", ROOT / "honeyclip.exe",
              ROOT / "build" / "honeyclip", ROOT / "build" / "honeyclip.exe"):
        if c.exists():
            return str(c)
    raise FileNotFoundError("honeyclip binary not found; run `nimble make` first")


def find_ffmpeg() -> str:
    env = os.environ.get("HONEYCLIP_FFMPEG")
    if env and Path(env).exists():
        return env
    for c in (ROOT / "build" / "ffmpeg", ROOT / "build" / "ffmpeg.exe"):
        if c.exists():
            return str(c)
    found = shutil.which("ffmpeg")
    if found:
        return found
    raise FileNotFoundError("no ffmpeg (HONEYCLIP_FFMPEG, build/ffmpeg or PATH)")


def find_ffprobe() -> str:
    ff = Path(find_ffmpeg())
    for name in ("ffprobe.exe", "ffprobe"):
        c = ff.parent / name
        if c.exists():
            return str(c)
    found = shutil.which("ffprobe")
    if found:
        return found
    raise FileNotFoundError("no ffprobe beside ffmpeg or on PATH")


def whisper_model():
    p = Path.home() / ".cache" / "whisper" / "ggml-base.en.bin"
    return p if p.exists() else None


REQUIRE_ENV = "HONEYCLIP_REQUIRE_WHISPER"


def requires(cond, reason):
    """Class decorator: skip when `cond` is false, except under
    HONEYCLIP_REQUIRE_WHISPER=1 (CI), where every test in the class fails
    loudly instead of the suite going green without them (WR-15)."""
    if cond:
        return lambda cls: cls
    if os.environ.get(REQUIRE_ENV) == "1":
        def deco(cls):
            def setUp(self):
                self.fail(f"missing prerequisite: {reason} ({REQUIRE_ENV}=1)")
            cls.setUp = setUp
            return cls
        return deco
    return unittest.skip(reason)


def frame_rgb(path, t):
    """(width, height, rgb24 bytes) of the frame at t seconds."""
    w, h = size(path)
    r = subprocess.run(
        [find_ffmpeg(), "-hide_banner", "-loglevel", "error", "-nostdin",
         "-ss", str(t), "-i", str(path), "-frames:v", "1",
         "-f", "rawvideo", "-pix_fmt", "rgb24", "-"],
        stdin=subprocess.DEVNULL, capture_output=True, timeout=60)
    if r.returncode != 0 or len(r.stdout) < w * h * 3:
        raise RuntimeError(f"no frame at t={t}: {r.stderr.decode(errors='replace')}")
    return w, h, r.stdout


def _run(argv, **kw):
    return subprocess.run([str(a) for a in argv], stdin=subprocess.DEVNULL,
                          capture_output=True, encoding="utf-8",
                          errors="replace", **kw)


def ffmpeg(*args):
    argv = [find_ffmpeg(), "-hide_banner", "-loglevel", "error", "-nostdin",
            "-y", *args]
    r = _run(argv, timeout=300)
    if r.returncode != 0:
        raise RuntimeError(f"ffmpeg failed ({r.returncode}): {r.stderr}")
    return r


def ffprobe_json(path) -> dict:
    r = _run([find_ffprobe(), "-v", "error", "-show_streams", "-show_format",
              "-of", "json", path], timeout=60)
    if r.returncode != 0:
        raise RuntimeError(f"ffprobe failed: {r.stderr}")
    return json.loads(r.stdout)


def duration(path) -> float:
    return float(ffprobe_json(path)["format"]["duration"])


def _video_stream(path):
    for s in ffprobe_json(path)["streams"]:
        if s.get("codec_type") == "video":
            return s
    return None


def size(path):
    s = _video_stream(path)
    return int(s["width"]), int(s["height"])


def has_audio(path) -> bool:
    return any(s.get("codec_type") == "audio" for s in ffprobe_json(path)["streams"])


def make_color_clip(path, color="blue", size="320x240", rate=25, dur=2.0,
                    audio="mono44"):
    args = ["-f", "lavfi", "-i", f"color=c={color}:s={size}:r={rate}:d={dur}"]
    if audio == "mono44":
        args += ["-f", "lavfi", "-i", f"sine=frequency=440:sample_rate=44100:duration={dur}"]
        a = ["-ac", "1", "-ar", "44100"]
    elif audio == "stereo48":
        args += ["-f", "lavfi", "-i", f"sine=frequency=440:sample_rate=48000:duration={dur}"]
        a = ["-ac", "2", "-ar", "48000"]
    else:
        a = []
    args += ["-c:v", "libx264", "-pix_fmt", "yuv420p"]
    if audio:
        args += ["-c:a", "aac", *a]
    args += ["-t", str(dur), str(path)]
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    ffmpeg(*args)
    return Path(path)


def copy_testsrc(name="testsrc.mp4", dir=None):
    dest = Path(dir) / name if dir else Path(name)
    dest.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(RES / "testsrc.mp4", dest)
    return dest


def make_speech_clip(path):
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    ffmpeg("-stream_loop", "-1", "-i", str(RES / "testsrc.mp4"),
           "-i", str(RES / "new-commentary.mp3"),
           "-map", "0:v", "-map", "1:a", "-c:v", "libx264",
           "-pix_fmt", "yuv420p", "-c:a", "aac", "-shortest", str(path))
    return Path(path)


def make_logo(path, color="red", size="64x64"):
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    ffmpeg("-f", "lavfi", "-i", f"color=c={color}:s={size}",
           "-frames:v", "1", str(path))
    return Path(path)


def make_corrupt(path):
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    Path(path).write_bytes(b"not a video" * 372 + b"\0" * 4)  # ~4 KB
    return Path(path)


def seed_engage(video_path):
    v = Path(video_path)
    p = v.with_name(v.name + ".engage.json")
    p.write_text(json.dumps(ENGAGE_JSON), encoding="utf-8")
    t = v.stat().st_mtime + 5
    os.utime(p, (t, t))
    return p


def region_rgb(path, t, x, y, w, h):
    r = subprocess.run(
        [find_ffmpeg(), "-hide_banner", "-loglevel", "error", "-nostdin",
         "-ss", str(t), "-i", str(path), "-frames:v", "1",
         "-vf", f"crop={w}:{h}:{x}:{y}", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"],
        stdin=subprocess.DEVNULL, capture_output=True, timeout=60)
    data = r.stdout
    n = len(data) // 3
    if r.returncode != 0 or n == 0:
        raise RuntimeError(f"no frame at t={t}: {r.stderr.decode(errors='replace')}")
    return tuple(sum(data[c::3][:n]) / n for c in range(3))


def assert_no_cr(text):
    if "\r" in text:
        raise AssertionError("output contains a carriage return")


class BatchTestBase(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.binary = find_binary()
        cls.ffmpeg_path = find_ffmpeg()

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="hc batch e2e "))
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.inp = self.tmp / "in dir"
        self.out = self.tmp / "out dir"
        e = os.environ.copy()
        # honeyclip.exe needs pcre64.dll from the Nim toolchain on PATH (Windows)
        nimbin = Path.home() / ".choosenim" / "toolchains"
        if nimbin.exists():
            for d in nimbin.glob("nim-*/bin"):
                e["PATH"] = str(d) + os.pathsep + e.get("PATH", "")
        self.env = e

    # -- helpers -------------------------------------------------------------

    def run_hc(self, *args, timeout=300):
        return subprocess.run([self.binary, *map(str, args)], env=self.env,
                              stdin=subprocess.DEVNULL, capture_output=True,
                              encoding="utf-8", errors="replace", timeout=timeout)

    def batch(self, tpl, *extra, timeout=300):
        return self.run_hc("batch", self.inp, "--template", tpl,
                           "-o", self.out, "-j", "1", *extra, timeout=timeout)

    def write_template(self, text, name="t.toml", dir=None):
        d = Path(dir) if dir else self.tmp
        d.mkdir(parents=True, exist_ok=True)
        p = d / name
        p.write_text(text, encoding="utf-8")
        return p

    ffmpeg = staticmethod(ffmpeg)
    ffprobe_json = staticmethod(ffprobe_json)
    duration = staticmethod(duration)
    size = staticmethod(size)
    has_audio = staticmethod(has_audio)

    def first_caption_time(self, video):
        """(start, end) seconds of the first real caption cue, or None."""
        model = whisper_model()
        if model is None:
            return None
        outdir = Path(tempfile.mkdtemp(prefix="hc batch cap "))
        self.addCleanup(shutil.rmtree, outdir, True)
        self.run_hc("transcript", video, model, "--single-speaker",
                    "--no-backup", "-o", outdir)
        srt = outdir / (Path(video).stem + ".srt")
        if not srt.exists():
            return None
        import re
        text = srt.read_text(encoding="utf-8", errors="replace").replace("\r", "")
        for block in re.split(r"\n\s*\n", text):
            lines = [l for l in block.strip().split("\n") if l.strip()]
            if len(lines) < 3:
                continue
            m = re.match(r"(\d+):(\d+):(\d+)[,.](\d+) --> (\d+):(\d+):(\d+)[,.](\d+)", lines[1])
            if not m:
                continue
            body = " ".join(lines[2:]).strip()
            if not body or body.startswith("["):
                continue
            g = [int(x) for x in m.groups()]
            return (g[0] * 3600 + g[1] * 60 + g[2] + g[3] / 1000,
                    g[4] * 3600 + g[5] * 60 + g[6] + g[7] / 1000)
        return None


# -- Phase 30: no-ffmpeg app copy and the external-ffmpeg reference ---------

# Beside honeyclip.exe but irrelevant to brand steps (~352 MB): not copied.
_SKIP_COPY = {"onnxruntime_providers_cuda.dll"}


def _find_pcre64():
    """pcre64.dll from the Nim toolchain (honeyclip.exe imports it on Windows)."""
    tc = Path.home() / ".choosenim" / "toolchains"
    for p in sorted(tc.glob("nim-*/bin/pcre64.dll")) if tc.exists() else []:
        return p
    nim = shutil.which("nim")
    if nim:
        p = Path(nim).resolve().parent / "pcre64.dll"
        if p.exists():
            return p
    return None


def _copy_wanted(name: str) -> bool:
    low = name.lower()
    if name in _SKIP_COPY:
        return False
    stem = low.split(".", 1)[0]
    if stem in ("ffmpeg", "ffprobe"):
        return False  # never a plain ffmpeg/ffprobe; only the -hc build
    if low.startswith("ffmpeg-hc"):
        return True
    if low.endswith((".dll", ".dylib", ".ttf")) or ".so" in low:
        return True
    if low == "cacert.pem" or "ofl" in low and low.endswith(".txt"):
        return True
    return False


def copy_app(dst) -> Path:
    """Copy the honeyclip binary and the runtime files that sit beside it into
    `dst` (shared libraries, cacert.pem, bundled fonts and their OFL license,
    any ffmpeg-hc build). Generic on purpose: works for either brand path and
    for the 30-05 bundled font. Returns the copied binary's path."""
    src = Path(find_binary())
    dst = Path(dst)
    dst.mkdir(parents=True, exist_ok=True)
    shutil.copy2(src, dst / src.name)
    for p in src.parent.iterdir():
        if p.is_file() and p.name != src.name and _copy_wanted(p.name):
            shutil.copy2(p, dst / p.name)
    if os.name == "nt" and not (dst / "pcre64.dll").exists():
        pcre = _find_pcre64()
        if pcre is None:
            raise FileNotFoundError(
                "pcre64.dll not found (looked in ~/.choosenim/toolchains/nim-*/bin "
                "and beside `nim` on PATH); honeyclip.exe cannot start without it")
        shutil.copy2(pcre, dst / "pcre64.dll")
    return dst / src.name


def make_tripwire(dir):
    """Write `ffmpeg` and `ffprobe` stand-ins into `dir` that append their argv
    to a marker file and exit 1. Returns (bin_dir, marker). Any call to an
    external ffmpeg/ffprobe from a run whose PATH holds only this dir (plus the
    Windows system dirs) leaves the marker behind."""
    d = Path(dir)
    d.mkdir(parents=True, exist_ok=True)
    marker = d / "tripwire-called.txt"
    for tool in ("ffmpeg", "ffprobe"):
        if os.name == "nt":
            # .cmd is in Nim's ExeExts, so findExeOnPath finds it.
            p = d / f"{tool}.cmd"
            p.write_text(f'@echo off\r\necho {tool} called>>"{marker}"\r\n'
                         f'echo {tool} %*>>"{marker}"\r\nexit /b 1\r\n',
                         encoding="utf-8")
        else:
            p = d / tool
            p.write_text(f'#!/bin/sh\necho "{tool} $*" >> "{marker}"\nexit 1\n',
                         encoding="utf-8")
            p.chmod(0o755)
    return d, marker


def noffmpeg_env(base_env, tripwire_bin) -> dict:
    """base_env without the ffmpeg overrides and with PATH reduced to the
    tripwire (plus %WINDIR%\\System32 and %WINDIR% on Windows). No Nim bin:
    pcre64.dll travels with copy_app()."""
    e = dict(base_env)
    for k in ("HONEYCLIP_FFMPEG", "HONEYCLIP_BRAND_FFMPEG"):
        e.pop(k, None)
    if os.name == "nt":
        windir = os.environ.get("WINDIR") or os.environ.get("SystemRoot") or r"C:\Windows"
        e["PATH"] = os.pathsep.join([str(tripwire_bin), str(Path(windir) / "System32"),
                                     windir])
        e.setdefault("SystemRoot", windir)
    else:
        e["PATH"] = str(tripwire_bin)
    return e


def reference_env(base_env) -> dict:
    """base_env with the old external brand path selected: HONEYCLIP_BRAND_FFMPEG
    (the 30-04 env contract) and HONEYCLIP_FFMPEG (what today's ffmpegBin()
    honours) both set to the absolute full ffmpeg."""
    e = dict(base_env)
    ff = str(Path(find_ffmpeg()).absolute())
    e["HONEYCLIP_BRAND_FFMPEG"] = ff
    e["HONEYCLIP_FFMPEG"] = ff
    return e


_FILTERS = None


def full_ffmpeg_has_filter(name) -> bool:
    """True when the external test ffmpeg lists filter `name` (parsed once)."""
    global _FILTERS
    if _FILTERS is None:
        r = _run([find_ffmpeg(), "-hide_banner", "-filters"], timeout=60)
        names = set()
        for line in r.stdout.splitlines():
            parts = line.split()
            if len(parts) >= 3 and "->" in parts[2]:
                names.add(parts[1])
        _FILTERS = names
    return name in _FILTERS
