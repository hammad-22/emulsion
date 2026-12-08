# Film theory for the Emulsion engine

**What this is.** The physics and measurement conventions that the E2 "film realism" work implements, with equations and primary sources, and a map of what the engine does today against each of them. It answers MOV-18 (literature notes: DIR/interimage, Status M vs A vs printing density, projection flare) and MOV-19 (primary-literature review of couplers and masking).

**Date:** 7 November 2026 · **Engine reviewed:** `main` at `0ea0473` (film-model constants unchanged since `c9fd154`) (`FilmModel.swift`, `Emulsion.ci.metal`, `Renderer.swift`, `FilmLook.swift`) · **Data inventory:** `docs/STOCK-DATA.md` (MOV-15).

**Rules followed.**
- Primary sources only: Kodak and Fujifilm publications, ISO/SMPTE documents, patents, and the standard textbooks. No spektrafilm/agx-emulsion code, profiles or documentation was opened (GPL / CC BY-SA, see MOV-19).
- Every claim carries a source tag. **[Verified]** means the source was opened in this session and the statement checked against it. **[Book]** means a standard textbook or journal paper that was *not* opened in this session: the content is textbook-level, but chapter/page numbers are not checked. **[Derived]** means our own derivation from the cited equations; the steps are shown. **[Unverified]** means we could not check it and it must not be relied on until someone does.
- Engine behavior is labeled **Modeled** (a physical mechanism with a physical parameter), **Approximated** (the right mechanism, simplified or with fitted rather than measured parameters) or **Artistic** (a look choice with no physical claim).

Plain-language glossary for terms used below:
- **Density** $D$: how much light a film area blocks, on a log scale. $D = -\log_{10} T$, where $T$ is transmittance (fraction of light passing). $D = 1$ passes 10%, $D = 2$ passes 1%.
- **Log exposure** $\log_{10} H$: published characteristic curves use photometric exposure (illuminance × time, lux·s). A spectral model instead computes weighted layer exposures, which need calibration to that published scale; film responds roughly to their logarithms.
- **Gamma** $\gamma$: the slope $dD/d\log_{10}H$ of the characteristic curve.
- **Spectral product / responsivity**: the wavelength-by-wavelength product of a light source, filters and a detector; it defines what a "density" measures.

---

## 1. Sensitometry: H&D curves

### 1.1 The characteristic curve
A film's response is described by its characteristic (H&D, after Hurter and Driffield) curve: density against log exposure, per color record.

$$
D_i = F_i(\log_{10} H_i), \qquad H_i = \int E(\lambda)\, t\, s_i(\lambda)\, d\lambda \quad (i = R, G, B)
$$

