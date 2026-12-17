"""Golden A/B helpers for Phase 30 (BRAND-06): compare a branded output made by
the reference (external full ffmpeg) brand path with the one made by the
in-tree build.

Not a test_* module, so the batch_e2e loader does not collect it. Every probe
and metric uses harness.find_ffmpeg()/find_ffprobe(): a full external ffmpeg
used only as a test tool, never as a product dependency.

Rules (30-RESEARCH.md Q5):
- resolution, video codec, pix_fmt, audio presence (and audio codec) identical;
- video duration |delta| <= 1/fps; audio duration |delta| <= 1024/sample_rate;
- frame count exact for "watermark" and "caption", |delta| <= 1 for "join";
- SSIM All >= THRESHOLDS[kind]["ssim"].
"""

import re
import subprocess
from fractions import Fraction

try:
    from . import harness
except ImportError:  # imported as a top-level module (calibrate_goldens.py)
    from batch_e2e import harness

# Calibrated 2026-12-16 (plan 30-01 Task 3, Windows 11) with
# calibrate_goldens.py --repeat 2: reference = gyan.dev ffmpeg 9.0 full,
# candidate = in-tree ffmpeg-hc 8.0.1 (x264 32c3b80, libass 0.17.5, FreeType
# 2.15.0, HarfBuzz 15.2.0, FriBidi 1.0.18, --disable-inline-asm), main clip
# resources/testsrc.mp4 (640x360@30, AAC 44.1k).
#   ref-vs-new SSIM / PSNR:  watermark (opacity 0.8) 0.99912 / 51.51 dB
#                            join (intro/outro)      0.99994 / 69.55 dB
#                            caption --font arial    1.00000 / inf
#                            caption default font    1.00000 / inf (informational)
#   ref-vs-ref (2 repeats):  1.00000 / inf everywhere (encode is deterministic)
#   frames: delta 0 everywhere. Join durations: video 4.0333 vs 4.0000 s
#   (= 1/fps), audio 4.0230 vs 4.0000 s (one AAC frame, < 1024/44100): both
#   at the rule limit, so the rules stay but have no margin left.
# ssim = minimum measured ref-vs-new SSIM - 0.01 (floor 0.95, cap 0.995).
# Recalibrated 2026-12-17 for the watermark (BRAND-06 gap): CI's references
# moved to ffmpeg 9.1 (Chocolatey gyan 9.1 essentials on windows-native,
# Homebrew 9.1 on macOS). calibrate_goldens.py --repeat 2 with reference =
# gyan.dev 9.1 essentials (sha256 b9bbbb3a...58fd), same candidate:
#   watermark 0.98713 / 40.45 dB (CI: 0.98713 windows-native, 0.98734 macOS)
#   join 0.99994, caption-font 1.00000, ref-vs-ref 1.00000 everywhere.
# The 9.1 reference itself differs from the 9.0 one by SSIM 0.98731, at
# colour edges across the whole frame, not at the logo; honeyclip's output
# against the 9.0 reference is still 0.99912. Join and caption unchanged.
THRESHOLDS = {
    "watermark": {"ssim": 0.9771, "dframes": 0},
    "join": {"ssim": 0.9899, "dframes": 1},
    "caption": {"ssim": 0.99, "dframes": 0},
}


def _run(argv, timeout=600):
    return subprocess.run([str(a) for a in argv], stdin=subprocess.DEVNULL,
                          capture_output=True, encoding="utf-8",
                          errors="replace", timeout=timeout)


def _lavfi_metric(a, b, filt):
    r = _run([harness.find_ffmpeg(), "-hide_banner", "-nostdin", "-i", a, "-i", b,
              "-lavfi", filt, "-f", "null", "-"])
    if r.returncode != 0:
        raise RuntimeError(f"ffmpeg {filt} failed ({r.returncode}): {r.stderr[-2000:]}")
    return r.stderr


def ssim(a, b) -> float:
    """SSIM All of `a` against `b` (1.0 = identical)."""
    err = _lavfi_metric(a, b, "ssim")
    m = re.findall(r"All:([0-9.]+)", err)
    if not m:
        raise RuntimeError(f"no SSIM All in ffmpeg output: {err[-500:]}")
    return float(m[-1])


def psnr(a, b) -> float:
    """Average PSNR in dB of `a` against `b` (inf when identical)."""
    err = _lavfi_metric(a, b, "psnr")
    m = re.findall(r"average:([0-9.]+|inf)", err)
    if not m:
        raise RuntimeError(f"no PSNR average in ffmpeg output: {err[-500:]}")
    return float("inf") if m[-1] == "inf" else float(m[-1])


