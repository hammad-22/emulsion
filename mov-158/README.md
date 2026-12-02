# Proof for MOV-158: measured highlight energy

Renders of three public-domain (CC0) Poly Haven HDR panoramas, as simulated phone views (24 mm, 2048 px), with the look "Night Glow".

- `*.estimate.jpg`: the base branch's render (the clipped-highlight estimate, no map). Photos without a map render byte for byte like this.
- `*.measured.jpg`: the same view with a measured highlight energy map (two simulated darker frames), measured return 0.01. Re-rendered on 1 Dec 2026 after the white-balance redesign (the map stores the measured light, format version 2).
- `*.crop.*.jpg`: 100% crops of the same renders.

Whole views are scaled to 1280 px. The exposure metering and the sensor clip are simulated; nothing here is a device capture. Source panoramas: chapel_day, cobblestone_street_night, hansaplatz (polyhaven.com, CC0).
