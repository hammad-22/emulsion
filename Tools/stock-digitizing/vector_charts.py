"""Read datasheet charts drawn as vector paths, exactly, instead of tracing a raster (used by digitize.py).

poppler's `pdftocairo -svg` turns the page into paths in PDF points. Straight horizontal and vertical
strokes calibrate the axes; each curve is one stroked path, named in `charts.json` by its place among the
page's stroked paths (`"path"`, from 0). Nothing is fitted, smoothed or bridged.
"""

import re
import subprocess
import xml.etree.ElementTree as ElementTree

import numpy as np

SVG = "{http://www.w3.org/2000/svg}"
BEZIER_STEPS = 16  # chords per cubic segment; the segments are a few nm or 0.05 log E long
STRAIGHT = 0.01  # pt: how far a stroke may stray and still be horizontal or vertical
TICK_REACH = 0.5  # pt: how far a tick may lie from its configured place
OVERLAY_DPI = 288
MIN_TICK = 2.0  # pt: the shortest stroke that counts as a tick or frame line
COLOURS = [(220, 30, 30), (20, 160, 40), (30, 70, 230), (200, 0, 200), (0, 160, 160)]


class VectorChartError(RuntimeError):
    pass


def stroked_paths(svg):
    """Every stroked path outside <defs>, in drawing order: (points, line width), in points from the page's top left."""
    paths = []

    def visit(element):
        if element.tag == SVG + "defs":
            return
        if element.tag == SVG + "path" and element.get("stroke", "none") != "none":
            matrix = [float(v) for v in re.findall(r"[-\d.e]+", element.get("transform", "1 0 0 1 0 0").removeprefix("matrix"))]
            points = flatten(element.get("d"))
            a, b, c, d, e, f = matrix
            paths.append((points @ np.array([[a, b], [c, d]]) + [e, f], float(element.get("stroke-width", 1))))
        for child in element:
            visit(child)

    visit(ElementTree.fromstring(svg))
    if not paths:
        raise VectorChartError("no stroked paths on the page: not a vector chart, or poppler's cairo writes strokes as CSS (use a newer one)")
    return paths


def flatten(path):
    """The vertices of an SVG path (absolute M, L, C and Z, which is all cairo writes), curves as short chords."""
    tokens = re.findall(r"[A-Za-z]|-?[\d.]+(?:e-?\d+)?", path)
    points, start, i = [], None, 0
    while i < len(tokens):
        command = tokens[i]
        count = {"M": 2, "L": 2, "C": 6, "Z": 0}.get(command)
        if count is None:
            raise VectorChartError(f"unsupported path command {command!r}")
        numbers = np.array([float(v) for v in tokens[i + 1 : i + 1 + count]]).reshape(-1, 2)
        i += 1 + count
        if command == "M":
            start = numbers[0]
            if i == len(tokens):  # cairo ends a closed path with a bare M back to its start
                break
            if points:
                raise VectorChartError("a path drawn in several pieces isn't supported")
            points.append(start)
        elif command == "L":
            points.append(numbers[0])
        elif command == "C":
            t = np.linspace(0, 1, BEZIER_STEPS + 1)[1:, None]
            p0, (p1, p2, p3) = points[-1], numbers
            points += list((1 - t) ** 3 * p0 + 3 * (1 - t) ** 2 * t * p1 + 3 * (1 - t) * t**2 * p2 + t**3 * p3)
        else:
            points.append(start)
    return np.array(points)


def straight_positions(paths, axis):
    """Positions along `axis` (0 = x, 1 = y) of every straight stroke running across it, long enough to be a tick."""
    positions = []
    for points, _ in paths:
        for a, b in zip(points, points[1:]):
            if abs(a[axis] - b[axis]) < STRAIGHT and abs(a[1 - axis] - b[1 - axis]) >= MIN_TICK:
                positions.append((a[axis] + b[axis]) / 2)
    return np.array(positions)


def calibrate(paths, axis, ticks):
    """The straight-line fit from points to data over the drawn ticks, as `digitize.calibrate` returns it.

    `paths` must leave out the curves, whose flat stretches could pass for ticks.
    """
    drawn = straight_positions(paths, axis)
    anchors = []
    for guess, value in ticks:
        nearest = drawn[np.argmin(np.abs(drawn - guess))]
        if abs(nearest - guess) > TICK_REACH:
            raise VectorChartError(f"no tick or frame line within {TICK_REACH} pt of {guess} (value {value})")
        anchors.append((float(nearest), value))
    positions, values = np.array(anchors).T
    slope, offset = np.polyfit(values, positions, 1)
    residuals = positions - (offset + slope * values)
    return {
        "anchors": anchors,
        "slope": slope,
        "offset": offset,
        "residualRMS": float(np.sqrt((residuals**2).mean())),
        "residualMax": float(np.abs(residuals).max()),
        "residuals": residuals.tolist(),
        "excluded": [],
    }


def page_svg(pdf, page):
    return subprocess.run(
        ["pdftocairo", "-svg", "-f", str(page), "-l", str(page), str(pdf), "-"], check=True, capture_output=True
    ).stdout


def read_curves(paths, chart):
    """Each curve's data points, ascending in x, with the axis calibrations."""
    curve_paths = {curve["path"] for curve in chart["curves"].values()}
    axes = [path for index, path in enumerate(paths) if index not in curve_paths]
    x_cal, y_cal = (calibrate(axes, axis, chart[key]["ticks"]) for axis, key in ((0, "xAxis"), (1, "yAxis")))
    curves = {}
    for name, curve in chart["curves"].items():
        points, width = paths[curve["path"]]
        xs = (points[:, 0] - x_cal["offset"]) / x_cal["slope"]
        ys = (points[:, 1] - y_cal["offset"]) / y_cal["slope"]
        if len(xs) < BEZIER_STEPS or not (np.diff(xs) > 0).all():
            raise VectorChartError(f"path {curve['path']} ({name}) is not a curve running left to right")
        curves[name] = (xs, ys, points, width)
    return curves, x_cal, y_cal


def draw_overlay(pdf, page, curves, path):
    """The page with each curve read drawn over it in color."""
    from PIL import Image, ImageDraw

    if len(curves) > len(COLOURS):
        raise VectorChartError(f"{len(curves)} curves but only {len(COLOURS)} overlay colors")
    subprocess.run(
        ["pdftocairo", "-png", "-singlefile", "-r", str(OVERLAY_DPI), "-f", str(page), "-l", str(page), str(pdf), str(path.with_suffix(""))],
        check=True,
    )
    image = Image.open(path).convert("RGB")
    draw, scale = ImageDraw.Draw(image), OVERLAY_DPI / 72
    for colour, (_, _, points, _) in zip(COLOURS, curves.values()):
        draw.line([tuple(p * scale) for p in points], fill=colour, width=1)
    everything = np.vstack([points for _, _, points, _ in curves.values()]) * scale
    (left, top), (right, bottom) = everything.min(0) - 160, everything.max(0) + 160
    image.crop((max(0, int(left)), max(0, int(top)), int(right), int(bottom))).save(path)
