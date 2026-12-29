"""Unit tests for manufacturer datasheet errata guards (MOV-218)."""

from __future__ import annotations

import json
import pathlib
import subprocess
import sys
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))

import errata_guards as guards


class ErrataGuardsTests(unittest.TestCase):
    def test_valid_uniform_ticks_pass(self) -> None:
        ticks = [[90.0, -3.7], [157.5, -3.1], [225.0, -2.5], [292.7, -1.9], [360.5, -1.3]]
        guards.validate_axis_ticks(ticks, "valid.xAxis")

    def test_catches_portra_800_swapped_x_ticks(self) -> None:
        # Kodak E-4040 (Jan 2025) EI 800 prints ticks in swapped order: -4.0, -2.0, -3.0, -1.0, 0.0, 1.0.
        swapped = [[100, -4.0], [200, -2.0], [300, -3.0], [400, -1.0], [500, 0.0], [600, 1.0]]
        with self.assertRaisesRegex(guards.ErrataValidationError, "not strictly monotonic"):
            guards.validate_axis_ticks(swapped, "portra-800.characteristic.xAxis")

    def test_catches_portra_160_misprinted_tick_20_for_2(self) -> None:
        # Kodak E-4051 Spectral Sensitivity prints '20' for '2.0' on a uniform 1.0-step pixel grid.
        misprinted = [[600, 0.0], [500, 1.0], [400, 20.0], [300, 3.0]]
        with self.assertRaises(guards.ErrataValidationError):
            guards.validate_axis_ticks(misprinted, "portra-160.spectralSensitivity.yAxis")

    def test_catches_h1_2383_footnote_peak_normalized_contradiction(self) -> None:
        # H-1-2383 footnote claims peak-normalized, but actual visual-neutral peaks are ~0.81 / 0.89 / 1.09.
        curves = {"cyan": [0.05, 1.09, 0.10], "magenta": [0.04, 0.89, 0.08], "yellow": [0.03, 0.81, 0.02]}
        with self.assertRaisesRegex(guards.ErrataValidationError, "peak-normalized"):
            guards.validate_dye_normalization(curves, "peak-normalized")
        # Declaring visual-neutral passes cleanly.
        guards.validate_dye_normalization(curves, "visual-neutral")

    def test_peak_normalized_accepts_unit_peaks(self) -> None:
        curves = {"cyan": [0.02, 1.00, 0.05], "magenta": [0.01, 0.99, 0.04], "yellow": [0.02, 1.01, 0.01]}
        guards.validate_dye_normalization(curves, "peak-normalized")

    def test_rejects_buggy_revisions_and_modern_fuji_rc_pibs(self) -> None:
        for bad_revision in ("March 2018", "Mar. 2018", "2018-03", "", "2017"):
            with self.assertRaisesRegex(guards.ErrataValidationError, "July 2018 or April 2019"):
                guards.validate_source_document("F-4001", bad_revision, "spectralSensitivity")
        # Revisions checked to carry P3200's own charts are allowed.
        for good_revision in ("April 2019", "Apr 2019", "2019-04", "July 2018", "2018-07"):
            guards.validate_source_document("F-4001", good_revision, "spectralSensitivity")

        with self.assertRaisesRegex(guards.ErrataValidationError, "0–1 relative axis"):
            guards.validate_source_document("AF3-0252E7", "Oct 2025", "spectralSensitivity")
        # Legacy AF3-212E is allowed.
        guards.validate_source_document("AF3-212E", "2000s", "spectralSensitivity")

    def test_refuses_fujifilm_shifted_characteristic_charts(self) -> None:
        # KB-505E / KB-0707E draw G and B shifted from R; digitize.py can't undo that yet.
        for document in ("KB-505E", "KB-0707E"):
            with self.assertRaisesRegex(guards.ErrataValidationError, "shifted"):
                guards.validate_source_document(document, "2005", "characteristic")
        guards.validate_source_document("KB-505E", "2005", "spectralDyeDensity")

    def test_print_curves_offset_in_log_h_pass_unchanged(self) -> None:
        # Regression: 2383's R/G/B curves are about 0.3 log H apart at D = 2.0 (R 1.24, G 0.94, B 0.62),
        # which an earlier neutral-alignment guard rejected. Print curves need not align in log H.
        header = ["log_exposure_lux_s", "red", "green", "blue"]
        rows = [
            ["0.30", "", "", "1.0000"],
            ["0.60", "", "1.0000", "2.0000"],
            ["0.95", "1.0000", "2.0000", "3.0000"],
            ["1.25", "2.0000", "3.0000", ""],
            ["1.50", "3.0000", "", ""],
        ]
        snapshot = [list(r) for r in rows]
        guards.validate_chart_output("characteristic", {}, header, rows)
        self.assertEqual(rows, snapshot)

    def test_export_hook_validates_declared_dye_normalization(self) -> None:
        dye_header = ["wavelength_nm", "cyan", "magenta", "yellow"]
        dye_rows = [["450", "0.0500", "0.0400", "0.8100"], ["550", "0.1000", "0.8900", "0.0200"], ["650", "1.0900", "0.0800", "0.0100"]]
        with self.assertRaisesRegex(guards.ErrataValidationError, "peak-normalized"):
            guards.validate_chart_output("spectralDyeDensity", {"dyeNormalization": "peak-normalized"}, dye_header, dye_rows)
        guards.validate_chart_output("spectralDyeDensity", {"dyeNormalization": "visual-neutral"}, dye_header, dye_rows)
        guards.validate_chart_output("spectralDyeDensity", {}, dye_header, dye_rows)

    def test_digitize_isolated_mode_does_not_fail_on_errata_guards_import(self) -> None:
        digitize_path = pathlib.Path(__file__).with_name("digitize.py")
        proc = subprocess.run(
            [sys.executable, "-I", str(digitize_path), "--help"],
            capture_output=True,
            text=True,
        )
        # Under system python without numpy/PIL, an ImportError for numpy is fine, but never errata_guards.
        self.assertNotIn("No module named 'errata_guards'", proc.stderr)
        if proc.returncode != 0:
            self.assertIn("No module named", proc.stderr)

    def test_existing_charts_json_passes_all_guards(self) -> None:
        config = json.loads(pathlib.Path(__file__).with_name("charts.json").read_text())
        checked = guards.validate_charts_config(config)
        self.assertGreaterEqual(len(checked), 9)

    def test_registry_covers_all_documented_errata(self) -> None:
        self.assertEqual(len(guards.KNOWN_ERRATA), 9)


if __name__ == "__main__":
    unittest.main()
