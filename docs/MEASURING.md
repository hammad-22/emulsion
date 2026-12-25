# Measuring renders against film scans

`emulsion-measure` measures a folder of reference scans and a folder of renders the same way and reports the gap (MOV-175). It is an offline tool, `Packages/EmulsionCore/Sources/EmulsionMeasure`; no app links it.

```bash
cd Packages/EmulsionCore
swift run -c release emulsion-measure --reference <scans> --render <renders> --out <dir> [--frame-width-mm 36]
```

It writes `scan-gap-report.json` (every number, per image and pooled, with the settings) and `scan-gap-report.md` (the gap table). Reports hold numbers and file names, never pixels. References are local and look-only: keep the scans and the `--out` folder outside the repository.

## What is measured
Values are Display P3 display codes, 0–255, decoded at 16 bits.

- **Scale.** The long edge of every image is taken as `--frame-width-mm` of film. Grain RMS depends on the pixel's size on the film, so for grain, tone and color every image, the smallest included, is filtered down in linear light to one pitch: the smallest long edge among them divided by 1.5 (a Gaussian, σ 0.6 of a new pixel, which passes the same share of the grain at any ratio). The pitch is in the report's settings line. One small file lowers the resolution of the whole report. Crops don't fit this rule: compare whole frames.
- **Grain**, in 32 px tiles. A tile counts when it has little slope, even variance across its quadrants and at most 1% of its light from pixels with a clipped channel. Even texture passes those checks and only adds to the RMS, so the tiles of each zone are sorted by brightness, split into groups of 16 or more neighbors, and only the quietest quarter of each group is measured. A zone with under 4 flat tiles is left out. Picking the quietest tiles reads low, and more so for coarse grain (19% for clumps of σ 2 px), so the RMS is corrected in each zone from its grain's own spectrum: on synthetic grain it is then within 4% up to σ 1.5 px and 7% at σ 2 px. After removing a plane from each tile:
  - RMS in codes and in print density (−log10 Y), by zone too (luma under 64, 64–192, over 192);
  - skew of the luma residual;
  - color share: RMS of R − G and B − G over the luma RMS;
  - the radial noise power spectrum (Hann window), and its high-to-low ratio. The filter lowers this ratio, so compare it between folders, not with 1 for white noise.
- **Halation**, at each image's own pitch, in mm.
  - A source is at least 4 connected pixels of luma 245 or more. Connected pixels down to 225 count toward its size: an area over 5% of the frame is a sky or a wall, and one with under 5% of its pixels at 245 is a pale surface with grain, not a lamp.
  - Around each source, the median red excess R − (G + B)/2 in 0.025 mm bins from its edge, less its median 0.85–1.2 mm out. Pixels nearer another source, or nearer a sky, don't count. A source left with under 30 background pixels is found but not measured.
  - It is haloed when the excess within 0.6 mm peaks at 10 codes or more, and at least 5 standard errors. The error comes from how much 8 directions around the source differ from one to the next: grain clumps are not independent from pixel to pixel, and a color edge in the scene, such as a skyline behind a lamp, changes only a few of those steps, so their median ignores it.
  - Peak, its distance and its hue are pooled over all haloed sources of a folder. Half-width and extent are read from the median of their profiles, each a share of its own peak: where it falls under 50% and 2%, as for the film's rims in `docs/FILM-THEORY.md` §6.1.
- **Tone and color.** Histogram and 5/50/95% points per channel; hue of the mean color of the shadows and highlights, none when they are neutral; RMS saturation (distance from gray over the largest channel, 1 for a pure primary) in five bands of luma. Both use the means of 8 px blocks over 8 codes. Saturation multiplies each block by the ones 16 px to its right and below, whose grain is unrelated, so color grain cancels; color detail finer than that counts less.

## Limits
- A gap is only as good as the match between the two folders: tone and color rows compare the scenes as much as the look. Use the same or similar scenes.
- Scene detail still leaks into the grain rows a little. Two CC0 photos at 3000 px with white grain of 8 codes added read 2.76 codes against 2.52 for the same grain on flat gray (+10%), and 0.57 without it. The same photos at 90% of the size, with grain of the same density per film area, read within 0.6%.
- Red excess is not halation alone: a warm lamp's own glare counts too, and so does any warm surface beside a white one. On those two phone photos (a sunset and a daylight lake, no film halation), 34% of the measured sources read as haloed. Use the halation rows on night scenes with bare lamps, and compare them with a render with halation off. The engine's rims are measured against the same render with halation off (`HalationRim` in the engine tests); a scan has no such twin.
- At under 1440 px on 36 mm, a rim bin is narrower than a pixel and some stay empty.
- Fixed constants (the ones above) are not in the report; changing one raises `formatVersion`.
- **Not yet checked against the film numbers** measured by hand on MOV-148 and MOV-162 (such as a half-width of 0.28 mm over 51 lamps): only synthetic frames with known grain and halos are tested. Until it is, treat absolute values as unconfirmed.
- A half-copied JPEG or PNG is an error. A half-copied HEIC, or a small half-copied TIFF, is not detected: ImageIO fills it in silently.
- Neutrality of gray patches on a chart is not measured.
