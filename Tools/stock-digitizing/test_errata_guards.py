"""Unit tests for manufacturer datasheet errata guards (MOV-218)."""

from __future__ import annotations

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

    def test_catches_unshifted_fujifilm_3513di_print_curves_and_accepts_unshifted_after_undo(self) -> None:
        # Fujifilm KB-505E draws G 1.0 log H left and B 2.0 log H left of R.
        raw_curves = {
            "red": [(-1.0, 0.1), (0.0, 2.0), (1.0, 3.8)],
            "green": [(-2.1, 0.1), (-1.1, 2.0), (-0.1, 3.8)],
            "blue": [(-3.0, 0.1), (-2.0, 2.0), (-1.0, 3.8)],
        }
        with self.assertRaisesRegex(guards.ErrataValidationError, "spread by 2.00 log H"):
            guards.validate_print_neutral_alignment(raw_curves)

        unshifted = guards.undo_characteristic_shifts(raw_curves, {"green": 1.0, "blue": 2.0})
        guards.validate_print_neutral_alignment(unshifted)

    def test_rejects_buggy_revisions_and_modern_fuji_rc_pibs(self) -> None:
        for bad_revision in ("March 2018", "Mar. 2018", "2018-03", "", "2017"):
            with self.assertRaisesRegex(guards.ErrataValidationError, "April 2019"):
                guards.validate_source_document("F-4001", bad_revision, "spectralSensitivity")
        # Verified Apr 2019 F-4001 formats are allowed.
        for good_revision in ("April 2019", "Apr 2019", "2019-04"):
            guards.validate_source_document("F-4001", good_revision, "spectralSensitivity")

        with self.assertRaisesRegex(guards.ErrataValidationError, "0–1 relative scale"):
            guards.validate_source_document("AF3-0252E7", "Oct 2025", "spectralSensitivity")
        # Legacy AF3-212E is allowed.
        guards.validate_source_document("AF3-212E", "2000s", "spectralSensitivity")

    def test_export_pipeline_hook_validates_dye_normalization_and_applies_print_shifts(self) -> None:
        # Un-shifted 3513DI print characteristic rows are rejected by the export hook.
        header = ["log_exposure_lux_s", "red", "green", "blue"]
        unshifted_rows = [
            ["-3.00", "", "", "0.1000"],
            ["-2.10", "", "0.1000", ""],
            ["-2.00", "", "", "2.0000"],
            ["-1.10", "", "2.0000", ""],
            ["-1.00", "0.1000", "", "3.8000"],
            ["-0.10", "", "3.8000", ""],
            ["0.00", "2.0000", "", ""],
            ["1.00", "3.8000", "", ""],
        ]
        with self.assertRaisesRegex(guards.ErrataValidationError, "spread by 2.00 log H"):
            guards.apply_and_validate_chart_output("printFilm", "characteristic", {}, header, unshifted_rows)

        # Configuring xShiftsLogH undoes the shift and passes neutral alignment.
        shifted_rows = guards.apply_and_validate_chart_output(
            "printFilm",
            "characteristic",
            {"xShiftsLogH": {"green": 1.0, "blue": 2.0}, "xDecimals": 2},
            header,
            unshifted_rows,
        )
        self.assertTrue(any(r[0] == "0.00" and r[1] == "2.0000" and r[3] == "2.0000" for r in shifted_rows))

        # Contradictory peak-normalized dye declaration is rejected by the export hook.
        dye_header = ["wavelength_nm", "cyan", "magenta", "yellow"]
        dye_rows = [["450", "0.0500", "0.0400", "0.8100"], ["550", "0.1000", "0.8900", "0.0200"], ["650", "1.0900", "0.0800", "0.0100"]]
        with self.assertRaisesRegex(guards.ErrataValidationError, "peak-normalized"):
            guards.apply_and_validate_chart_output(
                "printFilm", "spectralDyeDensity", {"dyeNormalization": "peak-normalized"}, dye_header, dye_rows
            )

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
        charts_path = pathlib.Path(__file__).with_name("charts.json")
        checked = guards.validate_charts_config(charts_path)
        self.assertGreaterEqual(len(checked), 9)

    def test_registry_covers_all_documented_errata(self) -> None:
        self.assertEqual(len(guards.KNOWN_ERRATA), 9)


if __name__ == "__main__":
    unittest.main()
