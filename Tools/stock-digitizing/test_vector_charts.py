"""Unit tests for reading vector charts, on a synthetic page."""

import pathlib
import sys
import unittest

import numpy as np

sys.dont_write_bytecode = True
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))

import vector_charts as vector

# A frame from (100, 50) to (300, 150) with one tick at x = 200, then a cubic that is exactly y = 2x² in data units.
PAGE = b"""<svg xmlns="http://www.w3.org/2000/svg">
<defs><path stroke="black" d="M 0 0 L 9 9"/></defs>
<path fill="black" d="M 0 0 L 5 0"/>
<path stroke="black" stroke-width="0.5" d="M 0 0 L 200 0 L 200 100 L 0 100 Z M 0 0" transform="matrix(1, 0, 0, -1, 100, 150)"/>
<path stroke="black" d="M 0 0 L 0 -5" transform="matrix(1, 0, 0, -1, 200, 145)"/>
<path stroke="black" stroke-width="1" d="M 0 0 C 33.333333 0 66.666667 33.333333 100 100" transform="matrix(1, 0, 0, -1, 100, 150)"/>
</svg>"""


def chart(path=2, right=200.1):
    return {
        "xAxis": {"ticks": [[100, 0.0], [right, 1.0], [300, 2.0]]},
        "yAxis": {"ticks": [[150, 0.0], [50, 2.0]]},
        "curves": {"red": {"path": path}},
    }


class VectorChartTests(unittest.TestCase):
    def setUp(self):
        self.paths = vector.stroked_paths(PAGE)

    def test_only_stroked_paths_outside_defs_count(self):
        self.assertEqual([width for _, width in self.paths], [0.5, 1.0, 1.0])

    def test_a_page_without_stroke_attributes_is_an_error(self):
        with self.assertRaisesRegex(vector.VectorChartError, "no stroked paths"):
            vector.stroked_paths(PAGE.replace(b"stroke=", b"data-stroke="))

    def test_reads_a_curve_in_data_units(self):
        curves, x_cal, _ = vector.read_curves(self.paths, chart())
        xs, ys, _, _ = curves["red"]
        self.assertAlmostEqual(x_cal["residualMax"], 0)
        np.testing.assert_allclose(ys, 2 * xs**2, atol=1e-6)
        self.assertAlmostEqual(xs[-1], 1)

    def test_a_tick_that_is_not_drawn_is_an_error(self):
        with self.assertRaisesRegex(vector.VectorChartError, "no tick"):
            vector.read_curves(self.paths, chart(right=210))

    def test_a_path_that_is_not_a_curve_is_an_error(self):
        with self.assertRaisesRegex(vector.VectorChartError, "left to right"):
            backwards = (self.paths[2][0][::-1], 1.0)
            vector.read_curves([*self.paths, backwards], chart(path=3))

    def test_a_curve_in_several_pieces_is_an_error(self):
        with self.assertRaisesRegex(vector.VectorChartError, "several pieces"):
            vector.flatten("M 0 0 L 10 5 M 50 5 L 60 9")

    def test_a_flat_stretch_of_a_curve_is_not_a_tick(self):
        flat = (np.array([[100.0, 140.0], [150.0, 140.0]]), 1.0)
        short = (np.array([[100.0, 140.0], [101.0, 140.0]]), 1.0)
        with_flat = {**chart(), "curves": {"red": {"path": 2}, "green": {"path": 3}}}
        with_flat["yAxis"] = {"ticks": [[150, 0.0], [140, 0.2], [50, 2.0]]}
        with self.assertRaisesRegex(vector.VectorChartError, "no tick"):
            vector.read_curves([*self.paths, flat, short], with_flat)

    def test_unsupported_path_commands_are_errors(self):
        with self.assertRaisesRegex(vector.VectorChartError, "unsupported"):
            vector.flatten("M 0 0 Q 1 1 2 2")


if __name__ == "__main__":
    unittest.main()
