# Stock data inventory

**What this is.** Every public primary technical document verified for cinema, still color negative, black-and-white, slide/reversal, discontinued, rebranded, and RA-4 print-paper stocks the stock library could use (MOV-15, MOV-216): where it is, which revision, which curves it contains and in which densitometry, known chart errata, and the license and trademark position. The theory these curves feed is in `docs/FILM-THEORY.md`.

**Dates:** Cinema inventory originally verified 7 November 2026; expanded and re-verified 1–3 December 2026 across ~245 downloaded official PDFs and visually inspected 150–300 DPI chart renders (MOV-216). "Verified" means the PDF was opened and the row checked against it.

## How to read the table
- **Char** = characteristic (H&D) curves; **SS** = spectral sensitivity; **Dye** = spectral dye density; **MTF** = modulation transfer; **Gran** = diffuse RMS granularity. **Y** = present, **N** = absent, **?** = not checked.
- **Densitometry** is what the characteristic curves are measured in. It decides how the curves are used (`FILM-THEORY.md` §1.3, §2).
- Kodak negative granularity is "Read with a microdensitometer, using a 48-micrometre aperture" (×1000 for the rms value); the 2383/2393 sheets state no aperture. Kodak spectral sensitivity is "reciprocal of exposure (erg/cm²) required to produce specified density"; the density criterion is listed where read.

## Kodak camera negatives (ECN-2)

| Stock | Document | Revision | Char | SS | Dye | MTF | Gran | Densitometry and conditions | URL |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| VISION3 50D 5203/7203 | H-1-5203 | **Mar 2026** (AHU) | Y | Y | Y | Y | Y | Status M (Char, SS at 0.2>D-min, MTF); 5500 K 1/50 s; peak-norm D-min-subtracted Y/M/C + Midscale + D-min; **erratum:** SS Y-labels `3.0..0.0` shifted ~0.4 units too low (anchor to gridlines). Chart bitmaps SHA-256 identical to Mar 2022. | https://www.kodak.com/content/pdfs/motion/KODAK-VISION3-50D-5203-7203-technical-information.pdf |
| VISION3 50D 5203/7203 | H-1-5203 | Mar 2022 (rem-jet) | Y | Y | Y | Y | Y | as above (bit-identical charts) | https://www.kodak.com/content/products-brochures/Film/VISION3_50D_5203_TI-2657_Technical-Data_EN.pdf |
| VISION3 200T 5213/7213 | H-1-5213 | **Mar 2026** (AHU) | Y | Y | Y | Y | Y | Status M (Char, SS at 0.2>D-min, MTF); 3200 K 1/50 s (`−3.684..1.116` log lux-s); peak-norm D-min-subtracted Y/M/C + Midscale + D-min; **erratum:** `Magenta` dye label misplaced at `(410 nm, 0.0)`. Chart bitmaps SHA-256 identical to Mar 2022 (and Jul 2015 `H-1-5213t`). | https://www.kodak.com/content/pdfs/motion/KODAK-VISION3-200T-5213-7213-technical-information.pdf |
| VISION3 250D 5207/7207 | H-1-5207 | **Mar 2026** (AHU) | Y | Y | Y | Y | Y | Status M; 5500 K daylight 1/50 s; SS at D = 0.2 above Dmin; dye curves "ECN-2; D-mins subtracted", peak-normalized, plus Midscale Neutral and Minimum Density spectra. Chart bitmaps SHA-256 identical to Mar 2022. | https://www.kodak.com/content/pdfs/motion/KODAK-VISION3-250D-5207-7207-technical-information.pdf |
| VISION3 250D 5207/7207 | H-1-5207 | Mar 2022 (rem-jet) | Y | Y | Y | Y | Y | as above (bit-identical charts) | https://www.kodak.com/content/products-brochures/Film/VISION3-250D-Technical-Data-EN.pdf |
| VISION3 500T 5219/7219 | H-1-5219 | **Mar 2026** (AHU) | Y | Y | Y | Y | Y | 3200 K tungsten 1/50 s; chart says "Densitometry: ECN-2" (mislabel for Status M, same as 2015/2022); MTF (`TI2647B`) and SS Status M; **erratum:** MTF labels `R, G, B` top-to-bottom (inverted vs. 5203/07/13). Chart bitmaps SHA-256 identical to Mar 2022. Separate Printing Density plot in Kodak *Scanning Recommendations* (2021, p. 2). | https://www.kodak.com/content/pdfs/motion/KODAK-VISION3-500T-5219-7219-technical-information.pdf |
| VISION3 500T 5219/7219 | H-1-5219 | Mar 2022 (rem-jet) | Y | Y | Y | Y | Y | as above (bit-identical charts); Jul 2015 `H-1-5219t` also archived | https://www.kodak.com/content/products-brochures/Film/VISION3_5219_7219_Technical-data.pdf |

**Findings.**
- **Kodak replaced rem-jet with an Anti-Halation Undercoat (AHU) on all four VISION3 negatives in the Mar 2026 sheets:** "An Anti-halation undercoat replaces the traditional remjet backing layer." Kodak's announcement: https://www.kodak.com/en/motion/page/ahu-announcement/ (also lists a "Product Change Notice", not downloaded).
- **Film structure and the AHU (MOV-32).** Kodak, *Processing KODAK Motion Picture Films*, Module 7A, Process ECN-2B, ©2026, "Film Structure": overcoat, UV, blue, yellow filter, green, interlayer, red, AHU layer, subbing layer, support, anti-static layer. https://www.kodak.com/content/pdfs/motion/Processing-KODAK-Motion-Picture-Films-Module-7A.pdf, SHA-256 050dda1126be8c8bcaae2d0809e1a7a84ed54fde94a0a36bd1b1daf82a84a3c9. Kodak, "VISION3 AHU Camera Negative Films — Talking points for Filmmakers", May 2025: the AHU is a silver-containing gel layer whose density is removed in processing; the product's overall performance is "equal" to current VISION3, and on halation the AHU "controls halation even more successfully than remjet"; no halation measurement. Kodak's document, hosted by a reseller: https://www.freestylephoto.com/static/pdf/product_pdf/kodak/Kodak_AHU_FilmMaker_Talking_points.pdf, SHA-256 0d8e9aa6904f977a53745a4a3c2979f72035f973b697ea46f3d3a1f5c47d3e27.
- **The 2026 charts are the 2022 charts.** Extracting every embedded image (`pdfimages -png`) confirms by SHA-256 hash that **all 20 chart bitmaps (5 charts × 4 stocks: 50D, 250D, 200T, 500T)** are byte-identical between the March 2022 (rem-jet) and March 2026 (AHU) revisions. Kodak's August 28, 2026 US Price Catalog lists only the new AHU `7510xxx` catalog numbers. The published curves do not show any effect of the AHU change, and we cannot tell whether they were re-measured.
- The embedded charts are low-resolution rasters (e.g. 250D sensitometry 664×688 px, 250D chart images 213–257 ppi; 2383 sensitometry 490×496 px at 150 ppi). The earlier estimate of the digitizing accuracy was roughly 0.05–0.1 density (review F-6); the tracings now in the repo state a per-chart reading error and an independent cross-check (see "Digitized curves" below).
- **Digitized, then retired: granularity (MOV-30).** `Tools/grain-reference/granularity` (removed with grain v2 on 15 Nov 2026; in git history and summarised on MOV-162) read σ_D per layer for 250D (H-1-5207, rev. 3-26) and 500T (H-1-5219, rev. 3-26), plus the 2383 MTF 50% frequencies, with PDF SHA-256s, axis residuals and reading flags (method and uncertainty in its README and FILM-THEORY §6.2). No look uses datasheet granularity now (docs/DECISIONS.md, 15 Nov 2026). Whether the values may be published under Apache-2.0 is the same open question as below (MOV-87, MOV-94).

