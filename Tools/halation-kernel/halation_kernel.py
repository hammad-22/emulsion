"""Halation point-spread function from base-reflection geometry, and the engine's kernel table (MOV-32, MOV-148).

Single-bounce model, no backing: a point in the emulsion scatters light into the base
(Lambertian, index n, thickness t); the back surface reflects it with unpolarized Fresnel
reflectance below the critical angle and totally above it; it returns to the emulsion at
r = 2 t tan(theta). All radii are in units of t. Also tabulates the same profile behind an absorbing
undercoat of density d (light crosses it twice: x 10^(-2 d / cos theta)), and tabulates the engine's kernel,
R cos^(4 + m) theta in millimetres. See README.md for the derivation.

Offline tool only: nothing here ships. Run with:

    python3 -m venv .venv && .venv/bin/pip install -r Tools/halation-kernel/requirements.txt
    .venv/bin/python -I Tools/halation-kernel/halation_kernel.py

Deterministic (no random numbers); values in the JSON are rounded to 8 significant digits.
"""

import json
import pathlib

import numpy as np

OUTPUT = pathlib.Path(__file__).resolve().parent / "halation-kernel.json"
# The engine's tests read the same document (Packages/EmulsionCore/Tests/EmulsionCoreTests/References).
TEST_REFERENCE = pathlib.Path(__file__).resolve().parents[2] / "Packages/EmulsionCore/Tests/EmulsionCoreTests/References/halation-kernel.json"
SIGNIFICANT_DIGITS = 8

BASE_INDEX = 1.48  # cellulose triacetate, textbook value; not stated on any film datasheet
BASE_THICKNESS_UM = 140.0  # typical triacetate camera-film base: an estimate, not a datasheet value

FIT_GRID = np.geomspace(0.05, 40.0, 400)  # r/t, where the encircled energy is checked to be monotone
PROFILE_SAMPLES = np.round(np.concatenate([np.arange(0.0, 4.0, 0.1), np.arange(4.0, 10.0, 0.5), np.arange(10.0, 41.0, 5.0)]), 6)
ENCIRCLED_TABLE = [0.25, 0.5, 1.0, 1.5, 2.0, 3.0, 5.0, 10.0, 20.0, 40.0, 100.0]
GAUSS_NODES = 96
# The engine's kernel (must match Halation.swift; HalationTests checks it): h ~ R(theta) cos^(4 + m) theta. Base
# thickness t and the forward-peaking exponent m (light entering the base is not Lambertian) are calibrated together
# to the owner's film (51 lamps; docs/FILM-THEORY.md section 6.1); they are degenerate (0.140 mm / 4.6 fits as well).
# The cut at 0.5 mm (about 5% of the energy) is an engineering choice; the kernel is renormalized after it.
ENGINE_BASE_THICKNESS_MM = 0.127
ENGINE_FORWARD_EXPONENT = 3.3
ENGINE_SUPPORT_MM = 0.5
ENGINE_TABLE_STEP_MM = 0.005

# Absorption weighting of the returned light, h(r) ~ R cos^(3+m) theta.
# m = 1: irradiance on the emulsion plane (= exposure if the layer absorbs all of it). Primary.
# m = 0: exposure of a thin, weakly absorbing layer (path length sec(theta) adds 1/cos). Sensitivity check.
ABSORPTION_MODELS = {"irradiance": 1, "thin_absorber": 0}
PRIMARY_MODEL = "irradiance"
UNDERCOAT_DENSITIES = [0.0, 0.5, 1.0, 2.0]  # normal-incidence optical density; 0 = no backing (reference)


def fresnel_reflectance(sin_theta, n):
    """Unpolarized Fresnel reflectance from inside a medium of index n into air; 1 beyond the critical angle."""
    sin_theta = np.asarray(sin_theta, dtype=float)
    cos_i = np.sqrt(np.clip(1.0 - sin_theta**2, 0.0, 1.0))
    sin_t_sq = (n * sin_theta) ** 2
    cos_t = np.sqrt(np.clip(1.0 - sin_t_sq, 0.0, 1.0))
    rs = (n * cos_i - cos_t) / (n * cos_i + cos_t)
    rp = (cos_i - n * cos_t) / (cos_i + n * cos_t)
    return np.where(sin_t_sq >= 1.0, 1.0, 0.5 * (rs**2 + rp**2))


def undercoat_transmittance(cos_theta, density):
    """An absorbing layer of normal-incidence optical density d, crossed twice at angle theta: 10^(-2 d / cos theta)."""
    return 10.0 ** (-2.0 * density / np.asarray(cos_theta, dtype=float))


