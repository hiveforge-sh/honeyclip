"""Phase 31 UAT driver for 19-2 (brand order). Usage: python uat_brand.py order  (from repo root)."""
import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT))
from tests.batch_e2e.harness import (copy_app, copy_testsrc, duration, frame_rgb,  # noqa: E402
                                     make_color_clip, make_tripwire, noffmpeg_env, size)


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


if __name__ == "__main__":
    if sys.argv[1:] != ["order"]:
        print("usage: uat_brand.py order")
        sys.exit(2)
    res = order()
    print("ORDER: " + res)
    sys.exit(0 if res == "PASS" else 1)
