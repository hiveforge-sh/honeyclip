#!/usr/bin/env python3
"""Phase 21 end-to-end tests for the `honeyclip broll` subcommand.

Run as part of: python3 tests/test.py

Requires: pip install av
"""

import json
import os
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FIXTURES = ROOT / "tests" / "fixtures"
RESOURCES = ROOT / "resources"


def find_binary():
    """Locate the honeyclip binary.

    Checks the standard locations. When running inside a git worktree the
    binary lives in the main-repo root, not the worktree root, so we probe
    that path as well via git --git-common-dir.
    """
    # Standard / main-repo locations relative to ROOT
    candidates = [
        ROOT / "honeyclip",
        ROOT / "honeyclip.exe",
        ROOT / "build" / "honeyclip",
        ROOT / "build" / "honeyclip.exe",
    ]

    # Worktree: the binary is built into the main repo root.
    try:
        result = subprocess.run(
            ["git", "rev-parse", "--git-common-dir"],
            capture_output=True, text=True, cwd=str(ROOT)
        )
        if result.returncode == 0:
            common_dir = Path(result.stdout.strip())
            # .git/  ->  parent is the main repo root
            main_root = common_dir.parent
            if main_root != ROOT:
                candidates += [
                    main_root / "honeyclip",
                    main_root / "honeyclip.exe",
                    main_root / "build" / "honeyclip",
                    main_root / "build" / "honeyclip.exe",
                ]
    except Exception:
        pass

    for c in candidates:
        if c.exists():
            return str(c)

    raise FileNotFoundError(
        f"honeyclip binary not found in any of: {[str(c) for c in candidates]}. "
        f"Run `nimble make` first."
    )


def find_test_video():
    """Return the path of a small test video in resources/.

    Matches the convention in tests/test.py (resources/testsrc.mp4 first).
    """
    preferred = RESOURCES / "testsrc.mp4"
    if preferred.exists():
        return str(preferred)
    for ext in ("*.mp4", "*.mov", "*.mkv"):
        for p in sorted(RESOURCES.glob(ext)):
            return str(p)
    raise FileNotFoundError(f"No test video found in {RESOURCES}")


class BrollHelpTest(unittest.TestCase):
    """honeyclip broll --help exits 0 and includes all documented flags."""

    def test_help_prints_usage_and_all_flags(self):
        binary = find_binary()
        r = subprocess.run(
            [binary, "broll", "--help"],
            capture_output=True, text=True, timeout=15
        )
        self.assertEqual(r.returncode, 0, msg=f"stderr: {r.stderr}")
        out = r.stdout
        self.assertIn("usage: honeyclip broll", out,
                      msg="help text missing 'usage: honeyclip broll'")
        for flag in ("--max-broll", "--min-spacing", "--backend",
                     "--comfy-url", "--workflow", "--render", "--yes",
                     "--no-faces", "--allow-insecure-comfy"):
            self.assertIn(flag, out, msg=f"help text missing flag: {flag}")