class Profile:
    """Exact radial PSF for one absorption weighting (and optional undercoat density), normalized to unit volume.

    Energy integrals are in s = sin^2 theta, where the integrand is R(s) (1 - s)^a T(s), a = (m - 1) / 2.
    """

    def __init__(self, n, m, undercoat_density=0.0):
        self.n, self.m, self.density = n, m, undercoat_density
        self.sin2_c = 1.0 / n**2
        self.cos_c = np.sqrt(1.0 - self.sin2_c)
        self.exponent = (m - 1) / 2
        self.nodes, self.weights = np.polynomial.legendre.leggauss(GAUSS_NODES)
        self.fresnel_total = self._fresnel_part(np.array([0.0]))[0]
        self.tir_total = self._tir_part(np.array([1.0]))[0]
        self.returned = self.fresnel_total + self.tir_total  # per unit light entering the base

    def _quadrature(self, low, high, integrand):
        low, high = np.asarray(low, dtype=float), np.asarray(high, dtype=float)
        half = (high - low) / 2.0
        x = low[:, None] + half[:, None] * (self.nodes[None, :] + 1.0)
        return half * (integrand(x) * self.weights[None, :]).sum(axis=1)

    def _fresnel_part(self, c_low):
        """Integral from s = 0 to s(c_low), in c = cos(theta_transmitted) = sqrt(1 - n^2 s).

        The substitution removes the square-root singularity of R at the critical angle.
        """

        def integrand(c):
            s = (1.0 - c**2) / self.n**2
            cos_theta = np.sqrt(1.0 - s)
            weight = fresnel_reflectance(np.sqrt(s), self.n) * cos_theta ** (2 * self.exponent)
            return weight * undercoat_transmittance(cos_theta, self.density) * 2.0 * c / self.n**2

        return self._quadrature(c_low, np.ones_like(c_low), integrand)

    def _tir_part(self, s):
        """Integral from s_c to s, in k = cos(theta): ds = -2 k dk, so the integrand is 2 k^(2a+1) T(k)."""
        k_low = np.sqrt(1.0 - np.asarray(s, dtype=float))
        integrand = lambda k: 2.0 * k ** (2 * self.exponent + 1) * undercoat_transmittance(k, self.density)
        return self._quadrature(k_low, np.full_like(k_low, self.cos_c), integrand)

    @staticmethod
    def sin2_at(r):
        u2 = (np.asarray(r, dtype=float) / 2.0) ** 2
        return u2 / (1.0 + u2)

    def h(self, r):
        """Normalized PSF h(r) t^2 = R cos^(3+m) theta T(theta) / (4 pi) / returned."""
        s = self.sin2_at(r)
        cos_theta = np.sqrt(1.0 - s)
        shape = fresnel_reflectance(np.sqrt(s), self.n) * cos_theta ** (3 + self.m) * undercoat_transmittance(cos_theta, self.density)
        return shape / (4.0 * np.pi) / self.returned

    def encircled(self, r):
        """Fraction of the returned energy inside radius r (exact, to quadrature precision)."""
        s = self.sin2_at(np.atleast_1d(r))
        inner = s < self.sin2_c
        out = np.empty_like(s)
        out[inner] = self._fresnel_part(np.sqrt(np.clip(1.0 - self.n**2 * s[inner], 0.0, 1.0)))
        out[~inner] = self.fresnel_total + self._tir_part(s[~inner])
        return out / self.returned


def ring_radius(r_grid, h_values):
    return float(r_grid[int(np.argmax(r_grid * h_values))])


def analyse(name, m):
    profile = Profile(BASE_INDEX, m)
    check_normalization(profile)
    r_c = 2.0 * np.tan(np.arcsin(1.0 / BASE_INDEX))
    return {
        "absorption_model": name,
        "h_formula": f"h(r) t^2 = R(theta) cos^{3 + m}(theta) / (4 pi F_model), tan(theta) = r / (2 t)",
        "returned_fraction": profile.returned if m == 1 else None,
        "model_normalization_F": profile.returned,
        "exact_ring_radius_t": float(r_c),
        "profile": {
            "r_t": PROFILE_SAMPLES.tolist(),
            "h_t2": profile.h(PROFILE_SAMPLES).tolist(),
            "encircled": profile.encircled(PROFILE_SAMPLES).tolist(),
        },
        "encircled_table": {f"{r:g}": float(profile.encircled(np.array([r]))[0]) for r in ENCIRCLED_TABLE},
    }