## Kodak print films (ECP-2)

| Stock | Document | Revision | Char | SS | Dye | MTF | Gran | Densitometry and conditions | URL |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| VISION 2383/3383 | H-1-2383 | **Aug 2026** | Y | Y | Y | Y | Y | Status A; 1/500 s tungsten + Heat Absorbing Glass No. 2043 + Series 1700 filter; chart says "ECP-2D" while the text says ECP-2E; SS at D = 1.0; dye curves "Normalized dyes to form a visual neutral density of 1.0 for a xenon-arc viewing illuminant" (called peak-normalized in the page text, but plotted with peaks of about 0.81/0.88/1.09), with a Visual Neutral spectrum. The dye chart is redrawn at 577×593 px (was 401×390), the best source for MOV-17. | https://www.kodak.com/content/products-brochures/motion-picture/KODAK-VISION-Color-Print-Film-2383-3383-technical-information.pdf |
| VISION 2383/3383 | H-1-2383 | Mar 2022 | Y | Y | Y | Y | Y | as above | https://www.kodak.com/content/products-brochures/Film/KODAK-VISION-Color-Print-Film-2383-3383-data-sheet.pdf |
| VISION Premier 2393/3393 | H-1-2393 | Sept 1998 | Y | Y | N | Y | Y | 4-page copy: curves unlabeled; LAD aim in Status A: 1.09/1.06/1.03; ECP-2B; "print density… about .1 higher than 2383" for soundtracks. Third-party copy. | https://www.cinematography.net/Files/VISPREM.PDF |
| VISION Premier 2393/3393 | H-1-2393t | Sept 1998 | Y | Y | Y | Y | Y | The full 6-page sheet: "Densitometry: Status A" on the charts, and a Spectral-Dye-Density chart (yellow, magenta, cyan, visual neutral; ECP-2B) on p.5 that the 4-page copy lacks. Kodak's own URL is dead; archived copy and a university mirror. | https://web.archive.org/web/20040416165534id_/http://www.kodak.com:80/US/plugins/acrobat/en/motion/products/lab/h12393t.pdf (mirror: https://filmcolors.org/wp-content/uploads/2026/08/lab_h12393t.pdf) |
| LAD for VISION print films | H-61b | © 1992 (PDF 2001) | Y (typical 2383 and 2393 curves, E.N.D.) | N | N | N | N | LAD patch = 1.0 visual density; Status A aim 1.09 R / 1.06 G / 1.03 B on 2383 and 2393; one printer light (0.025 log E) ≈ 0.07 print density near aim | https://www.kodak.com/content/products-brochures/Film/LAD-for-KODAK-VISION-Color-Print-Film-H-61b.pdf |

No current Kodak-hosted 2393 data sheet was found. Kodak's 2393 product page and resources page did not list one on 7 Nov 2026; the full H-1-2393t survives only as an archived Kodak URL and a mirror (row above).

## Kodak other stocks

| Stock | Document | Revision | Char | SS | Dye | MTF | Gran | Densitometry and conditions | URL |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| EKTACHROME 100D 5294/7294 (E-6 reversal) | H-1-5294 | Mar 2026 (also May 2024) | Y | Y | Y | Y | Y | Status A Char (`−4..1` log lux-s & `−10..+6` stops; D-max `B ~3.80, G ~3.62, R ~3.20`), `E.N.D.=1.0` SS, MTF, continuous RMS curve (`σ_D 0.008–0.010` at D=1.0), and 5000 K visual-neutral dye curves (`Y ~0.92, M ~0.94, C ~0.95` + Midscale sum; **erratum:** footnote below falsely says `"peak-normalized"`). | https://www.kodak.com/content/products-brochures/motion-picture/KODAK-EKTACHROME-100D-5294-7294-technical-information.pdf |
| EASTMAN DOUBLE-X 5222/7222 (B&W) | H-1-5222 | Mar 2022 | Y | Y | N/A (silver) | Y | Y (single value, RMS 14) | **Status M (Blue)** on Char (D-96, 4–12 min, γ=0.50–1.05, `−3..1` log lux-s); **Diffuse Visual** on MTF (`~120%` adjacency boost), RMS (`14`, 48 µm, net D=1.0), and equal-energy SS (`D=0.3` & `1.0>Fog`); resolving power `32/100 lpmm`; no recip >1 s. | https://www.kodak.com/content/products-brochures/Film/DOUBLEX-Technical-Data-EN.pdf |
| AEROCOLOR IV 2460 (aerial C-41, maskless) | AS-2652 | Oct 2009 | Y | Y | Y (composite) | Y | Y (8.5/13/15.5) | Status M Char (3 C-41 contrast times), SS (`0.3>D-min`), RGB MTF, composite Midscale + D-min dye (`~0.18–0.45`, no orange mask, no individual C/M/Y). Confirmed source of Flic Film Elektra 100 & Reflx Lab Pro 100; reported source of SantaColor 100. | https://www.kodak.com/content/pdfs/amc/KODAK-AEROCOLOR-IV-Negative-Film-2460-datasheet-en.pdf |

## Fujifilm (discontinued; third-party copies only)

Fujifilm ended motion-picture film production around 2013 and no longer hosts these documents (per MOV-15; not re-checked here). The only primary document found is Fujifilm's own manual, mirrored by a third party.

