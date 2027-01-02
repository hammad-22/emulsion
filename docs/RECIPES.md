# Recipes

A recipe is a named artistic adjustment snapshot for Emulsion's built-in film models. It is not a stock file, a measured film match, an input transform, or a photo. It may choose one of the two bundled stocks (`standard`, `tungsten`; MOV-148); loading other negative/print models remains MOV-107. Descriptive curated names are Everyday, Warm Light, Quiet Color, Night Glow and Tungsten 800 (the tungsten stock rated 800 with the night settings, docs/ENGINE.md "Night film"; its amounts are artistic, pending owner approval). User names are user-supplied; counsel review of the naming policy remains MOV-92.

## Version and compatibility policy

JSON format version **6** (written) requires `formatVersion`, `engineModel`, `id` (UUID), `name`, `summary` and, in the `adjustments` object, all twelve adjustment values (exposure, warmth, tint, color, highlights, shadows, grain (0…1), halation, ratingStops (−2…2), highlightEnergyStops (0…10), scanToning (0…1) and lightLeak (0…1)), `lightLeakVariation` (a whole number, 0…16,777,215; a fraction, a string or a value out of range is rejected), `backing` (`none`, `undercoat` or `remJet`), `stock` (`standard` or `tungsten`), `printMaterial` (`film` or `paper`, MOV-213) and `colorMixer` (MOV-67: an object of the edited bands by name, `red`, `orange`, `yellow`, `green`, `aqua`, `blue`, `purple` or `magenta`, each with `hue`, `saturation` and `luminance`, −1…1; a missing band is neutral, so `{}` is a neutral mixer); an unknown backing, stock or print material is rejected. Format 6 exists because the paper print changes rendering: a format-5 reader would drop it silently.

Format version **5** (read only) is format 6 without the print material: it is read as `film`, which prints as before. Format 5 exists because the color mixer changes rendering: a format-4 reader would drop it silently.

Format version **4** (read only) is format 5 without the color mixer: it is read with a neutral mixer, which prints as before. Format 4 exists because the light leak (MOV-150) changes rendering: a format-3 reader would ignore its keys as unknown and print the photo without the leak, so it must reject a leaked recipe as a future version instead. `engineModel` names the render process: `emulsion-default-v1` (film) or `emulsion-digicam-v1` (the digicam process, MOV-149, which reuses `grain` and `halation` for its noise and processing and ignores the film settings). It describes the renderer's look compatibility, not an app build number or a fitted stock; "When a version changes" says when it changes.

Format version **3** (read only) is format 4 without the light leak, as the film-stack release (MOV-148) writes it: it is read with no leak (`lightLeak` 0, `lightLeakVariation` 0). Format 3 exists because the stock, rating, clipped-highlight estimate and scan toning change rendering, which optional keys in format 2 must not do. Before format 4 existed, this branch wrote its leak into format 3; those files were never released, and a format-3 file that has both leak keys is read with them (one without the other is rejected).

Format version **2** (read only) is format 3 without its four night settings (`stock`, `ratingStops`, `highlightEnergyStops`, `scanToning`): it is read with the standard stock at box speed, no clipped-highlight estimate, no scan toning and no leak, which is how a format-2 reader prints it. Format 2 requires the backing (MOV-32), which changes rendering. Format-3 keys in a format-2 file are unknown keys and are ignored.

Format version **1** (read only) is format 2 without `backing`. It is read with the backing `remJet`, the default, which is how a format-1 reader prints it. A `backing` key in a format-1 file is an unknown key and is ignored like any other, so a format-1 file renders the same in every reader.

Versions 1 to 6 and these two models are accepted (a digicam recipe written as format 1 before format 3 reached the app reads like any format-1 file). Unknown future or older versions and other models are rejected, with separate user-facing errors; a reader that only knows format 1, 2, 3, 4 or 5 rejects later formats as a future version. There are no other published recipe formats and no invented migrations. Missing fields, invalid types, non-finite values and values outside the editor's documented ranges are rejected rather than clamped. Unknown keys are ignored; they must not introduce rendering semantics without a version change. Names are trimmed, nonempty, at most 80 characters and free of control characters; summaries are at most 240 characters and free of control characters. Combined name/summary UTF-8 is limited to 4 KiB so pathological combining-character sequences cannot create an unshareable saved look. Individual imports are limited to 64 KiB before decoding. Direct Codable decoding also validates the version, model and settings.

## When a version changes

