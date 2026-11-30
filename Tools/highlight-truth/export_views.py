"""Export phone-like views of the HDR panoramas, with their clipped highlights, for engine render proofs (MOV-158).

Offline research tooling only; never shipped. Uses the reader, projection and "mean" meter of
measure_hdri_highlights.py. For each panorama it ranks the views of that tool (1024 px) by clipped light, keeps
at most MAX_VIEWS_PER_FILE that clip, and writes them at EXPORT_WIDTH × EXPORT_HEIGHT as raw little-endian
float32 RGB (linear Rec.709/sRGB primaries, top row first, metered so mid-gray is 0.18), plus views.json.
Run: <venv>/bin/python -I Tools/highlight-truth/export_views.py \
         --data "$HOME/Documents/Emulsion Research/hdr-truth/polyhaven" [--out DIR]
Downloaded files are untrusted data: this script only parses them as numbers. Never commit its output.
"""

import argparse
import json
import os
import pathlib
import re
import sys

import numpy as np

# -I leaves the script's own folder off sys.path; the sibling tool is part of this repo.
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import measure_hdri_highlights as truth  # noqa: E402

EXPORT_WIDTH = 2048  # ~2.4× finer than the 4k panorama: upsampled, energy kept (README)
EXPORT_HEIGHT = EXPORT_WIDTH * 3 // 4
MAX_VIEWS_PER_FILE = 4
DAYLIGHT_BY_ENERGY = 2  # daylight: this many by clipped energy, the rest by clipped area


def clipped_light(view):
    """(lost energy over the clip, clipped area in pixels) of a view metered with the "mean" meter."""
    luminance = view.astype(np.float64) @ truth.REC709
    t_max = view.astype(np.float64).max(axis=-1) * truth.meter_mean(luminance)
    return float(np.maximum(t_max - truth.CLIP, 0).sum()), int((t_max >= truth.CLIP_MASK_FRACTION * truth.CLIP).sum())


def chosen_views(pano, scene_class, pitches):
    """The views to export: those with light over the clip, most clipped energy first (daylight: then largest area)."""
    ranked = []
    for pitch in pitches:
        for yaw in truth.YAWS_DEG:
            energy, area = clipped_light(truth.render_view(pano, yaw, pitch))
            if energy > 0:
                ranked.append({"yaw": yaw, "pitch": pitch, "energy": energy, "area": area})
    by_energy = sorted(ranked, key=lambda v: -v["energy"])
    if scene_class != "daylight":
        return by_energy[:MAX_VIEWS_PER_FILE]
    chosen = by_energy[:DAYLIGHT_BY_ENERGY]
    for view in sorted(ranked, key=lambda v: -v["area"]):
        if len(chosen) == MAX_VIEWS_PER_FILE:
            break
        if view not in chosen:
            chosen.append(view)
    return chosen


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--data", type=pathlib.Path, required=True, help="folder with <id>_4k.hdr files")
    parser.add_argument(
        "--out", type=pathlib.Path, default=os.environ.get("EMULSION_HDRI_OUT"),
        required="EMULSION_HDRI_OUT" not in os.environ,
        help="output folder outside the repo (or EMULSION_HDRI_OUT); no built-in default, so no local path is committed")
    args = parser.parse_args()
    files = sorted(args.data.glob("*_[24]k.hdr"))
    if not files:
        sys.exit(f"no .hdr files in {args.data}")
    args.out.mkdir(parents=True, exist_ok=True)
    entries = []
    for path in files:
        file_id = re.sub(r"_[24]k$", "", path.stem)
        if file_id in truth.NIGHT_INDOOR:
            scene_class, pitches = "night", truth.NIGHT_PITCHES_DEG
        elif file_id in truth.DAYLIGHT:
            scene_class, pitches = "daylight", truth.DAY_PITCHES_DEG
        else:
            print(f"skip {path.name}: no scene class", file=sys.stderr)
            continue
        pano, _ = truth.read_radiance_hdr(path)
        for choice in chosen_views(pano, scene_class, pitches):
            view = truth.render_view(pano, choice["yaw"], choice["pitch"], EXPORT_WIDTH, EXPORT_HEIGHT)
            scale = truth.meter_mean(view.astype(np.float64) @ truth.REC709)
            exposed = (view.astype(np.float64) * scale).astype("<f4")
            name = f"{file_id}_y{choice['yaw']}_p{choice['pitch']}.f32"
            (args.out / name).write_bytes(exposed.tobytes())
            t_max = exposed.max(axis=-1)
            entries.append({
                "id": file_id, "file": name, "scene": scene_class, "yaw": choice["yaw"], "pitch": choice["pitch"],
                "exposure_scale": scale, "clipped_pixels": int((t_max >= truth.CLIP_MASK_FRACTION * truth.CLIP).sum()),
                "max": float(t_max.max()),
            })
            print(f"{name}: scale {scale:.4g}, max {t_max.max():.4g}, clipped px {entries[-1]['clipped_pixels']}",
                  file=sys.stderr)
    (args.out / "views.json").write_text(json.dumps({
        "width": EXPORT_WIDTH, "height": EXPORT_HEIGHT, "clip_level": truth.CLIP,
        "mask_fraction": truth.CLIP_MASK_FRACTION, "mid_gray": truth.MID_GRAY, "meter": "mean",
        "format": "float32 little-endian RGB, linear Rec.709/sRGB primaries, top row first", "views": entries,
    }, indent=1))
    print(f"wrote {len(entries)} views to {args.out}")


if __name__ == "__main__":
    main()