def analyse_engine():
    """The profile the engine renders: R cos^(4 + m), in millimetres, cut at ENGINE_SUPPORT_MM and renormalized."""
    t, m = ENGINE_BASE_THICKNESS_MM, ENGINE_FORWARD_EXPONENT
    profile = Profile(BASE_INDEX, 1.0 + m)
    check_normalization(profile)
    support_t = ENGINE_SUPPORT_MM / t
    kept = float(profile.encircled(np.array([support_t]))[0])
    r_mm = np.round(np.arange(0.0, ENGINE_SUPPORT_MM + 0.05, ENGINE_TABLE_STEP_MM), 6)
    h_mm = np.where(r_mm <= ENGINE_SUPPORT_MM, profile.h(r_mm / t) / t**2 / kept, 0.0)
    dense = np.linspace(0.0, support_t, 200001)
    return {
        "description": "Engine kernel (Halation.swift): h ~ R(theta) cos^(4 + m) theta, tan(theta) = r / 2t, t and m calibrated to the owner's film; h in 1/mm^2, unit volume after the cut (0 beyond it).",
        "base_thickness_mm": t,
        "forward_exponent": m,
        "support_radius_mm": ENGINE_SUPPORT_MM,
        "peak_radius_mm": float(dense[int(np.argmax(profile.h(dense)))] * t),
        "energy_kept_by_cut": kept,
        "r_mm": r_mm.tolist(),
        "h_per_mm2": h_mm.tolist(),
        "encircled": [float(min(profile.encircled(np.array([r / t]))[0], kept) / kept) for r in r_mm],
    }


def check_normalization(profile):
    """Independent check: integrate h 2 pi r dr by the midpoint rule over theta (r = 2 tan theta)."""
    theta = (np.arange(400000) + 0.5) * (np.pi / 2) / 400000
    r = 2.0 * np.tan(theta)
    total = float(np.sum(profile.h(r) * 2.0 * np.pi * r * 2.0 / np.cos(theta) ** 2) * (np.pi / 2) / 400000)
    assert abs(total - 1.0) < 1e-4, f"PSF volume {total}, expected 1"
    encircled = profile.encircled(FIT_GRID)
    assert np.all(np.diff(encircled) >= -1e-12), "encircled energy must not decrease"


def radius_at_encircled(profile, fraction):
    low, high = 0.0, 1e4
    for _ in range(100):
        mid = 0.5 * (low + high)
        low, high = (mid, high) if profile.encircled(np.array([mid]))[0] < fraction else (low, mid)
    return 0.5 * (low + high)


def analyse_undercoat():
    """Primary (irradiance) profile behind an absorbing undercoat of density d between emulsion and base."""
    reference = Profile(BASE_INDEX, ABSORPTION_MODELS[PRIMARY_MODEL])
    r_c = 2.0 * np.tan(np.arcsin(1.0 / BASE_INDEX))
    dense = np.linspace(1e-4, 40.0, 400001)
    rows = []
    for density in UNDERCOAT_DENSITIES:
        profile = Profile(BASE_INDEX, ABSORPTION_MODELS[PRIMARY_MODEL], density)
        check_normalization(profile)
        h_dense = profile.h(dense)
        rows.append(
            {
                "density": density,
                "returned_fraction": profile.returned,
                "surviving_relative_to_no_backing": profile.returned / reference.returned,
                "tir_share_of_returned": profile.tir_total / profile.returned,
                "ring_radius_t": ring_radius(dense, h_dense),
                "centre_to_ring_h_ratio": float(profile.h(np.array([0.0]))[0] / profile.h(np.array([r_c]))[0]),
                "encircled_at_rc": float(profile.encircled(np.array([r_c]))[0]),
                "r50_t": radius_at_encircled(profile, 0.5),
                "r90_t": radius_at_encircled(profile, 0.9),
                "encircled_table": {f"{r:g}": float(profile.encircled(np.array([r]))[0]) for r in ENCIRCLED_TABLE},
                "profile": {"r_t": PROFILE_SAMPLES.tolist(), "h_t2": profile.h(PROFILE_SAMPLES).tolist(), "encircled": profile.encircled(PROFILE_SAMPLES).tolist()},
            }
        )
    return {
        "description": "Irradiance model times 10^(-2 d / cos theta): an absorbing layer of normal-incidence density d between emulsion and base, crossed twice. Each profile is renormalized to unit volume; returned_fraction is per unit light entering the absorber.",
        "rows": rows,
    }