| Stock | Document | Revision | Char | SS | Dye | MTF | Gran | Densitometry and conditions |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| ETERNA Vivid 160 (8543) | Fujifilm *Motion Picture Film Manual*, Ref. No. KB-0707E | file dated 13 Nov 2007 | Y | N | N | N | N | Status M; 3200 K, 1/50 s, SC-41; x-axis in camera stops |
| ETERNA 250 (8553) | same | same | Y | N | N | N | N | Status M; 3200 K, 1/50 s |
| ETERNA 400 (8583) | same | same | Y | N | N | N | N | Status M; 3200 K, 1/50 s |
| ETERNA 500 (8573) | same | same | Y | N | N | N | N | Status M; 3200 K, 1/50 s |
| F-64D (8522) | same | same | Y | N | N | N | N | Status M; 5400 K, 1/50 s |
| ETERNA 250D (8563) | same | same | Y | N | N | N | N | Status M; 5400 K, 1/50 s |
| REALA 500D (8592) | same | same | Y | N | N | N | N | Status M; 5400 K, 1/50 s |
| F-CP (positive) | same | same | Y | N | N | N | N | Status A; 2854 K, 1/100 s; aim R 1.10 / G 1.05 / B 1.05 for xenon projection; G and B shifted 1.0 log H |
| **ETERNA-CP 3513DI** (positive) | same | same | Y | N | N | N | N | Status A; 2854 K tungsten 1/100 s through SC-41 + CC-90Y + CC-60M; aim R 1.10 / G 1.05 / B 1.05 for xenon projection; **"Curves G and B are shifted 1.0 Log H to avoid overlapping"**: by the curve spacing (gaps about 0.9 B–G and 1.1 G–R at D 2.0) the nominal shifts are G 1.0 and B 2.0 log H from R (caption ambiguous; `FILM-THEORY.md` §4.3); no gamma stated |
| ETERNA-CP 3521XD (positive) | same | same | Y | N | N | N | N | Status A; 2854 K, 1/100 s; G and B shifted 1.0 log H |
| **ETERNA-CP 3513DI / 3613DI** (positive; 16 mm is `3613DI`, not `4513`) | Leaflet KB-505E | © 2005 (print code SK·07·07) | Y | Y | Y | CTF | N | Same Status A Char & shift caption (`G −1.0, B −2.0 log H` from R; D-max `~3.85–4.0`), plus additive spectral dye density (`400–700 nm`, `0..2.0`, Y/M/C summing to Gray ~1.0), SS (`1.0>D-min`, arbitrary 3-color, `ergs/cm²`), and single visual square-wave CTF (`1–100 c/mm`, D=1.0). Sibling archived leaflets also verified: `3510` (`KB-301E`), `3512` (`KB-1002E`), `3514DI` (`KB-1003E`), `3523XD` (`KB-1004E`, D-max ~4.5). |
| ETERNA 500T (8573) & Vivid 160 (8543) & Vivid 500 (8547) | Leaflets `KB-501E` (2005), `KB-0701E` (2007), `KB-0901E` (2009) | Jan 2005 – Apr 2009 | Y | Y | Y (composite) | CTF | Y (RMS 3.5) | Status M Char (`−6..+6` stops, 3200 K, SC-41); SS at `0.40>D-min` (arbitrary 3-color, `ergs/cm²`); composite Midscale + D-min spectral density only; single visual square-wave CTF (`1–100 c/mm`); recip `1 s +1/3 stop`. |
| ETERNA 250 (8553), 250D (8563), 400T (8583), REALA 500D (8592) | `KB-0707E` Manual + text Product Info sheets | 2005–2007 | Y | N | N | N | N | Status M Char in `KB-0707E` (`Reala 500D` uses `log H −4.0..+0.5` & 4th Color Layer); full 4-chart `KB-` brochures for these four not openly accessible. |

- Manual URL: https://www.theodoropoulos.info/attachments/076_fujifilm_motion_picture_film_manual.pdf (40 pages; also Wayback Machine `20210417050538id_`).
- Individual leaflet URLs (verified Dec 2026): `KB-505E` (3513DI) https://web.archive.org/web/20101011155845id_/http://www.fujifilm.com:80/products/motion_picture/pdf/eterna_cp_type3513di.pdf; `KB-501E` (8573) https://cinematography.net/Files-2/ETERNA500.pdf; `KB-0701E` (8543) https://cinematography.net/Files-2/vivid160.pdf; `KB-0901E` (8547) https://modusdever.com/assets/Manuais/fuji/eterna_vivid500.pdf; text product sheets at `cinematography.net/Files-2/{ETERNA250,ETERNA250D,ETERNA400,REALA500D}_product_info.pdf`.
- **Not found:** Full 4-chart `KB-` brochures for 8553/8563/8583/8592; complete `3521XD` standalone leaflet (sole Wayback capture truncated at 120 KB); any Fujifilm sinusoidal MTF (leaflets give square-wave CTF) or granularity curves.
- **3513 gamma:** the manual gives no gamma. The "ASC: 3513 gamma 2.6" quote stays unused until someone finds a primary source; a gamma can instead be measured from the chart, after undoing the shifts (G 1.0, B 2.0 log H from R).

## Still color negative films (C-41 / CN-16, verified Dec 2026, MOV-216)

> **Key finding:** **No** still C-41 datasheet from Kodak Alaris, Fujifilm, or Harman publishes individual C/M/Y dye spectra; all Kodak Alaris and Fujifilm still C-41 sheets plot only composite **Midscale Neutral** (unnormalized, D-min included) + **Minimum Density (D-min)**. Kodak Alaris updated 135 & 120 base specs from CTA to `0.10 mm (3.94 mil) ESTAR` (PET) in Jun 2023 (`E-7022`) and Jan 2025 (`E-4051/4050/4040/4046`) with curves unchanged from 2016.