The policy for every change to a saved setting or to how one renders (MOV-178). Three things are saved: recipes (`recipes.json`, shared files and the camera's chosen look), photo edits (`Adjustments` in `library.json`) and, in recipes only, the two version fields.

**One promise:** an update never refuses a look or edit that an earlier app saved, and keeps the value of every setting the engine still has. What may change is the picture the engine makes from those values, under the engine rule below.

### `formatVersion`: the shape of the file

Add 1 when a recipe setting is added, removed, renamed, or changes unit or meaning; when an existing setting gets a new allowed value (a new stock, backing or wider range); or when a value that was optional becomes required. An older app then says the look needs an update instead of printing it wrong or calling the file damaged. Showing a control for a setting that recipes already store is not a format change.

- **Only the newest format is written. Every older format stays readable**, back to 1. `readableFormatVersions` never loses its lower end.
- **A missing setting reads as the value that prints the way it did before the setting existed.** That value is frozen. If the default in `Adjustments` changes later, the readers of older recipes and older library files must keep the old value explicitly.
- **A removed setting** is ignored in older formats. **A narrowed range or changed unit** is converted when an older format is read, never rejected. A key is never reused with a new meaning.
- **Numbers are taken in merge order.** Two open branches may both plan format 5; the second to merge takes 6 and adds the fixture for 5.

### `engineModel`: which renderer the values were chosen on

Before the first public release the identifiers stay `emulsion-default-v1` and `emulsion-digicam-v1`, and look changes land under them, recorded in `docs/DECISIONS.md` as today. From the first public release on, a process gets a new identifier (`emulsion-default-v2`) when the same settings print a **materially different** picture than the last release:

- mean ΔE00 above 1.0 or 95th percentile above 2.0 on any visual regression case of a frozen photo that uses that process, last release against the new render: `default-look`, `graded`, `localtone` and `tungsten800` for film, `digicam` for digicam (a new stock or process adds its own photo case); or
- a change to grain, halation, the light leak or digicam's noise and processing that the owner can see at whole-photo size. Whole-frame ΔE00 misses local effects, and a new grain pattern raises it without changing the look, so these are judged by eye, with grain compared at the same strength.

The numbers are a working threshold, not a viewer study. They sit well above the regression limits (mean 0.2, p95 0.5), which only detect that something changed. For scale, the fitted negative of 12 Nov 2026 moved the two photos by a mean of 1.4 to 1.7 and would count. Smaller changes and bug fixes keep the identifier.

**An identifier that `main` has written stays readable forever.** After a change, `RenderProcess(engineModel:)` maps the old identifier to the same process, the look prints with the new engine, and saving writes the new identifier. An older app refuses the new identifier (`recipeModelUnsupported`). A new process, such as digicam was, also gets its own identifier.

### Photo edits

- `library.json` has no version. A new field needs a default that leaves existing photos unchanged and a line in `Adjustments.init(from:)`. A value this app doesn't know falls back to the default and never makes the library unreadable (MOV-128).
- **A saved edit prints with the engine in the app.** After an engine update an old photo may look different; its settings and original file don't change, and files already exported stay as they are. A release that changes an `engineModel` says so in its release notes. The app keeps no old engines and shows no note on the photo (`docs/DECISIONS.md`, 25 Dec 2026).
- Edits don't record an engine model yet. The change that first adds a `v2` identifier must also start storing it in `PhotoRecord`; a record without one was made on `v1`. That keeps a per-photo note possible later.
- **Going back to an older app is not covered.** It ignores fields it doesn't know and drops them the next time it saves the library.

### Checklist for a pull request that changes a saved setting

1. `Adjustments`: the property with a neutral default, its range in `clamped()`, its line in `init(from:)`, and `AdjustmentsCodingTests`.
2. `Recipe`: `formatVersion` + 1, the key with the format that added it, and this file's format list.
3. Tests: add `References/Recipes/format-<n>.json` and its expected values to `RecipeFormatFixtureTests`, and add an index in the new shape to `SavedLibraryTests`. Never edit or delete an existing fixture: it stands for files people have.
4. Risk is **critical** in the pull request (`AGENTS.md`, stored formats).

## Photo and collection behavior

The grain seed and the framing (crop, straighten, turn and flip, MOV-236) belong to a photo and are absent from recipe JSON, so adding the framing changed no recipe format; the light leak's variation belongs to the look, so a recipe carries the leak it was saved with. Applying a recipe replaces the adjustment values, the backing, the stock and the print material, preserving the current photo's seed, its framing, its RAW white balance and original file. A recipe stores no white balance; a tungsten-stock recipe develops RAW at the stock's 3200 K balance unless the photo has its own white balance. Edits continue through the existing EditSession persistence and render path; Reset restores the photo's default values. No recipe reference is needed to render an existing photo. Deleting or changing a saved look never changes photos already edited with it. InputContract selection remains based on the original source and is not part of a recipe.

The shared Looks picker saves the current edit, applies a curated or saved look, imports JSON through the system file picker, and shares JSON using the native share interface. Import saves a new independent identity and does not automatically apply it. This avoids an imported UUID replacing another saved or curated look. Repeated imports create independent copies.

User recipes live in `Application Support/Emulsion/recipes.json`, separate from `library.json`. The collection is bounded to 256 looks and 4 MiB, and validated on read. Writes are atomic and precede visible changes. A corrupt, future-version or inaccessible collection stays on disk untouched; saving/import/deleting stays disabled for that store instance. Relaunch after resolving the file problem retries the read. Individual invalid imports do not modify either collection or the photo library. Write failures retain visible state and surface an error.

## Integration

MOV-121 can use `Recipe.applying(to:)` for camera defaults and `EditSession.apply(_:)` after capture. Choose the capture's deterministic seed separately; do not store a shared recipe seed. The existing camera topic currently uses Adjustments and defines no competing Recipe model.

PR32's Duo ArrangementWorkspace, expanded inspector default, compare gesture arbitration and cached rendered-photo continuity are independent of this flow. During integration preserve its EditorContent and inspector; add LooksButton to its EditorToolbar's bottom bar and pass RecipeStore through the app environment. Do not replace its layout with main's older EditorContent. The same LooksButton is already used by the Mac editor.

## Apple references

- [ShareLink](https://developer.apple.com/documentation/swiftui/sharelink) and [FileRepresentation](https://developer.apple.com/documentation/coretransferable/filerepresentation): native file sharing.
- [fileImporter](https://developer.apple.com/documentation/swiftui/view/fileimporter(ispresented:allowedcontenttypes:allowsmultipleselection:oncompletion:)): system JSON selection and security-scoped URL access.
- [Security-scoped resources](https://developer.apple.com/documentation/foundation/url/startaccessingsecurityscopedresource()): balance successful access with release.
