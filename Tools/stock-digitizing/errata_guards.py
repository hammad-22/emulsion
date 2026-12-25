"""Verified manufacturer datasheet errata registry and digitizing guards (MOV-218).

Offline helper, never shipped. Encodes the 8 confirmed printing bugs/traps plus the
Fujifilm KB-505E/KB-0707E characteristic-curve shift from docs/STOCK-DATA.md so naive
digitizing of future stocks fails fast instead of silently corrupting curves.
"""

from __future__ import annotations

import json
import math
import pathlib
import re
from dataclasses import dataclass
from typing import Iterable, Mapping, Sequence


class ErrataValidationError(ValueError):
    """Raised when a datasheet config, source revision, or traced curve trips an errata guard."""


@dataclass(frozen=True)
class DatasheetErratum:
    id: str
    documents: tuple[str, ...]
    chart_kind: str
    summary: str
    mitigation: str


KNOWN_ERRATA: tuple[DatasheetErratum, ...] = (
    DatasheetErratum(
        id="kodak-h1-5203-ss-labels",
        documents=("H-1-5203",),
        chart_kind="spectralSensitivity",
        summary="Spectral Sensitivity Y-axis labels 3.0..0.0 sit ~0.75-0.8 units below their gridlines; 4.0 is right.",
        mitigation="Anchor Y-axis calibration to the frame and 5 horizontal gridlines (4.0..0.0), not printed tick text.",
    ),
    DatasheetErratum(
        id="kodak-h1-5213-magenta-label",
        documents=("H-1-5213",),
        chart_kind="spectralDyeDensity",
        summary="Magenta dye label sits near the 410–465 nm short-wave tail (D ≈ 0) rather than its 540 nm peak.",
        mitigation="Seed the magenta curve on its 540 nm peak rather than near the printed label.",
    ),
    DatasheetErratum(
        id="kodak-h1-5219-char-and-mtf",
        documents=("H-1-5219",),
        chart_kind="characteristic,mtf",
        summary="Char prints 'Densitometry: ECN-2'; MTF TI2647B R/G/B top-to-bottom order is reversed vs siblings (suspected, unconfirmed).",
        mitigation="Treat char densitometry as Status M; verify MTF channel order before digitizing TI2647B.",
    ),
    DatasheetErratum(
        id="kodak-h1-2383-5294-dye-footnote",
        documents=("H-1-2383", "H-1-5294"),
        chart_kind="spectralDyeDensity",
        summary="Footnote says 'peak-normalized' while chart titles state visual-neutral density 1.0 (xenon-arc / 5000 K).",
        mitigation="Declare visual-neutral normalization and validate dye peaks against the declared mode.",
    ),
    DatasheetErratum(
        id="kodak-e4040-e4051-axis-typos",
        documents=("E-4040", "E-4051"),
        chart_kind="characteristic,spectralSensitivity",
        summary="Portra 800 (Jan 2025 E-4040) EI 800 Char X-ticks swap -2.0 and -3.0; Portra 160 (E-4051) SS prints '20' for '2.0'.",
        mitigation="Validate strict monotonicity and uniform data-to-pixel step ratios on all axis ticks.",
    ),
    DatasheetErratum(
        id="kodak-f4017-f4001-bw-errata",
        documents=("F-4017", "F-4001"),
        chart_kind="spectralSensitivity,mtf",
        summary="Tri-X (F-4017 p.7) SS legend swaps D=0.3/D=1.0 (inference); Mar 2018 F-4001 reused T-Max 100 MTF & SS (fixed from Jul 2018).",
        mitigation="Require a checked F-4001 revision (Jul 2018 or Apr 2019); verify Tri-X higher curve is D=0.3.",
    ),
    DatasheetErratum(
        id="kodak-e4071-e4000-swaps",
        documents=("E-4071", "E-4000"),
        chart_kind="spectralSensitivity,spectralDyeDensity",
        summary="E-4071 (Mar 2013 copy checked) swaps SS and Dye chart titles; E-4000 (2018) copied 2005 E100GX F009_0524AC plots.",
        mitigation="Identify E-4071 charts by Y-axis quantity (log sensitivity vs density), not title text.",
    ),
    DatasheetErratum(
        id="fuji-modern-rc-pib-ss-axis",
        documents=("AF3-0252E7", "AF3-0250U2", "AF3-0254U"),
        chart_kind="spectralSensitivity",
        summary="Modern 2018–2026 Crystal Archive RC PIBs plot SS on a 0–1 relative axis of uncertain linear/log scale.",
        mitigation="Refuse the checked modern RC PIBs for quantitative SS digitization; legacy AF3-198E implies a log axis.",
    ),
    DatasheetErratum(
        id="fuji-kb505e-3513di-shifted-char",
        documents=("KB-505E", "KB-0707E"),
        chart_kind="characteristic,mtf",
        summary="ETERNA-CP 3513DI char shifts G left 1.0 log H and B left 2.0 log H from R; sharpness plot is square-wave CTF, not MTF.",
        mitigation="Refuse the characteristic chart until digitize.py can undo the shift; do not treat CTF as sinusoidal MTF.",
    ),
)

