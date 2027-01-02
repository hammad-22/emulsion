# Stock digitizing

Turns the characteristic-curve, spectral-sensitivity and spectral-dye-density charts in the
publisher's film datasheets into fixed-grid CSVs with a provenance manifest per stock. Offline
helper, never shipped.

The CSVs are not published in this repository (`docs/DECISIONS.md`, 12 Nov 2026): write them to the
local reference-data folder outside git, `EMULSION_REFERENCE_DATA` or else
`~/Documents/Emulsion Research/datasheet-tracings`. Only the manifests are
committed, in `Packages/EmulsionCore/Sources/EmulsionFit/Resources/StockData/<stock>/`; each pins
its CSVs by SHA-256, and the Swift loader refuses a CSV that doesn't match.

## Run

Needs Python 3, poppler (`pdfimages`, `pdftotext`, `pdftocairo`) and the source PDFs (not in the repo; URLs and
SHA-256 in `charts.json` and each `manifest.json`).

```bash
python3 -m venv /tmp/digitize-venv
/tmp/digitize-venv/bin/pip install -r Tools/stock-digitizing/requirements.txt
/tmp/digitize-venv/bin/python -I Tools/stock-digitizing/digitize.py \
    --pdf-dir <folder with the PDFs> \
    --out ~/"Documents/Emulsion Research/datasheet-tracings" \
    --manifests Packages/EmulsionCore/Sources/EmulsionFit/Resources/StockData \
    --overlays <scratch dir> --traces <scratch dir>     # optional, for checking
```

The tool checks each PDF's SHA-256 and printed revision, extracts the embedded chart images with
`pdfimages -png` (native pixels), and writes byte-identical output on every run: CSVs and manifests
to `--out/<stock>/`, and with `--manifests` each manifest also to `<manifests>/<stock>/`. `imageSHA256`
in the manifests is of the PNG written by poppler 26.08.0; another poppler may encode it differently. `--overlays`
writes each chart at 3x with the traced centreline (curve colour = measured, orange =
interpolated) and the resampled grid values (circles); look at them after any config change.
`--traces` writes the raw per-pixel traces. `--only <stock id>` limits a run to one stock. Each stock in `charts.json` states its `filmType`
(`cameraNegative`, `printFilm`, `reflectionPaper` or `slideFilm`), copied to the manifest with each chart's `gridStep`.

## Vector charts

Some sheets (E-4070) draw their charts as vector paths, which `pdfimages` can't see. A chart with
`"vector": true` is read by `vector_charts.py` from the PDF's own path coordinates: `ticks` are places in
points from the page's top left, and each curve's `path` is its position among the page's stroked paths
(from 0). There is no line following, so nothing is smoothed, bridged or shared. A path number says
nothing about which curve it is: check the overlay against the chart's labels. Run with poppler 26.08.0;
one built on an old cairo writes strokes as CSS, which the reader refuses. Tests:
`python -I Tools/stock-digitizing/test_vector_charts.py`.

The paper's manifest is not in `StockData` (`"bundled": false`, so `--manifests` skips it): it has no second tracing for `compare_tracings.py`. It is kept
beside its CSVs; for `emulsion-fit paper --manifests`, put it in one folder with the negative's.

## Cross-check and proof plots

An independent second tracing of the same nine charts (tracing B) is kept locally, by default in
`<reference data>/crosscheck/tracing-b/`; only its `report-b.md` is in `crosscheck/tracing-b/` here. It was made separately: 600-dpi `pdftoppm` page renders instead
of the embedded images, its own axis calibration, and an arc-search ridge follower. It is used only
as a cross-check, never as data.

```bash
venv/bin/python -I Tools/stock-digitizing/compare_tracings.py [--data <dir>] [--tracing-b <dir>]   # writes crosscheck/agreement.md
venv/bin/python -I Tools/stock-digitizing/plot_curves.py --out <scratch dir> [--data <dir>] [--tracing-b <dir>] [--fit-dir <dir>]
```