def rounded(value):
    if isinstance(value, float):
        return float(f"{value:.{SIGNIFICANT_DIGITS}g}")
    if isinstance(value, dict):
        return {k: rounded(v) for k, v in value.items()}
    if isinstance(value, list):
        return [rounded(v) for v in value]
    return value


def print_undercoat(undercoat):
    print("\n== undercoat (irradiance model x 10^(-2d/cos theta)), each profile renormalized")
    print(f"{'d':>4}{'returned':>10}{'vs none':>10}{'TIR share':>10}{'ring/t':>8}{'h0/h(rc)':>10}{'E(rc)':>8}{'r50/t':>8}{'r90/t':>8}")
    for row in undercoat["rows"]:
        print(
            f"{row['density']:>4g}{row['returned_fraction']:>10.3e}{row['surviving_relative_to_no_backing']:>10.3e}{row['tir_share_of_returned']:>10.4f}"
            f"{row['ring_radius_t']:>8.3f}{row['centre_to_ring_h_ratio']:>10.4f}{row['encircled_at_rc']:>8.4f}{row['r50_t']:>8.3f}{row['r90_t']:>8.3f}"
        )
        print("     E(r/t): " + "  ".join(f"{k}:{v:.4f}" for k, v in row["encircled_table"].items()))


def print_report(geometry, results):
    print(f"n = {BASE_INDEX}  theta_c = {geometry['critical_angle_deg']:.4f} deg  r_c/t = {geometry['critical_radius_t']:.5f}")
    print(f"returned fraction F = {geometry['returned_fraction']:.5f}  (TIR {geometry['tir_fraction']:.5f} + Fresnel {geometry['fresnel_fraction']:.5f})")
    print(f"normal-incidence R = {geometry['normal_reflectance']:.5f};  at t = {BASE_THICKNESS_UM:g} um, r_c = {geometry['critical_radius_t'] * BASE_THICKNESS_UM:.1f} um")
    for result in results:
        print(f"\n== {result['absorption_model']}: {result['h_formula']}")
        print("encircled energy E(r/t): " + "  ".join(f"{k}:{v:.4f}" for k, v in result["encircled_table"].items()))
        print(f"exact ring radius {result['exact_ring_radius_t']:.3f} t")


def main():
    theta_c = np.arcsin(1.0 / BASE_INDEX)
    primary = Profile(BASE_INDEX, ABSORPTION_MODELS[PRIMARY_MODEL])
    geometry = {
        "base_index": BASE_INDEX,
        "base_index_source": "cellulose triacetate, textbook value; not from a film datasheet",
        "base_thickness_um_example": BASE_THICKNESS_UM,
        "base_thickness_source": "typical triacetate camera-film base, estimate; VISION3 sheets do not state it",
        "critical_angle_deg": float(np.degrees(theta_c)),
        "critical_radius_t": float(2.0 * np.tan(theta_c)),
        "critical_radius_um_at_140um": float(2.0 * np.tan(theta_c) * BASE_THICKNESS_UM),
        "normal_reflectance": float(fresnel_reflectance(0.0, BASE_INDEX)),
        "tir_fraction": float(1.0 - 1.0 / BASE_INDEX**2),
        "fresnel_fraction": float(primary.fresnel_total),
        "returned_fraction": float(primary.returned),
        "returned_fraction_formula": "F = integral_0^(pi/2) R(theta) 2 cos(theta) sin(theta) dtheta",
    }
    results = [analyse(name, m) for name, m in ABSORPTION_MODELS.items()]
    undercoat = analyse_undercoat()
    engine = analyse_engine()
    print_report(geometry, results)
    print(f"\n== engine kernel: t = {engine['base_thickness_mm']} mm, m = {engine['forward_exponent']}: ring {engine['peak_radius_mm']:.4f} mm, cut {engine['support_radius_mm']} mm keeps {engine['energy_kept_by_cut']:.4f}")
    print_undercoat(undercoat)
    document = {
        "description": "Halation PSF of an unbacked base (single bounce), normalized to unit volume; radii in units of base thickness t. Generated by Tools/halation-kernel/halation_kernel.py.",
        "geometry": geometry,
        "primary_model": PRIMARY_MODEL,
        "models": results,
        "undercoat": undercoat,
        "engine": engine,
    }
    text = json.dumps(rounded(document), indent=2) + "\n"
    for path in (OUTPUT, TEST_REFERENCE):
        path.write_text(text)
        print(f"wrote {path}")


if __name__ == "__main__":
    main()
