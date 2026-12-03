"""Measure how far real light sources and daylight highlights sit above a phone sensor's clip (MOV-158).

Offline research tooling only; never shipped. Reads CC0 Poly Haven equirectangular Radiance .hdr files,
renders phone-like perspective views, simulates the phone's metering and clip, and reports, per clipped
region, how many stops of light the clip threw away. Method, constants and limits: README.md here.

Run: <venv>/bin/python -I Tools/highlight-truth/measure_hdri_highlights.py \
         --data "$HOME/Documents/Emulsion Research/hdr-truth/polyhaven" [--out DIR]
Downloaded files are untrusted data: this script only parses them as numbers.
"""

import argparse
import json
import math
import os
import pathlib
import re
import sys

import numpy as np


NIGHT_INDOOR = {
    "street_lamp", "warm_bar", "cobblestone_street_night", "warm_restaurant_night", "metro_noord",
    "christmas_photo_studio_01", "vignaioli_night", "modern_buildings_night", "hansaplatz",
    "unfinished_office_night",
}
DAYLIGHT = {"kloofendal_38d_partly_cloudy", "bloem_olive_house", "abandoned_parking", "chapel_day"}

# View: 24 mm-equivalent on a 36 mm-wide frame -> horizontal FOV 2·atan(18/24) = 73.74°, 4:3.
FRAME_WIDTH_MM = 36.0
FOCAL_MM = 24.0
OUT_WIDTH = 1024  # the engine's highlight map is at most 1024 px wide
OUT_HEIGHT = OUT_WIDTH * 3 // 4
SUPERSAMPLE = 3  # 3×3 bilinear samples per output pixel
YAWS_DEG = [0, 45, 90, 135, 180, 225, 270, 315]
NIGHT_PITCHES_DEG = [0, 20]  # lamps sit above the horizon
DAY_PITCHES_DEG = [0]

REC709 = np.array([0.2126, 0.7152, 0.0722], dtype=np.float64)
MID_GRAY = 0.18
CLIP = MID_GRAY * 2**3.5  # MOV-148: night iPhone DNGs clip about 3–4 stops over mid-gray
CLIP_MASK_FRACTION = 0.9  # a pixel counts as clipped at max channel ≥ 0.9·C
LOG_MEAN_KEY = MID_GRAY * 2**-1  # assumption: an average scene's geometric mean sits 1 stop under 18%
LOG_FLOOR_RELATIVE = 2.0**-16  # luminance floor for the log mean, relative to the view's median
COMPACT_SHARE = 0.0005  # < 0.05 % of the frame
MEDIUM_SHARE = 0.01  # < 1 %
ASSUMED_STOPS = 8.8  # the current look's default stops over the clip
OVER_BOOST_STOPS = 3.0
DARK_FRAME_STOPS = range(3, 11)
DARK_FRAME_MARGIN = 0.98  # the dark frame must hold the peak just under its own clip
EXCESS_OK_FRACTION = 0.9  # a region counts as measured if the dark frame recovers ≥ 90 % of its lost energy
PLATEAU_FRACTION = 0.995  # pixels within 0.5 % of the file max (RGBE mantissa step is ≤ 0.4 %)
PLATEAU_MIN_PIXELS = 9  # this many such pixels => the HDRI itself likely clipped