`compare_tracings.py` reports, per curve, n, RMS, mean and max |A - B| over the common grid points,
and for characteristic curves the difference along log E (|dD| / slope, where the slope exceeds
0.2 D per log E). It exits non-zero if a characteristic curve differs by more than 0.03 D or
0.02 log E (MOV-16) at points tracing A traced itself (outside its interpolated and shared spans).
`plot_curves.py` draws both tracings and their difference on plain axes (no chart artwork, which
is the publisher's copyright), and, with `--fit-dir`, each camera negative's characteristic curves
(`filmType` in the manifest) against `<id>.negative-fit.csv`. Both scripts find the stocks, chart
files and grid steps in the StockData manifests, read tracing A from the reference data (`--data`,
else `EMULSION_REFERENCE_DATA`, else the default folder), and stop if its CSVs are not the ones the
manifests pin. Its PNGs are proof material, not repo content.

## Method

- **Axes.** Frame lines and every labelled tick or grid line are found on a strip just inside the
  frame, keeping only features that cross the whole strip; centroids are sub-pixel. A linear fit
  over all measurable ticks maps pixels to data; per-tick residuals go in the manifest.
- **Curves.** A line follower walks each curve a pixel at a time and takes the darkness-weighted
  centre of the line on a profile perpendicular to its local direction, so steep flanks are
  sampled along the curve rather than per column. `charts.json` lists, per chart, seed points and
  waypoints (the trace must pass within 3 px of each, which catches a swap at a crossing), text
  boxes to ignore, and which curves leave the plot and come back (`pieces`).
- **Merged stretches.** Where a curve lies on the axis line it is read from the stroke's visible
  upper or lower edge, plus or minus half the line width. A line several curves share (2383 toes,
  shoulders and dye tails) is given to each and listed in `sharedSpans`.
- **Hidden stretches.** Frame, ticks and listed text boxes are unknown; grid lines are blank. The
  trace coasts across crossings, grid lines and dash gaps; each coasted stretch is replaced by PCHIP
  interpolation between measured neighbours and listed in `interpolatedSpans` when longer than 4 px
  (10 px for the dashed curve). A sharp peak hidden in a grid line is rebuilt from its two arms and
  the ink at its tip. Curve ends hidden by the frame line are continued straight to it.
- **Resampling.** Measured points get a 5-tap binomial filter (sigma 1 px). The centreline is
  resampled to log E steps of 0.05 or 5 nm steps by linear interpolation between neighbouring trace
  points (about 1 px apart), only inside each curve's drawn extent; a grid point up to 0.5 px past
  a curve end takes the end value. Empty cell = not drawn (or not separable; see the notes).
- **Uncertainty.** Per point, 1 sigma = half the drawn line width plus the axis's largest tick-fit
  residual, in data units, with the steep-flank y figure in the note. It does not cover how
  accurately the publisher drew the chart.

## Manufacturer datasheet errata and validation guards (MOV-218)

Before adding a new stock to `charts.json`, run the errata guards (`errata_guards.py`, tested by
`python3 -m unittest Tools/stock-digitizing/test_errata_guards.py`). Known printing bugs and traps
from `docs/STOCK-DATA.md`:

1. **`H-1-5203` (VISION3 50D):** Spectral Sensitivity Y-axis labels `3.0..0.0` sit ~0.75–0.8 units below their gridlines (`4.0` is right). Anchor to the 5 horizontal gridlines (`4.0..0.0`), not printed text.
2. **`H-1-5213` (VISION3 200T):** `Magenta` dye label sits near the 410–465 nm tail rather than the 540 nm peak.
3. **`H-1-5219` (VISION3 500T):** Char prints `Densitometry: ECN-2` (confirmed); MTF `TI2647B` `R, G, B` order is reversed vs siblings (suspected, unconfirmed).
4. **`H-1-2383` & `H-1-5294`:** Page footnote says `"peak-normalized"`, contradicting the chart title (visual-neutral density 1.0 under xenon-arc / 5000 K). Checked by `validate_dye_normalization`.
5. **`E-4040` (Portra 800, Jan 2025) & `E-4051` (Portra 160):** Portra 800 EI 800 Char X-axis swaps `-2.0` and `-3.0`; Portra 160 SS prints `20` for `2.0`. Checked by `validate_axis_ticks`.
6. **`F-4017` (Tri-X 400, p. 7) & `F-4001` (T-Max P3200, Mar 2018):** Tri-X SS legend swaps `D=0.3` and `D=1.0` (inference); Mar 2018 `F-4001` reused T-Max 100's MTF & SS (figure codes `F002_0542AC`/`0547AC`); P3200's own charts are in the Jul 2018 and Apr 2019 revisions (`validate_source_document` accepts only those).
7. **`E-4071` (Endura Premier Metallic) & `E-4000` (Ektachrome E100):** `E-4071` swaps SS & Dye chart titles (checked on the Mar 2013 Eastman Kodak copy; later revisions not checked); `E-4000` copied 2005 E100GX `F009_0524AC`.
8. **Fujifilm 2018–2025 Crystal Archive RC PIBs (checked: `AF3-0250U2` Type CA, `AF3-0254U` Supreme, `AF3-0252E7` Maxima):** the SS chart uses a `0–1` "relative sensitivity" axis that doesn't say whether it is linear or log (rejected by `validate_source_document`). Legacy `AF3-198E` implies a log axis (a `1.0` scale bar over ~3 units) but doesn't print it, and the copy checked is a reseller's. `AF3-0198E6` and `AF3-0212E3`/`E5` were not found, so they are not blocked.
9. **Fujifilm `KB-505E` / `KB-0707E` (ETERNA-CP 3513DI):** Deliberately shifts G `-1.0 log H` and B `-2.0 log H` from R to avoid overlapping. `digitize.py` doesn't undo chart shifts yet (the CSV, the manifest's spans and the overlay would all need the same offset), so `validate_source_document` refuses these characteristic charts. A print film's R/G/B curves aren't aligned in log H anyway (2383's are about 0.3 log H apart at D = 2.0), so alignment can't stand in for a shift check. The sharpness plot is a square-wave CTF, not a sinusoidal MTF.

## Limits

Charts are small rasters (64-226 px per axis unit). Where curves run together (toes, shoulders,
tangent crossings, tails on the baseline) or under ticks and grid lines, values are interpolated
or left out; every case is in that chart's `notes`. Two short unlabelled curves on the print-film
spectral-sensitivity chart are assigned to layers by guess (see its notes). No smoothing or model
fitting beyond the above; these are traced charts, not measurements of film.
