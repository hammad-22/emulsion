# How accurate is Emulsion?

Emulsion models a film negative and a print. This page says how closely the parts we can check match their sources, and what is missing, estimated or chosen by eye.

**In short:** the negative's tone curves were fitted to two published datasheets and follow them closely, for grays. The print is softer than the print film we compare it with. Color has not been checked against real film. Grain and light-leak shapes are artistic. The size and color of the red glow around lamps were tuned to one photographer's film, and its strength was then raised by eye. No look has been validated against an independent set of real scans, so we don't claim that any look matches a particular film.

## How to read it

| Tag | Meaning |
| --- | --- |
| **Measured** | We measured this number. The text says what was compared with what. |
| **Calibrated** | Fitted to a datasheet or to scans. Agreeing with the data it was fitted to is expected, and is not independent proof. |
| **Artistic** | Chosen by eye. No claim about real film. |
| **Provisional** | An estimate, an untested assumption or a known gap. Expect it to change. |

- **Density (D)** is how much light a piece of film blocks, on a log scale: 0.3 D halves the light.
- **A code** is one step of an 8-bit display value, 0 to 255.
- **A stop** is a doubling of light. Mid-gray is an 18% gray card.
- **RMS** is a typical error; **largest** is the worst one.
- **A 3×3 matrix** is a simple recipe for mixing red, green and blue. It is fast, but only approximates what dyes do.
- **ΔE00** is a standard measure of color difference. About 1 is just visible side by side.
- `MOV-` numbers are our issue numbers.

This page describes the `main` branch on 29 December 2026 (`d491712`).

## How far off: the negative against its datasheet

Emulsion has two negatives. Each is fitted to its maker's published curves, which we traced from the charts. The table shows what the fit left over: the distance between the fitted curve and the traced one, in density. It is the fit checked on its own data, not an independent test.

| Negative | | Red | Green | Blue | Tag |
| --- | --- | ---: | ---: | ---: | --- |
| Standard (daylight, 250 speed) | RMS | 0.0023 | 0.0026 | 0.0040 | Calibrated |
| | Largest | 0.0064 | 0.0079 | 0.0112 | Calibrated |
| Tungsten (500 speed) | RMS | 0.0021 | 0.0029 | 0.0045 | Calibrated |
| | Largest | 0.0062 | 0.0089 | 0.0119 | Calibrated |

What these numbers leave out:

- **Reading the chart** adds about 0.009 D of error per point (one standard deviation), more than the fit's own RMS. Where the curve is steep it reaches about 0.012 D for the standard negative and 0.036 D for the tungsten one.
- **The tungsten chart's exposure axis** is unevenly drawn, which leaves that film's contrast uncertain by about 4%. Provisional.
- **The datasheet is not a roll of film.** Batches, processing and age vary, and we have not measured any (MOV-89).
- **Beyond about +8 stops** the chart ends and the curve is extrapolated. Provisional.
- **Where mid-gray sits** on each chart is an approximate reading. Provisional.
- **The tungsten chart** doesn't name a usable density standard. We read it as Status M, the usual one for negatives. Provisional.

The next step turns the amount of dye in the negative into the density the print sees, with one 3×3 matrix per negative. The matrix is compared with the values it was fitted to, a full spectral calculation from the datasheet's dye curves:

| Negative | | Red | Green | Blue | Tag |
| --- | --- | ---: | ---: | ---: | --- |
| Standard | Grays, largest | 0.004 | 0.006 | 0.002 | Calibrated |
| | Colors, RMS | 0.006 | 0.024 | 0.012 | Calibrated |
| | Colors, largest | 0.024 | 0.125 | 0.047 | Calibrated |
| Tungsten | Grays, largest | 0.004 | 0.006 | 0.002 | Calibrated |
| | Colors, RMS | 0.006 | 0.022 | 0.012 | Calibrated |
| | Colors, largest | 0.022 | 0.126 | 0.043 | Calibrated |

Grays are close. Strong colors are worse, most of all in green (MOV-212).

Sources: the `fitting-report.md` beside each negative's fit in `Packages/EmulsionCore/Sources/EmulsionFit/Resources/StockData/`. The chart-reading errors are in `docs/STOCK-DATA.md` and the `manifest.json` files it describes.

## How far off: the print

The print is **not** fitted to a print film. Its overall contrast is artistic. Against figures from published print-film documents, with the standard negative:

| | Emulsion (R / G / B) | Published print film | Tag |
| --- | --- | --- | --- |
| Print contrast at mid-gray | 2.48 / 2.19 / 2.40 | about 2.8 | Measured |
| Steepest print contrast | 3.05 / 2.69 / 2.95 | 4.0 to 4.7 | Measured |
| Mid-gray density above clear film | 0.77 | about 0.95 | Measured |

So Emulsion's print is softer, and its mid-gray is lighter: 17% of white, where the published aim works out to about 11%. That is a choice for phone and computer screens (MOV-5). The film figures are approximate readings of charts, or worked out from a published printing rule.