def read_radiance_hdr(path):
    """Minimal Radiance RGBE reader (flat and new-style RLE scanlines). Returns float32 H×W×3 and header."""
    data = path.read_bytes()
    pos = 0
    header = []
    while True:
        end = data.index(b"\n", pos)
        line = data[pos:end].decode("ascii", "replace")
        pos = end + 1
        if line == "":
            break
        header.append(line)
    if not header or not header[0].startswith("#?"):
        raise ValueError(f"{path.name}: not a Radiance file")
    if not any(h.strip() == "FORMAT=32-bit_rle_rgbe" for h in header):
        raise ValueError(f"{path.name}: unsupported FORMAT (need 32-bit_rle_rgbe)")
    end = data.index(b"\n", pos)
    match = re.fullmatch(r"-Y (\d+) \+X (\d+)", data[pos:end].decode("ascii").strip())
    if not match:
        raise ValueError(f"{path.name}: unsupported orientation")
    height, width = int(match[1]), int(match[2])
    pos = end + 1
    rgbe = np.empty((height, width, 4), dtype=np.uint8)
    for y in range(height):
        if 8 <= width < 32768 and data[pos] == 2 and data[pos + 1] == 2 and (data[pos + 2] << 8 | data[pos + 3]) == width:
            pos += 4
            for channel in range(4):
                row = bytearray(width)
                x = 0
                while x < width:
                    count = data[pos]
                    pos += 1
                    if count > 128:
                        count -= 128
                        row[x:x + count] = bytes((data[pos],)) * count
                        pos += 1
                    else:
                        row[x:x + count] = data[pos:pos + count]
                        pos += count
                    x += count
                rgbe[y, :, channel] = np.frombuffer(bytes(row), dtype=np.uint8)
        else:
            if data[pos] == 1 and data[pos + 1] == 1 and data[pos + 2] == 1:
                raise ValueError(f"{path.name}: old-style RLE not supported")
            rgbe[y] = np.frombuffer(data[pos:pos + 4 * width], dtype=np.uint8).reshape(width, 4)
            pos += 4 * width
    exponent = rgbe[..., 3].astype(np.int32)
    scale = np.where(exponent > 0, np.ldexp(1.0, exponent - 136), 0.0).astype(np.float32)
    rgb = (rgbe[..., :3].astype(np.float32) + 0.5) * scale[..., None]  # Radiance colr_color
    return rgb, header


def bilinear(image, u, v):
    """Sample an equirectangular image at pixel coordinates (u wraps, v clamps)."""
    height, width, _ = image.shape
    u = u - 0.5
    v = np.clip(v - 0.5, 0, height - 1)
    u0 = np.floor(u).astype(np.int64)
    v0 = np.floor(v).astype(np.int64)
    fu = (u - u0)[..., None].astype(np.float32)
    fv = (v - v0)[..., None].astype(np.float32)
    u0 %= width
    u1 = (u0 + 1) % width
    v1 = np.minimum(v0 + 1, height - 1)
    top = image[v0, u0] * (1 - fu) + image[v0, u1] * fu
    bottom = image[v1, u0] * (1 - fu) + image[v1, u1] * fu
    return top * (1 - fv) + bottom * fv


def render_view(pano, yaw_deg, pitch_deg, out_width=OUT_WIDTH, out_height=OUT_HEIGHT):
    """Perspective view, 73.7° horizontal FOV, 4:3, `out_width` px (default OUT_WIDTH), 3×3 supersampled box filter."""
    height, width, _ = pano.shape
    yaw, pitch = math.radians(yaw_deg), math.radians(pitch_deg)
    forward = np.array([math.sin(yaw) * math.cos(pitch), math.sin(pitch), math.cos(yaw) * math.cos(pitch)])
    right = np.array([math.cos(yaw), 0.0, -math.sin(yaw)])
    up = np.cross(forward, right)
    half_w = FRAME_WIDTH_MM / 2 / FOCAL_MM
    half_h = half_w * out_height / out_width
    ss_w, ss_h = out_width * SUPERSAMPLE, out_height * SUPERSAMPLE
    xs = ((np.arange(ss_w) + 0.5) / ss_w * 2 - 1) * half_w
    out = np.empty((out_height, out_width, 3), dtype=np.float32)
    rows_per_chunk = 64
    for row0 in range(0, out_height, rows_per_chunk):
        row1 = min(out_height, row0 + rows_per_chunk)
        ys = (1 - (np.arange(row0 * SUPERSAMPLE, row1 * SUPERSAMPLE) + 0.5) / ss_h * 2) * half_h
        gx, gy = np.meshgrid(xs, ys)
        d = forward + gx[..., None] * right + gy[..., None] * up
        d /= np.linalg.norm(d, axis=-1, keepdims=True)
        lon = np.arctan2(d[..., 0], d[..., 2])
        lat = np.arcsin(np.clip(d[..., 1], -1, 1))
        u = (lon / (2 * math.pi) + 0.5) * width
        v = (0.5 - lat / math.pi) * height
        samples = bilinear(pano, u, v)
        out[row0:row1] = samples.reshape(row1 - row0, SUPERSAMPLE, out_width, SUPERSAMPLE, 3).mean(axis=(1, 3))
    return out