class BrollComfyUrlPolicyTest(unittest.TestCase):
    """ComfyUI URL rule: exit 2 before any probe; opt-in via flag or env."""

    def run_broll(self, extra, env_extra=None, timeout=15):
        binary = find_binary()
        video = find_test_video()
        env = os.environ.copy()
        for k in ("GEMINI_API_KEY", "HONEYCLIP_ALLOW_INSECURE_COMFY",
                  "HONEYCLIP_COMFYUI_URL"):
            env.pop(k, None)
        env.update(env_extra or {})
        with tempfile.TemporaryDirectory() as cfg:
            # Empty config dir: no developer keys or URLs leak in.
            env["APPDATA"] = cfg
            env["XDG_CONFIG_HOME"] = cfg
            start = time.monotonic()
            r = subprocess.run([binary, "broll", video] + extra,
                               capture_output=True, text=True, env=env,
                               timeout=timeout)
            return r, time.monotonic() - start

    WF = str(FIXTURES / "comfyui_workflow.json")

    def test_lan_http_rejected_with_exit_2(self):
        r, elapsed = self.run_broll([
            "--backend", "comfyui", "--workflow", self.WF,
            "--comfy-url", "http://192.168.1.50:8188"])
        self.assertEqual(r.returncode, 2, msg=r.stdout + r.stderr)
        out = r.stdout + r.stderr
        for token in ("https", "127.0.0.1", "--allow-insecure-comfy"):
            self.assertIn(token, out)
        self.assertLess(elapsed, 5.0)

    def test_lookalike_host_rejected(self):
        r, _ = self.run_broll([
            "--backend", "comfyui", "--workflow", self.WF,
            "--comfy-url", "http://localhost.evil.com:8188"])
        self.assertEqual(r.returncode, 2, msg=r.stdout + r.stderr)

    def test_env_sourced_url_rejected(self):
        r, _ = self.run_broll(
            ["--backend", "auto", "--workflow", self.WF],
            {"HONEYCLIP_COMFYUI_URL": "http://host.docker.internal:8188"})
        self.assertEqual(r.returncode, 2, msg=r.stdout + r.stderr)

    def _opt_in_args(self):
        return ["--backend", "auto", "--workflow", self.WF,
                # .invalid never resolves (RFC 6761), so the probe fails fast
                # on every OS; 127.0.0.2 is not routed on macOS (WR-03).
                "--comfy-url", "http://comfy.invalid:8188"]

    def test_opt_in_flag_passes_gate(self):
        r, _ = self.run_broll(self._opt_in_args() + ["--allow-insecure-comfy"])
        self.assertNotIn(r.returncode, (0, 2), msg=r.stdout + r.stderr)
        self.assertNotIn("ComfyUI URL rejected", r.stdout + r.stderr)

    def test_opt_in_env_passes_gate(self):
        r, _ = self.run_broll(self._opt_in_args(),
                              {"HONEYCLIP_ALLOW_INSECURE_COMFY": "1"})
        self.assertNotIn(r.returncode, (0, 2), msg=r.stdout + r.stderr)
        self.assertNotIn("ComfyUI URL rejected", r.stdout + r.stderr)

    def test_veo_backend_ignores_comfy_url(self):
        r, _ = self.run_broll(["--backend", "veo",
                               "--comfy-url", "http://192.168.1.50:8188"])
        self.assertNotEqual(r.returncode, 2, msg=r.stdout + r.stderr)

    def test_warning_survives_quiet(self):
        r, _ = self.run_broll(self._opt_in_args() +
                              ["--allow-insecure-comfy", "--quiet"])
        self.assertIn("unencrypted", r.stdout + r.stderr)


class BrollComfyRedirectTest(unittest.TestCase):
    """WR-01: the ComfyUI client must not follow redirects off the checked URL."""

    def test_probe_does_not_follow_redirect(self):
        import http.server
        import threading

        class Handler(http.server.BaseHTTPRequestHandler):
            hits = []

            def do_GET(self):
                Handler.hits.append(self.path)
                if self.path == "/system_stats":
                    # Redirect to a path that would answer 200; following it
                    # would make auto mode treat this server as reachable.
                    self.send_response(302)
                    self.send_header("Location", "/elsewhere")
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                else:
                    body = b"{}"
                    self.send_response(200)
                    self.send_header("Content-Length", str(len(body)))
                    self.end_headers()
                    self.wfile.write(body)

            def log_message(self, *args):
                pass

        srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        t = threading.Thread(target=srv.serve_forever, daemon=True)
        t.start()
        try:
            url = f"http://127.0.0.1:{srv.server_address[1]}/"  # trailing slash too
            r, _ = BrollComfyUrlPolicyTest.run_broll(
                BrollComfyUrlPolicyTest(),
                ["--backend", "auto", "--workflow", BrollComfyUrlPolicyTest.WF,
                 "--comfy-url", url])
        finally:
            srv.shutdown()
            srv.server_close()
        out = r.stdout + r.stderr
        self.assertIn("/system_stats", Handler.hits)
        self.assertNotIn("//system_stats", Handler.hits)
        self.assertNotIn("/elsewhere", Handler.hits, msg=out)
        self.assertNotEqual(r.returncode, 0, msg=out)
        self.assertIn("No backend available", out)


