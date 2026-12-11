#!/usr/bin/env python3
"""Phase 23 end-to-end tests for the `honeyclip voiceover` subcommand.

Run standalone:   python tests/test_voice.py
Run via:          python tests/test.py   (invoked after the main suite)

Needs a built honeyclip binary (`nimble make`) and an ffmpeg (HONEYCLIP_FFMPEG,
build/ffmpeg or PATH). It never needs Piper or a network: Piper is replaced by
tests/fixtures/fake_piper.py (selected through HONEYCLIP_PIPER), and the
ElevenLabs API and the Piper voice catalog are localhost HTTP mocks selected
through HONEYCLIP_ELEVENLABS_URL / HONEYCLIP_VOICES_URL.
"""

import hashlib
import http.server
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FIXTURES = ROOT / "tests" / "fixtures"
FAKE_PIPER = FIXTURES / "fake_piper.py"
PCM_RESPONSE = FIXTURES / "elevenlabs_tts_response.pcm"
VOICE = "en_US-lessac-medium"
KEY = "test-key-not-real"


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


def probe(path: Path) -> dict:
    """Parse the `ffmpeg -i` banner: audio stream count, video present, duration."""
    r = subprocess.run([find_ffmpeg(), "-hide_banner", "-i", str(path)],
                       capture_output=True, text=True)
    text = r.stderr
    info = {"video": bool(re.search(r"Stream #.*Video:", text)),
            "audio": bool(re.search(r"Stream #.*Audio:", text)),
            "audio_streams": len(re.findall(r"Stream #.*Audio:", text)),
            "dur": None}
    m = re.search(r"Duration: (\d+):(\d+):([\d.]+)", text)
    if m:
        info["dur"] = int(m.group(1)) * 3600 + int(m.group(2)) * 60 + float(m.group(3))
    return info


class Recorder:
    """Base for localhost mock servers; subclasses define handler()."""

    def __init__(self):
        self.requests = []  # (method, path, xi-api-key, body bytes)
        self.connection_headers = []  # request Connection header per request (WR-01)
        self.server = self.make_server()
        self.port = self.server.server_address[1]
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def make_server(self):
        outer = self
        base = self.handle

        class Handler(http.server.BaseHTTPRequestHandler):
            def _do(self):
                n = int(self.headers.get("Content-Length") or 0)
                body = self.rfile.read(n) if n else b""
                outer.connection_headers.append(self.headers.get("Connection"))
                outer.requests.append((self.command, self.path,
                                       self.headers.get("xi-api-key"), body))
                base(self)

            do_GET = _do
            do_POST = _do

            def log_message(self, *a):
                pass

        class Quiet(http.server.ThreadingHTTPServer):
            def handle_error(self, request, client_address):
                pass

        return Quiet(("127.0.0.1", 0), Handler)

    @staticmethod
    def reply(h, code, body, ctype="application/octet-stream"):
        h.send_response(code)
        h.send_header("Content-Type", ctype)
        h.send_header("Content-Length", str(len(body)))
        h.send_header("Connection", "close")
        h.end_headers()
        h.wfile.write(body)

    def close(self):
        self.server.shutdown()
        self.server.server_close()


class MockElevenLabsTts(Recorder):
    def handle(self, h):
        path = h.path.split("?")[0]
        if h.command == "POST" and path.startswith("/v1/text-to-speech/"):
            self.reply(h, 200, PCM_RESPONSE.read_bytes(), "audio/pcm")
        elif h.command == "GET" and path == "/v2/voices":
            body = json.dumps({"voices": [{"voice_id": "a" * 20, "name": "Rachel"}],
                               "has_more": False}).encode()
            self.reply(h, 200, body, "application/json")
        else:
            self.reply(h, 404, b"{}", "application/json")

    @property
    def url(self):
        return f"http://127.0.0.1:{self.port}/v1"

    def posts(self):
        return [r for r in self.requests
                if r[0] == "POST" and r[1].startswith("/v1/text-to-speech/")]


ONNX_BYTES = b"fake-onnx-model-bytes" * 8
ONNX_JSON_BYTES = b'{"audio": {"sample_rate": 22050}}'
CARD_BYTES = b"model card"