def meter_mean(luminance):
    """Scale k with mean(min(k·Y, C)) = 0.18, solved by bisection in log2 k (monotone)."""
    lo, hi = -60.0, 60.0
    for _ in range(80):
        mid = (lo + hi) / 2
        if np.minimum(luminance * 2**mid, CLIP).mean() < MID_GRAY:
            lo = mid
        else:
            hi = mid
    return 2 ** ((lo + hi) / 2)


def meter_log_mean(luminance):
    floor = max(float(np.median(luminance)) * LOG_FLOOR_RELATIVE, 1e-30)
    geometric_mean = math.exp(float(np.log(np.maximum(luminance, floor)).mean()))
    return LOG_MEAN_KEY / geometric_mean


def label_components(mask):
    """8-connected components via scanline runs and union-find. Returns list of (rows, cols) index arrays."""
    height, width = mask.shape
    padded = np.zeros((height, width + 2), dtype=np.int8)
    padded[:, 1:-1] = mask
    edges = np.diff(padded, axis=1)
    run_rows, run_starts = np.nonzero(edges == 1)  # row-major, so starts and ends pair up in order
    _, run_ends = np.nonzero(edges == -1)  # runs are [start, end)
    count = len(run_rows)
    parent = list(range(count))

    def find(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i

    row_first = np.searchsorted(run_rows, np.arange(height + 1))
    for y in range(1, height):
        a, a_end = row_first[y - 1], row_first[y]
        b, b_end = row_first[y], row_first[y + 1]
        i, j = a, b
        while i < a_end and j < b_end:
            # 8-connectivity: runs touch if they overlap after widening one by a pixel each side.
            if run_starts[i] <= run_ends[j] and run_starts[j] <= run_ends[i]:
                ri, rj = find(i), find(j)
                if ri != rj:
                    parent[ri] = rj
            if run_ends[i] < run_ends[j]:
                i += 1
            else:
                j += 1
    roots = np.array([find(i) for i in range(count)], dtype=np.int64)
    components = {}
    for index, root in enumerate(roots):
        components.setdefault(root, []).append(index)
    regions = []
    for runs in components.values():
        rows = np.concatenate([np.full(run_ends[k] - run_starts[k], run_rows[k]) for k in runs])
        cols = np.concatenate([np.arange(run_starts[k], run_ends[k]) for k in runs])
        regions.append((rows, cols))
    return regions


def region_class(share):
    if share < COMPACT_SHARE:
        return "compact"
    if share < MEDIUM_SHARE:
        return "medium"
    return "extended"


def measure_view(view, scene_class, file_id, yaw, pitch, meter_name, lower_bound):
    luminance = (view.astype(np.float64) @ REC709).astype(np.float64)
    k = meter_mean(luminance) if meter_name == "mean" else meter_log_mean(luminance)
    exposed = view.astype(np.float64) * k
    t_max = exposed.max(axis=-1)
    mask = t_max >= CLIP_MASK_FRACTION * CLIP
    rows = []
    frame_pixels = OUT_WIDTH * OUT_HEIGHT
    mm_per_px = FRAME_WIDTH_MM / OUT_WIDTH
    for r, c in label_components(mask):
        values = t_max[r, c]
        if values.max() < CLIP:
            continue  # near-clip but nothing lost: not a clipped region

        total = float(values.sum())
        clipped = float(np.minimum(values, CLIP).sum())
        rgb_sum = exposed[r, c].sum(axis=0)
        share = len(r) / frame_pixels
        rows.append({
            "file": file_id, "scene_class": scene_class, "yaw": yaw, "pitch": pitch, "meter": meter_name,
            "area_px": int(len(r)), "area_share": share,
            "radius_mm": math.sqrt(len(r) / math.pi) * mm_per_px,
            "energy_stops": math.log2(total / clipped),
            "peak_stops": math.log2(float(values.max()) / CLIP),
            "excess_energy": (total - clipped) / frame_pixels,
            "dark_frame_excess_recovered": {
                n: (float(np.minimum(values, 2**n * CLIP * DARK_FRAME_MARGIN).sum()) - clipped) / (total - clipped)
                for n in DARK_FRAME_STOPS
            },
            "chroma_rgb": [float(x) for x in rgb_sum / rgb_sum.sum()],
            "region_class": region_class(share), "hdri_lower_bound": lower_bound,
        })
    return rows, math.log2(k)


def file_sanity(file_id, pano):
    t_max = pano.max(axis=-1)
    peak = float(t_max.max())
    plateau = int((t_max >= PLATEAU_FRACTION * peak).sum())
    luminance = pano @ REC709.astype(np.float32)
    return {
        "file": file_id, "max": peak, "plateau_pixels": plateau,
        "plateau_flag": plateau >= PLATEAU_MIN_PIXELS,
        "dynamic_range_stops": math.log2(peak / max(float(np.median(luminance)), 1e-30)),
    }


def weighted_percentile(values, weights, q):
    order = np.argsort(values)
    v, w = np.asarray(values)[order], np.asarray(weights)[order]
    cumulative = np.cumsum(w) - 0.5 * w
    return float(np.interp(q / 100 * w.sum(), cumulative, v))


def summarize(rows):
    summary = {}
    for meter in ("mean", "log-mean"):
        for scene in ("night_indoor", "daylight"):
            subset = [r for r in rows if r["meter"] == meter and r["scene_class"] == scene]
            for cls in ("compact", "medium", "extended", "all"):
                group = [r for r in subset if cls == "all" or r["region_class"] == cls]
                key = f"{meter}|{scene}|{cls}"
                if not group:
                    summary[key] = {"count": 0}
                    continue
                stops = np.array([r["energy_stops"] for r in group])
                peaks = np.array([r["peak_stops"] for r in group])
                excess = np.array([r["excess_energy"] for r in group])
                errors = ASSUMED_STOPS - stops
                entry = {
                    "count": len(group),
                    "stops": [float(stops.min()), *(float(np.percentile(stops, q)) for q in (10, 50, 90)), float(stops.max())],
                    "stops_energy_weighted": [weighted_percentile(stops, excess, q) for q in (10, 50, 90)] if excess.sum() > 0 else None,
                    "dark_frame": {
                        n: [float((peaks <= n + math.log2(DARK_FRAME_MARGIN)).mean()),
                            float(excess[peaks <= n + math.log2(DARK_FRAME_MARGIN)].sum() / excess.sum()) if excess.sum() > 0 else 1.0]
                        for n in DARK_FRAME_STOPS
                    },
                    "dark_frame_residual": {
                        n: [float(np.mean([r["dark_frame_excess_recovered"][n] >= EXCESS_OK_FRACTION for r in group])),
                            float(np.sum([r["excess_energy"] * r["dark_frame_excess_recovered"][n] for r in group])
                                  / excess.sum())]
                        for n in DARK_FRAME_STOPS
                    },
                    "assumed_error": [float(np.percentile(errors, q)) for q in (10, 50, 90)],
                    "over_boosted_gt3": int((errors > OVER_BOOST_STOPS).sum()),
                    "lower_bound_regions": int(sum(r["hdri_lower_bound"] for r in group)),
                }
                summary[key] = entry
    return summary


def print_report(sanity, exposures, summary):
    print("== Data sanity (per file) ==")
    print(f"{'file':32s} {'max':>10s} {'plateau':>8s} {'flag':>5s} {'DR stops':>9s}")
    for s in sanity:
        print(f"{s['file']:32s} {s['max']:10.4g} {s['plateau_pixels']:8d} {('YES' if s['plateau_flag'] else '-'):>5s} {s['dynamic_range_stops']:9.1f}")
    print(f"\nClip C = 0.18·2^3.5 = {CLIP:.3f}; clipped mask at max channel ≥ {CLIP_MASK_FRACTION}·C; views {OUT_WIDTH}×{OUT_HEIGHT}")
    for meter in ("mean", "log-mean"):
        print(f"\n== Meter: {meter} ==")
        print("Energy-weighted stops over clip per region: count | min p10 p50 p90 max | excess-energy-weighted p10 p50 p90")
        for key, entry in summary.items():
            m, scene, cls = key.split("|")
            if m != meter:
                continue
            if entry["count"] == 0:
                print(f"  {scene:13s} {cls:9s}    0")
                continue
            s = " ".join(f"{x:5.2f}" for x in entry["stops"])
            w = " ".join(f"{x:5.2f}" for x in entry["stops_energy_weighted"]) if entry["stops_energy_weighted"] else "-"
            print(f"  {scene:13s} {cls:9s} {entry['count']:4d} | {s} | {w}")
        print("Dark frame N stops under: share of regions | share of excess energy whose PEAK fits (≤ 2^N·C·0.98)")
        header = " ".join(f"N={n:<9d}" for n in DARK_FRAME_STOPS)
        print(f"  {'':23s} {header}")
        for key, entry in summary.items():
            m, scene, cls = key.split("|")
            if m != meter or entry["count"] == 0:
                continue
            cells = " ".join(f"{a*100:4.0f}%|{b*100:4.0f}%" for a, b in entry["dark_frame"].values())
            print(f"  {scene:13s} {cls:9s} {cells}")
        print(f"Dark frame N stops under, clipping at its own clip: share of regions with ≥ {EXCESS_OK_FRACTION:.0%} of their"
              f" lost (over-clip) energy recovered | share of the group's lost energy recovered")
        print(f"  {'':23s} {header}")
        for key, entry in summary.items():
            m, scene, cls = key.split("|")
            if m != meter or entry["count"] == 0:
                continue
            cells = " ".join(f"{a*100:4.0f}%|{b*100:4.0f}%" for a, b in entry["dark_frame_residual"].values())
            print(f"  {scene:13s} {cls:9s} {cells}")
        print(f"Assumed {ASSUMED_STOPS} stops minus truth (positive = over-boost): p10 p50 p90 | regions over-boosted > {OVER_BOOST_STOPS} stops | HDRI-lower-bound regions")
        for key, entry in summary.items():
            m, scene, cls = key.split("|")
            if m != meter or entry["count"] == 0:
                continue
            e = " ".join(f"{x:6.2f}" for x in entry["assumed_error"])
            print(f"  {scene:13s} {cls:9s} {e} | {entry['over_boosted_gt3']:4d}/{entry['count']:<4d} | {entry['lower_bound_regions']}")
    print("\nExposure (log2 k relative to file units), median over views:")
    for file_id, values in exposures.items():
        print(f"  {file_id:32s} mean {np.median(values['mean']):7.2f}  log-mean {np.median(values['log-mean']):7.2f}")


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--data", type=pathlib.Path, required=True, help="folder with <id>_4k.hdr / <id>_2k.hdr files")
    parser.add_argument(
        "--out", type=pathlib.Path, default=os.environ.get("EMULSION_HDRI_OUT"),
        required="EMULSION_HDRI_OUT" not in os.environ,
        help="output folder outside the repo (or EMULSION_HDRI_OUT); no built-in default, so no local path is committed")
    args = parser.parse_args()
    files = sorted(args.data.glob("*_[24]k.hdr"))
    if not files:
        sys.exit(f"no .hdr files in {args.data}")
    rows, sanity, exposures = [], [], {}
    for path in files:
        file_id = re.sub(r"_[24]k$", "", path.stem)
        if file_id in NIGHT_INDOOR:
            scene_class, pitches = "night_indoor", NIGHT_PITCHES_DEG
        elif file_id in DAYLIGHT:
            scene_class, pitches = "daylight", DAY_PITCHES_DEG
        else:
            print(f"skip {path.name}: no scene class", file=sys.stderr)
            continue
        pano, header = read_radiance_hdr(path)
        info = file_sanity(file_id, pano)
        info["header"] = [h for h in header if not h.startswith("#")]
        sanity.append(info)
        exposures[file_id] = {"mean": [], "log-mean": []}
        for pitch in pitches:
            for yaw in YAWS_DEG:
                view = render_view(pano, yaw, pitch)
                for meter in ("mean", "log-mean"):
                    view_rows, log_k = measure_view(view, scene_class, file_id, yaw, pitch, meter, info["plateau_flag"])
                    rows.extend(view_rows)
                    exposures[file_id][meter].append(log_k)
        print(f"done {file_id}: {sum(r['file'] == file_id for r in rows)} region rows", file=sys.stderr)
    summary = summarize(rows)
    args.out.mkdir(parents=True, exist_ok=True)
    (args.out / "regions.json").write_text(json.dumps({
        "constants": {"clip": CLIP, "mask_fraction": CLIP_MASK_FRACTION, "log_mean_key": LOG_MEAN_KEY,
                      "out_size": [OUT_WIDTH, OUT_HEIGHT], "supersample": SUPERSAMPLE, "assumed_stops": ASSUMED_STOPS},
        "sanity": sanity, "summary": summary, "regions": rows,
    }, indent=1))
    print_report(sanity, exposures, summary)
    print(f"\nwrote {args.out / 'regions.json'}")


if __name__ == "__main__":
    main()