| Stock | Maker | Document | Revision | Char | SS | Dye | MTF | Gran | Densitometry, key numbers & notes | URL |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Portra 160 | Kodak Alaris | `E-4051` | **Jan 2025** (also Feb 2016) | Y | Y | Y (composite) | Y | PGI (28/50/79) | Status M (`−4..1` log lux-s); SS `0.2>D-min`, `erg/cm²` (**erratum:** `2.0` printed `20`); MTF RGB (>100% boost); recip none `1/10k–1 s`. | https://kodakprofessional.com/sites/default/files/2025-07/e4051.pdf |
| Portra 400 | Kodak Alaris | `E-4050` | **Jan 2025** | Y | Y | Y (composite) | Y | PGI (37/59/89) | Status M (`−4..1`, `Log H Ref −1.44`); SS `0.2>D-min`; MTF RGB (>100%); recip none `1/10k–1 s`. | https://kodakprofessional.com/sites/default/files/2025-07/e4050.pdf |
| Portra 800 | Kodak Alaris | `E-4040` | **Jan 2025** (also Feb 2016) | Y (EI 800, +1, +2) | Y | Y (composite) | Y | PGI (48/70/99) | Status M (**erratum:** EI 800 X-ticks swap `−2.0` & `−3.0`); SS `0.2>D-min`; MTF RGB (>100%); recip none `1/10k–1 s`. | https://kodakprofessional.com/sites/default/files/2025-07/e4040.pdf |
| Ektar 100 | Kodak Alaris | `E-4046` | **Jan 2025** | Y | Y | Y (composite) | Y | PGI (<25/38/66) | Status M (`−3..2`, `Log H Ref −0.84`); SS `0.2>D-min` (`0..3.0`); MTF RGB (>100%); recip none `1/10k–1 s`. | https://kodakprofessional.com/sites/default/files/2025-07/e4046.pdf |
| Gold 200 | Kodak Alaris | `E-7022` | **Jun 2023** (also Mar 2022, Feb 2016) | Y | Y | Y (composite) | N | PGI (44/64) | Status M (`−3..1` overbar `3̄.0`); SS `0.2>D-min`; no MTF; recip none `1/10k–1 s`. | https://kodakprofessional.com/sites/default/files/wysiwyg/pro/resources/E7022%20Gold%20tech%20sheet.pdf |
| UltraMax 400 | Kodak Alaris | `E-7023` | **Feb 2016** | Y | Y | Y (composite) | N | PGI (46 @ 4×6) | Status M (`−4..1`); SS `0.2>D-min`; no MTF; recip none `1/10k–1 s`. | https://www.kodakprofessional.com/sites/default/files/wysiwyg/KodakUltraMax400TechSheet-1.pdf |
| ColorPlus 200 | Kodak Alaris | **None** | Active in 2023 Catalogue | N | N | N | N | N | No `E-xxxx` technical datasheet exists; reported older Kodacolor VR 200 lineage (`KODAK 200-8`), not Gold 200. | https://kodakprofessional.com/sites/default/files/files/resources/Kodak%20Catalogue%20-%20Final%20-%20High%20Res%20%28Print%29.pdf |
| FUJIFILM 200 & FUJIFILM 400 | FUJIFILM | `AF3-0261E` (200) / `AF3-0262E` & JP `163AR0131A` (400) | Feb 2022 / Apr 2023 & Feb 2024 | Y | Y | Y (composite) | N | N | Status M (`−4..+0.5`); `AF3-0261E` & `AF3-0262E` share **pixel-identical** Dye & SS graphics (Kodak-morphology 470/655 nm peaks, `1.0>D-min`, `1.0` scale bar); JP `163AR0131A` specifies `100 µm Polyester`. Reported Kodak OEM (Gold 200 / UltraMax 400 family); note misleading US `SUPERIA 400` filename for `AF3-0262E`. | 200: https://asset.fujifilm.com/master/americas/files/2022-02/112b0a02e409bdf6b5429648695770a4/fujifilm-200-speed-film_data-sheet.pdf · 400 JP: https://asset.fujifilm.com/www/jp/files/2024-04/a97a9256fa03c083a1c735495be1bd60/datasheet_fujifilm400_01.pdf |
| FUJICOLOR 100 & SUPERIA PREMIUM 400 (Japan active) | FUJIFILM | `013AR0317A` (100) / `013AR0324A` (400) | Aug 2007 / Mar 2009 | Y | Y | Y (composite) | Y | RMS 4 | Status M equiv.; 3-layer RGB (no 4th layer); single visual MTF (>100% boost); `63/125` & `50/125 lpmm`; `122 µm` CTA. | 100: https://asset.fujifilm.com/www/jp/files/2019-12/05b4b671ff6c0e53b8f7df233d57dfd7/datasheet_fujicolor100_01.pdf · 400: https://asset.fujifilm.com/www/jp/files/2019-12/3723e0912cf7e939bb07fd982b0ff9fa/datasheet_superiapremium400_01.pdf |
| CineStill 800T, 50D, 400D | CineStill | **None** | Live product pages only | N | N | N | N | N | No C-41 curves/datasheets; recip rule `t_corr ≈ t^1.3` (>1 s). 800T/50D confirmed remjet-free 5219/5203 (Resources links to old Kodak PDFs are 404; ECN-2 ≠ C-41). CineStill denies 400D is repackaged remjet-stripped stock. **Trademark:** `800T®` is a registered USPTO mark. | https://cinestillfilm.com/pages/resources |
| Harman Phoenix 200 / II / 125 | HARMAN Photo | None (`H26` for 125) | Sep 2024 / Jul 2025 / Aug 2026 | Y (200, 125) / N (II) | Wedge | N | N | N | C-41 unmasked color negative (`0.125 mm` CTA, limited AH → halation); unspecified `Density` (G D-min ~0.95 vs B/R ~0.50); `2856 K` (200/125) or `D55` (II) wedge spectrograms; recip `Ta = Tm^1.31`. | 200: https://www.harmanphoto.co.uk/amfile/file/download/file/1963/product/2143/ · II: https://www.harmanphoto.co.uk/amfile/file/download/file/1968/product/2208/ · 125: https://www.harmanphoto.co.uk/amfile/file/download/file/1973/product/2277/ |
| ORWO Wolfen NC500 & NC400 | InovisCoat | `Datenblatt-NC400_20240916` | Sep 2024 / undated | Y | N | N | N | N | Status M C-41 Char only (`−4..1`, `0..4.0`); `125 µm` grey CTA, no remjet. | https://filmotec.de/wp-content/uploads/2024/09/Datenblatt-NC400_20240916.pdf |

## Still slide / reversal films (E-6, verified Dec 2026, MOV-216)

> Every slide datasheet publishes **individual C, M, Y dye curves**: Kodak normalizes to 5000 K (E100) or 3200 K (Kodachrome) visual neutral D=1.0; Fujifilm peak-normalizes each dye to `1.0`.

| Stock | Maker | Document | Revision | Char | SS | Dye | MTF | Gran | Densitometry, key numbers & notes | URL |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Ektachrome E100 | Kodak Alaris | `E-4000` | Aug 2018 | Y | Y | Y (5000 K neutral) | Y | RMS 8 | Status A Char, `E.N.D.=1.0` SS (`erg/cm²`), RGB MTF; **note:** verbatim-copied 2005 E100G/GX `E-4024` vector plots (incl. E100GX `F009_0524AC`). Recip none `1/10k–10 s`, `120 s CC10R`. | https://business.kodakmoments.com/sites/default/files/files/products/e4000_ektachrome_100.pdf |
| Velvia 50 `[RVP50]` | FUJIFILM | `AF3-0221E2` / `163AR0128B` | Mar 2007 / May 2017 | Y | Y (rel.) | Y (peak-norm 1.0) | Y | RMS 9 | Status A (`FAD-30S`), D-max `G ~3.80, B ~3.70, R ~3.35`; SS `1.0>D-min`, `J/cm²`; `80/160 lpmm`; recip `4 s 5M +1/3` to `32 s 12.5M +1`. | https://asset.fujifilm.com/www/mm/files/2025-09/822bcabe30ae45e848d559d2d3532ae1/films_velvia-50_datasheet_01.pdf |
| Velvia 100 `[RVP100]` | FUJIFILM | `AF3-202E` / `163AR0096C` | Feb 2005 / May 2017 | Y | Y (rel.) | Y (peak-norm 1.0) | Y | RMS 8 | Status A, D-max `G ~3.83, B ~3.70, R ~3.40`; cleaner PSHC dyes; `80/160 lpmm`; recip starts `2 min 2.5M +1/3`. Discontinued in US Jul 2021 under EPA TSCA PIP(3:1); sold internationally. | https://asset.fujifilm.com/master/emea/files/2020-10/2f3c7f90a0b0c6e605e84f98b7d489c2/films_velvia-100_datasheet_01.pdf |
| Provia 100F `[RDPIII]` | FUJIFILM | `AF3-036E` / `163AR0129B` | Oct 2000 / May 2017 | Y | Y (rel.) | Y (peak-norm 1.0) | Y | RMS 8 | Status A, gentler D-max `B ~3.45, G ~3.35, R ~3.30`; `60/140 lpmm`; best slide recip (`1/4000–128 s` none; `4 min 2.5G +1/3`). | https://asset.fujifilm.com/master/emea/files/2020-10/2c27854d5609945fbe7e48afc61f815d/films_provia-100f_datasheet_01.pdf |

