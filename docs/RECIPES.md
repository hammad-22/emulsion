# Recipes

A recipe is a named artistic adjustment snapshot for Emulsion's built-in film models. It is not a stock file, a measured film match, an input transform, or a photo. It may choose one of the two bundled stocks (`standard`, `tungsten`; MOV-148); loading other negative/print models remains MOV-107. Descriptive curated names are Everyday, Warm Light, Quiet Color, Night Glow and Tungsten 800 (the tungsten stock rated 800 with the night settings, docs/ENGINE.md "Night film"; its amounts are artistic, pending owner approval). User names are user-supplied; counsel review of the naming policy remains MOV-92.

## Version and compatibility policy

JSON format version **3** (written) requires `formatVersion`, `engineModel`, `id` (UUID), `name`, `summary` and, in the `adjustments` object, all thirteen adjustment values (exposure, warmth, tint, color, highlights, shadows, grain (0…2 for film, 0…1 for the digicam process), halation, grainSize (1…3), grainColor (0…1), ratingStops (−2…2), highlightEnergyStops (0…10) and scanToning (0…1)), `backing` (`none`, `undercoat` or `remJet`) and `stock` (`standard` or `tungsten`); an unknown backing or stock is rejected. Format 3 exists because the stock, rating, clipped-highlight estimate and scan toning change rendering, which optional keys in format 2 must not do. `engineModel` names the render process: `emulsion-default-v1` (film) or `emulsion-digicam-v1` (the digicam process, MOV-149, which reuses `grain` and `halation` for its noise and processing and ignores the film settings). It describes the renderer's look compatibility, not an app build number or a fitted stock. A future incompatible renderer must use another model identifier and define any supported conversion explicitly.

Format version **2** (read only) is format 3 without its four night settings (`stock`, `ratingStops`, `highlightEnergyStops`, `scanToning`): it is read with the standard stock at box speed, no clipped-highlight estimate and no scan toning, which is how a format-2 reader prints it. Format 2 requires the backing, grain size and grain color (MOV-32, MOV-30), which change rendering. Format-3 keys in a format-2 file are unknown keys and are ignored.

Format version **1** (read only) is format 2 without `backing`, `grainSize` and `grainColor`. It is read with their defaults (`remJet`, 1.75 and 0.3). Those keys in a format-1 file are unknown keys and are ignored like any other, so a format-1 file renders the same in every reader of this version.

Versions 1, 2 and 3 and these two models are accepted (a digicam recipe written as format 1 before format 3 reached the app reads like any format-1 file). Unknown future or older versions and other models are rejected, with separate user-facing errors; a reader that only knows format 1 or 2 rejects later formats as a future version. There are no other published recipe formats and no invented migrations. Missing fields, invalid types, non-finite values and values outside the editor's documented ranges are rejected rather than clamped. Unknown keys are ignored; they must not introduce rendering semantics without a version change. Names are trimmed, nonempty, at most 80 characters and free of control characters; summaries are at most 240 characters and free of control characters. Combined name/summary UTF-8 is limited to 4 KiB so pathological combining-character sequences cannot create an unshareable saved look. Individual imports are limited to 64 KiB before decoding. Direct Codable decoding also validates the version, model and settings.

## Photo and collection behavior

The grain seed belongs to a photo and is absent from recipe JSON. Applying a recipe replaces the adjustment values, the backing and the stock, preserving the current photo's seed, its RAW white balance and original file. A recipe stores no white balance; a tungsten-stock recipe develops RAW at the stock's 3200 K balance unless the photo has its own white balance. Edits continue through the existing EditSession persistence and render path; Reset restores the photo's default values. No recipe reference is needed to render an existing photo. Deleting or changing a saved look never changes photos already edited with it. InputContract selection remains based on the original source and is not part of a recipe.

The shared Looks picker saves the current edit, applies a curated or saved look, imports JSON through the system file picker, and shares JSON using the native share interface. Import saves a new independent identity and does not automatically apply it. This avoids an imported UUID replacing another saved or curated look. Repeated imports create independent copies.

User recipes live in `Application Support/Emulsion/recipes.json`, separate from `library.json`. The collection is bounded to 256 looks and 4 MiB, and validated on read. Writes are atomic and precede visible changes. A corrupt, future-version or inaccessible collection stays on disk untouched; saving/import/deleting stays disabled for that store instance. Relaunch after resolving the file problem retries the read. Individual invalid imports do not modify either collection or the photo library. Write failures retain visible state and surface an error.

## Integration

MOV-121 can use `Recipe.applying(to:)` for camera defaults and `EditSession.apply(_:)` after capture. Choose the capture's deterministic seed separately; do not store a shared recipe seed. The existing camera topic currently uses Adjustments and defines no competing Recipe model.

PR32's Duo ArrangementWorkspace, expanded inspector default, compare gesture arbitration and cached rendered-photo continuity are independent of this flow. During integration preserve its EditorContent and inspector; add LooksButton to its EditorToolbar's bottom bar and pass RecipeStore through the app environment. Do not replace its layout with main's older EditorContent. The same LooksButton is already used by the Mac editor.

## Apple references

- [ShareLink](https://developer.apple.com/documentation/swiftui/sharelink) and [FileRepresentation](https://developer.apple.com/documentation/coretransferable/filerepresentation): native file sharing.
- [fileImporter](https://developer.apple.com/documentation/swiftui/view/fileimporter(ispresented:allowedcontenttypes:allowsmultipleselection:oncompletion:)): system JSON selection and security-scoped URL access.
- [Security-scoped resources](https://developer.apple.com/documentation/foundation/url/startaccessingsecurityscopedresource()): balance successful access with release.
