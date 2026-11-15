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
In chromogenic development, oxidized developer couples with a coupler in each layer to form dye in proportion to developed silver; the silver is then bleached and fixed out (ECN-2 for negatives, ECP-2E for prints). **[Book: Hunt; James]** **[Verified: process names, H-1-5207 and H-1-2383]** The characteristic curve $F_i$ measures integral density through the densitometer's spectral product, not dye concentration directly. A spectral model must infer dye amounts from those measurements and the dye spectra, including base and masking couplers (§1.2, §3.3). **[Derived]**

### 3.3 Masking couplers (the orange mask)
Real dyes absorb outside their intended band ("unwanted absorptions"): magenta absorbs some blue, cyan absorbs some green and blue. Printing would then turn those into color errors. Colored (masking) couplers correct this:

- In the green record, the coupler itself is **yellow** (it absorbs blue). Where magenta dye forms, coupler is consumed, so its yellow absorption disappears in proportion to the magenta formed. **[Book: Hanson & Vittum, "Colored dye-forming couplers in subtractive color photography", *J. Photogr. Soc. Am.* 13 (1947); Hunt; Giorgianni & Madden, *Digital Color Management*, 2nd ed., Wiley 2008]**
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
- The strengths $k_{ij}$ are not published. They must be fitted to real-film references (MOV-89) or tuned on charts and labeled **Approximated**.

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
- **Fujifilm ETERNA-CP 3513DI**: characteristic curves in Status A, exposed at 2854 K 1/100 s through SC-41, CC-90Y and CC-60M; **"Curves G and B are shifted 1.0 Log H to avoid overlapping"**. **[Verified: KB-0707E p.53]** Anyone digitizing it must undo that shift; the manual gives the same shift for F-CP (p.47) and 3521XD (p.55). The manual states no gamma. The frequently quoted "ASC: 3513 gamma 2.6" is **not used** here: it was never traced to a primary source (MOV-15).

### 4.4 Lab variations (for MOV-35)
- Push/pull and "skip-bleach" processing "may require more extreme adjustment from the LAD printing condition" (Mar 2022 sheet); the Mar 2026 sheet says instead "Testing is recommended with specialized negative processing techniques (push, pull, 'skip-bleach', etc.)". **[Verified: H-1-5207 LAD section, both revisions]**
- Their sensitometric effect (gamma, Dmin, retained silver adding a neutral density) is not tabulated in the sheets. **[Unverified: magnitudes; needs a lab source or the MOV-89 test]**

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

**[Derived from ST 196 §10.2; the additive-veil form is the standard flare model, Book: Hunt]** Here $D_{\text{vis}}$ is total visual density; subtracting Dmin would instead normalize transmission to a clear print. If a print reaches total visual density 4 ($10^{-4} = 0.0001$), flare near the 0.0016 ceiling can be about 16× larger than its own black transmission. **When flare dominates, it sets the projected black and lifts the shadow tone scale.** Kodak's ≈4.1 Dmax is a Status A chart reading, so using it as visual density is only an estimate. ST 196 provides an upper bound on stray light, not a required flare floor. **[Derived]**

### 5.3 Surround and system gamma
- Film is viewed in a dark surround. A dark surround lowers perceived contrast, so projected images need a higher end-to-end gamma than images viewed in an average surround; Hunt gives about 1.5 for dark, 1.25 for dim and 1.0 for average surrounds. **[Book: Hunt, tone reproduction chapter; Bartleson & Breneman, "Brightness perception in complex fields", *JOSA* 57 (1967)]** **[Unverified: exact figures and page]**
- Emulsion renders for phone and monitor viewing (dim-to-average surround), not a dark theater. A physically correct theater print therefore *should* be adapted for the display (gap G-7). Today that adaptation is implicit in the engine's choice of mid-gray (§7).

---

## 6. Image structure: halation, grain, sharpness