## Black-and-white films (verified Dec 2026, MOV-216)

> **Spectral comparability warning:** Only **Kodak** (all 5 stocks) and **ORWO FilmoTec** (`UN 54`, `N 74+`, `DN 21`, `DP 31`) publish quantitative equal-energy `log10(1/E)` spectral sensitivity. **Ilford/Harman** and **Fomapan** publish tungsten (`2850 K`/`2856 K`) wedge spectrograms (Fomapan Y-axis unlabeled) and cannot be used quantitatively without deconvolution. `www.ilfordphoto.com` is Cloudflare-gated (`HTTP 403`, not bypassed); authentic Ilford/Kentmere PDFs were verified via `ilfordphoto.com.cn` and `125px.com`.

| Stock | Maker | Document | Revision | Char | SS | MTF | Gran | Densitometry, key numbers & notes | URL |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Tri-X 400 (`400TX`) | Kodak Alaris | `F-4017` | Dec 2016 | Y (4 families + CI) | Y (equal-energy) | Y | RMS 17 | Diffuse Visual; `CI 0.56`; no lp/mm; **erratum:** p. 7 SS legend swaps solid (`D=0.3`) & dashed (`D=1.0`); recip table + 2 graphs `1/100k–100 s`. | https://business.kodakmoments.com/sites/default/files/files/products/f4017_trix_320400_0.pdf |
| T-Max 100 (`100TMX`) | Kodak Alaris | `F-4016` | Jun 2018 | Y (3 families + 4 CI) | Y (equal-energy) | Y | RMS 8 | Diffuse Visual; T-GRAIN, lower blue sens.; `63/200 lpmm`; MTF 50% @ ~118 c/mm; recip `1 s +1/3`, `10 s +1/2`, `100 s +1`. | https://business.kodakmoments.com/sites/default/files/files/products/f4016_tmax_100.pdf |
| T-Max 400 (`400TMY`) | Kodak Alaris | `F-4043` | Feb 2016 | Y (3 families + 5 CI) | Y (equal-energy) | Y | RMS 10 | Diffuse Visual; T-GRAIN; `50/200 lpmm`; MTF `~115%` peak; best B&W recip (`1/10k–1 s` none, `10 s +1/3`, `100 s +1.5`). | https://business.kodakmoments.com/sites/default/files/files/products/f4043_tmax_400.pdf |
| T-Max P3200 (`3200TMZ`) | Kodak Alaris | `F-4001` | **Apr 2019** *(do NOT use Mar 2018!)* | Y (3 families + 3 CI) | Y (equal-energy) | Y | RMS 18 | Diffuse Visual; true ISO `800–1000`; `40/125 lpmm`; no recip >1 s. **Erratum:** Mar 2018 `F4001.pdf` pasted T-Max 100's MTF & SS (fixed Apr 2019). | https://business.kodakmoments.com/sites/default/files/files/products/f4001_tmax_3200_0.pdf |
| Ilford HP5+, FP4+, Delta 100/400/3200, Pan F+, XP2 Super | HARMAN / ILFORD | None (`Aug 2017` Recip Bulletin) | Nov–Dec 2018 | Y (1 curve; 2 families on D3200) | Wedge (`2850/2856 K`) | N | N | Unspecified `Density`; **zero** RMS, MTF, lp/mm, or XP2 dye spectra. Official `Ta = Tm^p` (>1 s): FP4+/D100=`1.26`, HP5+/XP2=`1.31`, Pan F+/D3200=`1.33`, D400=`1.41`. Delta 3200 true ISO `1000`; Delta 400 states `Ḡ 0.62`. | Recip: https://ilfordphoto.com.cn/wp-content/uploads/2022/01/Reciprocity-Failure-Compensation.pdf · Sheets (arch): https://125px.com/docs/film/ilford/HP5-Plus_201811.pdf |
| Kentmere Pan 100 / 400 (/ 200) | HARMAN / Kentmere | None | Jan 2019 *(May 2025 Pan 200 gated)* | N | N | N | N | Distinct Mobberley emulsions (not FP4+/HP5+); `p = 1.26` (100, 200 [secondary]) / `1.30` (400). | https://125px.com/docs/film/kentmere/Pan-100_201901.pdf · https://125px.com/docs/film/kentmere/Pan-400_201901.pdf |
| Fomapan 100 / 200 / 400 | Foma Bohemia | `FOMA 05/22`, `04/23` | 2022–2023 | Y (Microphen) | Unlabeled wedge | N | RMS 13.5 / 14.0 / 17.5 | Unspecified `Density`, aperture & resolving-power TOC unstated (`110/110/90 lpmm`); 200 uses T-crystals; severe Schwarzschild (`100 s`: `16×/18×/8×`). | https://www.foma.cz/en/fomapan-100 · `/fomapan-200` · `/fomapan-400` |
| ORWO UN 54 / N 74+ / DN 21 / DP 31 | FilmoTec | `TI-UN54` etc. | 2010–2014 | Y (D-96) | Y (equal-energy) | `m30` scalar | RMS 12 / ≤16 / <9 | Reported sources of Lomography Potsdam / Berlin / Babylon / Fantôme Kino. | https://orwo.shop/wp-content/uploads/2026/11/doc-datasheet-un54.pdf |

## Discontinued widely-imitated still films (verified Dec 2026, MOV-216)

