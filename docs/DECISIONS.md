# Decisions

## 29 December 2026: grain, halation and light leaks go down before the crop (delegated, pending owner review, MOV-236)

A crop, straighten, turn or flip is applied to the finished picture, after every effect. Reasons:

- It is what happens to film: the whole negative is exposed and developed, and the crop is made in the enlarger, so cropping enlarges the grain.
- Moving the crop never changes the picture inside it. Laid down after the crop, the grain would swim and the light leak would jump to the new edges with every adjustment.
- Turning the crop off gives back exactly the photo that was there.

The cost: a very tight crop looks grainier, and a light leak outside the crop is cut away. Grain stays adjustable. A crop belongs to its photo: looks, stamping and the Lab's slots never carry one, and Reset removes it.

## 29 December 2026: every pull request can merge without asking the owner (owner)

Asked whether `AGENTS.md` should let the parent session merge every pull request without asking, critical ones included, the owner said yes. This replaces the rule of 27 November 2026 that medium, high and critical changes each needed the owner's approval. The checks, review, proof and merge gate in `AGENTS.md` are unchanged, and a `do-not-merge` or `manual-review` label still stops a merge.

## 29 December 2026: the night tungsten look is named Cinema (owner, MOV-92)

"Tungsten 800" becomes "Cinema", because one film maker lists "800 TUNGSTEN" as infringing its marks. Only the name people see
changes: the look's ID, settings and pictures stay the same, so saved photos and recipes are unaffected, and tests and goldens
keep the internal name `tungsten800`. A look someone saved under their own copy keeps the name it was saved with. "Cine" was
considered first; the owner chose "Cinema" because the same film maker's original policy claims "CINE" as a nickname for its
film, while its statement says others may use "cinema". Counsel review of the name stays open.

## 26 December 2026: slide film ships as our own dye curves (owner)

Slide film needs each dye's density over wavelength in its stock file (MOV-221). The owner: "let's go with our own curves but it's based off research from the makers". So only our own fitted curves are published, based on the makers' published datasheets, and traced chart points stay out of the repository, as decided on 12 November 2026. `emulsion-fit slide` fits them and reports how far the colors move (`docs/CONSTANTS.md`, "SlideDyeFit").

## 25 December 2026: light leaks on JPEG and HEIC print as on RAW (delegated, pending owner review, MOV-191)

Where a leak supplies the light, a JPEG or HEIC now prints it through the film like a RAW, instead of keeping the photo's
own tone and colour on it. Leaks on these photos get brighter and richer, and lose a green cast; RAW, and photos without a
leak, are unchanged. Film's white is dimmer than a photo's pure white, so pure white under a strong leak settles to film's
white, as on RAW. The engine identifier stays the same (`docs/RECIPES.md`, "When a version changes": nothing is released
yet). The before and after pictures are in the pull request.

## 25 December 2026: old photos print with the current engine (delegated, pending owner review, MOV-178)

Saved looks and photo edits from any earlier version always open. After an engine update an old photo prints with the new
engine, without a note on the photo; its settings and original stay as they were, and release notes say when a look
changed. Chosen over keeping old engines (every old renderer would have to ship and be tested forever) and over a note per
photo (nothing to compare against yet). It can still change: no version has been released, and the rules keep a per-photo
note possible. The full policy, with the threshold for a new engine identifier, is in `docs/RECIPES.md`, "When a version
changes".

## 24 December 2026: a film backing menu beside Halation (MOV-143)

The default backing and every strength stay as they were (whether the default changes is still open, MOV-32). The editor
offers two backings, "Anti-Halation" and "No Backing": the undercoat and rem-jet return the same light, so they are one
choice. "No Backing" also turns on the lamp energy the owner picked for the night looks (below), because a removed
backing alone leaves no visible rim around a clipped lamp. Chosen while the owner was away; easy to change later.

## 24 December 2026: contact sheet in the iPhone library (MOV-177; not yet reviewed by the owner)

The issue asked for a mock first. The owner said to build something and fix it later rather than wait, so the design below is a delegated choice.