class MockCatalog(Recorder):
    def __init__(self):
        self.tamper = False
        self.files = {}
        cat = json.loads((FIXTURES / "voices_small.json").read_text(encoding="utf-8"))
        files = {}
        for path in cat[VOICE]["files"]:
            data = (ONNX_JSON_BYTES if path.endswith(".onnx.json")
                    else ONNX_BYTES if path.endswith(".onnx") else CARD_BYTES)
            self.files["/" + path] = data
            files[path] = {"size_bytes": len(data),
                           "md5_digest": hashlib.md5(data).hexdigest()}
        cat[VOICE]["files"] = files
        self.catalog = json.dumps(cat).encode()
        super().__init__()

    def handle(self, h):
        path = h.path.split("?")[0]
        if path == "/voices.json":
            self.reply(h, 200, self.catalog, "application/json")
        elif path in self.files:
            data = self.files[path]
            if self.tamper and path.endswith(".onnx"):
                data = b"X" * len(data)
            self.reply(h, 200, data)
        else:
            self.reply(h, 404, b"")

    @property
    def url(self):
        return f"http://127.0.0.1:{self.port}"


class VoiceTestBase(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.binary = find_binary()
        cls.ffmpeg = find_ffmpeg()

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="hc_voice_e2e_"))
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.cfg = self.tmp / "cfg"
        self.cfg.mkdir()
        self.voices = self.tmp / "voices"
        self.log = self.tmp / "piper.log"
        e = os.environ.copy()
        for k in ("ELEVENLABS_API_KEY", "HONEYCLIP_ELEVENLABS_URL", "HONEYCLIP_PIPER",
                  "HONEYCLIP_VOICES_URL", "FAKE_PIPER_FAIL", "FAKE_PIPER_NOOUT"):
            e.pop(k, None)
        for k in ("APPDATA", "XDG_CONFIG_HOME", "HOME", "USERPROFILE",
                  "LOCALAPPDATA", "XDG_DATA_HOME"):
            e[k] = str(self.cfg)
        e["HONEYCLIP_FFMPEG"] = self.ffmpeg
        e["HONEYCLIP_VOICES_DIR"] = str(self.voices)
        self.env = e

    # -- helpers -------------------------------------------------------------

    def install_fake_voice(self, name=VOICE):
        self.voices.mkdir(parents=True, exist_ok=True)
        (self.voices / f"{name}.onnx").write_bytes(b"")
        (self.voices / f"{name}.onnx.json").write_text("{}", encoding="utf-8")

    def use_fake_piper(self, ms_per_char=40):
        if os.name == "nt":
            launcher = self.tmp / "fake_piper.cmd"
            launcher.write_text(f'@"{sys.executable}" "{FAKE_PIPER}" %*\r\n')
        else:
            launcher = self.tmp / "fake_piper"
            launcher.write_text(f'#!/bin/sh\nexec "{sys.executable}" "{FAKE_PIPER}" "$@"\n')
            launcher.chmod(0o755)
        self.env["HONEYCLIP_PIPER"] = str(launcher)
        self.env["FAKE_PIPER_MS_PER_CHAR"] = str(ms_per_char)
        self.env["FAKE_PIPER_LOG"] = str(self.log)

    def piper_calls(self):
        if not self.log.exists():
            return []
        return [json.loads(l) for l in
                self.log.read_text(encoding="utf-8").splitlines() if l.strip()]

    def run_vo(self, *args):
        return subprocess.run([self.binary, "voiceover", *map(str, args)],
                              env=self.env, stdin=subprocess.DEVNULL,
                              capture_output=True, encoding="utf-8",
                              errors="replace", timeout=300)

    def write(self, name, text):
        p = self.tmp / name
        p.write_text(text, encoding="utf-8")
        return p

    def make_video(self, name="v.mp4", seconds=8, audio=True):
        path = self.tmp / name
        cmd = [self.ffmpeg, "-y", "-v", "error", "-f", "lavfi", "-i",
               f"testsrc=duration={seconds}:size=320x240:rate=15"]
        if audio:
            cmd += ["-f", "lavfi", "-i", f"sine=f=300:d={seconds}", "-c:a", "aac"]
        cmd += ["-c:v", "libx264", "-pix_fmt", "yuv420p", str(path)]
        subprocess.run(cmd, check=True, capture_output=True)
        return path

    def mock_tts(self):
        m = MockElevenLabsTts()
        self.addCleanup(m.close)
        return m

    def srt3(self):
        return FIXTURES / "voice_sample.srt"