def frame_count(p) -> int:
    """Decoded video frame count of the first video stream."""
    r = _run([harness.find_ffprobe(), "-v", "error", "-count_frames",
              "-select_streams", "v:0", "-show_entries", "stream=nb_read_frames",
              "-of", "default=nokey=1:noprint_wrappers=1", p])
    if r.returncode != 0:
        raise RuntimeError(f"ffprobe -count_frames failed: {r.stderr}")
    return int(r.stdout.strip().splitlines()[0])


def _stream_duration(s, fmt):
    d = s.get("duration")
    if d not in (None, "N/A"):
        return float(d)
    tags = s.get("tags") or {}
    t = tags.get("DURATION") or tags.get("duration")
    if t:  # matroska "HH:MM:SS.nnnnnnnnn"
        h, m, sec = t.split(":")
        return int(h) * 3600 + int(m) * 60 + float(sec)
    return float(fmt.get("duration", 0.0))


def stream_summary(p) -> dict:
    """Probe facts the golden rules compare."""
    info = harness.ffprobe_json(p)
    fmt = info.get("format", {})
    v = next((s for s in info["streams"] if s.get("codec_type") == "video"), None)
    a = next((s for s in info["streams"] if s.get("codec_type") == "audio"), None)
    if v is None:
        raise RuntimeError(f"no video stream in {p}")
    rate = v.get("avg_frame_rate") or v.get("r_frame_rate") or "0/1"
    if rate in ("0/0", "0/1"):
        rate = v.get("r_frame_rate", "0/1")
    fps = float(Fraction(rate)) if rate not in ("0/0",) else 0.0
    return {
        "width": int(v["width"]),
        "height": int(v["height"]),
        "vcodec": v.get("codec_name"),
        "pix_fmt": v.get("pix_fmt"),
        "fps": fps,
        "vdur": _stream_duration(v, fmt),
        "has_audio": a is not None,
        "acodec": a.get("codec_name") if a else None,
        "sample_rate": int(a["sample_rate"]) if a else None,
        "adur": _stream_duration(a, fmt) if a else None,
    }


def compare(ref, new, kind) -> dict:
    """Metrics of `new` against `ref` plus a list of rule failures for `kind`
    ("watermark", "join" or "caption")."""
    th = THRESHOLDS[kind]
    sr, sn = stream_summary(ref), stream_summary(new)
    failures = []
    for k in ("width", "height", "vcodec", "pix_fmt", "has_audio", "acodec"):
        if sr[k] != sn[k]:
            failures.append(f"{k}: ref={sr[k]} new={sn[k]}")
    ddur_v = abs(sr["vdur"] - sn["vdur"])
    if sr["fps"] > 0 and ddur_v > 1.0 / sr["fps"] + 1e-6:
        failures.append(f"video duration delta {ddur_v:.4f}s > 1/fps")
    ddur_a = None
    if sr["has_audio"] and sn["has_audio"]:
        ddur_a = abs(sr["adur"] - sn["adur"])
        if ddur_a > 1024.0 / sr["sample_rate"] + 1e-6:
            failures.append(f"audio duration delta {ddur_a:.4f}s > 1024/sample_rate")
    fr, fn = frame_count(ref), frame_count(new)
    dframes = abs(fr - fn)
    if dframes > th["dframes"]:
        failures.append(f"frame count ref={fr} new={fn} (allowed delta {th['dframes']})")
    s = p = None
    if (sr["width"], sr["height"]) == (sn["width"], sn["height"]):
        s = ssim(new, ref)
        p = psnr(new, ref)
        if s < th["ssim"]:
            failures.append(f"SSIM {s:.5f} < {th['ssim']}")
    return {"kind": kind, "ssim": s, "psnr": p, "frames_ref": fr, "frames_new": fn,
            "dframes": dframes, "ddur_v": ddur_v, "ddur_a": ddur_a,
            "ref": sr, "new": sn, "failures": failures}


def _fmt(v, spec):
    return "NA" if v is None else format(v, spec)


def golden_line(scenario, m) -> str:
    """One `GOLDEN <scenario> ssim=.. psnr=.. dframes=.. ddur_v=.. ddur_a=..`
    line for compare() result `m` (printed by test_brand_golden for the
    BRAND-06 record in CI logs)."""
    return (f"GOLDEN {scenario} ssim={_fmt(m['ssim'], '.5f')} "
            f"psnr={_fmt(m['psnr'], '.2f')} dframes={m['dframes']} "
            f"ddur_v={m['ddur_v']:.4f} ddur_a={_fmt(m['ddur_a'], '.4f')}")
