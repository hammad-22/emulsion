# Decisions

## 15 November 2026: the looks' grain is main's grain with four film-like changes (owner, MOV-162)

After grain v2 (datasheet density grain, MOV-30) and a grain fitted to the owner's scans (MOV-162, v3), the owner judged
whole-photo renders and preferred main's original grain ("at least it looks like proper grain, but not too much"), then
picked option 6 of the research candidates built on it: film tone (strongest in dark mids, fading in highlights),
softer specks, uneven speck brightness and a hint of color (12%) — "I like this version for the grain". Every film look
uses it (`Kernels.printGrain`), matched to main's strength: default 0.35, curated 0.25 / 0.15 / 0.405 (Night Glow), film
grain 0…1. Above 0.45 only the fine octaves grow, so the slider's top stays fine on smooth sky. Grain v2, its datasheet
tables and tools, and grain size/color are removed; the research is summarised on MOV-162. This replaces the 14 November
grain defaults below.

## 15 November 2026: AGPL-3.0-only, one repository (owner)

- **Licence:** the whole repository (engine, app logic, UI, apps, tools) moves from Apache-2.0 to **AGPL-3.0-only**. Why: the owner doesn't want a closed commercial product built on this work; AGPL requires anyone who distributes Emulsion or a modified version to publish their source under the same licence, while the owner, who holds all the copyright, keeps every option (App Store, closed Pro features, commercial licences).
- **Earlier versions:** everything published before this date stays available under Apache-2.0.
- **One repository.** The engine stays a package in this repo; split it out only when something other than the two apps needs it.
- **Third-party code:** no copyleft code or data may enter (GPL, AGPL, LGPL, CC BY-SA), so the owner keeps sole rights. Outside contributions need a contributor licence agreement first (not set up yet).
- **Open for counsel (MOV-94):** the App Store position and a trademark for the name and icon.
- **Commits:** no tool-attribution lines in commit messages or PR descriptions.

## 14 November 2026: film grain amount 1, size ×1.75, color 30% (owner, MOV-30)

Judged on 2400 px whole-photo renders at grain 1.0: the measured, fine, full-color grain was too plain ("fine feels like it's whatever"), size ×2 at 30% color too much ("medium feels a little too much"), and strongly colored grain looks bad. From ×1.25, ×1.5 and ×1.75 the owner picked ×1.75 ("slightly bigger"). Defaults: grain amount 1 (the datasheet granularity), size ×1.75 and color 30% (`FilmLook.grainAmount`, `grainSize`, `grainColor`; size and color are artistic). Size s gives the granularity of a frame s times narrower (Selwyn) at apertures wider than a clump; the clump width is artistic. Color keeps the grain's P3-luminance part and scales the rest.

- The film Grain control now spans 0…2 (`FilmLook.maximumGrainAmount`) so the default has headroom; the digicam process's Noise keeps 0…1 and its default 0.75 (owner: its top end stays capped).
- Curated film looks keep their relation to the default: their grain was scaled ÷0.35 (0.25 → 0.71, 0.15 → 0.43, 0.45 → 1.29).
- No migration: saved edits and recipes keep their stored grain amount (a recipe saved at 0.35 still prints at 0.35, now with size ×1.75 and color 30%).
- Recipes store size and color from format 2, with the film's backing (MOV-32); the digicam process still adds no fields of its own. Editor sliders for size and color are MOV-157.

## 14 November 2026: the digicam process reuses Grain and Halation (MOV-149)

The digicam process (Digicam 2004) stores its sensor noise in `Adjustments.grain` (shown as "Noise") and its in-camera processing in `Adjustments.halation` (shown as "Processing"), so recipe files keep format version 1; only the engine model (`emulsion-digicam-v1`) tells the processes apart. Renaming these fields later needs a recipe format bump. The look is owner-directed to be stronger and more washed out than the period measurements in places; `DigicamLook` and `docs/ENGINE.md` say where.

## 12 November 2026: traced datasheet curves stay local (owner)

12 Nov 2026: publish fitted stock parameters and tools; keep traced datasheet curves local until MOV-94 counsel review; then reconsider publishing them with attribution.

The repository keeps each stock's manifest, which pins its traced CSVs by SHA-256; the CSVs are local reference data outside git (`EMULSION_REFERENCE_DATA`, else `~/Documents/Emulsion Research/datasheet-tracings`), and the tests that need them run only where that folder exists.

## 10 November 2026: minimal glass editing (owner)

The owner chose an ultra-minimal editor with an immersive photo, generous native Apple Liquid Glass and controls revealed on demand. Use Photos-style adjustment rulers: one active adjustment, a horizontal tick-mark scale, fixed indicator, value readout and neutral detent. Ordinary stacked sliders are not the final design. Keep full-image aspect fitting and a neutral surround for judging the edit; do not add an ambient blurred-photo background. Rulers must support accessible increments and reset, and retain the selected control and edit through hiding and rotation. Look recipes remain MOV-65. Duo uses its own expanded composition and reserved-region APIs; show regular, folded and unfolded concepts to the owner before implementing that layout (MOV-119).