class LocalVoiceTests(VoiceTestBase):
    def setUp(self):
        super().setUp()
        self.install_fake_voice()
        self.use_fake_piper()

    def test_txt_to_wav(self):
        src = self.write("s.txt", "Hello there. This is a short narration.\n")
        r = self.run_vo(src, "--backend=local")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        out = self.tmp / "s.voiceover.wav"
        self.assertTrue(out.exists())
        self.assertTrue(probe(out)["audio"])
        calls = self.piper_calls()
        self.assertGreaterEqual(len(calls), 1)
        for c in calls:
            argv = c["argv"]
            self.assertIn("-m", argv)
            self.assertIn(VOICE, argv[argv.index("-m") + 1])
            self.assertIn("--sentence_silence", argv)

    def test_io_failure_is_clean_error(self):
        # WR-07: an I/O failure must not leak a Nim stack trace.
        src = self.write("s.txt", "Hello there.\n")
        r = self.run_vo(src, "--backend=local", "-o", self.tmp / "no_such_dir" / "o.wav")
        self.assertNotEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertNotIn("Traceback", r.stderr)
        self.assertNotIn("Unhandled exception", r.stderr)
        self.assertIn("Error!", r.stderr)

    def test_srt_placement(self):
        r = self.run_vo(self.srt3(), "--backend=local", "-o", self.tmp / "o.wav")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        calls = self.piper_calls()
        self.assertEqual(len(calls), 3)
        for c in calls:
            self.assertNotIn("\n", c["stdin"].strip())
        last_clip = len(calls[-1]["stdin"].strip()) * 0.040
        dur = probe(self.tmp / "o.wav")["dur"]
        self.assertGreaterEqual(dur, 6.0)
        self.assertLessEqual(dur, 6.0 + last_clip + 0.3)

    def test_overrun_warns(self):
        srt = self.write("o.srt",
                         "1\n00:00:00,000 --> 00:00:01,000\n" + "x" * 5 + " " + "word " * 11 +
                         "\n\n2\n00:00:01,000 --> 00:00:02,000\nNext line here.\n")
        r = self.run_vo(srt, "--backend=local", "-o", self.tmp / "o.wav")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("pushed back", r.stderr)
        self.assertIn("line 2", r.stderr)

    def test_mp3_output(self):
        src = self.write("s.txt", "Hello there.\n")
        out = self.tmp / "out.mp3"
        r = self.run_vo(src, "--backend=local", "-o", out)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertTrue(probe(out)["audio"])

    def _mix(self, mode):
        v = self.make_video()
        out = self.tmp / f"{mode}.mp4"
        r = self.run_vo(self.srt3(), "--backend=local", "--video", v,
                        "--mix", mode, "-o", out)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        return probe(out)

    def test_mix_duck(self):
        p = self._mix("duck")
        self.assertTrue(p["video"])
        self.assertEqual(p["audio_streams"], 1)

    def test_mix_replace(self):
        p = self._mix("replace")
        self.assertTrue(p["video"])
        self.assertEqual(p["audio_streams"], 1)

    def test_mix_track(self):
        p = self._mix("track")
        self.assertTrue(p["video"])
        self.assertEqual(p["audio_streams"], 2)

    def test_duck_on_silent_video(self):
        v = self.make_video("silent.mp4", audio=False)
        out = self.tmp / "silent_out.mp4"
        r = self.run_vo(self.srt3(), "--backend=local", "--video", v,
                        "--mix", "duck", "-o", out)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(probe(out)["audio_streams"], 1)
        self.assertIn("has no audio", r.stderr)

    def test_speed_maps_to_length_scale(self):
        src = self.write("s.txt", "Hello there.\n")
        r = self.run_vo(src, "--backend=local", "--speed", "1.25")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        argv = self.piper_calls()[0]["argv"]
        self.assertIn("--length_scale", argv)
        self.assertEqual(argv[argv.index("--length_scale") + 1], "0.800")

    def test_noise_scale(self):
        src = self.write("s.txt", "Hello there.\n")
        r = self.run_vo(src, "--backend=local", "--noise-scale", "0.5")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        argv = self.piper_calls()[0]["argv"]
        self.assertEqual(argv[argv.index("--noise_scale") + 1], "0.500")


