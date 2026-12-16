#!/usr/bin/env python3
"""Calibrate the Phase 30 golden thresholds (BRAND-06).

Runs the same brand scenarios through honeyclip twice, once with a reference
ffmpeg (a full external build) and once with a candidate ffmpeg (the in-tree
build, e.g. build/bin/ffmpeg-hc.exe), and prints one line per comparison:

    CAL <scenario> <pair> ssim=.. psnr=.. dframes=.. ddur_v=.. ddur_a=..

Pairs: "ref-new" is the realistic cross-build gap; "ref-ref<i>" repeats the
reference run to show run-to-run noise.

Scenarios: watermark (opacity 0.8, batch template), join (mismatched
intro/outro, batch template), caption-font (`caption burn --font <TTF>`) and
caption-default (`caption burn` with no --font; on Windows the reference
resolves "Arial Bold" through its own font provider, so this one is
informational).

Env contract note: each honeyclip run sets BOTH HONEYCLIP_FFMPEG and
HONEYCLIP_BRAND_FFMPEG to the same binary, so the tool is correct in either
era. Before plans 30-07/30-11 land, brand passes resolve ffmpeg through
ffmpegBin(), which honours HONEYCLIP_FFMPEG. After they land, brand passes
ignore HONEYCLIP_FFMPEG and honour only HONEYCLIP_BRAND_FFMPEG (the 30-04 env
contract). The start banner says which variable the current binary honours.

CLI tool, not collected by the test loader. Run from the repo root:
    python tests/batch_e2e/calibrate_goldens.py --ref-ffmpeg <full ffmpeg> \
        --new-ffmpeg <candidate ffmpeg> [--out DIR] [--repeat N]
"""

import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

if __name__ == "__main__" or __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from batch_e2e import golden, harness  # noqa: E402

FONT_CANDIDATES = ("C:/Windows/Fonts/arial.ttf",
                   "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
                   "/Library/Fonts/Arial.ttf")

WM = ('[brand.watermark]\nenabled = true\nimagePath = "logo.png"\n'
      'position = "bottom-right"\nscale = 0.2\nopacity = 0.8\n')
IO = '[brand.introOutro]\nintroPath = "intro.mp4"\noutroPath = "outro.mp4"\n'


def base_env():
    e = os.environ.copy()
    # honeyclip.exe needs pcre64.dll from the Nim toolchain on PATH (Windows)
    nimbin = Path.home() / ".choosenim" / "toolchains"
    if nimbin.exists():
        for d in nimbin.glob("nim-*/bin"):
            e["PATH"] = str(d) + os.pathsep + e.get("PATH", "")
    for k in ("HONEYCLIP_FFMPEG", "HONEYCLIP_BRAND_FFMPEG"):
        e.pop(k, None)
    return e


def env_for(ff):
    e = base_env()
    e["HONEYCLIP_FFMPEG"] = str(ff)
    e["HONEYCLIP_BRAND_FFMPEG"] = str(ff)
    return e


def run_hc(binary, args, env, timeout=900):
    r = subprocess.run([binary, *map(str, args)], env=env, stdin=subprocess.DEVNULL,
                       capture_output=True, encoding="utf-8", errors="replace",
                       timeout=timeout)
    if r.returncode != 0:
        raise RuntimeError(f"honeyclip {' '.join(map(str, args))} failed "
                           f"({r.returncode}):\n{r.stdout[-2000:]}\n{r.stderr[-2000:]}")
    return r


def path_without_ffmpeg(env):
    keep = []
    for d in env.get("PATH", "").split(os.pathsep):
        if not d:
            continue
        if any((Path(d) / n).exists() for n in ("ffmpeg", "ffmpeg.exe")):
            continue
        keep.append(d)
    return os.pathsep.join(keep)


def banner(binary, work, ref):
    """Which variable the current binary honours for brand passes: run
    `batch --check` on a watermark template with only HONEYCLIP_BRAND_FFMPEG set
    and no ffmpeg on PATH. rc 0 means the brand contract (30-04) is live."""
    d = work / "banner"
    inp = d / "in"
    tpld = d / "tpl"
    inp.mkdir(parents=True, exist_ok=True)
    harness.copy_testsrc("main.mp4", inp)
    harness.make_logo(tpld / "logo.png", "red", "64x64")
    tpl = tpld / "t.toml"
    tpl.write_text('edit = "none"\noutputSuffix = "_b"\n' + WM, encoding="utf-8")
    e = base_env()
    e["PATH"] = path_without_ffmpeg(e)
    e["HONEYCLIP_BRAND_FFMPEG"] = str(ref)
    r = subprocess.run([binary, "batch", str(inp), "--template", str(tpl),
                        "-o", str(d / "out"), "--check"], env=e,
                       stdin=subprocess.DEVNULL, capture_output=True,
                       encoding="utf-8", errors="replace", timeout=300)
    if r.returncode == 0:
        print("[calibrate] brand passes honour HONEYCLIP_BRAND_FFMPEG (30-04 contract live)")
    else:
        print("[calibrate] brand passes honour HONEYCLIP_FFMPEG via ffmpegBin() "
              f"(brand contract not live: batch --check rc={r.returncode})")