| Stock | Maker | Document | Revision | Curves & notes | URL |
| --- | --- | --- | --- | --- | --- |
| Superia X-TRA 400 `[CH]` | FUJIFILM | `AF3-0217E` (3-layer) / `AF3-151E` (4-layer) | Oct 2006 / Feb 2003 | Status M, RMS 4, `50/125 lpmm`, MTF, composite dye only; **4th cyan layer removed in 2006 rev**. Discontinued Apr 2024. | https://asset.fujifilm.com/master/emea/files/2020-10/9a958fdcc6bd1442a06f71e134b811f6/films_superia-xtra400_datasheet_01.pdf |
| Superia 200 `[CA]` / C200 | FUJIFILM | `AF3-008E` / `AF3-0249E` | Oct 1998 / May 2017 | Status M, RMS 4, MTF, composite dye; Superia 200 has 4th layer, C200 is 3-layer (distinct from Kodak-OEM FUJIFILM 200). | https://asset.fujifilm.com/master/emea/files/2020-10/98c3d5087c253f51c132a5d46059f131/films_c200_datasheet_01.pdf |
| Superia Reala / 800 / Natura 1600 | FUJIFILM | `AF3-967E` / `AF3-068E` / `013AR313B` | 2000–2006 | Status M, 4th cyan layer, MTF, composite dye; **Natura 1600 & Superia 1600 (`AF3-145E`) have pixel-identical curves** (RMS 7). | Natura: https://asset.fujifilm.com/www/jp/files/2024-04/96b634a89ec6a5abda6b70437f4d75a4/datasheet_natura1600_01.pdf |
| Pro 400H / Pro 160NS & 160S | FUJIFILM | `AF3-176E` / `AF3-0232E` & `AF3-174E` | 2005–2013 | Status M, 4th cyan layer, RMS 4 (400H) / 3 (160NS/S), MTF, composite dye; **Pro 160NS & 160S have pixel-identical curves**. | Pro 400H: https://asset.fujifilm.com/master/emea/files/2020-10/a6cb96275e4957ddc7b3ca932b7755e5/films_pro-400h_datasheet_01.pdf |
| Portra 160NC/VC, 400NC/VC | Eastman Kodak | `E-4040` (Gen 2) / `E-190` (Gen 1) | Feb 2009 / Oct 2006 | Status M, SS `0.2>D-min`, MTF, composite dye, PGI (`32–42` @ 4×6 Gen 2). Legacy `kodak.com` 404; archived intact on `125px.com`. | https://125px.com/docs/film/kodak/e4040-Portra-2009.pdf |
| Kodachrome 25 / 64 / 200 (K-14) | Eastman Kodak | `E-55` (Pro) / `E-88` (Consumer) | Jun 2009 (also 1996–2005) | Status A Char (**reversed D-max `R>G>B`**), `E.N.D.=1.0` SS, individual Y/M/C dyes **normalized to 3200 K** (`C ~1.28, Y ~0.76`), MTF, RMS `9/10/16` (`E-2500` does not exist). | https://125px.com/docs/film/kodak/e55-2009_06.pdf |

## RA-4 color photo papers (still print stage, verified Dec 2026, MOV-216)

> **Critical warning on modern Fujifilm RC PIBs:** All 2018–2026 Fujifilm Crystal Archive RC bulletins omit characteristic curves and reuse a redrawn colored Spectral Sensitivity chart whose Y-axis is **mislabeled `0, 0.5, 1`** instead of the true ~3-decade logarithmic scale (`1.0` bar = 2 boxes) verified on legacy `AF3-198E`, `AF3-212E`, and `AF3-0172E7` FujiFlex.

| Paper | Maker | Document | Revision | Char | SS | Dye | Density type & key numbers | URL |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| ENDURA Premier Paper | Kodak Alaris / Eastman Kodak | `E-4070` | Dec 2017 (also Oct 2011) | Y | Y | Y (peak-norm 1.0) | **Status A reflection** (`−3..0` log lux-s, `0..3.0`); D-min ~`0.08`, D-max `R ~2.75, G ~2.52, B ~2.45`; SS `250–750 nm` (`~475/550/695 nm`); newer red-shifted Cyan dye (`~650 nm`); enlarger starting pack `40M + 50Y`. (Supply disrupted after Apr 2023 Sino Promise exit.) | https://business.kodakmoments.com/sites/default/files/files/products/e4070.pdf |
| ENDURA Premier Metallic / Legacy Endura / Edge / Royal | Kodak Alaris / Eastman Kodak | `E-4071`, `E-4021`, `E-4042`, `E-4020`, `E-4044`, `E-4028`, `E-4038`, `E-7020`, `E-7021` | 2008–2018 | Y | Y | Y (peak-norm 1.0) | All Status A reflection (`E-4038` transmission); **erratum:** `E-4071` swaps SS & Dye chart titles; pre-Premier Endura uses ~635 nm Cyan dye. | Edge: https://business.kodakmoments.com/sites/default/files/files/products/e7020.pdf · Legacy arch: https://125px.com/docs/paper/kodak/e4021-200909.pdf |
| Crystal Archive Digital Type DPII (legacy B&W PIB) | FUJIFILM | **`AF3-212E`** *(use this, not modern `E5`!)* | ~2000s (FFME) | Y | Y (true log) | Y (peak-norm 1.0) | **Status A reflection**; **only** standard RC Fujifilm paper PDF with a D–log H curve (D-min ~`0.08`, D-max `R ~2.68, G ~2.55, B ~2.48`), true ~3-decade log SS (`~480/550/705 nm`), and peak-norm dyes (`445/545/640 nm`). | http://www.fotolux.ru/images/fujifilm/supplies/Fuji_CA_DPII.pdf |
| Crystal Archive Paper (legacy `AF3-198E`) & Modern CA / Supreme / Maxima / Pearl / CN / PDN | FUJIFILM | `AF3-198E` (legacy) / `AF3-0198E6`, `AF3-0252E7` (Maxima), `AF3-0250U2` (Type CA) | ~2000s / 2018–2025 | N | Legacy: true log; Modern: **mis-scaled!** | Y (peak-norm 1.0) | Active global RA-4 line; modern PIBs give Status A target D-max tables (`1.90` CA to **`2.55/2.55/2.45`** Maxima; `-0.10 D` in third-party chemistry). | Legacy: https://www.macodirect.de/media/pdf/a7/bd/17/FCA08F_datenblatt_de.pdf · Maxima: https://www.originalphotopaper.com/wp-content/uploads/2025/10/PIB-Maxima.pdf |
| FujiFlex Crystal Archive (PET display) | FUJIFILM | `AF3-0172E7` | Dec 2025 | Y | Y (true log) | Y (norm. to `2.0`) | Status A reflection (`0..4.5`, D-max `R ~4.2, G ~3.95, B ~3.78`); only current 2025 Fuji PIB retaining Char + true log SS. | https://www.originalphotopaper.com/wp-content/uploads/2025/12/PIB-FujiFlex-1.pdf |

## Verified manufacturer chart errata (for digitizing, MOV-218)