class SelectionTests(VoiceTestBase):
    def test_local_without_voice(self):
        self.use_fake_piper()
        src = self.write("s.txt", "Hello.\n")
        r = self.run_vo(src, "--backend=local")
        self.assertEqual(r.returncode, 1, r.stdout + r.stderr)
        self.assertIn("--download-voice", r.stderr)

    def test_auto_with_nothing(self):
        self.env["HONEYCLIP_PIPER"] = str(self.tmp / "no_such_piper")
        src = self.write("s.txt", "Hello.\n")
        r = self.run_vo(src)
        self.assertEqual(r.returncode, 1, r.stdout + r.stderr)
        self.assertIn("pip install piper-tts", r.stderr)
        self.assertIn("ELEVENLABS_API_KEY", r.stderr)

    def test_auto_prefers_local(self):
        self.install_fake_voice()
        self.use_fake_piper()
        m = self.mock_tts()
        self.env["HONEYCLIP_ELEVENLABS_URL"] = m.url
        self.env["ELEVENLABS_API_KEY"] = KEY
        src = self.write("s.txt", "Hello there.\n")
        r = self.run_vo(src)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertGreater(len(self.piper_calls()), 0)
        self.assertEqual(m.requests, [])


class CliSurfaceTests(VoiceTestBase):
    def test_help(self):
        r = self.run_vo("--help")
        self.assertEqual(r.returncode, 0, r.stderr)
        for flag in ("--list-voices", "--download-voice", "--mix", "--stability"):
            self.assertIn(flag, r.stdout)

    def test_unknown_flag(self):
        self.assertEqual(self.run_vo("--bogus", "x.txt").returncode, 2)

    def test_bad_mix(self):
        src = self.write("s.txt", "Hello.\n")
        self.assertEqual(self.run_vo(src, "--mix", "loud").returncode, 2)

    def test_missing_script(self):
        self.assertEqual(self.run_vo(self.tmp / "nope.txt").returncode, 1)

    def test_media_as_script(self):
        v = self.make_video()
        r = self.run_vo(v)
        self.assertEqual(r.returncode, 1, r.stdout + r.stderr)
        self.assertIn("honeyclip transcript", r.stderr)

    def test_video_without_script(self):
        v = self.make_video()
        r = self.run_vo("--video", v)
        self.assertEqual(r.returncode, 2, r.stdout + r.stderr)
        self.assertIn("honeyclip transcript", r.stderr)

    def test_stability_on_local(self):
        self.install_fake_voice()
        self.use_fake_piper()
        src = self.write("s.txt", "Hello.\n")
        r = self.run_vo(src, "--backend=local", "--stability", "0.5")
        self.assertEqual(r.returncode, 2, r.stdout + r.stderr)
        self.assertIn("--stability", r.stderr)

    def test_speed_out_of_range_local(self):
        self.install_fake_voice()
        self.use_fake_piper()
        src = self.write("s.txt", "Hello.\n")
        r = self.run_vo(src, "--backend=local", "--speed", "3")
        self.assertEqual(r.returncode, 2, r.stdout + r.stderr)


