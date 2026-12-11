#!/usr/bin/env python3
"""Phase 24 end-to-end tests for the `honeyclip post` subcommand.

Run standalone:   python tests/test_social.py [-k SUBSTRING]
Run via:          python tests/test.py   (invoked after the Phase 23 suite)

Needs a built honeyclip binary (`nimble make`). Uses only loopback mock
servers (tests/social_e2e/mocks.py); never the real network, keys or browser.
"""

import sys
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent


def iter_tests(suite):
    for t in suite:
        if isinstance(t, unittest.TestSuite):
            yield from iter_tests(t)
        else:
            yield t


def main(argv):
    pattern = None
    args = list(argv)
    if "-k" in args:
        i = args.index("-k")
        if i + 1 >= len(args):
            print("-k needs a substring")
            return 2
        pattern = args[i + 1]
    sys.path.insert(0, str(HERE))
    suite = unittest.defaultTestLoader.discover(
        start_dir=str(HERE / "social_e2e"), pattern="test_*.py",
        top_level_dir=str(HERE))
    if pattern:
        picked = unittest.TestSuite(t for t in iter_tests(suite) if pattern in t.id())
        suite = picked
    result = unittest.TextTestRunner(verbosity=2).run(suite)
    return 0 if result.wasSuccessful() else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