The brightest white is about 500 times brighter than black. No projector or room light is added: the engine can model it, but every stock leaves it off (MOV-214).

Source: `docs/FILM-THEORY.md` §7.

## How far off: the red glow around lamps

Halation is light that passes through the film, reflects off its back and returns, leaving a red glow around lamps. The film figures are hand measurements of the maintainer's own scans of a tungsten film rated 800 with no anti-halation backing: 51 lamps in 28 frames. The engine figures are drawn lamps, rendered with the Night Glow look.

| | Film | Emulsion | Tag |
| --- | --- | --- | --- |
| Half-width of the glow | 0.28 to 0.31 mm | 0.30 to 0.33 mm | Calibrated |
| Where it ends | 0.45 to 0.55 mm | 0.48 to 0.50 mm | Calibrated |
| Peak red, round lamps | median 67 codes (39 to 90) | 25, 78 and 148 codes for 0.06, 0.15 and 0.5 mm lamps | Artistic |
| Peak red, tube lamps | 104 to 119 codes (example photos, not the 51 lamps) | 112, 140 and 159 codes for the same widths | Artistic |

- The width fits. The strength doesn't always: small lamps glow too little and large ones too much.
- Peak strength was calibrated first, then lamp brightness was raised by one stop, by eye.
- The two columns are not measured in quite the same way. Emulsion's is the render with the glow minus the render without it. A scan has no version without the glow, so lens glare and the lamp's own color count too.
- This is not independent proof. The glow was tuned to this film, and the lamps are drawn, not photographed.
- Our measuring tool (`docs/MEASURING.md`) has not yet reproduced the hand measurements.
- The default look keeps its anti-halation backing and shows no visible glow. Glows appear in Night Glow and the tungsten night look, or when you choose No Backing.

Source: `docs/FILM-THEORY.md` §6.1, `HalationRimTests`, MOV-148.

## How far off: whole looks against real scans

None published yet. `emulsion-measure` can compare a folder of renders with a folder of scans, but we have no report from matching scenes.

| Look | Checked against real film? |
| --- | --- |
| Everyday, Warm Light, Quiet Color | Not yet checked against real film. |
| Night Glow and the tungsten night look | Glow only, as above. Tone, color and grain were judged by eye, not measured. |
| Digicam 2004 | Not film. It imitates a mid-2000s compact camera; some values come from camera files and published tests of that period, and many are deliberately stronger. |

A test shoot on real film, developed and scanned under known conditions, is planned (MOV-89).

## Limitations

### Not modeled

| What | What happens instead | Tag | Issue |
| --- | --- | --- | --- |
| How each film layer responds to each wavelength | A hand-tuned 3×3 color mix. Two lights that look alike to the camera always print alike | Provisional | MOV-22, MOV-23 |
| Chemical effects between layers (interimage), which raise color separation in real film | Nothing | Provisional | MOV-27 |
| Print dyes, projector lamp and eye, wavelength by wavelength | A hand-tuned 3×3 mix | Provisional | MOV-26 |
| Stray light in a cinema or on a paper print | Nothing: the stage is built but off, with no values chosen (MOV-214) | Provisional | MOV-5 |
| Film's own softness, and the crisp edges development adds | Nothing. Sharpness is the camera's | Provisional | MOV-34, MOV-33 |
| Push and pull processing, bleach bypass | Rating a film faster changes exposure and printing only, not contrast from longer development | Provisional | MOV-35 |
| The most saturated colors, such as deep neon | Our 3×3 color mix gives very pure colors less than zero light in some layers, which is cut to zero | Provisional | MOV-23 |
| Other film sizes | Every photo's long side is treated as 36 mm of film | Provisional | MOV-31 |

### Estimated or calibrated

| What | What to know | Tag | Issue |
| --- | --- | --- | --- |
| Shape of the red glow | One reflection, with two values fitted to the maintainer's film. Another pair fits equally well, so they don't measure the film base | Calibrated | MOV-148 |
| Strength of the anti-halation backing | Set to return 5% of the unbacked light. We found no published measurement. The two backing types are treated as equal | Provisional | MOV-32 |
| Brightness of lamps the camera clipped | A guess, set by eye on night photos. It can't always tell a lantern from a bare floor light | Artistic | MOV-148 |
| Lamp brightness measured from darker frames, or from the extra highlight data in an HDR photo (its gain map) | Built, but switched off by default until it is tested on a phone. When on, it replaces most of the guess. Tested on synthetic images only; the glow strength used with it is a hypothesis | Provisional | MOV-158 |
| Tungsten film's color balance | A white-balance shift to 3200 K when a RAW file is developed. JPEG, HEIC and video keep their own balance | Provisional | MOV-23 |
| RAW exposure level | Estimated from the file's own profile. It has not been checked with a gray card | Provisional | MOV-134 |

### Artistic choices and their side effects