1. **`H-1-5203` (VISION3 50D):** Spectral Sensitivity Y-labels `3.0..0.0` are displaced ~0.4 units too low; anchor to the 5 horizontal gridlines (`4.0..0.0`).
2. **`H-1-5213` (VISION3 200T):** `Magenta` dye label is misplaced at `(410 nm, 0.0)`.
3. **`H-1-5219` (VISION3 500T):** MTF `TI2647B` labels `R, G, B` top-to-bottom (inverted vs. 5203/07/13); Char chart prints `Densitometry: ECN-2` instead of Status M.
4. **`H-1-2383` & `H-1-5294`:** Page footnote falsely states `"Cyan, Magenta, and Yellow Dye Curves are peak-normalized"` when the plots are xenon-arc / 5000 K visual-neutral normalized.
5. **`E-4040` (Portra 800, Jan 2025) & `E-4051` (Portra 160):** Portra 800 EI 800 Char X-axis swaps `−2.0` and `−3.0`; Portra 160 SS prints `20` for `2.0`.
6. **`F-4017` (Tri-X 400, p. 7) & `F-4001` (T-Max P3200, Mar 2018):** Tri-X SS legend swaps solid (`D=0.3`) and dashed (`D=1.0`); Mar 2018 `F-4001` pasted T-Max 100's MTF & SS (use Apr 2019 `f4001_tmax_3200_0.pdf`).
7. **`E-4071` (Endura Premier Metallic) & `E-4000` (Ektachrome E100):** `E-4071` swaps SS & Dye chart titles; `E-4000` (2018) copied 2005 E100GX's `F009_0524AC` curve.
8. **Fujifilm 2018–2026 Crystal Archive RC PIBs:** Colored SS redraw mislabels Y-axis `0, 0.5, 1` instead of the true ~3-decade log scale (`AF3-198E` / `AF3-212E`). Also `KB-505E` / `KB-0707E` 3513DI shifts G left `1.0 log H` and B left `2.0 log H` from R.

## Standards used with these curves

| Document | Revision | What it gives | Access | URL |
| --- | --- | --- | --- | --- |
| SMPTE RP 180 | 1999 (archived 2006) | Printing-density responsivities, 10 nm table (peaks B 430, G 530, R 670 nm) | Free PDF | https://pub.smpte.org/pub/rp180/rp0180-1999_stable2006.pdf |
| SMPTE ST 2065-2 (APD) | 2020 | Academy Printing Density responsivities, 2 nm CSV (`st2065-2a-2020.csv`), influx spectrum CSV | Free zip | https://pub.smpte.org/latest/st2065-2/ |
| SMPTE ST 2065-3 (ADX) | 2020 | ADX10/ADX16 encoding of APD | Free zip | https://pub.smpte.org/latest/st2065-3/ |
| SMPTE ST 196 | 2003 | Theater screen luminance 55 cd/m², 5400 K xenon, stray light < 0.16% / 0.25% | Free zip | https://pub.smpte.org/latest/st196/ |
| ISO 5-3 | 2009 | Status A, Status M (and other) spectral products | **Paywalled**; only the public preview was read | https://standards.iteh.ai/catalog/standards/iso/6cdfb60e-5093-43ae-b7a4-7102bd9170bd/iso-5-3-2009 |

## Licenses and trademarks