class ElevenLabsVoiceTests(VoiceTestBase):
    def setUp(self):
        super().setUp()
        self.m = self.mock_tts()
        self.env["HONEYCLIP_ELEVENLABS_URL"] = self.m.url
        self.env["ELEVENLABS_API_KEY"] = KEY
        # Keep Piper out of auto resolution.
        self.env["HONEYCLIP_PIPER"] = str(self.tmp / "no_such_piper")

    def test_synthesis_and_key_hygiene(self):
        out = self.tmp / "el.wav"
        r = self.run_vo(self.srt3(), "--backend=elevenlabs", "--voice", "Rachel",
                        "--yes", "-o", out)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertTrue(out.exists())
        self.assertTrue(self.m.requests)
        for method, path, key, body in self.m.requests:
            self.assertEqual(key, KEY)
            self.assertNotIn(KEY, path)
            self.assertNotIn(KEY.encode(), body)
        self.assertNotIn(KEY, r.stdout + r.stderr)
        posts = self.m.posts()
        self.assertEqual(len(posts), 3)
        for _, path, _, _ in posts:
            self.assertIn("a" * 20, path)
            self.assertIn("output_format=pcm_24000", path)

    def test_requests_ask_server_to_close_connection(self):
        # WR-01: a socket kept alive across the interactive cost prompt can go stale.
        r = self.run_vo(self.srt3(), "--backend=elevenlabs", "--voice", "Rachel",
                        "--yes", "-o", self.tmp / "conn.wav")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertTrue(self.m.connection_headers)
        for c in self.m.connection_headers:
            self.assertEqual((c or "").lower(), "close")

    def test_cost_gate_denies_non_tty(self):
        src = self.write("big.txt", ("Lorem ipsum dolor sit amet. " * 720)[:20000])
        r = self.run_vo(src, "--backend=elevenlabs", "--voice", "Rachel")
        self.assertNotEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(self.m.posts(), [], "no synthesis request may be sent")
        self.assertFalse((self.tmp / "big.voiceover.wav").exists())

    def test_noise_scale_rejected(self):
        src = self.write("s.txt", "Hello.\n")
        r = self.run_vo(src, "--backend=elevenlabs", "--noise-scale", "0.5")
        self.assertEqual(r.returncode, 2, r.stdout + r.stderr)
        self.assertIn("--noise-scale", r.stderr)

    def test_speed_out_of_range_rejected(self):
        src = self.write("s.txt", "Hello.\n")
        r = self.run_vo(src, "--backend=elevenlabs", "--speed", "1.5")
        self.assertEqual(r.returncode, 2, r.stdout + r.stderr)

    def test_list_voices(self):
        r = self.run_vo("--list-voices", "--backend=elevenlabs")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("Rachel", r.stdout)

    def test_auto_fallback_warns_about_upload(self):
        src = self.write("s.txt", "Hello there.\n")
        r = self.run_vo(src, "--voice", "Rachel", "--yes")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("uploaded", r.stderr)
        self.assertGreaterEqual(len(self.m.posts()), 1)


class CatalogTests(VoiceTestBase):
    def setUp(self):
        super().setUp()
        self.c = MockCatalog()
        self.addCleanup(self.c.close)
        self.env["HONEYCLIP_VOICES_URL"] = self.c.url

    def test_download_and_list(self):
        r = self.run_vo("--download-voice", VOICE)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        text = r.stdout + r.stderr
        self.assertRegex(text, r"(?i)\b(KB|MB|bytes|B)\b")
        self.assertTrue((self.voices / f"{VOICE}.onnx").exists())
        self.assertTrue((self.voices / f"{VOICE}.onnx.json").exists())
        self.assertEqual(list(self.voices.glob("*.part")), [])
        again = self.run_vo("--download-voice", VOICE)
        self.assertEqual(again.returncode, 0, again.stdout + again.stderr)
        self.assertIn("already installed", again.stdout + again.stderr)
        listing = self.run_vo("--list-voices")
        self.assertEqual(listing.returncode, 0, listing.stdout + listing.stderr)
        line = [l for l in listing.stdout.splitlines() if VOICE in l][0]
        self.assertIn("[installed]", line)
        self.assertNotIn("de_DE", listing.stdout)
        every = self.run_vo("--list-voices", "--lang", "all")
        self.assertIn("de_DE", every.stdout)

    def test_md5_mismatch_rejected(self):
        self.c.tamper = True
        r = self.run_vo("--download-voice", VOICE)
        self.assertEqual(r.returncode, 1, r.stdout + r.stderr)
        self.assertIn("checksum", r.stderr)
        self.assertFalse((self.voices / f"{VOICE}.onnx").exists())
        self.assertEqual(list(self.voices.glob("*.part")), [])

    def test_unknown_voice(self):
        r = self.run_vo("--download-voice", "nope")
        self.assertEqual(r.returncode, 1, r.stdout + r.stderr)

    def test_unsafe_voice_name(self):
        r = self.run_vo("--download-voice", "../evil")
        self.assertEqual(r.returncode, 2, r.stdout + r.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=2)