### 6.1 Halation and anti-halation layers
- **Mechanism.** Light that passes through the emulsion into the base can reflect at the base/air (or base/backing) interface and re-expose the emulsion from behind, spreading a glow around bright points. Light hitting the back surface beyond the critical angle $\theta_c = \arcsin(1/n)$ is totally internally reflected; for a base of index $n \approx 1.5$, $\theta_c \approx 42°$, so the reflected light lands in a ring of radius about $r \approx 2t\tan\theta$ for base thickness $t$. **[Book: James; geometry Derived]** **[Unverified: the refractive index and thickness of VISION3 acetate base; the sheets do not state them]**
- **Color.** The layer nearest the base receives the reflected light first, and the blue and green parts are largely absorbed on the way down, so halation on color negative is red/orange. **[Book: James, Hunt]** Kodak's ECN-2 manual gives the camera-negative structure top to bottom: surface overcoat, UV, blue, yellow filter, green, interlayer, red, AHU layer, subbing layer, support, anti-static protective layer. **[Verified: Module 7A, 2026]** (Kodak, *Processing KODAK Motion Picture Films*, Module 7A, Process ECN-2B, ©2026, "Film Structure"; https://www.kodak.com/content/pdfs/motion/Processing-KODAK-Motion-Picture-Films-Module-7A.pdf, SHA-256 050dda1126be8c8bcaae2d0809e1a7a84ed54fde94a0a36bd1b1daf82a84a3c9.) So the red layer sits directly on the AHU layer, and the yellow filter stops blue light above the green and red layers.
- **Rem-jet → AHU.** The Mar 2022 VISION3 sheets: "acetate safety base with rem-jet backing". **[Verified: H-1-5207 2022]** The **Mar 2026** sheets for 50D, 250D, 200T and 500T: "An Anti-halation undercoat replaces the traditional remjet backing layer", base "acetate safety base". **[Verified: H-1-5203/5207/5213/5219, Revised 3-26]** Kodak's AHU page calls it "a new VISION3 Camera Negative Film structure – without remjet backing… an Anti-Halation Undercoat layer". **[Verified: kodak.com/en/motion/page/ahu-announcement]** Kodak's filmmaker talking points describe the AHU as a "gel-based layer" that "contains silver" whose density is "removed in processing", and say it "performs equally" to rem-jet. **[Verified: AHU talking points, May 2025]** (Kodak, "VISION3 AHU Camera Negative Films — Talking points for Filmmakers", May 2025; a Kodak document hosted by a reseller: https://www.freestylephoto.com/static/pdf/product_pdf/kodak/Kodak_AHU_FilmMaker_Talking_points.pdf, SHA-256 0d8e9aa6904f977a53745a4a3c2979f72035f973b697ea46f3d3a1f5c47d3e27.) Neither the sheets nor the talking points give a halation measurement for either design. **[Unverified: AHU vs rem-jet halation strength]**
- **The 2026 sheets reuse the 2022 charts byte for byte** (MTF, granularity, sensitometry, spectral sensitivity, dye density) for 250D and 50D. **[Verified: SHA-256 of extracted chart images]** So either the AHU change does not alter the published curves, or the curves were not re-measured. We cannot tell which. **[Unverified]**
- **Print film** has its own antihalation layer "coated under the emulsion" plus absorber dyes that reduce intragrain light scatter, "further reducing halation". **[Verified: H-1-2383]** Treating print halation as negligible is an engineering assumption, not a measured bound. **[Unverified: magnitude]**
- **No backing (e.g. rem-jet removed by the user or a reseller):** strong red halation. This is widely observed but we have no primary measurement. **[Unverified: magnitude]**

**Derived profile (single bounce, no backing; `Tools/halation-kernel`).** **[Derived]** Light entering the base is Lambertian; it returns at $r = 2t\tan\theta$ with unpolarized Fresnel reflectance $R(\theta)$ below $\theta_c$ and total internal reflection above. Per unit light entering the base, the irradiance on the emulsion is

$$
h(r) = \frac{R(\theta)\cos^4\theta}{4\pi t^2}, \qquad r = 2t\tan\theta .
$$

For $n = 1.48$ (cellulose triacetate, textbook value) the returned fraction is $F = 0.584$ (TIR 0.543, Fresnel 0.041), the edge sits at $r_c = 1.833\,t$, and the tail is heavy: 50% of the returned energy lies within $3.1\,t$ and 90% within $8.0\,t$. An absorbing undercoat of normal density $d$ between emulsion and base is crossed twice, attenuating by $10^{-2d/\cos\theta}$: $d = 0.5$ leaves 1.85% of the energy and pulls it toward the centre (50% within $2.1\,t$). Not modelled: multiple bounces, the emulsion's own thickness and scatter, absorption in the base. **[Unverified: base index and thickness for VISION3; $t = 140$ µm is an estimate]**

**What the engine does (MOV-32, MOV-102).** **[Approximated]** Layer exposure $E = \max(M p_s, 0)$ (the film's sensitivity rows applied to the scene light after the Color control's saturation, before the exposure control) is blurred by a 3-Gaussian fit of $h$ (one negative weight; max encircled-energy error 0.062) into the glow $G$ (blurs narrower than 4 reduced pixels use exact sampled-Gaussian taps, because Core Image's blur is up to 1.2% too wide there, which the near-cancelling pair amplifies). Inside the film kernel each layer, at exposure $E$ after the exposure control and saturation, gets $E' = (E + k\,G\,2^{EV})/(1+k)$ ($G \ge 0$; scaling $G$ by $2^{EV}$ makes it commute with exposure, and adding it after saturation keeps the Color control from re-tinting it): dividing by $1+k$ keeps uniform patches unchanged, because film speed is measured on uniform patches that already include their own halation. $k = $ amount × 0.1 × $F$ × backing for red, × the stock's green share for green (**ESTIMATED, artistic**: the green layer sits above the red; chosen by eye, not measured, because in night photographs on negatives with the backing removed halos around point lights are saturated red discs with a white core. The default is 0.1: at 0.25 the unbacked halo at amount 1 turned orange-yellow next to the source. The tungsten stock (Tungsten 800 only) sets 0.03 (`rendering.halationGreenShare`), by eye against the owner's night scans (MOV-148): at 0.1 its unbacked halos boosted by the clipped-highlight estimate read yellow-orange, at 0.03 red around a near-white core), 0 for blue (the yellow filter). The amount is the share of exposing light that reaches the base, 0…0.1 at the slider's ends (`Halation.maxScatterShare`), calibrated to the owner's film below. The backing return is 1 for none and 0.05 for both rem-jet and undercoat (estimated; Kodak says only "performs equally"). The engine reuses the unbacked profile shape for every backing, an approximation: the undercoat result above says a real absorber pulls the glow inward. The image's long edge is mapped to a 24.89 mm full-aperture gate (gauges are MOV-31).

**Halation amount, calibrated to the owner's film (MOV-148).** Physics (derived): the base's Fresnel/TIR return 0.584 and the single-bounce kernel shape. Calibrated to the owner's film: the amount (0…1) is the share of exposing light that scatters into the base, 0…0.1 (`Halation.maxScatterShare`), so k_red = amount·0.1·0.584·backing (≈ 0.029 at Tungsten 800's 0.5, unbacked); Tungsten 800 uses scatter share 0.05, spread 0.4, green share 0.03 and a lamp estimate of 5.25 stops. Artistic: the lamp-energy estimate itself. Why: at the old mapping (k_red = 0.584·amount) the halation applied to all scene light lay as a red veil over the whole photo: far from any clipped core (over 2 mm) the red change against no halation was p90 7–18 codes on the night scenes and the daylight café, where the owner's film shows an edge fringe from ordinary light of median 2 codes over 100 frames, the same as the scene noise of a no-halo render (ours added +11 to +15). At share 0.05: far field median 0 and p90 1–2 codes (195732, 194855, 195900, the daylight café); lamp halos (red added against no halo) at 5 / 6 / 7 stops peak 33–69 / 50–57 / ≈61–92 codes with half-width 0.30–0.35 mm, and at the chosen 5.25 stops peak 32–50 codes, against the film's p25–p75 of peak 38–107 codes and half-width 0.15–0.45 mm (the lead's measurements, full size). With k this small, E′ = (E + k·G)/(1+k) still leaves uniform fields unchanged and the normalisation is negligible; visible halos come only from sources far above diffuse white, i.e. lamps through the clipped-highlight estimate. Tests (`HalationCalibrationTests`): the slider maps to the scatter share; a mid-gray field beside a 2× brighter unclipped one changes red by at most 2 codes at the edge (measured 0.8); a clipped lamp on dark ground keeps a halo within the film's range (measured peak 57 codes, half-width 0.22 mm).

**Tungsten stock's halo width (`rendering.halationSpread` 0.4; ARTISTIC calibration to the owner's 800T scans, MOV-148).** Measured as the red the halation adds (a render minus the same render without halation) around isolated lamps on dark ground in 5 of the owner's 800T film frames: half-width 0.25–0.50 mm (median 0.35), 10%-width 0.40–0.85 mm, peak red excess 37–141 codes (median 90). At the estimated 140 µm base the derived single-bounce profile gave half-widths of 0.70–0.80 mm and 10%-widths of 0.95–1.45 mm at the clipped-highlight estimate's 4 stops, about 2× wider than the scans. Scaling every Gaussian's sigma by 0.35–0.5 (shape and weights unchanged) matches the scan widths; 0.4 is used. Either the base estimate or the single-bounce model is off; that is unresolved (G-8). The default stock keeps the derived widths (spread 1, bit-identical).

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

