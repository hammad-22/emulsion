# Fitting report: kodak-vision3-500t-5219

**Passes** the fit checks below. A pass means the curves follow the published datasheet and the stock prints clean grays. It is not a comparison with real film. `emulsion-fit library` also checks that the shipped stock and the fit's inputs still match.

Written by emulsion-fit 0.1.0, fit dated 2026-11-12. Do not edit by hand.

## Checks

| Check | Result | Required | |
| --- | --- | --- | --- |
| Every layer fitted to traced samples | 100 / 100 / 100 | red, green and blue, more samples than parameters | pass |
| Fit settled | all layers | all layers | pass |
| Parameters on a search limit | none | none | pass |
| Fit error, Status M RMS (D) | 0.0021 / 0.0029 / 0.0045 | at most 0.03 per layer | pass |
| Printing-density error (D), grays largest; colors RMS | 0.0042 / 0.0057 / 0.0022; 0.0057 / 0.0221 / 0.0119 | at most 0.03 per channel | pass |
| Mid-gray prints neutral at its target | off by 1e-16 | within 1e-06 | pass |
| Grays stay gray, largest R/G/B spread | 0.0015 at +2.0 stops | under 0.004, -6 to +5 stops | pass |
| More light: more dye, more printing density, brighter print | smallest rises 2.9e-04 / 2.9e-04 / 1.9e-06 | all above 0 every 0.1 stop, -8 to +8 stops | pass |

Three numbers are red / green / blue, except the last check: dye amount / printing density / print.

## Fitted curves

Dye amount against log10 exposure from mid-gray. ± is the fit's standard error; it leaves out the error of reading the chart.

| Layer | offset | gamma | toeExposure | toeWidth | shoulderExposure | shoulderWidth |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| red | -0.0038 ± 0.0011 | 0.5074 ± 0.0010 | -1.5247 ± 0.0030 | 0.2803 ± 0.0041 | 2.2054 ± 0.0080 | 0.3908 ± 0.0098 |
| green | -0.0043 ± 0.0011 | 0.4976 ± 0.0009 | -1.4966 ± 0.0030 | 0.2754 ± 0.0042 | 2.3681 ± 0.0134 | 0.3655 ± 0.0123 |
| blue | 0.0020 ± 0.0019 | 0.5560 ± 0.0017 | -1.5048 ± 0.0049 | 0.2190 ± 0.0069 | 2.2169 ± 0.0154 | 0.3593 ± 0.0170 |

The offset is not stored in the stock: the printer lights absorb it. The last traced sample is +8.25 stops from mid-gray; the curve beyond it is extrapolated.

## Residuals (measured − fitted)

| Layer | Quantity | Samples | RMS | Largest | Toe mean | Middle mean | Shoulder mean |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| red | dye amount | 100 | 0.0023 | 0.0066 | -0.0006 | +0.0002 | +0.0004 |
| red | Status M (D) | 100 | 0.0021 | 0.0062 | -0.0006 | +0.0002 | +0.0003 |
| green | dye amount | 100 | 0.0024 | 0.0076 | -0.0007 | +0.0004 | +0.0002 |
| green | Status M (D) | 100 | 0.0029 | 0.0089 | -0.0009 | +0.0005 | +0.0003 |
| blue | dye amount | 100 | 0.0049 | 0.0127 | -0.0016 | +0.0012 | +0.0004 |
| blue | Status M (D) | 100 | 0.0045 | 0.0119 | -0.0015 | +0.0011 | +0.0004 |

Samples read from a bridged or shared line: red 2, green 2, blue 2. Reading error per point (1σ): 0.064 log10 exposure, 0.009 D.

## Printing density

PD = P·c + b: dye amounts to the density the print stock sees.

| Channel | cyan | magenta | yellow | Grays, largest residual (D) | Colors, RMS (D) | Colors, largest (D) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| red | 0.9260 | 0.0631 | -0.0016 | 0.0042 | 0.0057 | 0.0224 |
| green | 0.1176 | 0.8542 | 0.1400 | 0.0057 | 0.0221 | 0.1256 |
| blue | 0.0275 | 0.0548 | 0.8567 | 0.0022 | 0.0119 | 0.0425 |

## Sources

- Datasheet: Eastman Kodak Company H-1-5219, "KODAK VISION3 500T Color Negative Film 5219 / 7219", March 2026 (as printed in the PDF: 'MARCH 2026', footer 'Revised 3-26'). <https://www.kodak.com/content/products-brochures/motion-picture/KODAK-VISION3-5219-7219-technical-information.pdf>
- PDF SHA-256: `6d037d8090373ee50d10bedfff3df14777a575dd107c50edcafc7ec5862d0972`
- Chart conditions: Exposure: 3200K Tungsten 1/50 sec; Process: ECN-2; Densitometry: ECN-2
- Mid-gray: log10 exposure -1.485 lux-seconds on the chart (approximate)
- Traced curves, kept local (SHA-256): characteristic `f0b637d7a6b080a2d15ecac63716db503a78de3a0662824d32ab3e8856d79f53`, dye density `f4d27da1a8a9a8ef9f30027d9ea50fd45fa0f9c417fd3d223641c0888f6130d3`
- ISO 5-3 (1995), Table 4, Status M log10 spectral products (normalized to 5.000 at the peak), transcribed from ANSI/ISO 5-3-1995, ANSI/NAPM IT2.18-1996 p. 8
- ISO 5-3 (1995), Table 4, log10 slopes per nm below and above each channel's tabulated span
- SMPTE ST 2065-2 (2020), Element a, APD spectral responsivities at 2 nm
- SMPTE RP 180 (1999 (archived 2006)), Table 1, printing density responsivities at 10 nm, peak-normalized

Not fitted, so not judged here: layer sensitivities, the print's dyes and curve shape, the overall contrast and the rendering choices. The JSON report records them, so changing one calls for a new report. The light the film is balanced for is set in the shipped stock and is not recorded.
