"""Fake Piper engine for unit and E2E tests (stdlib only).

Logs argv/stdin, writes a mono 22050 Hz 16-bit sine WAV whose duration is
len(text.strip()) * FAKE_PIPER_MS_PER_CHAR ms (default 60, minimum 100 ms).
"""
import argparse
import json
import math
import os
import struct
import sys
import wave


def main():
    argv = sys.argv[1:]
    if "--help" in argv or "--version" in argv:
        print("fake piper 0.0")
        return 0
    ap = argparse.ArgumentParser(add_help=False)
    ap.add_argument("-m", "--model")
    ap.add_argument("-f", "--output_file")
    args, _unknown = ap.parse_known_args(argv)
    if not args.model or not os.path.exists(args.model):
        sys.stderr.write("fake piper: model not found: %s\n" % args.model)
        return 2
    if os.environ.get("FAKE_PIPER_FAIL"):
        sys.stderr.write("fake piper: forced failure\n")
        return 3
    text = sys.stdin.buffer.read().decode("utf-8")
    log = os.environ.get("FAKE_PIPER_LOG")
    if log:
        with open(log, "a", encoding="utf-8") as fh:
            fh.write(json.dumps({"argv": argv, "stdin": text}) + "\n")
    if os.environ.get("FAKE_PIPER_NOOUT"):
        return 0
    per = float(os.environ.get("FAKE_PIPER_MS_PER_CHAR", "60"))
    ms = max(100.0, len(text.strip()) * per)
    rate = 22050
    n = int(rate * ms / 1000.0)
    with wave.open(args.output_file, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(b"".join(
            struct.pack("<h", int(8000 * math.sin(2 * math.pi * 440 * i / rate)))
            for i in range(n)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
