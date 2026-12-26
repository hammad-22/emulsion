# Fitting report: kodak-vision3-250d-5207

**Passes** the fit checks below. A pass means the curves follow the published datasheet and the stock prints clean grays. It is not a comparison with real film. `emulsion-fit library` also checks that the shipped stock and the fit's inputs still match.

Written by emulsion-fit 0.1.0, fit dated 2026-11-12. Do not edit by hand.

## Checks

| Check | Result | Required | |
| --- | --- | --- | --- |
| Every layer fitted to traced samples | 97 / 97 / 97 | red, green and blue, more samples than parameters | pass |
| Fit settled | all layers | all layers | pass |
| Parameters on a search limit | none | none | pass |
| Fit error, Status M RMS (D) | 0.0023 / 0.0026 / 0.0040 | at most 0.03 per layer | pass |
| Printing-density error (D), grays largest; colors RMS | 0.0041 / 0.0063 / 0.0024; 0.0062 / 0.0239 / 0.0123 | at most 0.03 per channel | pass |
| Mid-gray prints neutral at its target | off by 1e-16 | within 1e-06 | pass |
| Grays stay gray, largest R/G/B spread | 0.0030 at +2.5 stops | under 0.004, -6 to +5 stops | pass |
| More light: more dye, more printing density, brighter print | smallest rises 1.8e-04 / 2.1e-04 / 1.6e-06 | all above 0 every 0.1 stop, -8 to +8 stops | pass |

Three numbers are red / green / blue, except the last check: dye amount / printing density / print.

## Fitted curves

Dye amount against log10 exposure from mid-gray. ± is the fit's standard error; it leaves out the error of reading the chart.

| Layer | offset | gamma | toeExposure | toeWidth | shoulderExposure | shoulderWidth |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| red | -0.0008 ± 0.0011 | 0.5157 ± 0.0012 | -1.4708 ± 0.0032 | 0.2636 ± 0.0043 | 2.1035 ± 0.0080 | 0.4019 ± 0.0105 |
| green | -0.0028 ± 0.0011 | 0.5593 ± 0.0010 | -1.4271 ± 0.0027 | 0.2693 ± 0.0038 | 2.2625 ± 0.0114 | 0.3227 ± 0.0105 |
| blue | 0.0019 ± 0.0016 | 0.5485 ± 0.0016 | -1.4464 ± 0.0043 | 0.2097 ± 0.0060 | 2.1248 ± 0.0131 | 0.3538 ± 0.0149 |

The offset is not stored in the stock: the printer lights absorb it. The last traced sample is +7.97 stops from mid-gray; the curve beyond it is extrapolated.

## Residuals (measured − fitted)

| Layer | Quantity | Samples | RMS | Largest | Toe mean | Middle mean | Shoulder mean |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| red | dye amount | 97 | 0.0024 | 0.0069 | -0.0007 | +0.0006 | +0.0001 |
| red | Status M (D) | 97 | 0.0023 | 0.0064 | -0.0006 | +0.0005 | +0.0002 |
| green | dye amount | 97 | 0.0025 | 0.0073 | -0.0005 | +0.0000 | +0.0005 |
| green | Status M (D) | 97 | 0.0026 | 0.0079 | -0.0006 | +0.0002 | +0.0004 |
| blue | dye amount | 97 | 0.0041 | 0.0116 | -0.0014 | +0.0013 | +0.0001 |
| blue | Status M (D) | 97 | 0.0040 | 0.0112 | -0.0013 | +0.0012 | +0.0001 |

Samples read from a bridged or shared line: red 1, green 1, blue 1. Reading error per point (1σ): 0.015 log10 exposure, 0.009 D.

## Printing density

PD = P·c + b: dye amounts to the density the print stock sees.

| Channel | cyan | magenta | yellow | Grays, largest residual (D) | Colors, RMS (D) | Colors, largest (D) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| red | 0.9192 | 0.0789 | -0.0021 | 0.0041 | 0.0062 | 0.0245 |
| green | 0.1116 | 0.8511 | 0.0944 | 0.0063 | 0.0239 | 0.1252 |
| blue | 0.0529 | 0.0734 | 0.8497 | 0.0024 | 0.0123 | 0.0468 |

## Sources

- Datasheet: Eastman Kodak Company H-1-5207, "KODAK VISION3 250D Color Negative Film 5207 / 7207", March 2026 (as printed in the PDF: 'MARCH 2026', footer 'Revised 3-26'). <https://www.kodak.com/content/products-brochures/motion-picture/KODAK-VISION3-250D-5207-7207-technical-information.pdf>
- PDF SHA-256: `70adb298a7aabb285d986b720e07c87c27eb2361f0925aea2b15903c08282e16`
- Chart conditions: Exposure: 5500 K Daylight, 1/50 sec; Process: ECN-2; Densitometry: Status M
- Mid-gray: log10 exposure -1.2995 lux-seconds on the chart (approximate)
- Traced curves, kept local (SHA-256): characteristic `59e3ae0b1cf6b26e60d4269dbdb34e4d8d0f33c41792b29d80303e4708b8fe69`, dye density `95255edd0edcb11e8b4acf707c1a773743d2ae3fbe08465acc59cd703c129fb9`
- ISO 5-3 (1995), Table 4, Status M log10 spectral products (normalized to 5.000 at the peak), transcribed from ANSI/ISO 5-3-1995, ANSI/NAPM IT2.18-1996 p. 8
- ISO 5-3 (1995), Table 4, log10 slopes per nm below and above each channel's tabulated span
- SMPTE ST 2065-2 (2020), Element a, APD spectral responsivities at 2 nm
- SMPTE RP 180 (1999 (archived 2006)), Table 1, printing density responsivities at 10 nm, peak-normalized

Not fitted, so not judged here: layer sensitivities, the print's dyes and curve shape, the overall contrast and the rendering choices. The JSON report records them, so changing one calls for a new report. The light the film is balanced for is set in the shipped stock and is not recorded.