## 7 November 2026: native visual quality (owner)

The working prototype is not the final visual design. The iOS app should be beautiful and unmistakably native, with more transparency and Liquid Glass, while feeling fast and lightweight. MOV-54 owns the reusable visual system; MOV-55, MOV-56 and MOV-119 apply it to the library, editor and Duo layouts. Keep the photograph central and its color trustworthy, use system typography and controls, and avoid redundant effects or continuous decorative animation. Accessibility and measured device performance remain acceptance criteria.

## 28 October 2026: positioning and scope (owner)

| Question | Decision |
| --- | --- |
| First customer | **iPhone photographers.** Professional colorists come second, via a **desktop Mac Pro app** on the same engine. |
| Price | **Free** (iPhone and Mac). |
| Engine | **Open source**. Apache-2.0 at first; **AGPL-3.0-only since 15 November 2026** (see that entry). |
| Target devices | **The best current iPhones: iPhone 17 Pro / Pro Max and iPhone Duo.** All performance budgets are set on these; older devices are out of scope for targets. |
| Look names | **Descriptive names only.** No Kodak or Fujifilm names in the app, the store listing or the marketing (MOV-92). |
| Real film test shoot | **Funded** (MOV-89): 250D/500T, ECN-2, scan, optionally a 2383 print. It's the ground truth for every stock model. |
| Milestone order | Accepted from the deep review: M1 correct inputs + iPhone 17 Pro baseline → M2 free stills app on TestFlight → M3 film realism validated against real film → M4 video & interop → M5 Mac Pro app for colorists. |

### Differentiation (draft, to validate in MOV-86 and MOV-20)

> Emulsion is a free, open-source film lab for iPhone: shoot RAW and it develops your photo the way a real negative and print would, with no subscription and no black box, and the same engine colorists can run on a Mac.

The contrast with Dehancer iOS: free versus subscription, open versus closed, and film-lab simulation versus profile presets. The last point needs verifying in the on-device teardown.

### Consequences
- The colorist controls (three-way/CDL, curves, color mixer, scopes, masks) live in the Mac Pro app (M5).
- Apple Log 2 / Apple Wide Gamut and 48 MP ProRAW are first-class inputs (MOV-81, MOV-79).
- Being free removes in-app purchases and subscriptions from scope; sustainability is an open question for later.
- Open-sourcing needs a legal check on publishing digitized datasheet data, plus the patent check (MOV-87, MOV-94).

## 6 November 2026: product shape (owner)

| Question | Decision |
| --- | --- |
| iOS apps | **One app.** It opens straight to the camera, with instant capture from the Lock Screen and Camera Control (MOV-122). The editor is one swipe away and simple by default. |
| Capture | **Always RAW**, with a chosen **recipe** (named look, like Fujifilm film recipes) applied non-destructively on top and shown live in the viewfinder (MOV-121, MOV-65). |
| Mac app | Aperture/Lightroom-class pro app on the same engine; the iOS app is the simpler, cleaner version (MOV-120). |
| iPhone Duo | Equal priority with regular iPhones; unfolded layouts use the whole landscape canvas (MOV-119). |
| Repo layout | One monorepo: `Packages/` (EmulsionCore engine, EmulsionKit, EmulsionUI), `Apps/` (iOS, macOS), `Tools/`, `docs/`. Revisit as it grows (MOV-120). |
| Agent rules | `AGENTS.md` is the single source for Codex and Claude; Linear issues are living documents with a "For agents" section. |

## 10 Nov 2026 — Duo layouts retain the iOS 26 minimum (MOV-62/119/63)

Under the owner's delegated continuation, use an immersive aspect-fit photo on a neutral surround. On expanded canvases the editor shows every adjustment group in a persistent side inspector by default, dismissible with Adjust (an explicit choice survives folding); compact canvases keep the single ruler revealed by Adjust. The expanded library is a four-column grid beside a preview pane (photo, date, RAW/Edited) with an explicit Edit action, in the system appearance. Camera and Look recipes remain separate work.

The Xcode 27.2 SDK declares ArrangementView, ReservedRegion, split layout sizing and toolbar axis behavior available from 27.1. Keep the iOS 26 deployment minimum and ordinary-iPhone layout behind justified availability guards, an exception to the general no-back-deployment-fallback rule. Use size classes and reserved regions, never model-name/size detection or hinge angles. Keep edit sessions, group/ruler selection and library preview selection above layout branches. Native folded/unfolded proof is required before calling MOV-62/63 acceptance complete.

Sources: [ArrangementView](https://developer.apple.com/documentation/swiftui/arrangementview), [ReservedRegion](https://developer.apple.com/documentation/swiftui/reservedregion), [adaptive layouts](https://developer.apple.com/videos/play/tech-talks/111463/), [system vertical bars](https://developer.apple.com/videos/play/tech-talks/111462/). Checked against installed arm64 Simulator and device Swift interfaces, Xcode 27.2 (27B52).
