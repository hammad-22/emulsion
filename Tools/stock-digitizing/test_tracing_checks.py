"""Unit tests for what the tracing tools refuse, on synthetic curves."""

import contextlib
import hashlib
import io
import json
import pathlib
import sys
import tempfile
import unittest
from unittest import mock

sys.dont_write_bytecode = True
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))

import compare_tracings
import digitize

STEP = 0.02


def ramp(slope, shift=0.0):
    """Density along log E, as CSV rows, moved by `shift` log E."""
    return "".join(f"{i * STEP:.2f},{1.5 + slope * (i * STEP - shift):.4f}\n" for i in range(50))


class CharacteristicGateTests(unittest.TestCase):
    def exit_code(self, a, b, interpolated=()):
        with tempfile.TemporaryDirectory() as scratch:
            root = pathlib.Path(scratch)
            for folder, text in (("a", a), ("b", b)):
                (root / folder / "film").mkdir(parents=True)
                (root / folder / "film" / "characteristic.csv").write_text(text)
            manifest = {"charts": {"characteristic": {
                "file": "characteristic.csv", "sha256": hashlib.sha256(a.encode()).hexdigest(), "gridStep": STEP,
                "curves": {"red": {"interpolatedSpans": list(interpolated)}},
            }}}
            (root / "manifests" / "film").mkdir(parents=True)
            (root / "manifests" / "film" / "manifest.json").write_text(json.dumps(manifest))
            arguments = ["compare_tracings.py", "--data", str(root / "a"), "--tracing-b", str(root / "b")]
            with (
                mock.patch.object(compare_tracings, "MANIFESTS", root / "manifests"),
                mock.patch.object(compare_tracings, "REPORT", root / "agreement.md"),
                mock.patch.object(sys, "argv", arguments),
                contextlib.redirect_stdout(io.StringIO()),
                self.assertRaises(SystemExit) as stop,
            ):
                compare_tracings.main()
            return stop.exception.code

    def test_matching_curves_pass(self):
        for slope in (0.6, -0.6):
            self.assertEqual(self.exit_code("x,red\n" + ramp(slope), "x,red\n" + ramp(slope)), 0)

    def test_a_shifted_curve_fails_whichever_way_it_runs(self):
        # 0.04 log E at this slope is 0.024 D: inside the density limit, twice the log E limit.
        for slope in (0.6, -0.6):
            self.assertEqual(self.exit_code("x,red\n" + ramp(slope), "x,red\n" + ramp(slope, shift=0.04)), 1)

    def test_a_missing_curve_fails(self):
        self.assertEqual(self.exit_code("x,red\n" + ramp(0.6), "x,r\n" + ramp(0.6)), 1)

    def test_a_curve_with_no_traced_points_fails(self):
        self.assertEqual(self.exit_code("x,red\n" + ramp(0.6), "x,red\n" + ramp(0.6), interpolated=[[0, 1]]), 1)


class DigitizeArgumentTests(unittest.TestCase):
    def test_an_unknown_stock_is_refused(self):
        arguments = ["digitize.py", "--pdf-dir", "/nowhere", "--out", "/nowhere", "--only", "no-such-stock"]
        with (
            mock.patch.object(sys, "argv", arguments),
            contextlib.redirect_stderr(io.StringIO()) as message,
            self.assertRaises(SystemExit) as stop,
        ):
            digitize.main()
        self.assertEqual(stop.exception.code, 2)
        self.assertIn("no-such-stock", message.getvalue())


if __name__ == "__main__":
    unittest.main()
