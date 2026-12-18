"""Phase 31 plan 06: drive the real honeyclip binary against loopback mocks.

Subcommands: dryrun, queue, serve. Reuses tests/social_e2e/mocks.py. Nothing
here contacts a real host: every upload and auth URL is a 127.0.0.1 mock, every
config location is redirected under build/uat31/social, and the token is fake.
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
import time
from datetime import datetime, timedelta
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "tests"))
sys.path.insert(0, str(ROOT))

from social_e2e.mocks import (CLIP, CLIENT_ID, CLIENT_SECRET, TOKEN_ENV,  # noqa: E402
                              MockGoogleOAuth, MockYoutube, find_binary)
from social_e2e.test_e2e_tiktok import MockTiktok  # noqa: E402

WORK = ROOT / "build" / "uat31" / "social"


def make_env(base: Path, yt_url: str, auth_url: str, tt_url: str = "") -> dict:
    cfg = base / "cfg"
    cfg.mkdir(parents=True, exist_ok=True)
    e = os.environ.copy()
    for k in list(e):
        if k.startswith(("HONEYCLIP_YOUTUBE_", "HONEYCLIP_TIKTOK_",
                         "HONEYCLIP_INSTAGRAM_", "HONEYCLIP_ELEVENLABS")):
            e.pop(k)
    for k in ("ELEVENLABS_API_KEY", "GEMINI_API_KEY"):
        e.pop(k, None)
    for k in ("APPDATA", "XDG_CONFIG_HOME", "HOME", "USERPROFILE",
              "LOCALAPPDATA", "XDG_DATA_HOME"):
        e[k] = str(cfg)
    e["HONEYCLIP_POST_DIR"] = str(base / "post")
    e["HONEYCLIP_RETRY_SCALE"] = "0"
    e["HONEYCLIP_NO_BROWSER"] = "1"
    e["HONEYCLIP_YOUTUBE_CLIENT_ID"] = CLIENT_ID
    e["HONEYCLIP_YOUTUBE_CLIENT_SECRET"] = CLIENT_SECRET
    e["HONEYCLIP_YOUTUBE_URL"] = yt_url
    e["HONEYCLIP_YOUTUBE_AUTH_URL"] = auth_url
    e["HONEYCLIP_YOUTUBE_TOKEN"] = TOKEN_ENV
    if tt_url:
        e["HONEYCLIP_TIKTOK_URL"] = tt_url
        e["HONEYCLIP_TIKTOK_TOKEN"] = TOKEN_ENV
    nimbin = Path.home() / ".choosenim" / "toolchains"
    if nimbin.exists():
        for d in nimbin.glob("nim-*/bin"):
            e["PATH"] = str(d) + os.pathsep + e.get("PATH", "")
    return e


def hc(env, *args, timeout=90):
    r = subprocess.run([find_binary(), *map(str, args)], env=env,
                       stdin=subprocess.DEVNULL, capture_output=True,
                       encoding="utf-8", errors="replace", timeout=timeout)
    return r, (r.stdout or "") + (r.stderr or "")


def fresh(name):
    base = WORK / name
    shutil.rmtree(base, ignore_errors=True)
    base.mkdir(parents=True)
    clip = base / "uat.mp4"
    shutil.copy(CLIP, clip)
    return base, clip


def when(delta):
    return (datetime.now() + delta).strftime("%Y-%m-%d %H:%M")


def cmd_dryrun(_a):
    base, clip = fresh("dryrun")
    yt, oa = MockYoutube(), MockGoogleOAuth()
    env = make_env(base, yt.url, oa.url)
    r, out = hc(env, "post", clip, "--to", "youtube", "--title", "UAT 31",
                "--description", "uat", "--tags", "a,b", "--dry-run")
    print(out)
    print("exit", r.returncode)
    want = ["UAT 31", "uat", "a", "b", "private"]
    ok = r.returncode == 0 and all(w in out for w in want)
    n = len(yt.requests) + len(oa.requests)
    print(f"mock requests seen: {n}")
    print("DRYRUN: PASS" if ok and n == 0 else "DRYRUN: FAIL")


def cmd_queue(_a):
    base, clip = fresh("queue")
    # --at queueing is for platforms with no native scheduling (TikTok);
    # YouTube schedules natively via publishAt, so the queue uses MockTiktok.
    yt, oa, tt = MockYoutube(), MockGoogleOAuth(), MockTiktok()
    env = make_env(base, yt.url, oa.url, tt.url)
    results = []
    alltext = []

    def step(name, ok, detail=""):
        results.append(ok)
        print(f"STEP {name}: {'PASS' if ok else 'FAIL'} {detail}")

    qfile = base / "post" / "post-queue.json"

    def load():
        return json.loads(qfile.read_text(encoding="utf-8"))

    due = datetime.now() + timedelta(minutes=2)
    r, out = hc(env, "post", clip, "--to", "tiktok", "--at",
                due.strftime("%Y-%m-%d %H:%M"), "--yes")
    alltext.append(out)
    print(out)
    step("at", r.returncode == 0 and "queued" in out and not tt.requests, f"exit={r.returncode} tiktok_requests={len(tt.requests)}")
    qid = load()[0]["id"] if qfile.exists() else "?"

    r, out = hc(env, "post", "list")
    alltext.append(out)
    print(out)
    step("list", r.returncode == 0 and qid in out and "queued" in out.lower(),
         f"id={qid}")

    clip2 = base / "uat2.mp4"
    clip2.write_bytes(CLIP.read_bytes() + b"\0" * 1024)  # distinct hash: same-clip dedupe
    r, out = hc(env, "post", clip2, "--to", "tiktok", "--at",
                when(timedelta(hours=-1)), "--yes")
    alltext.append(out)
    print(out)
    n = len(load()) if qfile.exists() else 0
    step("past", r.returncode != 0 and out.strip() != "" and n == 1,
         f"exit={r.returncode} queue_len={n}")

    r, out = hc(env, "post", clip2, "--to", "tiktok", "--at",
                when(timedelta(days=1)), "--yes")
    alltext.append(out)
    q = load()
    cid = q[-1]["id"]
    r2, out2 = hc(env, "post", "queue", "cancel", cid)
    alltext.append(out2)
    print(out2)
    r3, out3 = hc(env, "post", "list")
    alltext.append(out3)
    st = [e["state"] for e in load() if e["id"] == cid]
    step("cancel", r2.returncode == 0 and st == ["cancelled"],
         f"id={cid} state={st}")

    r, out = hc(env, "post", "queue", "run")
    alltext.append(out)
    print(out)
    step("run-early", r.returncode == 0 and "no posts are due" in out
         and not tt.inits(), f"inits={len(tt.inits())}")

    wait = (due - datetime.now()).total_seconds() + 5
    # whole-minute resolution: wait until the due minute has passed
    print(f"waiting {max(wait, 0):.0f}s for the entry to become due")
    time.sleep(max(wait, 0) + 60)
    r, out = hc(env, "post", "queue", "run")
    alltext.append(out)
    print(out)
    r2, out2 = hc(env, "post", "list")
    alltext.append(out2)
    print(out2)
    entry = [e for e in load() if e["id"] == qid][0]
    step("run-due", r.returncode == 0 and len(tt.inits()) == 1
         and "late" in out and entry["state"] == "posted",
         f"inits={len(tt.inits())} state={entry['state']}")

    r, out = hc(env, "post", "queue", "run")
    alltext.append(out)
    print(out)
    step("run-again", r.returncode == 0 and len(tt.inits()) == 1,
         f"inits={len(tt.inits())}")

    blob = "\n".join(alltext)
    leak = [s for s in (CLIENT_SECRET, "RT-1", "AT-1", TOKEN_ENV) if s in blob]
    step("no-secrets", not leak, f"leaked={leak}")
    print("QUEUE: PASS" if all(results) else "QUEUE: FAIL")


def cmd_serve(a):
    state = Path(a.state).resolve()
    state.mkdir(parents=True, exist_ok=True)
    yt, oa, tt = MockYoutube(), MockGoogleOAuth(), MockTiktok()
    base = state
    env = make_env(base, yt.url, oa.url, tt.url)
    keys = ("APPDATA", "XDG_CONFIG_HOME", "HOME", "USERPROFILE", "LOCALAPPDATA",
            "XDG_DATA_HOME", "HONEYCLIP_POST_DIR", "HONEYCLIP_RETRY_SCALE",
            "HONEYCLIP_NO_BROWSER", "HONEYCLIP_YOUTUBE_CLIENT_ID",
            "HONEYCLIP_YOUTUBE_CLIENT_SECRET", "HONEYCLIP_YOUTUBE_URL",
            "HONEYCLIP_YOUTUBE_AUTH_URL", "HONEYCLIP_YOUTUBE_TOKEN",
            "HONEYCLIP_TIKTOK_URL", "HONEYCLIP_TIKTOK_TOKEN", "PATH")
    lines = ["@echo off"] + [f"set \"{k}={env[k]}\"" for k in keys]
    (state / "env.cmd").write_text("\r\n".join(lines) + "\r\n", encoding="utf-8")
    (state / "env.json").write_text(json.dumps({k: env[k] for k in keys}),
                                    encoding="utf-8")
    (state / "ready").write_text(str(os.getpid()))
    print(f"serving yt={yt.url} pid={os.getpid()} for {a.minutes} min", flush=True)
    end = time.time() + a.minutes * 60
    try:
        while time.time() < end and not (state / "stop").exists():
            time.sleep(2)
    finally:
        (state / "requests.json").write_text(json.dumps({
            "tiktok_inits": len(tt.inits()),
            "tiktok_requests": len(tt.requests),
            "youtube_initiates": len(yt.initiates()),
            "youtube_requests": len(yt.requests),
            "oauth_requests": len(oa.requests)}))
        print("served; requests written", flush=True)


def main():
    p = argparse.ArgumentParser()
    sub = p.add_subparsers(dest="c", required=True)
    sub.add_parser("dryrun")
    sub.add_parser("queue")
    s = sub.add_parser("serve")
    s.add_argument("--minutes", type=float, default=16)
    s.add_argument("--state", required=True)
    a = p.parse_args()
    {"dryrun": cmd_dryrun, "queue": cmd_queue, "serve": cmd_serve}[a.c](a)


if __name__ == "__main__":
    main()