- **Chosen:** a contact sheet. Rolls are sections of one vertical grid, with whole frames and frame numbers, in the system appearance. It shows a shoot at a glance, keeps selection, the Duo's four columns and the preview pane, and adds one button.
- **Not chosen:** one horizontal film strip per roll. It looks more like film, but hides most of a long roll and puts sideways scrolling inside vertical scrolling. No sprocket holes or edge markings: a film border is MOV-164.
- **A roll** is one shoot (no pause over 3 hours) on one film, derived from the date a photo joined the library, not its capture date.

## 16 November 2026: the night looks' lamp energy is the stronger option (owner, MOV-148)

The owner judged night-glow-v3 good and picked its "stronger" option as the default: lamp energy Night Glow 8.8 stops,
Tungsten 800 9.25 (one stop over the calibrated 7.8 / 8.25). The halation slider still makes it weaker or stronger.
With it, two fixes to the clipped-highlight estimate's evidence terms (artistic): a lit surround now takes the whole
boost away (a clipped cloud inside bright sky got a pink blob), and a soft clip costs up to 6 stops over hardness
0.95–0.7 (a daylight café's tiny warm bulbs got red discs). No per-frame gate.

## 15 November 2026: halation redesigned to match the owner's film (MOV-148; parent approved)

The owner rejected every halo option as "too fuzzy"; measured against 51 lamps of the owner's 800T, our halos were 3–4×
weaker at the lamp, started from nothing at its edge and spread red over 14–45% of the frame. The redesign: one compact
kernel, R(θ)·cos^(4+m)θ with t 0.127 mm and m 3.3 calibrated to the film and cut at 0.5 mm, convolved on a fixed 40 µm grid
on a 36 mm frame (the Gaussian fit, the pyramids, `halationSpread` and the tungsten stock's green share 0.03 are removed;
the green share is one engine value for every stock); k = amount × 0.005; no per-frame bright-scene gate; the
clipped-highlight estimate judges the surround by its clipped share and gives extended clipped areas +2 stops instead of
nothing (artistic). Revised the same day after the lead's review of the renders (amber, hollow rims): the green share is
0.03 (rims red, hue 46° against the film tubes' 35–48°), a pixel counts as fully clipped at 0.9 of the clip level (what
night DNGs reach), and the lamp energy is Night Glow 7.8 / Tungsten 800 8.25 stops. Halo strength follows each source's
clipped area, lowered by two artistic evidence terms (soft clip, lit surround; learned energy is MOV-158), so a handful
of lanterns and windows get clear rims and pinpoints none (a first try with 4 extra stops for small sources lit about 50
sources equally on one night frame and was removed). This replaces the scatter share, spread and lamp energy of the entry below. Numbers:
docs/FILM-THEORY.md §6.1.

## Superseded 15 Nov 2026 (see above): 15 November 2026: Tungsten 800 halation (owner)

Tungsten 800 halation (owner): lamp energy 5.25 stops, i.e. slightly less than the 5.5 between A=5 and B=6; scatter share 0.05; spread 0.4 (MOV-148). The halation amount now means the share of exposing light that scatters into the base, 0…0.1 (`Halation.maxScatterShare`): the owner rejected a red veil over the whole photo, and their film shows no ordinary-light halation at edges. This makes every look's halation much subtler, deliberately; Night Glow (0.65, unbacked, no lamp estimate) is now far weaker and is flagged for the owner, not retuned.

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

## 14 November 2026: the night tungsten look is named Tungsten 800 (owner)

The night tungsten look is named Tungsten 800 (MOV-148); renamed Cinema on 29 December 2026 (above). Counsel review of the name is still open (MOV-92).

## Superseded 15 Nov 2026 (see above): 14 November 2026: subtler halation for Tungsten 800 (owner)

The owner found the halation "too overpowered" and asked for it to be more subtle while keeping its colour, which the parent session took as a yes to the bright-scene gate. Tungsten 800's clipped-highlight estimate drops from 4 to 2 stops, the tungsten stock's halos narrow to 0.4 of the derived widths (calibrated to the owner's 800T scans, FILM-THEORY §6.1), and the estimate is gated off in bright frames (docs/ENGINE.md, "Night film").

## 14 November 2026: film grain amount 1, size ×1.75, color 30% (owner, MOV-30)

Judged on 2400 px whole-photo renders at grain 1.0: the measured, fine, full-color grain was too plain ("fine feels like it's whatever"), size ×2 at 30% color too much ("medium feels a little too much"), and strongly colored grain looks bad. From ×1.25, ×1.5 and ×1.75 the owner picked ×1.75 ("slightly bigger"). Defaults: grain amount 1 (the datasheet granularity), size ×1.75 and color 30% (`FilmLook.grainAmount`, `grainSize`, `grainColor`; size and color are artistic). Size s gives the granularity of a frame s times narrower (Selwyn) at apertures wider than a clump; the clump width is artistic. Color keeps the grain's P3-luminance part and scales the rest.

- The film Grain control now spans 0…2 (`FilmLook.maximumGrainAmount`) so the default has headroom; the digicam process's Noise keeps 0…1 and its default 0.75 (owner: its top end stays capped).
- Curated film looks keep their relation to the default: their grain was scaled ÷0.35 (0.25 → 0.71, 0.15 → 0.43, 0.45 → 1.29).
- No migration: saved edits and recipes keep their stored grain amount (a recipe saved at 0.35 still prints at 0.35, now with size ×1.75 and color 30%).
- Recipes store size and color from format 2, with the film's backing (MOV-32); the digicam process still adds no fields of its own. Editor sliders for size and color are MOV-157.

## 14 November 2026: the digicam process reuses Grain and Halation (MOV-149)

The digicam process (Digicam 2004) stores its sensor noise in `Adjustments.grain` (shown as "Noise") and its in-camera processing in `Adjustments.halation` (shown as "Processing"), so recipe files keep format version 1; only the engine model (`emulsion-digicam-v1`) tells the processes apart. Renaming these fields later needs a recipe format bump. The look is owner-directed to be stronger and more washed out than the period measurements in places; `DigicamLook` and `docs/ENGINE.md` say where.

## 12 November 2026: fitted default negative (delegated, pending owner review)

The default stock's negative is fitted to the H-1-5207 (VISION3 250D) datasheet: a toe-and-shoulder curve per layer in dye amount, and an APD printing-density matrix from the reconstructed dye set (MOV-25, MOV-88). The print contrast is rebalanced per channel so print × printing-density gamma is 1.33 on every channel, the old default's overall level; that level stays artistic (MOV-5). Made under the owner's delegated continuation, pending owner review of the look: blacks lift slightly (≈500:1 instead of ≈900:1), system gamma at mid-gray rises from 1.24 to 1.27, and saturated colors print a little less saturated through the matrix's cross terms. Measured against the previous goldens (CIEDE2000, neutral edits): gray wedge mean 0.55 / max 1.8, 24-patch chart mean 2.5 / max 6.3, skin-like patches 1.4, the two frozen photos 1.4–1.7 mean, and P3 primaries mean 3.9 / max 9.7, the largest change; the visual regression goldens were regenerated with it. The shipped default file names no film brand (MOV-92): its provenance says only that the negative is fitted to a published daylight-balanced ECN-2 camera-negative datasheet and points, by `sourceSHA256`, to the committed (unshipped) fit in `EmulsionFit/Resources/StockData/`, which keeps the datasheet's publisher, title, revision and URL. `emulsion-fit negative --bundled-default` writes it.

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

## 26 Dec 2026: photo paper prints are a setting, off by default (MOV-213)

Owner: "let's have it as a setting so we can toggle it". Off is the default, so existing photos and looks don't change. The bundled paper holds our fitted parameters only: no traced points, no brand names. It is not checked against real prints and its colors are not settled (the datasheet's dye chart can be read two ways), so it stays labeled that way, and its values stay in one replaceable file, until a side-by-side with real prints.
