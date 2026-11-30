# Highlight truth from HDR panoramas (MOV-158)

Offline research tooling only; never shipped. It answers: in real scenes, how many stops above a phone
sensor's clip are lamps and daylight highlights, and how many stops darker must a second "dark frame" be
to measure them?

## Data and licence

- Source: Poly Haven HDRIs. Licence checked 2026-11-16 at https://polyhaven.com/license: "Our assets are
  all licensed as CC0". No attribution needed; we record provenance anyway.
- Location (never committed): `~/Documents/Emulsion Research/hdr-truth/polyhaven/`. The manifest with URL,
  bytes and SHA-256 per file is `~/Documents/Emulsion Research/hdr-truth/polyhaven-manifest.json`.
- URL pattern: `https://dl.polyhaven.org/file/ph-assets/HDRIs/hdr/4k/<id>_4k.hdr` (all 4k, 22–28 MB each,
  360 MB total).
- Night/indoor ids: `street_lamp`, `warm_bar`, `cobblestone_street_night`, `warm_restaurant_night`,
  `metro_noord`, `christmas_photo_studio_01`, `vignaioli_night`, `modern_buildings_night`, `hansaplatz`,
  `unfinished_office_night`.
- Daylight ids: `kloofendal_38d_partly_cloudy`, `bloem_olive_house`, `abandoned_parking`, `chapel_day`.
- Downloaded files are untrusted data: the script only parses them as numbers. Run Python with `-I`.

## Run

```bash
python3 -m venv <venv> && <venv>/bin/pip install -r Tools/highlight-truth/requirements.txt
<venv>/bin/python -I Tools/highlight-truth/measure_hdri_highlights.py \
    --data "$HOME/Documents/Emulsion Research/hdr-truth/polyhaven" --out <dir>
```

Prints a text report and writes `<dir>/regions.json` (constants, per-file sanity, summary, one row per
clipped region). About two minutes on a Mac. Numbers only; no images are written.

## Method

1. **Reader.** A minimal Radiance RGBE reader (flat and new-style RLE scanlines, `-Y H +X W` only), decoded
   as Radiance's `colr_color` does: `(mantissa + 0.5) · 2^(exponent − 136)`. Values are relative radiance.
2. **Views.** Perspective views like a phone main camera: 24 mm-equivalent on a 36 mm-wide frame
   (horizontal FOV 2·atan(18/24) = 73.7°), 4:3, 1024 × 768 px (the engine's highlight map is at most
   1024 px wide). Yaw 0, 45, …, 315°; pitch 0°, plus pitch +20° for night/indoor scenes, where lamps sit
   above the horizon. Each output pixel is the mean of 3 × 3 bilinear samples. An output pixel (0.072°)
   is finer than a source pixel (0.088°), so small lamps are not aliased; a source smaller than one
   output pixel has its peak averaged over the pixel while its energy is kept.
3. **Luminance.** Rec.709 weights (0.2126, 0.7152, 0.0722). *Assumption:* the files carry no `PRIMARIES`
   header, so they are taken as linear Rec.709/sRGB primaries (Radiance's default and Poly Haven's usual
   workflow; not verified from a Poly Haven document).
4. **Metering** (both reported). *mean*: scale k so that `mean(min(k·Y, C)) = 0.18`, solved by bisection
   (the function is monotone in k). *log-mean*: geometric mean of k·Y = 0.18 · 2^-1; luminance floored at
   2^-16 × the view's median before the log. *Assumption:* a typical average-scene key sits about a stop
   under 18 %; no phone's actual meter is modeled.
5. **Clip.** C = 0.18 · 2^3.5 = 2.04 on the brightest channel (MOV-148 measured night iPhone DNGs clipping
   about 3–4 stops over mid-gray). One clip model for every scene.
6. **Regions.** Pixels with max channel ≥ 0.9 · C, 8-connected (scanline runs + union-find). Regions whose
   peak stays under C (nothing lost) are dropped. Per region: area (px and share of frame), equivalent
   radius in mm on the 36 mm frame, energy-weighted stops over the clip `log2(Σ T_max / Σ min(T_max, C))`,
   peak stops `log2(max T_max / C)`, chromaticity (R:G:B of Σ T), class *compact* (< 0.05 % of the frame),
   *medium* (< 1 %), *extended* (≥ 1 %). The same lamp can appear in overlapping views (45° steps, 73.7°
   FOV) and is then counted once per view.