def build_fixtures(work):
    inp = work / "in dir"
    tpld = work / "tpl dir"
    harness.copy_testsrc("main.mp4", inp)
    harness.make_logo(tpld / "logo.png", "red", "64x64")
    harness.make_color_clip(tpld / "intro.mp4", "green", "640x360", 30, 1.0, None)
    harness.make_color_clip(tpld / "outro.mp4", "yellow", "320x240", 25, 1.0, "stereo48")
    (tpld / "twm.toml").write_text('edit = "none"\noutputSuffix = "_wm"\n' + WM,
                                   encoding="utf-8")
    (tpld / "tio.toml").write_text('edit = "none"\noutputSuffix = "_io"\n' + IO,
                                   encoding="utf-8")
    tr = work / "t.json"
    words = [{"text": w, "start_ms": s, "end_ms": s + 600, "confidence": 0.9,
              "speaker": 0}
             for w, s in (("Hamburgefonstiv", 0), ("quick", 600), ("WAVY", 1200))]
    tr.write_text(json.dumps({"language": "en", "duration_ms": 2000, "words": words}),
                  encoding="utf-8")
    font = next((f for f in FONT_CANDIDATES if Path(f).exists()), None)
    fontf = None
    if font:
        fontf = work / "font dir" / "brand font.ttf"
        fontf.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(font, fontf)
    return {"inp": inp, "tpld": tpld, "tr": tr, "font": fontf,
            "clip": inp / "main.mp4"}


def scenario_outputs(binary, fx, ff, outdir):
    """Run every scenario with `ff` as the brand ffmpeg; return {scenario: file}."""
    env = env_for(ff)
    outdir.mkdir(parents=True, exist_ok=True)
    res = {}
    for name, tpl, suffix in (("watermark", "twm.toml", "_wm"), ("join", "tio.toml", "_io")):
        od = outdir / name
        run_hc(binary, ["batch", fx["inp"], "--template", fx["tpld"] / tpl,
                        "-o", od, "-j", "1"], env)
        res[name] = od / f"main{suffix}.mp4"
    if fx["font"]:
        out = outdir / "caption font.mp4"
        run_hc(binary, ["caption", "burn", "-i", fx["clip"], "-t", fx["tr"], "-o", out,
                        "--position", "center", "--font", fx["font"]], env)
        res["caption-font"] = out
    out = outdir / "caption default.mp4"
    run_hc(binary, ["caption", "burn", "-i", fx["clip"], "-t", fx["tr"], "-o", out,
                    "--position", "center"], env)
    res["caption-default"] = out
    return res


KIND = {"watermark": "watermark", "join": "join", "caption-font": "caption",
        "caption-default": "caption"}


def fmt(v, spec):
    return "NA" if v is None else format(v, spec)


def cal_line(scenario, pair, ref, new):
    m = golden.compare(ref, new, KIND[scenario])
    line = (f"CAL {scenario} {pair} ssim={fmt(m['ssim'], '.5f')} "
            f"psnr={fmt(m['psnr'], '.2f')} dframes={m['dframes']} "
            f"ddur_v={m['ddur_v']:.4f} ddur_a={fmt(m['ddur_a'], '.4f')}")
    if m["failures"]:
        line += "  # " + "; ".join(m["failures"])
    print(line, flush=True)
    return m


def main(argv=None):
    ap = argparse.ArgumentParser(description="Calibrate Phase 30 golden thresholds "
                                 "(reference ffmpeg vs candidate ffmpeg brand passes).")
    ap.add_argument("--ref-ffmpeg", required=True, help="full external ffmpeg (reference)")
    ap.add_argument("--new-ffmpeg", required=True, help="candidate ffmpeg (in-tree build)")
    ap.add_argument("--out", help="keep outputs in DIR (default: temp dir, removed)")
    ap.add_argument("--repeat", type=int, default=1,
                    help="reference re-runs for the ref-vs-ref noise pairs (default 1)")
    a = ap.parse_args(argv)
    binary = harness.find_binary()
    keep = a.out is not None
    work = Path(a.out) if keep else Path(tempfile.mkdtemp(prefix="hc calibrate "))
    work.mkdir(parents=True, exist_ok=True)
    try:
        banner(binary, work, a.ref_ffmpeg)
        fx = build_fixtures(work)
        ref = scenario_outputs(binary, fx, a.ref_ffmpeg, work / "ref")
        new = scenario_outputs(binary, fx, a.new_ffmpeg, work / "new")
        for sc in ref:
            cal_line(sc, "ref-new", ref[sc], new[sc])
        for i in range(1, max(a.repeat, 0) + 1):
            again = scenario_outputs(binary, fx, a.ref_ffmpeg, work / f"ref{i}")
            for sc in ref:
                cal_line(sc, f"ref-ref{i}", ref[sc], again[sc])
    finally:
        if not keep:
            shutil.rmtree(work, True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