- $E(\lambda)$ is spectral irradiance at the film, $t$ the exposure time, $s_i(\lambda)$ the spectral sensitivity of layer $i$. The integral gives an effective layer exposure: sensitivity normalization and a per-layer exposure offset must calibrate it to the lux·s scale of the published $F_i$ curves under their stated illuminant. It is not automatically a photometric lux·s integral. **[Derived: model calibration requirement]**
- Kodak plots $F_i$ against "LOG EXPOSURE (lux-seconds)" (2383; the 500T chart's top axis) or against log exposure plus a "Camera Stops" axis (250D). **[Verified: H-1-2383, H-1-5207, H-1-5219 chart axes]** Digitize against the log axis. On the 250D chart the camera-stop tick marks agree with it (0.300 log E per stop, stop 0 at −1.30 log lux·s); only the printed stop labels are unevenly placed, which is what the earlier "about 6%" figure (review E10) measured. On the 500T chart the log-axis ticks are unevenly drawn (up to about 0.06 log E off a straight line) and the stop ticks imply 0.3125 log E per stop, about 4% more than $\log_{10} 2$; the chart does not say which axis is right. **[Verified: tick positions measured on the chart images, MOV-16; `StockData/*/manifest.json`]**
- Reciprocity: within a stated range of exposure times the curve depends only on $H$, not on how it splits between intensity and time. VISION3 250D needs no correction "from 1/1000 of a second to 1 second"; 2383 shows "little or no change in tone scale" from 1/10 s to about 1/3000 s. **[Verified: H-1-5207 Mar 2022 p.2; H-1-2383 Mar 2022 p.3]**
- Hurter & Driffield, *J. Soc. Chem. Ind.* 9 (1890). **[Book]**

**Gamma** is the slope of the straight-line portion, $\gamma_i = dD_i/d\log_{10}H_i$. Camera negatives have low gamma (wide latitude); print films have high gamma. Digitized values used in this project (300 dpi chart reads, approximate; method in `docs/REVIEW-2026-10-28.md` §3 E9–E10):

| Curve | Densitometry | Straight-line / midscale slope | Source |
| --- | --- | --- | --- |
| VISION3 250D (R, G, B) | Status M | 0.47–0.48, 0.55–0.56, 0.54–0.55 | review E10 **[Verified by the review, not re-measured here]** |
| VISION 2383 (B, G, R), D 0.5→3.5 | Status A | 3.46, 3.25, 3.69 (peak 4.0–4.7), Dmax 4.10 | review E9 **[Verified by the review, not re-measured here]** |

An independent check on the print slope near the aim point: Kodak's LAD sheet says that near aim, "changing one printer light of TRIM (0.025 Log Exposure Unit) will result in approximately 0.07 density change on the print". **[Verified: H-61b]** That implies a local print gamma near mid-gray of

$$
\gamma_{\text{print, LAD}} \approx 0.07 / 0.025 = 2.8. \quad \textbf{[Derived]}
$$

### 1.2 Densities add (spectrally)
The three dye layers sit in series, so their spectral densities add (Beer–Lambert, transmittances multiply):

$$
D(\lambda) = D_{\text{base+fog}}(\lambda) + \sum_k c_k\, \varepsilon_k(\lambda)
$$

$c_k$ is the amount of dye $k$ and $\varepsilon_k(\lambda)$ its unit spectral density. **[Book: Hunt, *The Reproduction of Colour*, 6th ed., Wiley 2004, chapters on subtractive colour and densitometry]**

**Important consequence:** this additivity holds *per wavelength*. Integral densities (Status A, Status M, printing density, §2) are logs of *integrals* over a band, so they are only approximately additive. Any model that does its bookkeeping in three integral densities (as the engine does now) carries this approximation. **[Derived]**

### 1.3 What the datasheet curves actually are
Getting the frame right matters more than digitizing precisely:

- **Negative characteristic curves are Status M.** 250D: "Exposure: 5500 K Daylight, 1/50 sec; Process: ECN-2; Densitometry: Status M". **[Verified: H-1-5207 chart label, 2022 and Mar 2026 sheets carry the same chart image]** The 500T characteristic chart is labeled "Densitometry: ECN-2" in both the Jul 2015 and Mar 2026 sheets (a mislabel); only its MTF and spectral-sensitivity charts say Status M. **[Verified: H-1-5219t 2015 p.4; H-1-5219 Mar 2026 p.3]** Status M for the 500T curves is an inference. **[Unverified]**
- **Print characteristic curves are Status A**, exposed through a tungsten source with "KODAK Heat Absorbing Glass, No. 2043 (plus Series 1700 Filter)", 1/500 s. **[Verified: H-1-2383 chart label]**
- **Spectral sensitivity curves are defined at a density criterion**: "Sensitivity = reciprocal of exposure (erg/cm²) required to produce specified density"; 250D uses "Density: 0.2>D-min" (Status M), 2383 uses "D = 1.0". **[Verified: chart labels]** Using them as linear weights $s_i(\lambda)$ assumes the curve shape does not change with density. That is a standard approximation, not something the sheets state. **[Derived]**
- **Negative spectral dye curves are "D-mins subtracted" and peak-normalized**, and the chart also plots "Midscale Neutral" and "Minimum Density" spectra. **[Verified: H-1-5207 p.4 chart]** The minimum-density curve contains base, fog and the unused masking couplers (§3.3), so it is the starting point for reconstructing the orange mask. Only the three dye curves are D-min-subtracted: the digitized Midscale Neutral matches a scaled sum of the dyes within 0.035 D (250D) and 0.017 D (500T) once Minimum Density is subtracted from it, and misses by 0.18–0.20 D otherwise. The magenta curve is slightly negative near 445 nm, as expected where a yellow-colored coupler is consumed (§3.3). **[Verified on the digitized curves (local reference data, not in the repo; `docs/STOCK-DATA.md`): `DyeSumCheck` in `EmulsionFit`, MOV-17; tracing error in `StockData/README.md`]**
- **The minimum-density spectrum reproduces the characteristic chart's toe in Status M.** Integrated through ISO 5-3:1995 Status M, the digitized Minimum Density spectrum gives R/G/B 0.210/0.548/0.848 for 250D against the chart's lowest traced densities 0.175/0.577/0.844 (differences +0.035/−0.028/+0.004 D), and 0.164/0.553/0.832 against 0.189/0.584/0.841 for 500T. At 10 nm within 400–700 nm the midscale neutral − Dmin is matched by dye amounts C/M/Y 0.574/0.627/0.656 (250D, max residual 0.027 D at 570 nm) and 0.741/0.700/0.778 (500T, 0.016 D at 510 nm; 500T's minimum density is traced only from 425 nm). **[Computed from digitized datasheet spectra: `emulsion-fit dyes`, MOV-88; not a measurement of film]** This supports reading the 500T characteristic chart as Status M too, without proving it. **[Derived]**
- **Print spectral dye curves** are "Normalized dyes to form a visual neutral density of 1.0 for a xenon-arc viewing illuminant". The page text calls them peak-normalized, but the Aug 2026 chart plots peaks of about 0.81 (yellow), 0.88 (magenta) and 1.09 (cyan). **[Verified: H-1-2383 p.5 chart; digitized, MOV-17]** Over 400–700 nm the Visual Neutral sits a roughly constant 0.075 D above the plain sum of the three curves and rises steeply below 400 nm; the chart does not say what that extra density is. **[Verified on the digitized curves; cause Unverified]**

---

## 2. Measuring density: Status M, Status A and printing density

All of these are the same formula with a different spectral weighting $\Pi_c(\lambda)$:

$$
D_c = -\log_{10} \frac{\int \Pi_c(\lambda)\, T(\lambda)\, d\lambda}{\int \Pi_c(\lambda)\, d\lambda}
$$

$\Pi_c$ is the **spectral product** (source × optics × filter × detector) for channel $c$. **[Verified: ST 2065-2:2020 Eq. 1 and definitions 3.4, 3.7; ISO 5-3:2009 Introduction 0.2–0.3]**

### 2.1 Status A and Status M (ISO 5-3)
- ISO 5-3:2009 defines both as tabulated spectral products: "ISO 5 standard status A density" (clause 6.3) and "status M density" (clause 6.4), plus a clause 6.2 "ISO 5 standard printing density". Transmittance densities use CIE illuminant A (≈2856 K) modified by a heat-absorbing filter. **[Verified: ISO 5-3:2009 public preview, contents and §0.4]** The 2009 tables are paywalled; its Annex A was **not** read. **[Unverified: any change between the 1995 and 2009 tables]**
- The **Status M** table was read from the 1995 edition: ISO 5-3:1995 Table 4 ("Status M — log10 spectral products", normalized to 5.000 at the peak, 10 nm, with log slopes for extrapolation beyond each channel's span), via the public copy of ANSI/ISO 5-3-1995, ANSI/NAPM IT2.18-1996 p. 8: https://law.resource.org/pub/us/cfr/ibr/001/aimm.it2.18.1996.pdf. Peaks: **B 450 nm, G 540 nm, R 640 nm**. **[Verified: IT2.18-1996 p. 8; transcribed locally, provenance and SHA-256 in `EmulsionFit/Resources/standards-manifest.json`]** Status A tables were not read. **[Unverified]**
- Purpose: Status A is for materials viewed directly (prints, transparencies); Status M is for materials meant to be printed (negatives). **[Book: Hunt; consistent with Kodak's use of Status M for 5207 and Status A for 2383]**
- ISO 5-3 itself explains why there are several: for viewing, the response should simulate illuminant × eye; for printing, "the spectral power distribution of the source to be used in the printing operation and the spectral sensitivity of the print material need to be simulated". **[Verified: ISO 5-3:2009 §0.2]**

### 2.2 Printing density (SMPTE RP 180)
Status M only approximates how a negative prints. RP 180 says so directly: "status M densities can only approximate printing densities for most materials", and defines printing density as "the density of the negative as 'seen' by the printer and print material". **[Verified: RP 180-1999 Introduction]**

- **Responsivities.** Table 1 tabulates R, G, B responses at 10 nm, normalized to 1 at their peaks: **B peaks at 430 nm, G at 530 nm, R at 670 nm.** **[Verified: RP 180-1999 Table 1]**
- **Equations.** RP 180 §3 defines $E_c = \int c_\lambda\, TF_\lambda\, d\lambda \,/\, \int c_\lambda\, TS_\lambda\, d\lambda$ ($TF$ film transmittance, $TS$ reference transmittance, e.g. Dmin or clear) and then prints $PD_c = \text{LOG}_{10}(E_c)$. **[Verified: RP 180-1999 p.3]** As printed this has the wrong sign (it gives negative densities for a film darker than the reference); the density convention, and ST 2065-2 Eq. 1, use $PD_c = -\log_{10} E_c$. Treat the RP 180 sign as a typo. **[Derived; ST 2065-2 Verified]**
- **Status M → printing density.** RP 180 suggests computed printing densities "can be used to derive a transformation matrix to transform status M density measurements to printing density". **[Verified: RP 180-1999 §3]** That is exactly what we need for datasheet curves: a 3×3 matrix (per stock, fitted from its dye spectra) from Status M to printing density.
- RP 180-1999 is marked "ARCHIVED DECEMBER 12, 2006" on the public copy. **[Verified]** Its modern successor for interchange is APD (§2.3).

### 2.3 Academy Printing Density and ADX (SMPTE ST 2065-2 / 2065-3)
- **APD** (ST 2065-2:2020) defines printing density with responsivities $\Pi_{\text{APD}}$ "based on the spectral sensitivities of contemporary motion picture print films such as those of the Kodak Vision family, of the Fujifilm Eterna family, and of Fujifilm F-CP", a Bell & Howell Model C printer lamp house with dichroic filters, and a Wratten 2B filter. Responsivities are tabulated at 2 nm in the accompanying `st2065-2a-2020.csv`. Measurement geometry is ISO 5-2 diffuse transmission. **[Verified: ST 2065-2:2020 Introduction, §4.1]**

$$
\text{APD}_c = -\log_{10}\left(\frac{1}{\Pi_{\text{sum},c}} \sum_\lambda \Pi_{\lambda,c}\, T_\lambda\right) \qquad \textbf{[Verified: ST 2065-2 Eq. 1]}
$$

- **ADX** (ST 2065-3:2020) stores Dmin-subtracted APD as integers:

$$
\begin{aligned}
\text{ADX16}_c &= \max\!\big(0, \min(65535, \operatorname{round}(k_c (\text{APD}_c - \text{APD}_{c,\text{Dmin}}) \cdot 8000 + 1520))\big)\\
\text{ADX10}_c &= \max\!\big(0, \min(1023, \operatorname{round}(k_c (\text{APD}_c - \text{APD}_{c,\text{Dmin}}) \cdot 500 + 95))\big)
\end{aligned}
\qquad k_R = 1.00,\ k_G = 0.92,\ k_B = 0.95
$$

**[Verified: ST 2065-3:2020 Eqs. 1–2]** The per-channel $k_c$ scale green and blue down relative to red. **[Derived; the standard does not explain the choice of factors]** The offset (1520 / 95) gives footroom for densities below the assumed Dmin. **[Verified: §4.3.2 NOTE]**

ST 2065-2 NOTE 3 says Status M → APD conversion is product-specific and may use a 3×3 matrix plus offset, a polynomial or a 3D LUT. A matrix must therefore be validated rather than assumed exact. **[Verified: ST 2065-2 NOTE 3, p.7]**

**Why it matters for Emulsion:** printing density is the natural internal variable between our negative and print stages (§4), and ADX is how scanned negatives arrive in a colorist's world. An ADX input (scan → our print stage) and an APD-referred negative stage would make the engine interoperable with ACES film workflows (see gap G-12).

### 2.4 Visual density and the print aim
- **Kodak LAD** (Laboratory Aim Density): the LAD patch "is printed to a neutral gray of 1.0 visual density". On 2383/3383 and 2393/3393, "the Status A density aim is 1.09 red, 1.06 green, and 1.03 blue". **[Verified: H-61b; the same aim as a table in H-1-2393 (1998); H-1-5207 states only the 1.0 visual density]**
- **Fujifilm** aims a normally exposed 18% gray card to Status A R 1.10, G 1.05, B 1.05 on ETERNA-CP 3513DI (and on F-CP), "based on the assumption that the film will be projected with a xenon lamp projector". **[Verified: Fujifilm Motion Picture Film Manual KB-0707E, pp. 47, 51]**
- Taking the LAD aim of 1.0 as total visual density, mid-gray transmits $10^{-1.0} = 0.10$ of open-gate luminance. Relative to a clear print with visual Dmin about 0.05 (review E9), it transmits $10^{-(1.0-0.05)} \approx 0.11$. Open gate means no film; it is a different reference from clear print. **[Derived; Dmin is an approximate chart read]**

---

## 3. The color negative

### 3.1 Structure and spectral sensitivities
- A color negative has three emulsion records: blue-sensitive forming yellow dye, green-sensitive forming magenta, red-sensitive forming cyan. In camera negatives the blue record is conventionally on top (nearest the lens) with a yellow filter layer below it, and the red record nearest the base. **[Book: Hunt; James (ed.), *The Theory of the Photographic Process*, 4th ed., 1977]** Kodak's VISION3 sheets do **not** show a layer diagram, and Kodak's "Dye Layering Technology" may imply more than three sub-layers. **[Derived/Unverified: the sheets only say DLT reduces shadow grain]** **[Unverified: the exact VISION3 layer order]**
- Print film is ordered differently: on 2383 "The bottom layer is sensitive to blue light and produces the yellow dye image… The next layer is sensitized to red light and yields the cyan dye image… The top image-forming layer is sensitized to green light and produces magenta dye." **[Verified: H-1-2383 Film Structure]**
- Layer exposure is $H_i = \int E(\lambda)\, t\, s_i(\lambda)\, d\lambda$ (§1.1). The 250D sensitivity curves overlap noticeably (e.g. green and red between about 560–620 nm; chart read, approximate). **[Verified visually: H-1-5207 p.4]**

### 3.2 Dye formation
In chromogenic development, an alkaline *p*-phenylenediamine developing agent—**CD-3** in ECN-2 (`4.0 g/L` fresh mix, `3.9 ± 0.1 g/L` tank spec, `41.1 ± 0.1 °C`, `3:00` min, pH `10.25 ± 0.05`) and **CD-4** in C-41 (`37.8 ± 0.15 °C`, `3:15` min)—reduces exposed silver halide and couples with ballasted couplers dispersed in oil droplets to form immobile yellow (azomethine), magenta (azomethine: 5-pyrazolone or modern pyrazoloazole), and cyan (indoaniline) dyes in proportion to developed silver; the silver is then bleached and fixed out. **[Verified: Kodak H-24 Module 7 (2020) Tables 7-2/7-3; Kodak Alaris SDS PCD F1661 (2018); Kodak CIS-211 (2005); Silva et al., *Heritage* 5(4), 2022]** The characteristic curve $F_i$ measures integral density through the densitometer's spectral product, not dye concentration directly. A spectral model must infer dye amounts from those measurements and the dye spectra, including base and masking couplers (§1.2, §3.3). **[Derived]**

### 3.3 Masking couplers (the orange mask)
Real dyes absorb outside their intended band ("unwanted absorptions"): magenta absorbs some blue, cyan absorbs some green and blue. Printing would then turn those into color errors. Colored (masking) couplers correct this:

- In the green record, the magenta-forming coupler carries an arylazo group making it **yellow** (absorbing blue); in the red record, the cyan-forming coupler is **reddish-orange** (absorbing green and blue); the yellow-forming coupler in the blue record is **colorless**. Where image dye forms, coupling cleaves and destroys the azo group in stoichiometric proportion, turning variable unwanted absorption into a uniform orange $D_{\min}$ cast removed by printer lights. **[Verified: W. T. Hanson, Jr., US 2,449,966 (1948), Claims 1–7; W. T. Hanson, Jr., *J. SMPTE* 58 (1952), pp. 223–238; Kodak H-188 p. 42; Fujifilm AF3-0217E Sec. 16]** On VISION3 5219 and 5207, the $D_{\min}$-subtracted magenta curve dips to about `−0.05` to `−0.06` at 450–455 nm (zero near 485 nm), confirming deliberate blue-band over-masking; simulations must not clamp negative differential dye lobes to zero. **[Verified: H-1-5219 & H-1-5207 Mar 2026 p. 4]**
- Kodak's DIR patent describes reducing "yellow-colored magenta dye-forming masking couplers" to lower blue minimum density. **[Verified: US 5,981,158, detailed description]**

Spectral model for the green record's contribution at wavelength $\lambda$ in the blue band, with $m$ the magenta dye amount, $m_{\max}$ the coupler supply, $\varepsilon_m(\lambda)$ magenta's spectral density per unit dye and $\varepsilon_c(\lambda)$ the colored coupler's spectral density per unit coupler:

$$
D^{(\text{green record})}(\lambda) = \varepsilon_m(\lambda)\, m + \varepsilon_c(\lambda)\,(m_{\max} - m)
\;\;\Rightarrow\;\;
\frac{\partial D(\lambda)}{\partial m} = \varepsilon_m(\lambda) - \varepsilon_c(\lambda)
$$

With $\varepsilon_c(\lambda) = \varepsilon_m(\lambda)$ across the blue band, that spectral density no longer depends on how much magenta formed: the unwanted absorption has become a constant spectrum, $\varepsilon_m(\lambda)\, m_{\max}$, which shows up as extra Dmin (part of the orange cast) and is removed by the printer lights. Where $\varepsilon_c(\lambda) > \varepsilon_m(\lambda)$, the mask over-corrects the unwanted absorption, which can raise color separation. Equality of fitted broadband coefficients alone does not establish spectral cancellation. The cyan record uses a reddish coupler (absorbing green and blue light, adding magenta and yellow density) the same way for its unwanted green and blue absorptions. **[Derived from the mechanism in the sources above]**

**On the Kodak sheets the mask is already inside the dye curves.** The negative dye curves are drawn "D-mins subtracted" (§1.3), so each is $\varepsilon_k - \varepsilon_{c,k}$, the net change per unit dye formed with its coupler consumed, and the Minimum Density curve holds the unconsumed couplers. The reconstruction $D(\lambda) = D_{\min}(\lambda) + \sum_k c_k\,\varepsilon_k^{\text{net}}(\lambda)$ therefore needs no separate coupler spectra. Through APD, the resulting printing density per unit dye (250D, fitted over the neutral scale and a lattice of dye amounts) is approximately R ← 0.919 C + 0.079 M − 0.002 Y, G ← 0.112 C + 0.851 M + 0.094 Y, B ← 0.053 C + 0.073 M + 0.850 Y (PD ≈ P·c + b with the neutral scale weighted 10, the engine's form; the offset b is under 0.004 D): the remaining cross-terms are small and positive, i.e. the masking leaves little net unwanted absorption in printing density. **[Computed from digitized datasheet spectra: `emulsion-fit dyes`, MOV-88; the hold-end assumption outside traced spans moves these entries by up to about 0.02]**

In integral-density terms this is a **negative-side 3×3 correction applied to dye amounts before printing**, with off-diagonal terms that can cancel (or overcancel) the dyes' cross-absorptions. The dye-and-coupler bookkeeping is linear in spectral density, but the subsequent spectral integral and logarithm are nonlinear. A 3×3 mapping in integral printing density is a fitted approximation, even when the density frame is correct (§1.2, §2.2). **[Derived]**

### 3.4 DIR couplers and interimage effects
**Mechanism.** Development-inhibitor-releasing (DIR) couplers form dye and release an inhibitor where a layer develops. The inhibitor restrains development in the same layer and in neighboring layers. Kodak's patents state the effects directly: DIR couplers "release inhibitors that can restrain silver development in the layer in which release occurs"; they can "control gamma or contrast", "enhance sharpness or acutance", "reduce granularity" and provide "color correction via interlayer interimage effects". **[Verified: US 5,965,341 and US 5,981,158 background]**

- **Interlayer (color) interimage:** inhibitor from a "causer" layer lowers development in a "receiver" layer. Exposing red therefore *lowers* green and blue density where red light fell, beyond what neutral exposures show: more color separation without changing the neutral scale (if the film is designed for it). Interimage effects as a measurable color-reproduction mechanism: Hanson & Horton, "Subtractive color reproduction: interimage effects", *JOSA* 42 (1952). **[Book]** DIR couplers: Barr, Thirtle & Vittum, *Photogr. Sci. Eng.* 13 (1969). **[Book]**
- **Patent metric:** US 5,965,341 measures interimage as the ratio of receiver gamma to causer gamma, $G_r/G_g$ (red-record gamma over green-record gamma, from exposures in its test films), with a no-inhibitor reference of $1.10/1.27 = 0.87$; a DIR coupler counts as effective when the ratio falls below that. **[Verified: US 5,965,341, examples]** US 5,981,158 uses blue as causer and green as receiver. **[Verified]** Neither patent gives a general equation for interimage.
- **Fujifilm** describes its new Super-Efficient DIR-Coupler Technology for ETERNA 250 as giving "further enhancements in color and sharpness"; the earlier phrase about improved definition and color reproduction refers to existing DIR couplers. **[Verified: ETERNA 250 product information, 2005]**

**Model we will implement (engineering form, not from a source).** Inhibition reduces development in proportion to the density formed in other layers. Let $e$ be a neutral log-exposure coordinate, and let $F_j(e)$ be record $j$'s fitted neutral characteristic curve at that coordinate. For a uniform neutral input, choose $e$ to be its common layer log exposure. The color residual is $q_j = D_j - F_j(e)$:

$$
D_i' = D_i - \sum_{j \neq i} k_{ij}\,q_j, \qquad q_j = D_j - F_j(e)
$$

- For a uniform neutral exposure $D_j = F_j(e)$, every $q_j$ is zero, so each record's neutral scale is untouched even when the R/G/B curves differ; the datasheet's neutral curves already *include* the film's real interimage, so we fit $F_i$ to them and add only the color-dependent part. **[Derived]**
- Positive cross-channel inhibition can increase record separation; for equal curves and a shared coefficient $k$, zero-mean color residuals are multiplied by $1+k$. With unequal curves or coefficients, this is not a guarantee of increased saturation. The coordinate $e$, coefficients and saturation behavior must be fitted and tested; this is a candidate local approximation, not an established film law. **[Derived]**
- **Local (edge) interimage** uses the same equation with $q_j$ replaced by a blurred $h * q_j$ (inhibitor diffuses tens of micrometres; see §6.3). **[Unverified: diffusion distance for VISION3]**
- Published strengths $k_{ij}$ for a commercial stock: none found. They must be fitted to real-film references (MOV-89) or tuned on charts and labeled **Approximated**. Primary bounds:
  - Kodak's `EP 0 608 958 A1` reports the red record's gamma under a color-separation exposure divided by its gamma under a neutral exposure ($\text{GR}_i = \gamma_{i,\text{sep}}/\gamma_{i,\text{neutral}}$, "a measure of the degree of color saturation") as `1.10–1.50` across seven experimental C-41 coatings in Example 1 (Table I, samples 101–107) and `1.15` (red) / `1.12` (green) in Example 2 (reduced-silver C-41), implying roughly `11%–28%` (`33%` control) total cross-layer inhibition in the straight-line region ($\sum_{j\neq i} k_{ij} = 1 - 1/\text{GR}_i$). **[Verified: EP 0 608 958 A1, Eastman Kodak, 3 Aug 1994, Table I p. 18 & Ex. 2 p. 20; Derived: implied sum]**
  - Kodak's `EP 0 867 763 A1` coats DIR/DIAR couplers at `1.2–12 mol%` of the imaging coupler, pulling single-layer gamma from `1.75` down to `0.37–1.39` (Table IC & Ex. 2); Fujifilm's Ichijima (1989) shows why strongly adsorbing mercaptotetrazole inhibitors act primarily intralayer while lower-MW benzotriazoles diffuse across interlayers (diffusivity regression $D_f = -0.0099\,M_w - 0.0474\,I_n + 9.33$, $r=0.941$). **[Verified: EP 0 867 763 A1 pp. 20–23; S. Ichijima, *J. Soc. Photogr. Sci. Tech. Japan* 52(2):145–149, 1989]**
  - In ACES v1.3 (`ACEScsc.Academy.ADX10_to_ACES.ctl`), unmixing channel-dependent APD (`CDD_TO_CID`) requires off-diagonal terms up to **`+22.2%` (G→R)** and **`+16.1%` (R→B)**, confirming that contemporary motion-picture negatives carry substantial negative forward cross-terms (combined DIR interimage + colored-coupler over-masking). **[Verified: AMPAS ACES v1.3 CTL]**
- **Toe-safe alternative (`MOV-27`):** The post-H&D residual subtraction above can push an unexposed acceptor record below its $D_{\min}$, requiring a clamp. A **density-driven log-exposure shift**,
  $$\log_{10} H_{\text{eff},i} = \log_{10} H_i - \sum_{j \neq i} a_{ij}\,q_j$$
  (evaluated in 1–2 fixed-point steps before the H&D curve), preserves neutral exposures identically ($q_j = 0$), keeps the toe smoothly pinned at $D_{\min}$ without hard clamping, and naturally saturates donor inhibition at $D_{\max}$. **[Derived]**

---

## 4. Printing

### 4.1 Print exposure from the negative
The print film sees the negative through the printer. Per print layer $i$:

$$
H^{\text{print}}_i = K_i \int S_{\text{printer}}(\lambda)\, F_{\text{filters}}(\lambda)\, s^{\text{print}}_i(\lambda)\, T_{\text{neg}}(\lambda)\, d\lambda
$$

If the printing-density responsivities match the printer × print film product (that is what RP 180 and APD aim for), this collapses to

$$
\log_{10} H^{\text{print}}_i = \log_{10} H^{0}_i - PD_i \qquad \textbf{[Derived from RP 180 §§1–3 and ST 2065-2 Introduction]}
$$

so the negative's printing density simply subtracts from the printer's log exposure, channel by channel. That is exactly the engine's current form (`logP = printerLights + lights − dNeg`), **provided `dNeg` is printing density**. Today it is a generic density with no defined frame (gap G-1).

### 4.2 Printer lights and points
- Additive printers set R, G, B light with "printer points" (lights). One point is **0.025 log exposure**: "changing one printer light of TRIM (0.025 Log Exposure Unit)". **[Verified: H-61b]** So 12 points ≈ 0.30 log E ≈ one stop of printing light. **[Derived]**
- Kodak's rule of thumb: "One t-stop is equal to about 7 printer points or 7 transfer points". **[Verified by the earlier review: kodak.com "For the Film Timer"; not re-opened here]** At 7 points per stop, a stop of camera exposure moves printing density by $7 \times 0.025 = 0.175$, i.e. a negative printing-density gamma of $0.175 / 0.301 \approx 0.58$. **[Derived]** That sits above the Status M straight-line gammas (0.47–0.56), consistent with printing density differing from Status M (§2.2).
- Printer timing: $\log_{10} H^0_i = c_i + 0.025\, P_i$, where $P_i$ are the printer lights. Lab timing chooses $P_i$ so the LAD patch prints to its Status A aim (§2.4). Lights run on a 50-step scale with a mid value used as reference; the "25-25-25" neutral is a lab/telecine convention, not a physical constant. **[Verified by the earlier review: "For the Film Timer"; Unverified: any universal printer-light origin]**
- Fujifilm documents an example Bell & Howell Model C setup for ETERNA-CP: 1000 W lamp, SC41 + heat-absorbing filter 2043, trimmer 13-13-13, tape 25-25-25, ND R 0.50 / G 0.55 / B 0.90. **[Verified: KB-0707E p.51]**

### 4.3 The print stock
- Print dye amounts are fitted functions $c^{\text{print}}_i = G^{\text{print}}_i(\log_{10} H^{\text{print}}_i)$, chosen so the resulting Status A measurements reproduce the published H&D curves $F_i$. A measured integral density $F_i$ cannot be substituted directly for dye amount, and base density must be counted once. **[Derived: spectral reconstruction requirement]** The print's spectral transmittance is $T_p(\lambda) = 10^{-(D_{\min,p}(\lambda) + \sum_i c^{\text{print}}_i \varepsilon^{\text{print}}_i(\lambda))}$. **[Book: Hunt; §1.2]**
- **2383** is the reference: Status A curves, Dmax ≈ 4.1, midscale slope ≈ 3.3–3.7 (§1.1); polyester ESTAR base 120 µm; antihalation layer of "proprietary solid particle dyes… coated under the emulsion"; no rem-jet. **[Verified: H-1-2383 Mar 2022; the Aug 2026 revision keeps the same text and charts, with the dye-density chart redrawn at higher resolution]**
- **2393 (VISION Premier)**: "The upper tone scale… is significantly higher in density than EASTMAN EXR Color Print Film… The toe areas of the sensitometric curves are matched more closely, producing more neutral highlights"; same LAD Status A aim as 2383; with the same soundtrack negative its print density "is about .1 higher than 2383". **[Verified: H-1-2393, Sept 1998 (cinematography.net copy)]** No current Kodak-hosted 2393 sheet was found (see `STOCK-DATA.md`).
- **Fujifilm ETERNA-CP 3513DI**: characteristic curves in Status A, exposed at 2854 K 1/100 s through SC-41, CC-90Y and CC-60M; **"Curves G and B are shifted 1.0 Log H to avoid overlapping"**. **[Verified: KB-0707E p.53]** Anyone digitizing it must undo that shift. The caption is ambiguous, but the curve spacing is not: on the KB-505E leaflet chart (p.1) the gaps at density 2.0 are about 0.9 log H (B–G) and 1.1 log H (G–R), so the nominal shifts are G 1.0 and B 2.0 log H from R; undoing them makes B and R meet at density 2.0 and leaves G within about 0.1 log H, as a gray-balanced print stock should. **[Verified: curve spacing measured on the KB-505E p.1 chart; Derived: the reading]** The manual gives the same caption for F-CP (p.47) and 3521XD (p.55); check their spacing the same way before tracing. The manual states no gamma. The frequently quoted "ASC: 3513 gamma 2.6" is **not used** here: it was never traced to a primary source (MOV-15).

- **RA-4 reflection papers and the Williams–Clapper effect (`MOV-213`):** Still color negatives (Portra, Gold, Superia) are printed onto resin-coated reflection papers such as **Kodak Endura Premier** (sensitivity peaks `~470–475 / ~548–550 / ~695–700 nm`, dye peaks `~445 / ~550 / ~645–650 nm`, reflection $D_{\max} \approx 2.75 / 2.50 / 2.42$, $\gamma \approx 3.0\text{–}3.4$) and **Fujicolor Crystal Archive CA / DPII** (sensitivity `~485 / ~548–550 / ~695–700 nm`, dye peaks `~445 / ~548–550 / ~650–655 nm`, glossy $D_{\max}$ aims `2.00/2.00/1.95` CA and `2.35/2.35/2.25` DPII, matte `0.05–0.10 D` lower). **[Verified: Kodak E-4070 (2013) pp. 2–5; Fuji AF3-0250U2 (2018) pp. 2–5; AF3-0212E3 (2019) pp. 3–4]** Reflection prints cannot be modeled as double-pass Beer–Lambert ($D_r = D_{\min} + 2 D_t$): diffuse light reflected by the white paper base ($\rho_B(\lambda)$) hits the gelatin–air boundary ($n \approx 1.50\text{–}1.53$), where **$59.6\%$ is internally reflected** ($r_{10} = 0.596$ at $n = 1.50$, mostly via total internal reflection past $\theta_c = 41.8^\circ$ with oblique path $\ge 2.68\times$). The exact **Williams–Clapper (1953)** reflectance factor for ISO 5-4 45°/0° geometry is:
  $$R_F(\lambda) = r_s + \frac{T_{01}(\theta_0)\, T_{01}(\theta_0')}{n^2} \cdot \frac{\rho_B(\lambda)\, t(\lambda)^{\,\mu(\theta_0) + \mu(\theta_0')}}{1 - \rho_B(\lambda)\, r\!\left(t(\lambda)\right)}, \qquad r(t) = \int_0^{\pi/2} t^{\,2/\cos\theta_1}\, R_{10}(\theta_1)\,\sin(2\theta_1)\,d\theta_1$$
  with $\mu(\theta) = [1 - (\sin\theta/n)^2]^{-1/2}$ ($\mu(45^\circ)+\mu(0^\circ) = 2.1339$, $T_{01}(45^\circ)=0.95$, $T_{01}(0^\circ)=0.96$ at $n=1.50$) and first-surface reflectance $r_s$. At $\rho_B = 0.90, r_s = 0$, naive $2 D_t$ underpredicts midtone reflection density by **`−0.355 D`** at $t = 0.50$ ($D_{\text{WC}} = 1.062$ vs. $0.706$, a `3.18×` low-density gain that also exaggerates unwanted dye absorptions) and **`−0.444 D`** at $t = 0.15$; constant-path Clapper–Yule ($r(t) \approx r_{10} t^2$) still misses by `−0.084 D` at $t = 0.50$. Precomputing $r(t)$ into a 1D LUT makes exact Williams–Clapper evaluation cheap on GPU. **[Verified: D. B. Judd, NBS RP1504 (1942), Table 1 p. 330; M. Hébert & R. D. Hersch, *JOSA A* 23(10):2415–2432 (2006), Eqs. 22, 24, 53, 61 & Table 2]**

### 4.4 Lab variations (for MOV-35)
- Push/pull and "skip-bleach" processing "may require more extreme adjustment from the LAD printing condition" (Mar 2022 sheet); the Mar 2026 sheet says instead "Testing is recommended with specialized negative processing techniques (push, pull, 'skip-bleach', etc.)". **[Verified: H-1-5207 LAD section, both revisions]**
- **Measured ECN-2 process variations (VISION3 200T 5213, Status M control-strip deltas from Kodak H-24 Module 8, 2011, Figs. 8-1 to 8-8; `±0.01 D` grid reads):** **[Verified]**
  - **Development time (`3:00` aim, `2:20` to `3:40`):** Pushing `+40 s` (`+22%`) raises `HD +0.25 D` (`R>G>B`), `MD +0.19 D`, `LD +0.08 D`, contrast `HD−LD +0.17 D`, and `D_min +0.02–0.03 D` (on 5254, `D_min` G jumps `+0.06 D`); pulling `−40 s` (`2:20`) shifts symmetrically (`HD −0.25, MD −0.19, LD −0.08, HD−LD −0.17 D`). Extending development therefore raises high-density contrast **~3× faster** than shadow toe density (partial shadow speed gain, ~0.4–0.5 stop per +1 push, plus contrast surge, fog, grain, and color crossover — never a pure exposure gain).
  - **Temperature (`106.0 ± 0.2 °F` / `41.1 ± 0.1 °C` spec):** `+2 °F` (`+1.11 °C` to `108 °F`) shifts `HD` by **`B +0.16, G +0.14, R +0.12 D`** and `HD−LD` by `+0.085–0.10 D` (`~+0.09 D/°C`), creating blue-led color crossover; at `110 °F`, `D_min` rises `B +0.05 / G +0.03 / R +0.02 D`.
  - **CD-3 depletion, bromide (NaBr) buildup, and under-replenishment (developer exhaustion):** Depleting CD-3 from `4.00 → 3.25 g/L` drops `HD −0.08, MD −0.06, LD −0.04 D` (`2.50 g/L` drops `HD < −0.25 D`). Raising NaBr from `1.2 → 1.6 g/L` suppresses **Blue 1.8× harder than Red** (`HD B −0.16, G −0.12, R −0.09 D`; `HD−LD B −0.05, G −0.04, R −0.02 D`). Under-replenishing by `−20%` hits roughly `2×` harder than `+20%` over-replenishment (`HD B −0.12, G −0.10, R −0.08 D` vs. `+0.05 to +0.07 D`).
- **Process C-41 push times & tolerances:** Standard `3:15` at `37.8 ± 0.15 °C` (`100.0 ± 0.25 °F`); Push +1 `3:45` (`+30 s`), Push +2 `4:15` (`+60 s`) for Portra 800 and 400UC; C-41 control-strip action/control limits: `D_min +0.03/+0.05`, `LD ±0.06/±0.08`, `HD−LD ±0.07/±0.09`. **[Verified: Kodak Z-131 (2003) Table 2-7 p. 2-9 & Sec. 5 Table 5-1; Kodak CIS-211 (2005) pp. 1, 3]**
- **Kinetic form:** First-order development kinetics follow $D(t) = D_\infty(1 - e^{-k_i t})$ and $\gamma(t) = \gamma_\infty(1 - e^{-k_i t})$, with Arrhenius temperature dependence $k_i(T) = A_i e^{-E_{a,i}/(RT)}$ ($Q_{10} \approx 1.7\text{–}2.8$ for chemical development vs. `1.3–1.5` for gelatin diffusion). **[Verified: C. E. K. Mees, *The Theory of the Photographic Process*, 1942, pp. 404–405, 448–449 & Table XLI]** Bleach-bypass (retained silver) magnitudes remain unmeasured from a primary lab source. **[Unverified: bleach-bypass magnitudes]**

---

## 5. Projection and viewing

### 5.1 Light source
- SMPTE ST 196:2003: for 35 and 70 mm prints, screen light should approximate "a blackbody at a color temperature of 5400 K + 600 K – 200 K, the use of short-arc xenon light sources being assumed", with a typical reading of "D5500: x = 0.332 and y = 0.347". **[Verified: ST 196:2003 §7.1]**
- Kodak normalizes 2383's dyes "for a xenon-arc viewing illuminant". **[Verified: H-1-2383 chart]**

### 5.2 Luminance and flare
- Theater screen luminance is nominally **55 cd/m² (16 fL)** open gate at screen center, allowed 41–75 cd/m²; review rooms 55 ± 7 cd/m². **[Verified: ST 196:2003 §§5.2–5.4]**
- **Stray light:** "Screen luminance due to stray light shall be less than 0.16% (600:1 theater screen contrast ratio) for review rooms and primary theaters. For all other theaters… less than 0.25% (400:1…)". **[Verified: ST 196:2003 §10.2]**

Screen luminance with flare, as a fraction $f$ of open-gate luminance $L_0$:

$$
L = L_0 \left(10^{-D_{\text{vis}}} + f\right), \qquad 0 \le f < 0.0016 \text{ (review room)}
$$

**[Derived from ST 196 §10.2; the additive-veil form is the standard flare model, Book: Hunt]** Here $D_{\text{vis}}$ is total visual density; subtracting Dmin would instead normalize transmission to a clear print. In effective density $D_{\text{eff}} = -\log_{10}(10^{-D_{\text{vis}}} + f)$, local shadow contrast rolls off as

$$
\frac{dD_{\text{eff}}}{dD_{\text{vis}}} = \frac{10^{-D_{\text{vis}}}}{10^{-D_{\text{vis}}} + f}, \qquad D_{\text{eff},\max} = -\log_{10} f
$$

cutting shadow slope in half at $10^{-D_{\text{vis}}} = f$ (e.g., $D = 2.0$ for `1%` flare; $D = 2.8$ for `0.16%`). **[Derived]** If a print reaches total visual density 4 ($10^{-4} = 0.0001$), flare near the 0.0016 ceiling can be about 16× larger than its own black transmission. **When flare dominates, it sets the projected black and lifts the shadow tone scale.** Kodak's ≈4.1 Dmax is a Status A chart reading, so using it as visual density is only an estimate. ST 196 provides an upper bound on stray light, not a required flare floor. **[Derived]**
- **Reflection print viewing flare:** `ICC.1:2022` (Perceptual Reference Medium, ISO 3664 P2 D50 at 500 lx, 20% surround) specifies **`0.75%`** (`0.0075`, `1.06 cd/m²`) viewing flare; Spaulding, Woolfe & Giorgianni (2000, ROMM RGB) specify **`0.5%–1.0%`** at `160–640 cd/m²`. **[Verified: ICC.1:2022 §6.3.3 & Annex D; Spaulding, Woolfe & Giorgianni, *PICS* 2000, p. 4]**
- **Camera lens veiling glare (ISO 9358):** Even modern DSLR lenses limit multi-exposure HDR scene contrast to `206:1–505:1` before glare removal (jumping to `375:1–8850:1` with occlusion-mask glare removal). **[Verified: Talvala et al., *ACM TOG / SIGGRAPH* 2007, Secs. 2 & 5]**

### 5.3 Surround and system gamma
- Film is viewed in a dark surround. A dark surround lowers perceived contrast, so projected images need a higher end-to-end gamma than images viewed in an average surround; the BBC gives the overall system gamma as "about 1.5 for cinema to 1.1 for computer monitors in offices with television typically having a system gamma of about 1.2". **[Verified: T. Borer, BBC R&D White Paper WHP 283, Jul 2014, where it defines the system transfer function (Equation 9)]** Hunt's often-quoted 1.5 dark / 1.25 dim / 1.0 average is the same idea. **[Book: Hunt, tone reproduction chapter; Bartleson & Breneman, *JOSA* 57 (1967)]** **[Unverified: Hunt's exact figures and page]**
- Emulsion renders for phone and monitor viewing (dim-to-average surround), not a dark theater. A physically correct theater print therefore *should* be adapted for the display (gap G-7). Today that adaptation is implicit in the engine's choice of mid-gray (§7).

---

## 6. Image structure: halation, grain, sharpness

### 6.1 Halation and anti-halation layers
- **Mechanism.** Light that passes through the emulsion into the base can reflect at the base/air (or base/backing) interface and re-expose the emulsion from behind, spreading a glow around bright points. Light hitting the back surface beyond the critical angle $\theta_c = \arcsin(1/n)$ is totally internally reflected; for a base of index $n \approx 1.5$, $\theta_c \approx 42°$, so the reflected light lands in a ring of radius about $r \approx 2t\tan\theta$ for base thickness $t$. **[Book: James; geometry Derived]** **[Unverified: the refractive index and thickness of VISION3 acetate base; the sheets do not state them]**
- **Color.** The layer nearest the base receives the reflected light first, and the blue and green parts are largely absorbed on the way down, so halation on color negative is red/orange. **[Book: James, Hunt]** Kodak's ECN-2 manual gives the camera-negative structure top to bottom: surface overcoat, UV, blue, yellow filter, green, interlayer, red, AHU layer, subbing layer, support, anti-static protective layer. **[Verified: Module 7A, 2026]** (Kodak, *Processing KODAK Motion Picture Films*, Module 7A, Process ECN-2B, ©2026, "Film Structure"; https://www.kodak.com/content/pdfs/motion/Processing-KODAK-Motion-Picture-Films-Module-7A.pdf, SHA-256 050dda1126be8c8bcaae2d0809e1a7a84ed54fde94a0a36bd1b1daf82a84a3c9.) So the red layer sits directly on the AHU layer, and the yellow filter stops blue light above the green and red layers.
- **Rem-jet → AHU.** The Mar 2022 VISION3 sheets: "acetate safety base with rem-jet backing". **[Verified: H-1-5207 2022]** The **Mar 2026** sheets for 50D, 250D, 200T and 500T: "An Anti-halation undercoat replaces the traditional remjet backing layer", base "acetate safety base". **[Verified: H-1-5203/5207/5213/5219, Revised 3-26]** Kodak's AHU page calls it "a new VISION3 Camera Negative Film structure – without remjet backing… an Anti-Halation Undercoat layer". **[Verified: kodak.com/en/motion/page/ahu-announcement]** Kodak's filmmaker talking points describe the AHU as a "gel-based layer" that "contains silver" whose density is "removed in processing", say the product overall "performs equally to the current VISION3 products, yet with cleaner results", and on halation specifically that "side by side comparisons have shown the new AHU film structure controls halation even more successfully than remjet" (customer testing recommended for specular sources 8 stops or more over normal exposure). **[Verified: AHU talking points, May 2025, "Considerations for Filmmakers" item 2]** (Kodak, "VISION3 AHU Camera Negative Films — Talking points for Filmmakers", May 2025; a Kodak document hosted by a reseller: https://www.freestylephoto.com/static/pdf/product_pdf/kodak/Kodak_AHU_FilmMaker_Talking_points.pdf, SHA-256 0d8e9aa6904f977a53745a4a3c2979f72035f973b697ea46f3d3a1f5c47d3e27.) Neither the sheets nor the talking points give a halation measurement for either design, so AHU is at most as strong as rem-jet, by an unknown margin. **[Unverified: AHU vs rem-jet halation strength]** The engine still sets both backings to the same strength and defaults to rem-jet; whether AHU should be weaker and become the default (Kodak now sells AHU stock) is an open owner decision (MOV-32).
- **The 2026 sheets reuse the 2022 charts byte for byte** (MTF, granularity, sensitometry, spectral sensitivity, dye density) for 250D and 50D. **[Verified: SHA-256 of extracted chart images]** So either the AHU change does not alter the published curves, or the curves were not re-measured. We cannot tell which. **[Unverified]**
- **Print film** has its own antihalation layer "coated under the emulsion" plus absorber dyes that reduce intragrain light scatter, "further reducing halation". **[Verified: H-1-2383]** Treating print halation as negligible is an engineering assumption, not a measured bound. **[Unverified: magnitude]**
- **No backing (e.g. rem-jet removed by the user or a reseller):** strong red halation. This is widely observed but we have no primary measurement. **[Unverified: magnitude]**
- **A measured study:** C. Montmea's master's thesis (ENS Louis-Lumière, 2023, co-supervised at ARRI), *Study of film texture: grain, halation and rendition of details*, measures halation on a rem-jet camera negative and concludes it is "a linear increasing and additive effect in linear domain"; it also studies grain layer correlation. No licence is stated: read it for understanding only and copy no data. **[Verified: the thesis's halation chapter and its conclusion; its kernel widths not checked here]**

**Derived profile (single bounce, no backing; `Tools/halation-kernel`).** **[Derived]** Light entering the base is Lambertian; it returns at $r = 2t\tan\theta$ with unpolarized Fresnel reflectance $R(\theta)$ below $\theta_c$ and total internal reflection above. Per unit light entering the base, the irradiance on the emulsion is

$$
h(r) = \frac{R(\theta)\cos^4\theta}{4\pi t^2}, \qquad r = 2t\tan\theta .
$$

For $n = 1.48$ (cellulose triacetate, textbook value) the returned fraction is $F = 0.584$ (TIR 0.543, Fresnel 0.041), the edge sits at $r_c = 1.833\,t$, and the tail is heavy: 50% of the returned energy lies within $3.1\,t$ and 90% within $8.0\,t$. An absorbing undercoat of normal density $d$ between emulsion and base is crossed twice, attenuating by $10^{-2d/\cos\theta}$: $d = 0.5$ leaves 1.85% of the energy and pulls it toward the centre (50% within $2.1\,t$). Not modelled: multiple bounces, the emulsion's own thickness and scatter, absorption in the base. **[Unverified: base index and thickness for VISION3; $t = 140$ µm is an estimate]**

**What the engine does (MOV-32, MOV-102, MOV-148).** **[Approximated]** Layer exposure $E = \max(M p_s, 0)$ (the film's sensitivity rows applied to the scene light after the Color control's saturation, before the exposure control) is convolved with the kernel below into the glow $G$. Inside the film kernel each layer, at exposure $E$ after the exposure control and saturation, gets $E' = (E + k\,G\,2^{EV})/(1+k)$ ($G \ge 0$; scaling $G$ by $2^{EV}$ makes it commute with exposure, and adding it after saturation keeps the Color control from re-tinting it): dividing by $1+k$ keeps uniform patches unchanged, because film speed is measured on uniform patches that already include their own halation.

- **Kernel.** $h(r) \propto R(\theta)\cos^{4+m}\theta$, $\tan\theta = r/2t$ (`Halation.profile`). $R$ and the critical radius $r_c = 2t/\sqrt{n^2-1} = 1.833\,t$ are **[Derived]** above ($n = 1.48$, textbook). The extra $\cos^m$ stands for what the Lambertian derivation leaves out: light entering the base is forward-peaked, so oblique (TIR) light returns weaker. $t = 0.127$ mm and $m = 3.3$ are **calibrated to the owner's film** (51 isolated lamps in 28 frames of the owner's 800T, measured as red excess $R - (G+B)/2$ against distance from the clipped core's edge): the fit's rms is 0.057–0.060 on the film's median profile (0.027 with a free amplitude). $t$ and $m$ are degenerate ($t = 0.140$ mm with $m = 4.6$ fits equally), so they are a calibration, not a measurement of the base. The kernel is cut at 0.5 mm, which drops about 6% of the profile's energy, and renormalized (`Halation.supportRadiusMillimetres`; `Tools/halation-kernel` tabulates the same kernel, `HalationTests` checks it to 4e-7 of the peak). Its peak sits at $r_c = 0.233$ mm, its centre at 36% of the peak.
- **Grid.** The image's long edge is a 36 mm still frame (`FilmLook.frameWidthMillimetres`, the format of the owner's film). The source is resampled to a fixed 40 µm grid on the film by a tent (bilinear) average, which keeps a small source's centroid; convolved there in one pass with the kernel's taps (the profile integrated over each 40 µm cell, ±13 taps), reflected at the frame's edges; and returned bilinearly. Images coarser than the grid (under 900 px wide) convolve at their own pixels. At 75 µm the ring would be undersampled ($r_c$ about 3 px): a lamp's half-width came out 0.016–0.026 mm wide of the 15 µm reference and moved 0.012 mm with its position against the grid, its outer edge's 10–90% width by 0.028 mm; at 40 µm 0.004–0.008 mm wide and 0.004 mm of jitter, with no 0°/45° difference above 0.004 mm (`HalationPitchProbe`).
- **k.** $k_\text{red}$ = amount × 0.005 × backing (`Halation.maxReturn`, **calibrated** together with the lamp energy below), $k_\text{green} = 0.03\,k_\text{red}$ (`Halation.defaultGreenShare`), 0 for blue (the yellow filter): returned light reaches the red layer first, so the rim is red, turning orange only where the returned energy is extreme. Calibrated on the rim's colour in renders (pixels whose red excess rose over 15 codes against no halation): at a green share of 0.5 they read amber (Lab hue 67–75°, C* 29; the film's tubes are 35–48°, C* 36–57), at 0.03 hue 46°, C* 32, L* 43 (added light +46, +4, −1 codes). k is small on purpose, so lit surfaces get no visible fringe: at an edge the dark side gains about $k E_b/2$, and about 40 codes is one stop at mid-gray, so a sunlit window 3.5 stops over a room changes red by at most 0.53 codes at Night Glow's k (0.00325). The backing return is 1 for none and 0.05 for both rem-jet and undercoat (estimated; Kodak calls the AHU product's overall performance "equal" and says it "controls halation even more successfully than remjet", without a measurement); the backing does not reshape the kernel (the undercoat's $10^{-2d/\cos\theta}$ above would pull it inward; not modelled).
- **What makes a rim.** Visible halos come only from clipped sources whose energy the clipped-highlight estimate restores (ENGINE.md, "Night film", **ARTISTIC**). A source's rim follows its clipped area: the ring spreads a small core's light thinly, so a pinpoint's rim is weak and a lamp's or tube's saturates the red layer, which the film curve turns into a filled red disc of nearly fixed width. Two evidence terms lower the energy where a clipped source is less likely a bare lamp: a soft clip (only some channels clipped) loses up to 6 stops, and a lit surround takes the boost away (a clipped patch inside bright sky is not a lamp). Measured on synthetic sources at Night Glow (k 0.00325, 8.8 stops, the owner's pick; `HalationRimTests`), against the film:

  | | Film | Lamp 0.06 / 0.15 / 0.5 mm | Tubes 0.06 / 0.15 / 0.5 mm |
  |---|---|---|---|
  | Peak red excess (codes) | 67 lamps (39–90), 104–119 tubes | 25 / 78 / 148 | 112 / 140 / 159 |
  | Red at the core's edge, share of peak | 62% | 55% / 64% / 100% | 93–100% |
  | Half-width (mm) | 0.28–0.31 (accepted 0.16–0.37) | 0.300 | 0.325 |
  | Gone, under 2% of peak (mm) | 0.45–0.55 | 0.475 | 0.475–0.500 |

  A clipped 2 × 2 px speck at preview scale gets 8.4 codes beside the 0.15 mm lamp's 76; a clipped patch inside a field 4 stops over mid-gray gets 0.11. The thick sources' red saturates over the film's 120. Between 40 clipped bars 1.4 mm apart on mid-gray the gray moves 0.011 codes (the old Gaussian tail added 0.25–0.58 stop); an unclipped reflection at half the clip, 1.5 mm from a clipped tube, gets 1.3 codes against the tube's 156; a clipped field 6 stops over a dark occluder rims only the occluder's side (9.6 codes) and itself moves 0.46 codes.
- **Why real lamps were weak (MOV-148).** (a) The energy did not saturate the red layer: real lamps' clipped pixels sit at 0.90–1.0 of the computed clip level (three night DNGs), so the estimate's ramp to 1.0 gave them about a third of a synthetic lamp's light; counting 0.9 as fully clipped fixed it. (b) Cores on the 40 µm grid are not the cause: the tent average keeps a lamp's light (a preview's added glow is within −1.2% to +0.6% of full size). (c) The sub-critical Fresnel part is in the kernel (its centre is 36% of the peak). What keeps a real lamp's core edge from filling is the phone's own glare: within 0.05 mm of the core the render without halation is already near white (about 203, 192, 175), and added red light cannot redden a white pixel. A first fix gave small sources 4 extra stops; that lit every floor light and window equally (about 50 equal red dots on night1) and was removed.
- **On real night photos** (Night Glow at 2400 px, four local samples): halo strength follows each source's clipped area. Sites (clipped sources within 0.5 mm of each other counted once) with a rim over 20 / 40 codes at the owner's default (8.8 stops): night1 30 / 17 (52 / 45 with the removed small-source stops), night2 15 / 9, night3 15 / 2, the daylight café 0 / 0 (its string bulbs, a soft clip, 6 codes at most; a clipped cloud inside bright sky 1.7, smoothed). The strongest night rims (lanterns, a lit window, the galerie's sconces) peak 84–124 codes. **[Open: the evidence terms cannot tell a bare floor light from a lantern of the same clipped size; learned energy is MOV-158]**
- **With measured highlight energy (MOV-158).** **[Approximated; hypothesis]** A photo with a `HighlightEnergyMap` exposes the film to the clipped light's measured true energy, $p + c\,(2^{s}-1)$, not only the glow: on film the core receives the true light, every layer saturates and the core prints as the stock prints white, the rim coming from the same light (the map feeding only halation left the core at its clipped exposure under a red glow, and it printed pink). The return is then $k_\text{red}$ = amount × 0.01 × backing (`Halation.measuredMaxReturn`), a hypothesis for the device session in the range 0.009–0.0125, not a measurement: on the synthetic sweep the film's fringe on unclipped bright areas (about 2 codes) needs about 0.009, a window edge (at most 22) allows up to 0.043, an edge against sky beside the sun (about 76) about 0.027, and lamps reach the film's median 67 codes at 0.01 only if they are about 9–9.5 stops over the clip; the simulated views give 5.9 (ENGINE.md, "Measured clipped highlights"). The decisive device measurement is the energy-weighted stops over the clip of bare lamps in real night captures: near 9 confirms about 0.01, near 6 means the model misses something (lens glare first). A 3% return ($k_\text{red} \approx 0.03$, MOV-148's first redesign; 0.05 here, the sweep's upper bound) was tested and rejected: a lit wall 3.2 stops over mid-gray that clips nowhere fringed 9.9 codes (1.1 on the estimate path) and 36% of barely clipped night regions got a visible rim. Every number on HDR-panorama views uses a simulated meter and sensor, not a phone.

### 6.2 Grain
- **Measurement.** Kodak plots "Diffuse rms Granularity" as $\sigma_D$ against log exposure, "Read with a microdensitometer, using a 48-micrometre aperture"; "multiply by 1000 for the rms value". **[Verified: H-1-5207, H-1-5219; the 2383 and 2393 sheets state no aperture]** The granularity chart is plotted with the characteristic curve so $\sigma_D$ can be read at any density. **[Verified: chart instructions]**
- **Aperture scaling (Selwyn's law).** For apertures much larger than the grain, $\sigma_D \sqrt{A}$ is constant:

$$
\sigma_D(A) = \sigma_D(A_0)\sqrt{A_0/A} \qquad \textbf{[Book: Selwyn, *Photogr. J.* 75 (1935); Dainty \& Shaw, *Image Science*, 1974]}
$$

  For a square pixel of side $p$ on the film versus Kodak's 48 µm circular aperture ($A_0 = \pi \cdot 24^2\ \mu\text{m}^2$): $\sigma_{\text{pixel}} = \sigma_{48}\cdot \sqrt{\pi}\cdot 24/p \approx 42.5\,\sigma_{48}/p$ (p in µm). **[Derived]** Example: a frame about 24.9 mm wide at 4096 px gives $p \approx 6.1$ µm, so $\sigma_{\text{pixel}} \approx 7\,\sigma_{48}$. Selwyn's law is only approximate when $p$ approaches the dye-cloud size (a few µm). **[Unverified: dye-cloud size for VISION3]**
- **Density dependence.** For randomly placed opaque grains of mean area $a$ (Nutting's model, $D = 0.434\, N a$), Poisson statistics give

$$
\sigma_D^2 = \frac{0.434\, a\, D}{A} \qquad \textbf{[Derived from Nutting, *Phil. Mag.* 26 (1913), Book; Dainty \& Shaw]}
$$

  so silver granularity grows like $\sqrt{D}$. Dye clouds are not opaque discs and DIR couplers and layering change the curve, which is why Kodak's measured curves (which rise, flatten and differ per layer) should drive the model rather than the formula. **[Derived]**
- **Grain is in density.** A density fluctuation $\delta D$ multiplies transmittance by $10^{-\delta D}$; small fluctuations give $\delta T / T \approx -\ln 10\, \delta D$. Negative grain is printed through the print's gamma, so on screen it scales by about the print gamma; the print adds its own (smaller) granularity. **[Derived]**

**Reading the datasheet (`Tools/grain-reference/granularity`, removed 15 Nov 2026; in git history).** **[Derived from the Verified H-1-5207 charts]** The granularity chart's x axis is not the sensitometric chart's camera-stop axis, and Kodak notes the two charts "are produced on different equipment". Aligning the granularity chart's own characteristic curves with the sensitometric curves puts 18% gray at chart x = 2.557 ± 0.07 with a scale of 0.86 (rms 0.016 D): the granularity chart's curves are ~15% steeper. The engine follows Kodak's reading procedure (density → characteristic curve → σ_D), i.e. chart x = 2.557 + 0.86·log E; reading x as true log exposure instead changes σ_D by up to ~13% at camera stops −4…+4. Reading uncertainties: line half-width ±1.7% in σ; below about −2.9 stops the red and green lines cannot be told apart (assigned by keeping green above red, as on the labelled side; swapping changes σ by up to ~13%); from about −2.5 to +0.5 stops the two print as one line and get the same value. Table: 8 knots shared by the three layers, piecewise linear in σ_D, max error 5.2% against the trace.

**Boolean-model reference (`Tools/grain-reference/boolean-model`, removed 15 Nov 2026; in git history).** **[Derived]** A clean-room simulation of opaque disks at Poisson positions (Newson, Delon & Galerne 2017, from the paper's description) with grain radius 0.5 µm, a test parameter and not a film measurement. Selwyn's law from the simulated 48 µm σ is within 4.1% of the simulated pixel σ for p ≥ 6.2 µm and 7–10% high at p = 3.1 µm (first-order aperture correction $1 - 8\langle h\rangle/(2\pi p)$). Nutting's $\sqrt{D}$ law understates granularity once grains overlap: Boolean/Nutting σ = 1.08×, 1.28×, 1.70× at D = 0.3, 0.8, 1.5. The density noise power spectrum is flat to ≈50 cycles/mm and falls to half at ≈535 cycles/mm, far beyond any pixel the engine renders (a 4032 px frame is 81 cycles/mm at Nyquist).

**What the engine does (MOV-162).** **[Artistic]** The looks' grain is not modelled from the film data above: after datasheet-driven density grain (MOV-30) and a grain fitted to the owner's scans (MOV-162) were both judged worse by eye, the engine uses main's value-noise grain on the printed picture with a film-like tone envelope, softer and uneven specks and a 12% hint of color (docs/ENGINE.md, "Grain"; docs/DECISIONS.md, 15 Nov 2026). The physics above stays as background for a future model.

### 6.3 Sharpness: MTF and adjacency
- Kodak publishes MTF ("Response %" vs cycles/mm) per layer: 250D at 5500 K Status M; 2383 at 3200 K Status A with a "35% Modulation Target". **[Verified: chart labels]** The negative's red record falls off first; on the print, blue falls off first. **[Verified by the earlier review]**
- **Cascading:** $M_{\text{system}}(f) = \prod_k M_k(f)$ for linear stages (camera lens, negative, printer, print, projector lens). **[Book: Dainty & Shaw]** Film is not linear in exposure, so this holds only for small modulations. **[Book]**
- **Gaussian fit:** if a layer's MTF is modeled as $M(f) = e^{-2\pi^2\sigma^2 f^2}$, its 50% frequency $f_{50}$ gives $\sigma = \sqrt{\ln 2 / (2\pi^2)}/f_{50} \approx 0.187/f_{50}$ (σ in mm if $f$ in cycles/mm). **[Derived]**
- **Adjacency (edge) effects.** Developer exhaustion and inhibitor diffusion near edges make dense areas denser at their borders and thin areas thinner, so measured MTF can exceed 100% at low frequencies (Kodak's MTF axes run to 200%). **[Book: James; Dainty & Shaw]** The effect is nonlinear: Nelson and Eisen found "no unique MTF curve" for a film-developer combination with adjacency effects, but a family whose shape depends on the input modulation and the density level. Nelson's model, as Kodak applied it:

$$
D'(x) = D(x) - B\,D^2(x) + D(x)\,R(x), \qquad R(x) = \int b(\xi)\,D(x-\xi)\,d\xi, \qquad B = \int b(\xi)\,d\xi
$$

  with $b$ the chemical spread function, measured from an X-ray edge (X-rays barely scatter in the emulsion). **[Verified: Eastman Kodak, *Lunar Photo Study, Phase 4 Final Report*, NASA contract NAS 9-7625, 14 Mar 1969, Figs. 55–58 and pp. 145–150 (NTRS 19690011700, PDF p.161)]** Writing $b_+(\xi) = -b(\xi) \ge 0$ and $B_+ = |B|$ gives $D' = D + D\,[B_+ D - (b_+ * D)]$: uniform areas are unchanged, and on a step edge $D_1 \to D_2$ ($D_1 < D_2$) the border overshoot $+\frac{1}{2} B_+ D_2(D_2 - D_1)$ and fringe dip $-\frac{1}{2} B_+ D_1(D_2 - D_1)$ have an asymmetric **$D_2 / D_1$** ratio — a constant-gain linear unsharp mask over-predicts the light-side fringe by `16×` on a `0.1 → 1.6` edge and misses the linear scaling with density level. **[Derived]**
  - **Measured spatial scales:** On Kodak SO-243 (BIMAT processed), Kodak measured $|b(0)| \approx 0.0165\ \text{D}^{-1}\mu\text{m}^{-1}$, **HWHM `±6.5–7 µm`** (`1/10`-max `±20 µm`, full tail `±60–70 µm`), $|B| = 0.20\ \text{D}^{-1}$ ($n = 1.0$), peaking MTF at `~145–150%` around `25–30 c/mm`; Frieser exponential chemical spread kernels $b_+(\xi) \propto 10^{-|\xi|/K_c}$ typically span $K_c = 25\text{–}100\ \mu\text{m}$ (vs. optical $K \approx 10\ \mu\text{m}$). **[Verified: NASA Report Figs. 56 & 58; Rajkowski & Nowak, *Optica Applicata* 28(2):105–113, 1998]**
  - **Official color-film MTF overshoots (>100%):** Kodak Portra 400 (`G ~112–115%, B ~110–112%, R ~103–105%` at `10–15 c/mm`, $\lambda \approx 67\text{–}100\,\mu\text{m}$), Portra 160 (`G ~112–115%` at `10–13 c/mm`), VISION3 5219 (`R/G ~105–108%` at `8–12 c/mm`), VISION3 5207 (`B/G ~103–106%` at `8–12 c/mm`), and Fujichrome Velvia RVP (`~115–118%` at `8–12 c/mm`); by contrast, Kodak 2383 print, 5242 intermediate, and Ektachrome E100 roll off monotonically $\le 100\%$. **[Verified: Kodak E-4050, E-4051, TI2647B, 5207, TI-2657, H-1-2383t, 5242, E-4000; Fuji AF3-960E]** No direct X-ray CSF $b(\xi)$ for color negative is published, so MOV-33 should implement Nelson's quadratic form per layer with a Frieser exponential kernel tuned to each stock's published MTF overshoot. **[Derived]** Nelson's own paper is *Photogr. Sci. Eng.* 15 (1971):82–97. **[Unverified: full paper paywalled]**

---

## 7. How the engine maps onto this

Measured on the Swift mirror (`FilmModel`) with the default stock after MOV-25 (negative fitted to the 250D datasheet; calibrated printer lights; neutral input; slopes by central differences). Values before MOV-25 (hand-tuned logistic negative) in brackets. It measures the color chain without spatial effects (halation, local tone or grain).

| Quantity | Engine today | Reference | Source |
| --- | --- | --- | --- |
| Negative slope at mid-gray | 0.51 / 0.58 / 0.53 (R/G/B), APD printing density [0.58 / 0.60 / 0.63, undefined density] | 0.47–0.56 Status M; APD straight-line 0.506 / 0.578 / 0.524 (250D, computed); ≈0.58 printing density from the 7-points rule | §1.1, §4.2, G-1 |
| Print slope at the mid-gray operating point | 2.48 / 2.19 / 2.40 [2.12 / 2.07 / 1.98] | ≈2.8 near LAD (H-61b); 3.3–3.7 midscale | §1.1 |
| Print peak slope | 2.69–3.05 [2.43–2.61] | 4.0–4.7 | §1.1 |
| Mid-gray print density above paper | 0.77 (output 0.17 of white) [same] | ≈0.95 above clear-print Dmin (≈0.11 of clear print; 0.10 of open gate) | §2.4 |
| System gamma at mid-gray (display/scene, log-log) | 1.27 [1.24] | ≈1.5 for dark-surround projection | §5.3 |
| Black / paper-white contrast | ≈500:1 (black 0.0019–0.0020 at −12 stops) [≈900:1] | ≈600:1 at the review-room stray-light ceiling; higher contrast possible below it | §5.2 |

Stage-by-stage:

| Stage | Code | Status | Notes |
| --- | --- | --- | --- |
| Layer exposure | `sensitivity` 3×3 on linear Display P3 (`FilmModel.swift:19`, kernel `layerExposure` via `exposeLayers`) | **Approximated** | A fitted basis change with small negative terms. Not derived from Kodak's spectral sensitivities. Saturated light can go negative and is clamped. Real version: spectra × $s_i(\lambda)$ (MOV-22, MOV-23). |
| Negative H&D | `negativeDyeAmount`: toe-and-shoulder curve in dye amount (softplus toe and shoulder around a straight line of slope gamma), fitted per layer to the 250D neutral scale's dye amounts | **Approximated** | Right mechanism, fitted parameters (MOV-25): Status M residual RMS 0.0023 / 0.0026 / 0.0040 D (250D), against 0.017–0.024 for the old logistic, whose centre slope overstates the straight-line gamma by about 10%. The fitted shoulder exposure lies inside the traced range, 0.4–1.0 stops below the last traced sample; the curve beyond that sample (its flat top) is extrapolated. Fitted to datasheet curves, not measured film. |
| Negative dyes, mask, unwanted absorptions | `printingDensity` 3×3: dye amounts → APD printing density, fitted from the 250D dye set (net dye curves include the masking couplers; §3.3) | **Approximated** | A linear conversion of a nonlinear spectral integral (G-1 residuals: neutral scale within 0.006 D, lattice RMS up to 0.024 D, green worst). Its small positive cross terms are the net unwanted absorptions; they lower print chroma measurably. |
| Interimage / DIR | none (the comment on `sensitivity` says so) | **Missing** | G-3, MOV-27. |
| Printing | `logP = printerLights + lights − dNeg`, `dNeg = printingDensity · c` | **Modeled** (form) | `dNeg` is now APD printing density above minimum (§4.1); the minimum density and the matrix offset are constants absorbed by the printer lights. |
| Printer lights | calibrated so 18% gray prints neutral at 0.17; user lights in log10 | **Modeled** | `FilmLook.printerPoint = 0.05` per control unit = 2 printer points (0.025 log E each, §4.2). |
| Print H&D | Richards curve, gamma 2.57 / 2.27 / 2.49, range 3.3, shape 0.5 | **Approximated** | Gammas rebalanced per channel to 1.33 / (printing-density gamma), so print × negative contrast is equal on every channel (RP 180 Introduction: print layer contrasts match the negatives' printing-density contrasts); the level 1.33 is the old default's and artistic. Still softer than 2383 (table above): there is no flare yet (G-5, MOV-5). |
| Print dyes | `printDyes` 3×3 on integral densities | **Approximated** | Integral-density crosstalk instead of spectral dyes × xenon × observer (§1.2; MOV-26, MOV-17). |
| Viewing | $10^{-(D-D_{\text{paper}})}$, white = paper white = display white; D65 P3 output | **Approximated** | No xenon illuminant or chromatic adaptation, no flare, no surround (G-6, G-7). |
| Mid-gray placement | `middleGrayOut = 0.17` | **Artistic** (display adaptation) | LAD would be ≈0.11. Brighter mid-gray partly compensates for the missing dark-surround/flare context. Should be documented as a display-prep choice and validated (G-7). |
| Highlight chroma retention | blend toward a ratio-preserving render from +1.5 to +4 stops; over +6 to +9 the target turns to the neutral print's white and the weight to 1 (brightest channel over mid-gray; `FilmModel.retentionWeight`, kernel `filmPrint`) | **Artistic** | No photochemical counterpart. The white band (MOV-99) stands in for spectral overlap, by which very bright saturated light exposes every layer and prints white; timing is still partly undone above +1.5 stops. Expected to shrink or go once spectral layer exposure (G-4, MOV-23), masking/interimage and a spectral print exist. |
| Halation | red/green layer exposure convolved with the single-bounce profile R(θ)·cos^(4+m)θ (t 0.127 mm, m 3.3, cut at 0.5 mm) on a 40 µm grid over a 36 mm frame; $E' = (E + kG)/(1+k)$ on the layer exposure inside the film kernels; backing none / undercoat / rem-jet (`Halation.swift`, kernels `halationSource`, `halationTentAverage`, `halationConvolution`, `filmSystem`) | **Approximated** | Mechanism, $R(\theta)$ and $r_c$ derived (§6.1); $t$, $m$, k (0.005 × amount) and the green share 0.03 calibrated to the owner's film (51 lamps; §6.1); backing return 0.05 estimated; one shape for all backings; single bounce (G-8, MOV-31). |
| Grain | value noise on the printed picture's cube-root lightness, film-like tone envelope, softer and uneven specks, 12% color hint (`Kernels+Grain.swift`, kernel `printGrain`) | **Artistic** | Judged by eye against the owner's film; not derived from granularity data (§6.2, G-9). |
| Sharpness / adjacency | none | **Missing** | G-10, G-11 (MOV-34, MOV-33). |
| Stock choice | `FilmStockChoice`: the default (250D fit) or the tungsten stock (`tungsten-500.json`, the 500T fit), same print and rendering choices (`FilmLook.tungstenStock`) | **Approximated** | As the negative H&D and printing-density rows above, for the 500T fit (residuals in ENGINE.md, "Fitting stocks"). Display-referred estimation stays on the default stock. |
| Film colour balance | a tungsten stock's `colorBalanceKelvin` 3200 becomes the RAW develop's white balance when the user sets none (`Adjustments.developWhiteBalance`) | **Approximated** | A von Kries-style adaptation in Apple's camera space, not the negative's spectral sensitivities under the scene's light (G-4). Non-RAW inputs keep their baked balance. |
| Rating (500 rated 800) | `ratingStops`: the negative gets 2^rating the light; printer lights move by ΔP_c = D_c(rating·log10 2) − D_c(0) so mid-gray prints the same (`FilmModel.ratingPrinterLights`) | **Modeled** (mechanism) | Underexposure into the fitted toe, printed to a normal mid-gray: lighter, flatter shadows and more grain follow from the curves. Push-processing contrast changes are not modelled: no source (G-13). |
| Clipped-highlight energy | halation source p + gain·c, c = p·w taken at full resolution and resized with the image (tent average), clip = the input's clip level; w = smoothstep(0.85·clip, 0.9·clip, max rgb); gain (2^s − 1)·(1 − lit) for a lamp, s = stops − 6·(1 − hardness) (hardness = smoothstep(0.7, 0.95, min c / max c); lit = smoothstep(0.12, 0.25, the surround's unclipped brightness relative to the clip)), moving to 2^min(2, s) − 1 for an extended clipped area as the surround's clipped share rises over 0.08–0.3 (both blurred over 2 mm on the film) (`Halation.highlightEnergySource`) | **Artistic** | Sensor clipping destroys the radiance a lamp has on film (estimated 10–17 stops over mid-gray, from a lamp's ~10^4–10^5 cd/m² against lit night surfaces at ~1–10 cd/m², not measured; night phone RAW clips at 3–4); the lamp energy (Night Glow 8.8 stops, Tungsten 800 9.25: the owner's pick, one stop over the calibration) is set on real night photos so lanterns reach the film's rim and most sources stay faint, and the evidence terms are guesses (§6.1); the proper fix is learned clipped-highlight energy (MOV-158); the extended areas' +2 stops is judged on renders. Affects the glow only. |
| Scan toning | multiplicative cool shadows and warm highlights (gains of luminance ≈ 1, black stays black) and a scanner black point on the display-linear print (`ScanToning`, kernel `scanToning`) | **Artistic** | The look of a typical lab scan of night film, by eye against the owner's scans; no scanner is modelled. |
| Light leak | layer exposure added to the exposed scene from a table of causes (gate seal, back not closed, wound roll repeating every π·d, loading band and fog near the ends of the roll, base piping, front pinhole), each light past a straight source edge with a hard penumbra and a tail falling away from it; back-side light exposes the layers in shares that rise with its own exposure, (1, 0.04, 0.001) faint to (1, 0.45, 0.05) strong (`LightLeak`, kernel `lightLeak`) | **Artistic** (geometry, weights, roll diameters, the rising shares, fog raggedness, depth and depth-linked ceiling, round pinholes); **calibrated** (shares, peak and amount curve, against the owner's measured leak colors); **measured** (penumbras 0.8–2.3 mm, loading band widths) | The mechanism is real: fogging light adds exposure from behind the base, faint light exposes the red layer first, and the yellow filter shields blue. The rising green share stands in for the layers' different thresholds; there is no spectral model of the leak light or the antihalation layer. |

---

## 8. Gap list

Ordered roughly by impact on the look. Each gap names the E2 issue that owns it.

| ID | Gap | Physics section | Issue |
| --- | --- | --- | --- |
| G-1 | Define the negative's density frame: fit negative curves in Status M from the sheets, then fit a per-stock conversion to printing density (APD) from dye spectra; test whether 3×3 plus offset is sufficient (RP 180 §3; ST 2065-2 NOTE 3). **Computed (MOV-88, digitized datasheet spectra):** for 250D a colour-fitted Status M → APD 3×3 (fitted over the neutral scale and a 9×9×9 dye-amount lattice) leaves up to about 0.02 D (green) on the neutral scale (0.004/0.020/0.005 D, R/G/B) and about 0.095 D at the extreme corners of the dye lattice (lattice RMS 0.004/0.018/0.005, max 0.018/0.095/0.023 D). An offset lowers the neutral-scale figure to about 0.013 D (green) and leaves the lattice within 0.002 D of the same. A 3×3 fitted to neutrals alone reaches 0.003 D on neutrals but misses colours by up to about 0.84 D, so it is useless for colours. For 500T the colour-fitted figures, with and without offset, are within 0.005 D of these. The engine's matrix is from dye amounts instead, PD ≈ P·c + b with the neutral scale weighted 10: neutral scale within 0.004/0.006/0.002 D, lattice RMS 0.006/0.024/0.012 D (max 0.025/0.125/0.047 D); the printer lights absorb b. The largest misses are green at strongly colored corners; whether that matters for images is open. The engine uses this matrix since MOV-25, on dye amounts from the fitted toe-and-shoulder negative. APD straight-line gammas (250D) 0.506/0.578/0.524 against Status M 0.476/0.558/0.538. **Independent check:** the Academy's ADX/APD documents (S-2008-002 and TB-2014-005, Annex C) publish measured Status M → APD matrices plus offset for 250D and 500T. Their 250D matrix's row sums agree with these APD/Status M gamma ratios within about 2%, green is their worst channel too, and their gray error is smaller than our neutral-scale miss. Their terms forbid publishing or distributing any part of the documents, so they stay local and only this qualitative comparison is cited. Open: why our neutral-scale miss (0.013–0.020 D) is larger; MOV-212 evaluates Giorgianni's 7-term quadratic polynomial (Patterson 2007, p. 6) or a compact baked LUT to eliminate the saturated-color lattice residuals. | §1.3, §2.2–2.3, §4.1 | MOV-25, MOV-88, MOV-212 |
| G-2 | Negative dye set: unwanted absorptions + masking couplers, reconstructed from the "Minimum Density" and "Midscale Neutral" spectra on H-1-5207. **Computed (MOV-88):** the net dye curves plus Minimum Density reproduce the midscale neutral within 0.027 D (250D) and 0.016 D (500T) at 10 nm, 400–700 nm, and the chart's lowest Status M densities within 0.035 D; printing density per unit dye (the engine's P matrix, residuals in G-1) in §3.3. Used by the engine since MOV-25 (as the printing-density matrix). Open: the hold-end assumption below the dyes' traced spans moves APD by up to 0.1 D and RP 180 blue by up to 0.6 D at high density. | §3.3 | MOV-88, MOV-17 |
| G-3 | Interimage: neutral-preserving density coupling (§3.4 equation) plus a local edge term; fit $k_{ij}$ to real film. | §3.4 | MOV-27 |
| G-4 | Spectral layer exposure from scene spectra × Kodak spectral sensitivities (note the density criterion they are defined at). | §1.1, §1.3, §3.1 | MOV-22, MOV-23, MOV-16 |
| G-5 | Tone refit together: printing-density negative (done for the negative, MOV-25: fitted 250D curves and APD matrix, print gammas rebalanced per channel at the old overall level) + 2383 print (≈2.8 slope near LAD, 3.3–3.7 midscale) + linear viewing flare (`MOV-214`). Fitting the print alone over-contrasts. | §1.1, §4, §5.2 | MOV-5, MOV-214 |
| G-6 | Spectral print + projection: print dyes (xenon-normalized) × xenon 5400 K SPD × observer, flare (`MOV-214`), adaptation to the display white. | §4.3, §5.1–5.2 | MOV-26, MOV-17, MOV-214 |
| G-7 | Display adaptation: decide and document how a dark-surround theater print maps to a phone/monitor (system gamma, mid-gray 0.17 vs LAD 0.11). | §5.3, §7 | MOV-5 (decision), MOV-9 (output transforms) |
| G-8 | Halation: done in v2 (red-layer source, derived base-thickness kernel, backing switch, exposure order). Open: measured backing strengths, per-backing profile shape, VISION3 base thickness and index, gauges. | §6.1 | MOV-32, MOV-102, MOV-31 |
| G-9 | Grain: artistic (§6.2). Density grain from the datasheet (v2) and a scan-fitted model were tried and rejected by eye (MOV-30, MOV-162); a physically based grain would need per-stock scans and to read as grain at whole-photo size first. | §6.2 | MOV-162 |
| G-10 | Per-layer MTF from Kodak curves (negative and print), applied in exposure/density at the right stage. | §6.3 | MOV-34 |
| G-11 | Adjacency effect in density with Nelson's nonlinear form (§6.3), not a constant-gain unsharp mask; the kernel and strength for color negative are unknown (fitting them to the MTF overshoot is untested). | §6.3 | MOV-33 |
| G-12 | ADX/APD interoperability: accept ADX16/ADX10 scans as negatives and expose the negative stage in APD. | §2.3 | MOV-215 |
| G-13 | Lab controls with physical meaning: push/pull, print density (points), bleach bypass (retained silver). ECN-2 time, temperature, CD-3, NaBr and replenishment deltas are now read from Kodak H-24 Module 8 (Figs. 8-1 to 8-8, 5213) and C-41 push times from Z-131/CIS-211 (§4.4); bleach-bypass retained-silver magnitudes still need a primary measurement. | §4.4 | MOV-35 |
| G-14 | Highlight chroma retention: re-evaluate once G-2/G-3/G-6 land; keep only as a labeled artistic control if still needed. MOV-99 turns its target to white and its weight to 1 over +6 to +9 stops, an artistic stand-in for spectral overlap, so very bright light reaches white and lightness never falls (simply fading retention out made pure primaries darken as they brightened). A spectral-overlap floor was measured from the 500T sensitivities (at the P3 primaries' dominant wavelengths: red layer under green light 0.015, green layer under blue light 0.025; the other overlaps only bounded, ≤ 0.031), but it moved normal exposures too much (P3 primaries ΔE00 max 8.2), so it waits for spectral layer exposure (G-4). | §7 | MOV-99, MOV-23 |
| G-15 | Ground truth for everything above: 250D/500T test, ECN-2, scan (ADX), optionally a 2383 print measured in Status A. | all | MOV-89 |
| G-16 | RA-4 reflection paper print stage: Williams–Clapper 1D internal-reflection LUT (`r_10 = 0.596` at `n = 1.50`) + glossy/matte surface reflection `r_s` + Endura Premier / Crystal Archive curves (§4.3). | §4.3 | MOV-213 |

**Open questions nobody has answered from a primary source yet:** VISION3 base thickness/index; AHU vs rem-jet halation strength (Kodak: AHU "controls halation even more successfully than remjet", no measurement); DIR strengths; Status A spectral tables and the ISO 5-3:2009 Status M table (paywalled; the 1995 Status M table is read, §2.1); whether the 2026 AHU sheets' unchanged curves were re-measured.

---

## Sources

**Opened and checked in this session** (archive and SHA-256 in `docs/STOCK-DATA.md`):
- SMPTE RP 180-1999, *Spectral Conditions Defining Printing Density in Motion-Picture Negative and Intermediate Films* (archived 2006): https://pub.smpte.org/pub/rp180/rp0180-1999_stable2006.pdf
- SMPTE ST 2065-2:2020, *Academy Printing Density (APD) — Spectral Responsivities, Reference Measurement Device and Spectral Calculation*: https://pub.smpte.org/latest/st2065-2/
- SMPTE ST 2065-3:2020, *Academy Density Exchange Encoding (ADX) — Encoding Academy Printing Density (APD) Values*: https://pub.smpte.org/latest/st2065-3/
- SMPTE ST 196:2003, *Motion-Picture Film — Indoor Theater and Review Room Projection — Screen Luminance and Viewing Conditions*: https://pub.smpte.org/latest/st196/
- ISO 5-3:2009, *Density measurements — Part 3: Spectral conditions* (public preview only): https://standards.iteh.ai/catalog/standards/iso/6cdfb60e-5093-43ae-b7a4-7102bd9170bd/iso-5-3-2009
- Kodak H-1-5207 (VISION3 250D), Mar 2022 and Mar 2026; H-1-5203 (50D), H-1-5213 (200T), H-1-5219 (500T), Mar 2026; H-1-5219t (500T), Jul 2015; H-1-2383 (VISION 2383), Mar 2022 and Aug 2026; H-1-2393 (VISION Premier 2393), Sept 1998; H-61b (LAD for VISION Color Print Film). URLs in `STOCK-DATA.md`.
- Kodak, *AHU announcement*: https://www.kodak.com/en/motion/page/ahu-announcement/
- Fujifilm, *Motion Picture Film Manual*, Ref. No. KB-0707E (c. 2007); Fujifilm, *ETERNA 250 product information* (2005). URLs in `STOCK-DATA.md`.
- US 5,965,341 (Kodak, 1999), *Photographic element containing particular coupler combination*: https://patents.google.com/patent/US5965341A/en
- US 5,981,158 (Kodak, 1999), *Photographic element containing a DIR coupler*: https://patents.google.com/patent/US5981158A/en

**Cited from the literature, not opened in this session** (content is standard; chapter/page not checked):
- R. W. G. Hunt, *The Reproduction of Colour*, 6th ed., Wiley, 2004.
- E. J. Giorgianni & T. E. Madden, *Digital Color Management: Encoding Solutions*, 2nd ed., Wiley, 2008.
- T. H. James (ed.), *The Theory of the Photographic Process*, 4th ed., Macmillan, 1977.
- J. C. Dainty & R. Shaw, *Image Science*, Academic Press, 1974.
- F. Hurter & V. C. Driffield, *J. Soc. Chem. Ind.* 9 (1890).
- W. T. Hanson Jr. & P. W. Vittum, "Colored dye-forming couplers in subtractive color photography", *J. Photogr. Soc. Am.* 13 (1947).
- W. T. Hanson Jr. & C. A. Horton, "Subtractive color reproduction: interimage effects", *JOSA* 42 (1952).
- C. R. Barr, J. R. Thirtle & P. W. Vittum, "Development-inhibitor-releasing (DIR) couplers in color photography", *Photogr. Sci. Eng.* 13 (1969).
- C. J. Bartleson & E. J. Breneman, "Brightness perception in complex fields", *JOSA* 57 (1967).
- E. W. H. Selwyn, "A theory of graininess", *Photogr. J.* 75 (1935).
- P. G. Nutting, *Phil. Mag.* 26 (1913).
- C. N. Nelson, adjacency-effect model, *Photogr. Sci. Eng.* 15 (1971).

**Opened for the Dec 2026 cross-check and MOV-211 update** (local copies; not committed):
- Eastman Kodak, *Lunar Photo Study, Phase 4 Final Report*, NASA contract NAS 9-7625, 14 Mar 1969 (NTRS 19690011700), Figs. 55–58 & pp. 145–150.
- W. T. Hanson, Jr., US Patent 2,449,966 (1948), *Colored couplers*, Claims 1–7; W. T. Hanson, Jr., *J. SMPTE* 58 (Mar. 1952), pp. 223–238.
- EP 0 608 958 A1 (Eastman Kodak, 1994), Table I & Ex. 2; EP 0 867 763 A1 (Eastman Kodak, 1998), Table IC & Ex. 2.
- S. Ichijima (Fujifilm), *J. Soc. Photogr. Sci. Tech. Japan* 52(2):145–149 (1989).
- B. Rajkowski & P. Nowak, *Optica Applicata* 28(2):105–113 (1998).
- D. B. Judd, NBS RP1504, *J. Res. NBS* 29(5):329–332 (1942); M. Hébert & R. D. Hersch, *J. Opt. Soc. Am. A* 23(10):2415–2432 (2006), Eqs. 22, 24, 53, 61 & Table 2.
- Kodak, *Processing KODAK Motion Picture Films*, Module 7 (2020) & Module 8 (2011, Figs. 8-1 to 8-8); Kodak Z-131 (2003) & CIS-211 (2005); Kodak Alaris SDS PCD F1661 (2018); Kodak H-188; Kodak E-4050 (Portra 400), E-4051 (Portra 160), E-4070 (Endura Premier), E-4000 (Ektachrome E100), 5242; Fujifilm AF3-0217E, AF3-960E, AF3-0250U2 (Crystal Archive CA), AF3-0212E3 (DPII).
- C. E. K. Mees, *The Theory of the Photographic Process*, 1st ed. (1942), pp. 404–405, 448–449 & Table XLI.
- T. Borer, *Non-linear Opto-Electrical Transfer Functions for High Dynamic Range Television*, BBC R&D WHP 283 (2014); K. E. Spaulding, G. J. Woolfe & E. J. Giorgianni, *PICS* (2000), ROMM/RIMM RGB; ICC.1:2022 (ISO 15076-1); E.-V. Talvala et al., *ACM TOG / SIGGRAPH* (2007); Silva et al., *Heritage* 5(4):3953–3975 (2022).
- AMPAS ACES v1.3 `ACEScsc.Academy.ADX10_to_ACES.ctl`; R. Patterson (AMPAS), *Scanner Metrics for Scanning Negative* (2007); Academy S-2008-002 and TB-2014-005 (Annex C; terms forbid redistribution, qualitative comparison only).
- C. Montmea, *Study of film texture: grain, halation and rendition of details*, master's thesis, ENS Louis-Lumière, 2023.
- Fujifilm leaflets KB-505E (ETERNA-CP 3513DI) and KB-0901E (ETERNA Vivid 500); Kodak H-1-2393t (1998) and H-1-5294 (Mar 2026). URLs in `STOCK-DATA.md`.

**Deliberately not used:** spektrafilm / agx-emulsion (GPL-3.0 code, CC BY-SA 4.0 profiles; MOV-19); the unsourced "ASC: Fuji 3513 gamma 2.6" quote (MOV-15).