7. **Dark frame.** For N = 3…10 stops under: (a) the share of regions, and of lost (over-clip) energy,
   whose peak fits under the dark frame's own clip with 2 % margin (`peak ≤ 2^N · C · 0.98`), and (b) the
   share of lost energy the dark frame recovers when it clips too (`Σ min(T, 2^N·C·0.98) − Σ min(T, C)`),
   per region (≥ 90 % counts as measured) and over the group.
8. **Measured vs assumed.** Error of a constant 8.8 stops (the current look's default) against each
   region's energy-weighted truth; positive means the constant over-boosts. The current rule also has
   evidence terms that are not modeled here, so this is the error of the constant alone, not of the
   shipping rule.
9. **Sanity.** Per file: max value, number of pixels within 0.5 % of the max (≥ 9 flags a plateau, i.e. the
   HDRI itself clipped; its regions are then marked as lower bounds), and dynamic range `log2(max / median Y)`.

## Limits

- Relative radiance only; the panoramas are resampled; one simulated meter pair and one sensor clip model.
- The HDRI capture may itself clip the sun or small filaments; the plateau test catches only a flat top,
  not a merged bracket that rolled off.
- Pitch 0° / +20° views with a 55° vertical FOV do not include the sun in these daylight scenes, so the
  daylight numbers are sky, cloud and sunlit-surface highlights, not the solar disc.
- No lens flare or veiling glare: a real lens spreads lamp light into the surround, which a real dark
  frame would also record. No sensor noise, so the dark frame's shadow noise is not modeled.
- Per-pixel peaks are at 1024 px; at full sensor resolution small sources peak higher.
- Small sample. In the 2026-11-16 run, `abandoned_parking` and `kloofendal_38d_partly_cloudy` produced no
  clipped region in any view (their brightest content is the out-of-frame sun), so daylight rests on
  `bloem_olive_house` and `chapel_day`. `unfinished_office_night` has only 7.8 stops of range (max 69 vs
  median), so it contributes few regions. No file tripped the plateau flag.

## Views for render proofs

`export_views.py` writes the views the engine renders in `HDRISceneRenders` (opt-in suite in
`Packages/EmulsionCore/Tests/EmulsionCoreTests`): per panorama, the views above (same yaws, pitches, 24 mm-equivalent
4:3 projection) that clip, ranked at 1024 px by the light lost over C with the *mean* meter; at most 4 per panorama
(night: most clipped energy; daylight: the 2 with most clipped energy, then the largest clipped area). Each is
re-projected at 2048 × 1536, metered again (*mean*, so mid-gray is 0.18) and written as raw little-endian float32 RGB,
linear Rec.709/sRGB primaries, top row first (`<id>_y<yaw>_p<pitch>.f32`), with `views.json` (size, clip level, file,
scene class night/daylight, exposure scale).

```bash
<venv>/bin/python -I Tools/highlight-truth/export_views.py \
    --data "$HOME/Documents/Emulsion Research/hdr-truth/polyhaven" \
    --out "$HOME/Documents/Emulsion Research/hdr-truth/views"   # --out (or EMULSION_HDRI_OUT) is required
(cd Packages/EmulsionCore && EMULSION_HDRI_VIEWS="$HOME/Documents/Emulsion Research/hdr-truth/views" \
    EMULSION_HDRI_RENDER_DIR="$HOME/Documents/Emulsion Review/renders/MOV-158-measured-vs-estimate" \
    swift test --filter HDRISceneRenders)
```

The suite captures each view through `SimulatedSensor` (clip C, noise on) with dark frames 5 and 10 stops under,
builds the measured map, renders Night Glow and Tungsten 800 at halation 0, with the estimate and with the map, and
prints rims per clipped region and class against the owner's film (FILM-THEORY §6.1). `EMULSION_HDRI_RENDER_DIR`
adds JPEGs and contact sheets; `EMULSION_HDRI_VIEW_FILTER=<text>` keeps only matching views. About a minute per view.
Views, renders and sheets stay local: never commit them or put them on a proof branch (numbers only).

*Limit:* a 2048 px view of a 4k panorama is upsampled about 2.4× at its centre (a source pixel spans 0.088°, an output pixel 0.036°),
so lamp cores are softer and their peaks lower than in a real 48 MP capture; energy is conserved. The panoramas also
carry their own capture's lens glare (star spikes), which clips in the simulated main frame.
