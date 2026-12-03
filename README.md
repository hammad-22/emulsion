# Proof media for MOV-150 (light leaks) and MOV-99 (highlight color fade)

All renders of one CC0 photo (an iPhone 12 DNG) or of synthetic ramps. No film scans, no third-party photos.
Each file is one side-by-side image, labelled in the image.

- `leak-<cause>-s<variation>.whole.jpg` / `.crop100.jpg`: the Tungsten 800 look without a leak (the film-stack branch) on the left, with a light leak at amount 0.6 on the right; whole photo, and a 100% crop where the change is largest.
- `retention-fade.*`: four saturated light bands rising from 0 to +12 stops, before and after the highlight color fade.
- `raw-vs-jpeg.*`: the same leak on the RAW photo (left) and on a JPEG made from it (right): a known limitation.
- `changed-draw-s6.whole.jpg`, `changed-draw-s1380.whole.jpg`: two variations the preview/export fix (a53b71a) changed, before and after at amount 0.6, Tungsten 800, CC0 photo at 2400 px. Variation 6 loses its gate-seal glow along the left edge and keeps the corner fog; 1380 loses its band and edge glow and keeps the fog.
- `sim/shuffle.iphone17pro.gif`: the app on the iPhone 17 Pro simulator, a bundled synthetic sample, Light Leak at +48, Shuffle tapped five times: each tap draws another leak.
- `sim/light-leak-vertical-panel.duo.jpg`: the Light Leak control with its Shuffle button in the iPhone Duo's vertical panel, after one Shuffle.

- `raw-vs-jpeg.fog-156-1.0.before.jpg` / `.after.jpg`: the iPhone 12 Pro ProRAW CC0 sample at 1600 px, default look without grain, fog 156 at full strength; RAW left, a JPEG of its print right. Before: the relative print took its baseline from the leaked estimate. After: from the unleaked one (04fd873).