**Reading the datasheet (`Tools/grain-reference/granularity`).** **[Derived from the Verified H-1-5207 charts]** The granularity chart's x axis is not the sensitometric chart's camera-stop axis, and Kodak notes the two charts "are produced on different equipment". Aligning the granularity chart's own characteristic curves with the sensitometric curves puts 18% gray at chart x = 2.557 ± 0.07 with a scale of 0.86 (rms 0.016 D): the granularity chart's curves are ~15% steeper. The engine follows Kodak's reading procedure (density → characteristic curve → σ_D), i.e. chart x = 2.557 + 0.86·log E; reading x as true log exposure instead changes σ_D by up to ~13% at camera stops −4…+4. Reading uncertainties: line half-width ±1.7% in σ; below about −2.9 stops the red and green lines cannot be told apart (assigned by keeping green above red, as on the labelled side; swapping changes σ by up to ~13%); from about −2.5 to +0.5 stops the two print as one line and get the same value. Table: 8 knots shared by the three layers, piecewise linear in σ_D, max error 5.2% against the trace.

**Boolean-model reference (`Tools/grain-reference/boolean-model`).** **[Derived]** A clean-room simulation of opaque disks at Poisson positions (Newson, Delon & Galerne 2017, from the paper's description) with grain radius 0.5 µm, a test parameter and not a film measurement. Selwyn's law from the simulated 48 µm σ is within 4.1% of the simulated pixel σ for p ≥ 6.2 µm and 7–10% high at p = 3.1 µm (first-order aperture correction $1 - 8\langle h\rangle/(2\pi p)$). Nutting's $\sqrt{D}$ law understates granularity once grains overlap: Boolean/Nutting σ = 1.08×, 1.28×, 1.70× at D = 0.3, 0.8, 1.5. The density noise power spectrum is flat to ≈50 cycles/mm and falls to half at ≈535 cycles/mm, far beyond any pixel the engine renders (a 4032 px frame is 81 cycles/mm at Nyquist).

**What the engine does (MOV-30).** **[Approximated]** Each negative layer's density gets $\sigma_i\,n_i$ before printing, with $n_i$ independent unit-variance noise per pixel and layer (a scaled sum of four uniforms from an integer hash, pcg4d, so every device draws the same values; excess kurtosis −0.3) and $\sigma_i = \text{amount}\cdot\sqrt{\pi}\,24/p\cdot\sigma_{48,i}(\log E_i)$: the H-1-5207 table at that layer's log exposure relative to 18% gray (after the exposure control), scaled by Selwyn's law to a square pixel of side $p$ = 24.89 mm / long edge. The engine's density frame is generic (G-1), so σ is indexed by exposure, not by the engine's own density. Amount 1 is the datasheet's granularity on the assumed frame; lower values are an artistic reduction (equivalently a wider frame). At size 1 the noise is white at the pixel scale, so previews and exports share the same noise power per film area, $W(0) = \sigma_{48}^2\,\pi\,24^2$; **size** $s$ multiplies σ by $s$ and blurs the noise with an exact Gaussian of $s \cdot 0.87$ µm on the film (one kernel summing re-hashed neighbours) (skipped below 0.25 px, where a neighbour's tap is under $e^{-8}$). The blur keeps the noise's power at zero frequency, so $W(0)$ becomes $s^2\,W(0)$: by Selwyn's law the granularity of a frame $s$ times narrower (×1.75 ≈ 14.2 mm wide, ×2 ≈ Super 16, 12.5 mm), at every aperture wider than a clump, in previews and exports alike. **[Derived]** The clump width is **[Artistic]**: chosen so a clump covers $s^2$ pixels at 48 MP, as look-reviewed; real dye clouds are smaller. **Color** $c$ keeps the P3-luminance part $Y = \mathbf{w}\cdot\delta\mathbf{D}$ of the layers' density fluctuation and scales the rest, $\delta\mathbf{D}' = Y + c(\delta\mathbf{D} - Y)$ **[Artistic]**: the layers' noise is nearly independent (measured display r(R,G) 0.10, r(G,B) 0.17 at $c = 1$), and scans look less colored than that because vision's chroma acuity is low and scanners reduce color noise; the luminance weights are a perceptual approximation of how each layer's density reaches display luminance. Defaults amount 1, ×1.75 and 30% (`docs/DECISIONS.md`, 14 Nov 2026); print and scan sharpness are MOV-34. Highlight chroma retention's neutral response gets the same density offset; display-referred photos get grain in the edited print only, so zero edits with grain 0 still reproduce the photo. Not modelled: the print's own granularity (the 2383 sheet states no aperture), dye-cloud structure and any grain spectrum, Selwyn's error at small pixels (+7–10% at 8064 px for 0.5 µm grains), and the noise shape beyond its variance.

### 6.3 Sharpness: MTF and adjacency
- Kodak publishes MTF ("Response %" vs cycles/mm) per layer: 250D at 5500 K Status M; 2383 at 3200 K Status A with a "35% Modulation Target". **[Verified: chart labels]** The negative's red record falls off first; on the print, blue falls off first. **[Verified by the earlier review]**
- **Cascading:** $M_{\text{system}}(f) = \prod_k M_k(f)$ for linear stages (camera lens, negative, printer, print, projector lens). **[Book: Dainty & Shaw]** Film is not linear in exposure, so this holds only for small modulations. **[Book]**
- **Gaussian fit:** if a layer's MTF is modeled as $M(f) = e^{-2\pi^2\sigma^2 f^2}$, its 50% frequency $f_{50}$ gives $\sigma = \sqrt{\ln 2 / (2\pi^2)}/f_{50} \approx 0.187/f_{50}$ (σ in mm if $f$ in cycles/mm). **[Derived]**
- **Adjacency (edge) effects.** Developer exhaustion and inhibitor diffusion near edges make dense areas denser at their borders and thin areas thinner, so measured MTF can exceed 100% at low frequencies (Kodak's MTF axes run to 200%). **[Book: James; Dainty & Shaw]** A linearized model:

$$
D'(x) = D(x) + a\,\big(D(x) - (h * D)(x)\big)
$$

  with $h$ a normalized kernel the width of the chemical spread. **[Book: form after Nelson, *Photogr. Sci. Eng.* 15 (1971); Unverified: citation details]** This is an unsharp mask *in density*, which is what MOV-33 should implement, not in display RGB.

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
| Halation | red/green layer exposure blurred by a 3-Gaussian fit of the single-bounce profile, scaled by base thickness (140 µm) over a 24.89 mm frame; $E' = (E + kG)/(1+k)$ on the layer exposure inside the film kernels; backing none / undercoat / rem-jet (`Halation.swift`, kernels `halationSource`, `halationMix`, `filmSystem`) | **Approximated** | Mechanism and kernel shape derived (§6.1); return 0.584 and kernel shape derived; amount = scatter share 0…0.1 calibrated to the owner's film (§6.1); magnitudes estimated ( green share 0.1, the tungsten stock 0.03 (artistic, by eye against scans, MOV-148), backing return 0.05, base thickness); one shape for all backings; the tungsten stock's widths × 0.4 (artistic, calibrated to the owner's 800T scans, §6.1); single bounce (G-8, MOV-31). |
| Grain | per-layer negative density noise $\sigma_i n_i$, σ from the H-1-5207 granularity table at each layer's exposure, Selwyn-scaled to the pixel on a 24.89 mm frame, white noise blurred into clumps for size > 1, color part scaled (`Grain.swift`, kernels `grainNoise`, `filmSystem`) | **Approximated** | Magnitudes from the datasheet (digitized, read by density); frame assumed; size keeps a narrower frame's low-frequency granularity, clump width artistic; color scale artistic; print granularity omitted; amount below 1 is artistic (§6.2, G-9, MOV-31). |
| Sharpness / adjacency | none | **Missing** | G-10, G-11 (MOV-34, MOV-33). |
| Stock choice | `FilmStockChoice`: the default (250D fit) or the tungsten stock (`tungsten-500.json`, the 500T fit), same print and rendering choices (`FilmLook.tungstenStock`) | **Approximated** | As the negative H&D and printing-density rows above, for the 500T fit (residuals in ENGINE.md, "Fitting stocks"). Display-referred estimation stays on the default stock. |
| Film colour balance | a tungsten stock's `colorBalanceKelvin` 3200 becomes the RAW develop's white balance when the user sets none (`Adjustments.developWhiteBalance`) | **Approximated** | A von Kries-style adaptation in Apple's camera space, not the negative's spectral sensitivities under the scene's light (G-4). Non-RAW inputs keep their baked balance. |
| Rating (500 rated 800) | `ratingStops`: the negative gets 2^rating the light; printer lights move by ΔP_c = D_c(rating·log10 2) − D_c(0) so mid-gray prints the same (`FilmModel.ratingPrinterLights`) | **Modeled** (mechanism) | Underexposure into the fitted toe, printed to a normal mid-gray: lighter, flatter shadows and more grain follow from the curves. Push-processing contrast changes are not modelled: no source (G-13). |
| Clipped-highlight energy | halation source p + (2^stops − 1)·s·c, c = p·w taken at full resolution and resized with the image, w = smoothstep(0.85·clip, clip, max rgb), clip = the input's clip level, s = 1 − smoothstep(0.08, 0.3, min(max rgb / clip, 1) blurred over 10 base thicknesses) (`Halation.highlightEnergySource`) | **Artistic** | Sensor clipping destroys the radiance a lamp has on film (estimated 10–17 stops over mid-gray, from a lamp's ~10^4–10^5 cd/m² against lit night surfaces at ~1–10 cd/m², not measured; night phone RAW clips at 3–4); the stops are chosen by eye against scans. Heuristic: only clipped sources on dark surroundings (lamps) get the boost; clipped clouds and walls in bright surroundings none. Affects the glow only. |
| Scan toning | multiplicative cool shadows and warm highlights (gains of luminance ≈ 1, black stays black) and a scanner black point on the display-linear print (`ScanToning`, kernel `scanToning`) | **Artistic** | The look of a typical lab scan of night film, by eye against the owner's scans; no scanner is modelled. |
| Light leak | layer exposure added to the exposed scene from a table of causes (gate seal, back not closed, wound roll repeating every π·d, loading band and fog near the ends of the roll, base piping, front pinhole), each light past a straight source edge with a hard penumbra and a tail falling away from it; back-side light exposes the layers in shares that rise with its own exposure, (1, 0.04, 0.001) faint to (1, 0.45, 0.05) strong (`LightLeak`, kernel `lightLeak`) | **Artistic** (geometry, weights, roll diameters, the rising shares, fog raggedness); **calibrated** (shares, peak and amount curve, against the owner's measured leak colors); **measured** (penumbras 0.8–2.3 mm, loading band widths) | The mechanism is real: fogging light adds exposure from behind the base, faint light exposes the red layer first, and the yellow filter shields blue. The rising green share stands in for the layers' different thresholds; there is no spectral model of the leak light or the antihalation layer. |

---

## 8. Gap list

Ordered roughly by impact on the look. Each gap names the E2 issue that owns it.

| ID | Gap | Physics section | Issue |
| --- | --- | --- | --- |
| G-1 | Define the negative's density frame: fit negative curves in Status M from the sheets, then fit a per-stock conversion to printing density (APD) from dye spectra; test whether 3×3 plus offset is sufficient (RP 180 §3; ST 2065-2 NOTE 3). **Computed (MOV-88, digitized datasheet spectra):** for 250D a colour-fitted Status M → APD 3×3 (fitted over the neutral scale and a 9×9×9 dye-amount lattice) leaves up to about 0.02 D (green) on the neutral scale (0.004/0.020/0.005 D, R/G/B) and about 0.095 D at the extreme corners of the dye lattice (lattice RMS 0.004/0.018/0.005, max 0.018/0.095/0.023 D). An offset lowers the neutral-scale figure to about 0.013 D (green) and leaves the lattice within 0.002 D of the same. A 3×3 fitted to neutrals alone reaches 0.003 D on neutrals but misses colours by up to about 0.84 D, so it is useless for colours. For 500T the colour-fitted figures, with and without offset, are within 0.005 D of these. The engine's matrix is from dye amounts instead, PD ≈ P·c + b with the neutral scale weighted 10: neutral scale within 0.004/0.006/0.002 D, lattice RMS 0.006/0.024/0.012 D (max 0.025/0.125/0.047 D); the printer lights absorb b. The largest misses are green at strongly colored corners; whether that matters for images is open. The engine uses this matrix since MOV-25, on dye amounts from the fitted toe-and-shoulder negative. APD straight-line gammas (250D) 0.506/0.578/0.524 against Status M 0.476/0.558/0.538. | §1.3, §2.2–2.3, §4.1 | MOV-25, MOV-88 |
| G-2 | Negative dye set: unwanted absorptions + masking couplers, reconstructed from the "Minimum Density" and "Midscale Neutral" spectra on H-1-5207. **Computed (MOV-88):** the net dye curves plus Minimum Density reproduce the midscale neutral within 0.027 D (250D) and 0.016 D (500T) at 10 nm, 400–700 nm, and the chart's lowest Status M densities within 0.035 D; printing density per unit dye (the engine's P matrix, residuals in G-1) in §3.3. Used by the engine since MOV-25 (as the printing-density matrix). Open: the hold-end assumption below the dyes' traced spans moves APD by up to 0.1 D and RP 180 blue by up to 0.6 D at high density. | §3.3 | MOV-88, MOV-17 |
| G-3 | Interimage: neutral-preserving density coupling (§3.4 equation) plus a local edge term; fit $k_{ij}$ to real film. | §3.4 | MOV-27 |
| G-4 | Spectral layer exposure from scene spectra × Kodak spectral sensitivities (note the density criterion they are defined at). | §1.1, §1.3, §3.1 | MOV-22, MOV-23, MOV-16 |
| G-5 | Tone refit together: printing-density negative (done for the negative, MOV-25: fitted 250D curves and APD matrix, print gammas rebalanced per channel at the old overall level) + 2383 print (≈2.8 slope near LAD, 3.3–3.7 midscale) + flare. Fitting the print alone over-contrasts. | §1.1, §4, §5.2 | MOV-5 |
| G-6 | Spectral print + projection: print dyes (xenon-normalized) × xenon 5400 K SPD × observer, flare $0 \le f < 0.0016$, adaptation to the display white. | §4.3, §5.1–5.2 | MOV-26, MOV-17 |
| G-7 | Display adaptation: decide and document how a dark-surround theater print maps to a phone/monitor (system gamma, mid-gray 0.17 vs LAD 0.11). | §5.3, §7 | MOV-5 (decision), MOV-9 (output transforms) |
| G-8 | Halation: done in v2 (red-layer source, derived base-thickness kernel, backing switch, exposure order). Open: measured backing strengths, per-backing profile shape, VISION3 base thickness and index, gauges. | §6.1 | MOV-32, MOV-102, MOV-31 |
| G-9 | Grain: done in v2 (per-layer negative density noise from the H-1-5207 $\sigma_D$ curves at 48 µm, Selwyn-scaled to the pixel, through the print). Open: print granularity (no aperture stated), gauges, a measured density frame (G-1) so σ can be read by density, Selwyn's error at small pixels. | §6.2 | MOV-30, MOV-31 |
| G-10 | Per-layer MTF from Kodak curves (negative and print), applied in exposure/density at the right stage. | §6.3 | MOV-34 |
| G-11 | Adjacency effect as an unsharp mask in density. | §6.3 | MOV-33 |
| G-12 | ADX/APD interoperability: accept ADX16/ADX10 scans as negatives and expose the negative stage in APD. | §2.3 | **No issue yet (proposed)** |
| G-13 | Lab controls with physical meaning: push/pull, print density (points), bleach bypass (retained silver). Magnitudes need a source. | §4.4 | MOV-35 |
| G-14 | Highlight chroma retention: re-evaluate once G-2/G-3/G-6 land; keep only as a labeled artistic control if still needed. MOV-99 turns its target to white and its weight to 1 over +6 to +9 stops, an artistic stand-in for spectral overlap, so very bright light reaches white and lightness never falls (simply fading retention out made pure primaries darken as they brightened). A spectral-overlap floor was measured from the 500T sensitivities (at the P3 primaries' dominant wavelengths: red layer under green light 0.015, green layer under blue light 0.025; the other overlaps only bounded, ≤ 0.031), but it moved normal exposures too much (P3 primaries ΔE00 max 8.2), so it waits for spectral layer exposure (G-4). | §7 | MOV-99, MOV-23 |
| G-15 | Ground truth for everything above: 250D/500T test, ECN-2, scan (ADX), optionally a 2383 print measured in Status A. | all | MOV-89 |

**Open questions nobody has answered from a primary source yet:** VISION3 base thickness/index; AHU vs rem-jet halation strength (Kodak: "performs equally", no measurement); DIR strengths; Status A spectral tables and the ISO 5-3:2009 Status M table (paywalled; the 1995 Status M table is read, §2.1); whether the 2026 AHU sheets' unchanged curves were re-measured.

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

**Deliberately not used:** spektrafilm / agx-emulsion (GPL-3.0 code, CC BY-SA 4.0 profiles; MOV-19); the unsourced "ASC: Fuji 3513 gamma 2.6" quote (MOV-15).