BLOCKED_MODERN_FUJI_RC_PIBS: frozenset[str] = frozenset(
    {"AF3-0252E7", "AF3-0250U2", "AF3-0254U"}
)

# Characteristic charts whose G and B curves are drawn offset from R on purpose (captioned).
SHIFTED_CHARACTERISTIC_DOCUMENTS: frozenset[str] = frozenset({"KB-505E", "KB-0707E"})


def validate_axis_ticks(
    ticks: Sequence[Sequence[float]],
    axis_name: str,
    max_slope_ratio_deviation: float = 0.25,
) -> None:
    """Validate that axis ticks have strictly monotonic pixel and data coordinates and consistent scale.

    Catches swapped ticks (e.g. Portra 800 `-4.0, -2.0, -3.0, -1.0`) and misprinted tick values
    (e.g. Portra 160 `20` for `2.0`).
    """
    if len(ticks) < 2:
        raise ErrataValidationError(f"{axis_name}: need at least 2 ticks, got {len(ticks)}.")

    pixels = [float(t[0]) for t in ticks]
    values = [float(t[1]) for t in ticks]
    if not all(math.isfinite(x) for x in pixels + values):
        raise ErrataValidationError(f"{axis_name}: tick coordinates must be finite.")

    px_diffs = [b - a for a, b in zip(pixels, pixels[1:])]
    val_diffs = [b - a for a, b in zip(values, values[1:])]

    if not (all(d > 0 for d in px_diffs) or all(d < 0 for d in px_diffs)):
        raise ErrataValidationError(f"{axis_name}: pixel positions are not strictly monotonic: {pixels}.")
    if not (all(d > 0 for d in val_diffs) or all(d < 0 for d in val_diffs)):
        raise ErrataValidationError(
            f"{axis_name}: tick data values are not strictly monotonic (possible swapped tick erratum): {values}."
        )

    slopes = [abs(dv / dp) for dv, dp in zip(val_diffs, px_diffs)]
    sorted_slopes = sorted(slopes)
    median_slope = sorted_slopes[len(sorted_slopes) // 2]
    if median_slope <= 0:
        raise ErrataValidationError(f"{axis_name}: non-positive axis scale.")
    for i, slope in enumerate(slopes):
        rel_err = abs(slope - median_slope) / median_slope
        if rel_err > max_slope_ratio_deviation:
            raise ErrataValidationError(
                f"{axis_name}: tick interval {i} ({values[i]} -> {values[i + 1]}) scale {slope:.5g} "
                f"deviates {rel_err * 100:.1f}% from median {median_slope:.5g} (possible misprinted tick value)."
            )


def validate_dye_normalization(
    dye_curves: Mapping[str, Sequence[float]],
    declared_mode: str,
    peak_tolerance: float = 0.05,
) -> None:
    """Check traced cyan/magenta/yellow peaks against declared normalization mode.

    Catches datasheet footnote contradictions such as H-1-2383 and H-1-5294 claiming
    'peak-normalized' when curves are actually visual-neutral normalized (peaks ~0.81..1.09).
    """
    valid_modes = {"peak-normalized", "visual-neutral", "composite-unnormalized"}
    if declared_mode not in valid_modes:
        raise ErrataValidationError(f"unknown dye normalization mode {declared_mode!r}; expected one of {sorted(valid_modes)}.")

    if declared_mode != "peak-normalized":
        return

    for dye in ("cyan", "magenta", "yellow"):
        if dye not in dye_curves or not dye_curves[dye]:
            raise ErrataValidationError(f"peak-normalized check requires non-empty {dye!r} dye curve.")
        peak = max(dye_curves[dye])
        if abs(peak - 1.0) > peak_tolerance:
            raise ErrataValidationError(
                f"declared 'peak-normalized' dye set has {dye} peak = {peak:.3f} "
                f"(outside 1.0 ± {peak_tolerance:.2f}; possible H-1-2383 / H-1-5294 footnote erratum)."
            )


def validate_source_document(document: str, revision: str, chart_kind: str) -> None:
    """Reject known buggy datasheet revisions or non-quantitative charts before digitizing."""
    doc_norm = document.strip().upper()
    rev_norm = revision.strip().lower()

    if doc_norm == "F-4001":
        # Allowlist the revisions checked to carry P3200's own charts (Jul 2018, Apr 2019); Mar 2018 reused T-Max 100's.
        if not re.search(r"(\bjul(y)?\.?\s+2018\b|\b2018[-/]0?7\b|\bapr(il)?\.?\s+2019\b|\b2019[-/]0?4\b)", rev_norm):
            raise ErrataValidationError(
                f"Kodak F-4001 requires a checked revision, July 2018 or April 2019 (got {revision!r}); "
                "the March 2018 revision reused T-Max 100's MTF and Spectral Sensitivity."
            )

    if chart_kind == "characteristic" and doc_norm in SHIFTED_CHARACTERISTIC_DOCUMENTS:
        raise ErrataValidationError(
            f"Fujifilm {document} draws the G and B characteristic curves shifted in log H from R to avoid "
            "overlapping; digitize.py does not undo chart shifts (the CSV, manifest spans and overlay would all "
            "need the same offset), so this chart can't be traced yet."
        )

    if chart_kind == "spectralSensitivity" and doc_norm in BLOCKED_MODERN_FUJI_RC_PIBS:
        raise ErrataValidationError(
            f"Fujifilm {document} plots Spectral Sensitivity on an uncertain 0–1 relative scale; "
            "legacy AF3-198E implies a log axis (a 1.0 scale bar) but does not print it."
        )


def validate_chart_output(
    chart_kind: str,
    chart_cfg: Mapping[str, object],
    header: Sequence[str],
    rows: Sequence[Sequence[str]],
) -> None:
    """Run curve-level errata guards on a traced chart before its CSV is written. Never changes the rows."""
    if chart_kind != "spectralDyeDensity":
        return
    declared = chart_cfg.get("dyeNormalization")
    if not isinstance(declared, str):
        return
    curves: dict[str, list[float]] = {name: [] for name in header[1:]}
    for row in rows:
        for name, cell in zip(header[1:], row[1:]):
            if cell != "":
                curves[name].append(float(cell))
    validate_dye_normalization(curves, declared)


def validate_charts_config(config_path: pathlib.Path | str) -> list[str]:
    """Validate every stock and chart axis in Tools/stock-digitizing/charts.json."""
    config = json.loads(pathlib.Path(config_path).read_text(encoding="utf-8"))
    checked: list[str] = []
    for stock in config.get("stocks", []):
        stock_id = stock["id"]
        source = stock.get("source", {})
        document = source.get("document", "")
        revision = source.get("revision", "")
        for chart_kind, chart in stock.get("charts", {}).items():
            validate_source_document(document, revision, chart_kind)
            for axis_key in ("xAxis", "yAxis", "cameraStops"):
                axis = chart.get(axis_key)
                if axis and "ticks" in axis:
                    validate_axis_ticks(axis["ticks"], f"{stock_id}.{chart_kind}.{axis_key}")
            checked.append(f"{stock_id}.{chart_kind}")
    return checked


def list_errata_ids() -> Iterable[str]:
    return [e.id for e in KNOWN_ERRATA]