| What | What to know | Tag | Issue |
| --- | --- | --- | --- |
| Grain | Drawn on the finished picture, not in the negative. Two versions based on film data were tried and looked worse | Artistic | MOV-162 |
| Overall contrast and mid-gray brightness | Set for screens | Artistic | MOV-5 |
| Color in very bright light | From 1.5 stops over mid-gray, bright colors are held back from washing out. From 6 to 9 stops they turn to white. This stands in for physics we don't model | Artistic | MOV-99, MOV-23 |
| Warmth and Tint on very bright grays in finished photos (JPEG, HEIC) | Part of the tint is lost from 1.5 stops over mid-gray. At full strength the loss reaches ΔE00 1.85 near +3.3 stops, compared with the same print without the hold-back in the row above. RAW and log footage keep it (`ColorVolumeTests`). A known defect | Measured | MOV-99 |
| Bright, nearly pure colors | A tiny change in color can make a visible jump in the print: up to ΔE00 15, or 19.5 in the tungsten night look (`ColorVolumeTests`). The largest are about 5 to 8.5 stops over mid-gray. Smaller ones start lower, and turning Color up affects less pure colors too. A known defect | Measured | MOV-99 |
| Color mixer | A grading tool, off by default. Its color bands and strengths are choices, not film behavior | Artistic | MOV-67 |
| Grain in previews | Within 8% of the export's strength viewed at the same size, for 1179 to 2560-pixel previews of 12 and 48 MP photos on flat mid-gray (`PreviewGrainTests` allows 10%; 512-pixel thumbnails and small photos 15%) | Measured | MOV-230 |
| Scan toning (the tungsten night look) | Cool shadows and warm highlights, by eye. No scanner is modeled | Artistic | MOV-148 |
| Light leaks: shape, position and how often | Drawn from a list of plausible causes | Artistic | MOV-150 |
| Light leaks: color | Fitted to leak colors on the maintainer's own film. How the color shifts with strength is partly by eye | Calibrated | MOV-150 |
| All look settings | Chosen to suit each description, not fitted to a named film | Artistic | MOV-148 |

### Limits of the source photo

- **JPEG and HEIC** are finished pictures. The scene behind them can't be recovered, so Emulsion estimates it and applies film-like changes to the photo. Provisional.
- **HDR photos** are read as their standard-range version. The extra highlight range is ignored by default (MOV-49). An experimental setting uses it to estimate very bright light (MOV-158). Provisional.
- **ProRAW** has already been processed by the phone. We treat it as scene light but can't confirm that it is. Provisional.
- **The live viewfinder** works from the camera's processed video. How close it is to the finished photo has not been measured on a phone (MOV-121). Provisional.

## Does the engine do what it says?

These tests check the software against its own design or against published standards. They say nothing about how close it is to film. All are Measured. The result is what we recorded; most tests allow a little more before they fail.

| Check | Result | Test |
| --- | --- | --- |
| The graphics-chip version matches the reference math, mild colors | within 0.6 codes | `FilmModelTests` |
| Grays stay gray, −6 to +5 stops, standard negative | red, green and blue differ by at most 0.003, where white is 1 | `FilmStockTests` |
| Camera log and HLG video formats decode mid-gray to 0.18 | within 0.0002; one of the log formats (LogC4) is checked against its own formula, not a published code. Apple Log 2's curve and wider color range match Apple's white paper; it isn't checked on a real clip yet | `ColorSpaceTests` |
| A JPEG with every effect off (grain and glow too) comes back nearly unchanged, standard negative | grays within 1 code; every other color, the most saturated included, within half a code | `DisplayReferredTests` |
| Exported negative plus print LUT (a color lookup table for grading software) equals the direct print, two real photos at 240 px | average ΔE00 0.12 to 0.14, largest 0.56; at full size 0.14 to 0.16, largest 0.68 | `NegativeExportTests`, `docs/ENGINE.md` |
| The same export with strong colors outside the range our film layers can represent | largest ΔE00 5.2 | `NegativeExportTests` |
| The same export with very bright colored lamps | largest ΔE00 15.0 | `NegativeExportTests` |
| Whole looks exported as LUTs (65 points) equal the direct render: test chart, skin tones, grays from −6 to +4 stops | average ΔE00 0.02 to 0.24, largest 1.1 | `LookPackageTests` |
| The same LUTs with bright colored light, up to +7 stops | average ΔE00 0.01 to 0.68, largest 9.0 | `LookPackageTests` |

The negative and print export figures leave out Grain, Highlights and Shadows, which the two files don't carry. The look LUTs also leave out the glow and light leaks. DaVinci Resolve Studio (21.0 and 21.2.2) applied 80 of the 90 look LUTs (all but Apple Log 2's 10, added later) to a synthetic chart as written: to within 16-bit rounding at 4,913 of each file's points, and within 0.1 ΔE00 of trilinear interpolation between them. We haven't tried them there on camera footage, and have no result yet from opening the negative and print files in a grading application.

## Keeping this page honest

- A change to the engine that affects a number, a tag or a limitation updates this page in the same pull request.
- A tag moves to Measured only with a number, what it was compared with, and a test or report others can check.
- We publish residual numbers, not copies of anyone's curves.
