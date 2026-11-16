# Halation kernel (offline reference)

Derives the radial point-spread function (PSF) of halation from base-reflection geometry, tabulates how an absorbing
undercoat changes it, and tabulates the kernel the engine renders (MOV-32, MOV-148, `docs/FILM-THEORY.md` §6.1). Offline
tool only: nothing here ships.

```bash
python3 -m venv .venv && .venv/bin/pip install -r Tools/halation-kernel/requirements.txt
.venv/bin/python -I Tools/halation-kernel/halation_kernel.py   # prints the report, writes halation-kernel.json
```

It writes the same JSON to `Packages/EmulsionCore/Tests/EmulsionCoreTests/References/halation-kernel.json`, which
`HalationTests` reads. Deterministic (no random numbers); takes a few seconds.

## Derivation (single bounce, no backing)

1. A point in the emulsion sends light into the base Lambertian: power per solid angle ∝ cos θ, so the share in
   dθ is 2 cos θ sin θ dθ = d(sin²θ) (integrates to 1 over 0..π/2).
2. A ray at θ reflects at the back of a base of thickness t, index n, and returns at r = 2t tan θ;
   dr = 2t sec²θ dθ.
3. Back-surface reflectance R(θ): unpolarized Fresnel, base → air, below θc = arcsin(1/n); 1 (TIR) above.
   R rises continuously to 1 at θc (with infinite slope), so the profile has a steep edge, not a jump.
4. Power per unit emulsion area: h(r) = R · 2 cos θ sin θ dθ / (2πr dr) = R(θ) cos⁴θ / (4π t²) per unit light
   entering the base. This is irradiance on the emulsion plane.
5. Returned fraction F = ∫ R 2 cos θ sin θ dθ; TIR part = 1 − 1/n². The script divides h by F so ∫ h 2πr dr = 1.
6. Absorption in the layer re-exposed: a layer of normal optical depth τ absorbs (1 − e^(−τ/cos θ)) of the
   irradiance, so exposure ∝ R cos⁴θ (1 − e^(−τ sec θ)). Opaque layer: cos⁴θ (the primary profile,
   `irradiance`). Thin, weakly absorbing layer: R cos³θ (`thin_absorber`, kept as a sensitivity check).
7. Undercoat: an absorbing layer of normal-incidence density d between emulsion and base is crossed twice at θ,
   so h is multiplied by 10^(−2d/cos θ). Oblique (TIR) light is cut hardest, so energy moves inward. This form is
   the undercoat's (a backed stock) only.

Geometry (n = 1.48): returned fraction F = 0.584 (TIR 0.543 + Fresnel 0.041), r_c = 1.833 t, 50% of the energy
within 3.11 t and 90% within 8.03 t. Undercoat d = 0.5 keeps 1.85% (r50 2.13 t, r90 3.18 t).

## The engine's kernel (`engine` in the JSON)

h ∝ R(θ) cos^(4+m) θ: the extra cos^m stands for forward-peaked light entering the base (it is not Lambertian). t =
0.127 mm and m = 3.3 are calibrated to the owner's film (51 lamps; t 0.140 mm with m 4.6 fits equally: the pair is
degenerate). The kernel is cut at 0.5 mm, keeping 94% of the energy, and renormalized; the table gives h in 1/mm² every
5 µm and its encircled energy. The constants must match `Halation.swift` (`HalationTests.kernelMatchesTheDerivedProfile`).

## Inputs

- n = 1.48: cellulose triacetate, textbook value. Not from any film datasheet.
- t = 140 µm (only for the µm columns of the derivation): typical triacetate camera-film base, an estimate. Kodak's
  VISION3 sheets do not state it. The derivation is in units of t.
- Not modelled: multiple bounces (the emulsion/air front surface also traps light by TIR), the emulsion's own
  thickness and scatter, index mismatch at emulsion/base, and absorption in the base itself.