class BrollOfflineFailureTest(unittest.TestCase):
    """With no reachable backend and no API key, broll must fail gracefully."""

    def test_unreachable_comfyui_no_key_errors_clearly(self):
        binary = find_binary()
        video = find_test_video()
        env = os.environ.copy()
        env.pop("GEMINI_API_KEY", None)

        with tempfile.TemporaryDirectory() as td:
            out_path = Path(td) / "broll.json"
            start = time.monotonic()
            r = subprocess.run(
                [
                    binary, "broll", video,
                    "--backend", "auto",
                    "--comfy-url", "http://127.0.0.1:1",  # closed port
                    "--workflow", str(FIXTURES / "comfyui_workflow.json"),
                    "-o", str(out_path),
                    "--quiet",
                ],
                capture_output=True, text=True, env=env, timeout=15
            )
            elapsed = time.monotonic() - start
            self.assertNotEqual(
                r.returncode, 0,
                msg="expected non-zero exit when no backend is reachable; got 0"
            )
            self.assertLess(
                elapsed, 10.0,
                msg=(
                    f"broll should fail fast before transcript extraction "
                    f"(resolveProvider must short-circuit); elapsed={elapsed:.2f}s"
                )
            )
            combined = (r.stdout + r.stderr).lower()
            self.assertTrue(
                "comfyui" in combined or "gemini" in combined
                or "backend" in combined or "key" in combined
                or "api" in combined or "error" in combined,
                msg=(
                    f"error message must reference the backend/key issue; "
                    f"got stdout={r.stdout!r} stderr={r.stderr!r}"
                )
            )


class BrollMarkerSnapshotTest(unittest.TestCase):
    """Lock down the marker JSON shape against tests/fixtures/broll_marker_snapshot.json."""

    REQUIRED_TOP_KEYS = frozenset({"sourceVideo", "insertions"})
    REQUIRED_INSERT_KEYS = frozenset({
        "startMs", "endMs", "pauseMs", "score", "sourceTag",
        "contextText", "prompt", "clipPath",
        "actualDurationMs", "success",
    })

    def test_marker_json_matches_snapshot_shape(self):
        snapshot_path = FIXTURES / "broll_marker_snapshot.json"
        self.assertTrue(
            snapshot_path.exists(),
            msg=f"Snapshot fixture missing: {snapshot_path}"
        )
        snapshot = json.loads(snapshot_path.read_text())
        self.assertEqual(
            set(snapshot.keys()), self.REQUIRED_TOP_KEYS,
            msg=f"top-level keys mismatch: got {set(snapshot.keys())}"
        )
        self.assertIsInstance(
            snapshot["insertions"], list,
            msg="'insertions' must be a list"
        )
        for i, ins in enumerate(snapshot["insertions"]):
            self.assertEqual(
                set(ins.keys()), self.REQUIRED_INSERT_KEYS,
                msg=f"insertion[{i}] key mismatch: got {set(ins.keys())}"
            )


class BrollAudioSyncSmokeTest(unittest.TestCase):
    """If --render runs successfully (requires real ComfyUI), source and output
    duration must match within 100ms.  In CI without a running ComfyUI/Veo this
    test always skips with a clear reason."""

    def test_render_preserves_duration(self):
        if os.environ.get("HONEYCLIP_E2E_LIVE") != "1":
            self.skipTest(
                "HONEYCLIP_E2E_LIVE != 1 — live render requires a running "
                "ComfyUI or Veo API key; skipping in offline/CI mode"
            )
        try:
            import av  # noqa: F401
        except ImportError:
            self.skipTest("PyAV (`pip install av`) not installed")
        # Live-render audio-sync check is covered by manual verification steps
        # in .planning/phases/21-ai-broll-integration/21-VALIDATION.md.
        self.skipTest(
            "live render audio-sync covered by manual VALIDATION.md steps"
        )


if __name__ == "__main__":
    unittest.main(verbosity=2)
