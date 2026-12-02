# Proof media for MOV-148 (film stack)

Renders of one CC0 photo (an iPhone 12 DNG, daylight) and of a synthetic night frame (white lamps and tubes on a dark
ground, made by the test suite). No film scans, no third-party photos. "before" is the base branch `main`, "after" is
the film-stack branch at e098357.

- `default.daylight.*`: the default look on the CC0 photo, whole photo at half size and an 800 px crop at 100%. The grain changed (print grain). Grain RMS on a scene mid-gray frame at 1600 px, grain on minus off: 2.10 → 2.37 luma codes.
- `night-glow.daylight.*`: Night Glow on the daylight photo: no halo is added where nothing clips.
- `lamps.night-glow.*`: Night Glow on the synthetic night frame (2400 × 1600; lamps and tubes 0.06, 0.15 and 0.5 mm wide on the film, one stop over the clip level), whole frame and 400 px crops at 100% on the 0.5 mm lamp and tube. On `main` this frame gets no halation at all.
- `lamps.tungsten-800.*`: the new Tungsten 800 look on the same frame; `main` has no such look, so "before" is `main`'s default look.
- `rims.txt`: peak red excess (codes) and rim half-width (mm on the film) measured on those renders.
- `tungsten-800.daylight.*`: the new Tungsten 800 look on the CC0 daylight photo (developed at the stock's 3200 K balance, so daylight comes out blue); `main` has no such look, so "before" is `main`'s default look.
- `sim/`: iOS Simulator captures of the app built from the branch, with a bundled synthetic sample photo: the Grain and Halation rulers being dragged (GIFs), and the Looks tray and list showing Tungsten 800 on iPhone 17 Pro and iPhone Duo.
- `grain-off.crop100.jpg`, `grain-default.crop100.jpg`: the default look on the CC0 photo at full size with Grain at 0 and at its default (0.35), same seed, 800 × 800 px at 100% on the water.