- **Eastman Kodak** (`kodak.com/en/company/page/site-terms/`, rev. Dec 12, 2025) and **Kodak Alaris** (`corporate.kodakalaris.com/Legal/Website-Terms-and-Conditions`): restrict site content to *"non-commercial, personal purposes"* and prohibit copying, modifying, distributing, or republishing Content (Eastman Kodak's narrow research/journalistic exception covers articles/textbooks, not software redistribution). **Do not commit the PDFs or traced CSVs.** Product names stay out of the app (MOV-92, MOV-94).
- **Fujifilm** (`holdings.fujifilm.com/en/terms`, `fujifilm.com/us/en/terms`, `fujifilm.com/uk/en/terms`): *"private, non-commercial use"* only; explicitly states *"Extracting and downloading specific images, etc., from the Website for use is an infringement"* and bars modifying or creating derivative works. Same rules as Kodak.
- **Harman Technology / Ilford / Kentmere / Harman Photo** (`harmanphoto.co.uk/terms-of-use/` ¶9–10): personal use only; bars storing/reproducing extracts *"in any other form of electronic medium"* and explicitly invokes UK/EU **database right**.
- **Foma Bohemia** (`foma.cz`): no website ToS or PDF copyright line; default Czech Copyright Act (121/2000) and EU Database Directive 96/9/EC apply automatically.
- **CineStill** (`cinestillfilm.com/pages/intellectual-property-policy`, `/policies/terms-of-service`): personal non-commercial use only; explicitly bans scraping/crawling and actively asserts USPTO registered marks **`CINESTILL®`** and **`800T®`** (`800TUNGSTEN™`).
- **SMPTE / AMPAS / ISO:** `pub.smpte.org` offers free downloads for RP 180, ST 2065-2/3, and ST 196, but redistribution of SMPTE CSVs requires a license check (MOV-94). Academy `S-2008-002.pdf` prohibits redistributing the PDF itself while granting an explicit AMPAS IP non-enforcement covenant for compliance; ACES `CSC.Academy.ADX*_to_ACES.ctl` is Apache-2.0. ISO 5-3:2009 is paywalled, and `colour-science/colour` does not ship ISO 5-3 Status M/A/T tables (issue `#261` open).

## Archive

The PDFs are kept **outside git** (license above) in `~/Documents/Emulsion Research/Film science 2026-11-07/` on the owner's machine. This is a local archive, not a redistribution license. SHA-256 lets anyone confirm they hold the same file:

| File | SHA-256 |
| --- | --- |
| KODAK-VISION3-50D-5203-7203-technical-information.pdf (Mar 2026) | `b4613661abed641671329eff3bd7d5686b268eb26b954ef1c27ea68f363caca6` |
| VISION3_50D_5203_TI-2657_Technical-Data_EN.pdf (Mar 2022) | `17abe14a5ec417a44ff76e5dc64f5d1391080116cc062d1ea74080e654320d73` |
| KODAK-VISION3-200T-5213-7213-technical-information.pdf (Mar 2026) | `6208b3938416434bb74fc628d102b59cd60cb1704510202496b46197796ec624` |
| KODAK-VISION3-250D-5207-7207-technical-information.pdf (Mar 2026) | `70adb298a7aabb285d986b720e07c87c27eb2361f0925aea2b15903c08282e16` |
| VISION3-250D-Technical-Data-EN.pdf (Mar 2022) | `69094a9cecdfe2fae752a96c1f471bddf1cb514c83513757b6587a3de6432799` |
| KODAK-VISION3-5219-7219-technical-information.pdf (Mar 2026) | `6d037d8090373ee50d10bedfff3df14777a575dd107c50edcafc7ec5862d0972` |
| VISION3-500T-Color-Negative-Film-7219-TECHNICAL-DATA.pdf (Jul 2015) | `06eca2287fbaf57a1aeacbb8151bbd48e23aefb30af2114b412e9c1c63f4d1db` |
| KODAK-VISION-Color-Print-Film-2383-3383-technical-information.pdf (Aug 2026) | `a72fa4482ebd891a9ac4a823cafe740e3587c56470f27e4dfd4391f5c3e5a207` |
| KODAK-VISION-Color-Print-Film-2383-3383-data-sheet.pdf (Mar 2022) | `181eecf54c11da2dab995ffc230a549d675883bd30cced41e7d823302c2c4db2` |
| VISPREM.PDF (2393, Sept 1998) | `e1dbdfa64e80a1fde9e638a9e1ac1da394a5febafa6b39b2ed8b8a2aa087c82f` |
| LAD-for-KODAK-VISION-Color-Print-Film-H-61b.pdf | `56eab4bb2e7fef2e52d6be113e83fc0c222d429a81b7a86d95e51eac51d4b229` |
| EKTACHROME-100D-sell-sheet-EN.pdf (May 2024) | `5349fc785d62339431afee3ae5bd5e1f83aeee360293a9c47fadeefd15ee7499` |
| DOUBLEX-Technical-Data-EN.pdf (Mar 2022) | `5ac74c3084d36170b0eaaa85606df3c7a866406155fbc0c43dd5b3c7b2e0e839` |
| 076_fujifilm_motion_picture_film_manual.pdf (KB-0707E) | `76c44cb30ce447eff57bc88743f10bcfdd62cfa55825323b82d1926c6fe3f44a` |
| ETERNA250_product_info.pdf (2005) | `d280d3c5669acaf26c87e90a83308f93fe1b3a6bc11d2eb8883fdbe556808136` |
| rp0180-1999_stable2006.pdf | `2cfe24720854a840f3c67640a156938bd407ec99af56311a72ccf577d54721d2` |
| st2065-2-2020.pdf | `63b6d267db5083f6153d6f604a472fbfd53486a970595526f3d17ba7efbe7897` |
| st2065-3-2020.pdf | `fb6949a21d729494ad71fc848f9df667c56c29ead0e1357e38ed224f1856d764` |
| st0196-2003.pdf | `f7f2f3c8f216b5c9c34355a0ad7f19e325470051ba41cf7481dd395bf505b1e5` |

## Digitized curves (MOV-16, MOV-17)

The characteristic, spectral-sensitivity and spectral-dye-density charts of **250D (H-1-5207, Mar 2026), 500T (H-1-5219, Mar 2026) and 2383 (H-1-2383, Aug 2026)** are digitized as CSVs on a 0.05 log E / 5 nm grid. **The CSVs are not in the repository** (`docs/DECISIONS.md`, 12 Nov 2026); they are local reference data. What is committed is one `manifest.json` per stock in `Packages/EmulsionCore/Sources/EmulsionFit/Resources/StockData/<stock>/`: source document, revision, figure, PDF SHA-256, axis calibration, method, reading error, notes and the SHA-256 of each CSV. Anyone with the public PDF can re-trace the CSVs with `Tools/stock-digitizing/digitize.py` and check them against those digests. **Reference-data convention:** the traced curves live outside the repository, in the folder named by `EMULSION_REFERENCE_DATA`, else `~/Documents/Emulsion Research/datasheet-tracings` (`<stock>/<chart>.csv`, as `digitize.py --out` writes them; the cross-check tracing in `crosscheck/tracing-b/`). `swift test`, `emulsion-fit` (`--data <dir>` overrides) and the comparison tools read it from there; tests that need it skip where the folder is missing, as on CI, and fail where it exists but a CSV doesn't match its manifest. Never commit it. `README.md` in the StockData folder describes the method and what a user must know. The data belongs to the offline `EmulsionFit` target and is never bundled into the apps.

- **Fitted parameters:** `negative-fit.stock.json` next to each camera negative's manifest holds the engine's negative-curve parameters fitted to the traced characteristic curves, with provenance and residual statistics (no samples). Reproduce them with `swift run emulsion-fit negative --stock <id> --out <dir> --fit-date 2026-11-12` (needs the standards tables) and copy `<id>.stock.json`; a test checks the result matches within 1e-9. The bundled default stock is the 250D fit (MOV-25); the 500T fit is not loaded by the engine or apps. See `docs/ENGINE.md`, "Fitting stocks".
- **Method:** `Tools/stock-digitizing/digitize.py` traces the line centres on the charts' embedded images (re-extracted from the PDFs with `pdfimages`; nothing is edited by hand outside `charts.json`).
- **Reading error (1σ per point, from line width and axis fit):** characteristic curves 0.009 D (250D, 500T) and 0.018 D (2383; 0.075 D on its steepest part); dye density 0.004–0.005 D; spectral sensitivity 0.013–0.015 in log sensitivity on gentle parts and 0.1–0.4 on steep flanks. This is how well the drawn line was read, not how well the chart represents the film.
- **Cross-check:** an independent second tracing from 600-dpi page renders (also kept local; its notes are in `Tools/stock-digitizing/crosscheck/tracing-b/report-b.md`). Measured on the local tracings: at the points traced directly, the characteristic curves agree within 0.003 D / 0.008 log E (250D, 500T) and 0.019 D / 0.013 log E (2383), inside the MOV-16 limits of 0.03 D / 0.02 log E. Where 2383's curves merge into one drawn line (toes, shoulder plateau) the two tracings differ by up to 0.031 D; those spans are flagged `sharedSpans` in the manifest. Full table: `Tools/stock-digitizing/crosscheck/agreement.md`.
- **Known limits of the sources:** the 500T log-exposure axis is unevenly drawn (about 0.06 log E systematic, about 4% slope ambiguity against its stop axis) and its densitometry is mislabeled "ECN-2"; two unlabelled short-wavelength strokes on the 2383 spectral-sensitivity chart are not digitized because their layer cannot be identified; hidden peaks and crossings are interpolated and listed per curve.
- **License position:** the numbers are our own readings of published charts. Until the counsel review (MOV-94) clears, only the manifests are published (see `NOTICE`); the CSVs, PDFs and chart images are not in the repo.

## What to digitize first (recommendation)
1. **250D (H-1-5207)**: characteristic (Status M), spectral sensitivity, dye density *including* Midscale Neutral and Minimum Density (needed to rebuild the mask, MOV-88).
2. **2383 (H-1-2383, Aug 2026)**: characteristic (Status A) and the redrawn dye chart.
3. **500T (H-1-5219)**: same set as 250D; confirm its densitometry (both sheets mislabel it "ECN-2").
4. **ETERNA-CP 3513DI**: characteristic only, after undoing the 1.0 log H shift, as a second print look.
