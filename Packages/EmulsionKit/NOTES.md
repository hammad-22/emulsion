# EmulsionKit notes

The reasoning behind EmulsionKit code that is too long for a one-line comment. Each section is
named after the type that points to it.

## AVCameraSource

- Manual exposure is per physical lens session. The source checks the active format before accepting
  a setting and waits for the exposure operation before allowing another camera control or shutter.
  Unchanged exposure values use AVFoundation's Current constants. iOS 27 aperture stops are exposed
  only for formats that report a variable aperture and support each recommended stop. Reset returns
  the device to continuous auto exposure. Focus never overrides custom exposure.
- Apple specifies speed prioritization for photo capture with locked ISO and duration, including
  ProRAW. [AVCaptureDevice exposure API](https://developer.apple.com/documentation/avfoundation/avcapturedevice/setexposuremodecustom%28duration%3Aiso%3Acompletionhandler%3A%29).

- Keep the physical lens buttons from AVFoundation discovery. Add in-sensor stops when the configured physical input reports native factors and ProRAW. Cache verified stops as lenses are visited, and recheck them when selected. Zoomed capture requests the standard resolution. Bayer capture requires 1×.

- Follows Apple's AVCam sample: an actor whose executor is the capture session's serial queue, so
  every session call runs on that queue.
- Physical cameras only, never a virtual one: Bayer RAW requires a zoom factor of 1
  (AVCapturePhotoOutput.h, Bayer RAW rules), and virtual cameras change lenses by zoom. The same
  applies to `CameraLens`.
- **Viewfinder pixel format:** the camera's native full-range YCbCr, which Core Image reads
  directly with its color attachments; BGRA only if a device lacks it.
- **Rotation:** frames stay in sensor orientation; each carries the rotation that turns it upright
  (`CameraFrame`), so rotating the interface never rebuilds the pipeline. With the viewfinder's
  layer, the rotation coordinator's preview angle turns frames upright for the interface
  orientation the layer is shown in (AVCaptureDevice.h).
- **Lens switching (`use`):** swaps the input to the requested lens (or the wide lens), then
  re-applies the RAW formats and photo sizes, which belong to the device's active format. If the
  new lens has no RAW format, the previous input goes back with its RAW state; if that fails too,
  no input stays (`rawPixelFormat` is nil) so a later `start` sets the camera up again. `input`,
  `lens` and the RAW state always describe what the session runs. `swapInput` keeps the old input
  when the new one can't be added.
- **RAW format:** both RAW pixel formats the lens offers are discovered after the input is added
  (RAW formats only exist with a video source), with ProRAW enabled first, before `startRunning`, as
  enabling it later reconfigures the whole pipeline. ProRAW is the automatic choice, else Bayer RAW;
  each capture asks for one format (`CaptureFormatChoice`), checked against
  `availableRawPhotoPixelFormatTypes` again at the shutter, at the largest size. Bayer RAW must
  prioritize speed, as must a custom (manual) exposure; otherwise ProRAW may use the output's maximum,
  quality (AVCapturePhotoOutput.h, RAW rules). The rule reads each capture's format, not the session's
  `rawFormat`. The embedded preview (2048 px) is enough for the editor's "Original" view on a phone
  without decoding the RAW. The format recorded in `CaptureInfo` is read from the delivered RAW
  pixel buffer, falling back to the one asked for.
- **Zoom and the capture format:** an in-sensor stop offers ProRAW only, since Bayer RAW requires 1×, so a
  `.both` or `.bayer` choice falls back to ProRAW there, and `unavailableReason(for:flashMode:)` names the zoom ("Bayer RAW
  is available at 1× only.") only when the lens offers the choice's formats at 1× (`unzoomedRAWFormats`), else the lens;
  `CaptureInfo.requestedResolution` records the standard resolution a zoomed capture asks for.
- **Flash and the capture format:** flash On captures 12 MP (`CameraCapabilities.resolution(for:flashMode:)`), and
  `CaptureInfo` records the resolved resolution and the flash mode each frame was captured with.
- **Overlapping captures (MOV-245):** responsive capture is turned on wherever `isResponsiveCaptureSupported` says so, and a
  capture calls `onReady` once its exposure has ended and `captureReadiness` is ready. Whether iOS supports it with ProRAW or
  Bayer RAW is unknown until tried on a phone; where it doesn't, the next photo waits for delivery, never for saving. Apple
  rules out zero shutter lag, which it needs, for manual exposure. Fast capture prioritization stays off: it may lower the
  quality asked for. Dark frames never overlap another photo.
- **System pressure:** the camera reports the pressure and lowers its frame rate under it, which
  also lightens the viewfinder's film render. 20 fps from `serious`, as Apple's AVCam sample
  throttled (AVCaptureSystemPressure.h advises throttling there); 10 fps from `critical`, an
  artistic judgement to roughly halve the film render's cost again. From `shutdown` the system
  interrupts the session itself. Adding a camera's input resets its frame durations
  (AVCaptureDevice.h), so a lens is throttled again each time it is switched to; `.invalid`
  frame durations restore the format's default rate.
- **Beside another app (MOV-142):** multitasking camera access is turned on before every start, recovery
  included (it reverts whenever support drops), where the session supports it; setting it elsewhere raises.
  AVCaptureSession.h grants it to VoIP apps only, which Emulsion isn't and must not claim to be, so an
  ordinary iPhone still pauses with `multipleForegroundApps`. An Apple engineer was told iPhone Duo supports
  it for every app but hadn't tried it (developer.apple.com/forums/thread/855269). Apple advises against it
  for ProRAW apps, for heat and dropped frames; the system pressure throttle above is the safeguard.
  Unverified on a device: Duo support, RAW capture and pressure in Split View.
- **Session notifications** are registered before the session starts, since `startRunning` itself
  may interrupt it (a camera another app holds). The session restarts itself after an interruption
  (AVCaptureSession.h). After a media services reset the session is restarted, as Apple's AVCam
  sample does; any other runtime error, or a restart that doesn't take, is reported as a failure
  the user can retry.
- **Focus:** a tap focuses and exposes once and turns on subject-area monitoring; when the scene
  changes the camera returns to continuous focus and exposure at the centre. A camera that can't be
  locked for configuration (another app holds it) keeps its current focus and exposure; there's
  nothing for the user to do.
- **Lens magnification** comes from the 35 mm equivalent focal lengths (AVCaptureDevice.h, iOS 26),
  or the field of view if one is unknown.

## CameraDirections

- An iPhone Duo has a camera above each display, so which way a camera points depends on the display
  showing its picture. `CameraDirectionObserver` wraps `AVCaptureDeviceDirectionCoordinator` for one
  view; an app with a picture on both displays keeps one per view. Follows Apple's
  [Choosing a camera by the direction it faces](https://developer.apple.com/documentation/avkit/choosing-a-camera-by-the-direction-it-faces).
- The source uses Duo's two physical front cameras, not the virtual one, which has only what both
  share. iPhones with one display use their one front camera; before iOS 27.1 position decides.
- A view that lists any front camera treats an unlisted one as not facing the viewer: a closed Duo
  leaves out its covered inner camera. Where no front camera is listed, position decides.
- If no usable camera points the other way, Switch Camera goes from a front camera to the rear lenses,
  so they always stay in reach.
- When a fold turns the active front camera away from the viewer, the best camera that points at them
  takes over, rear lenses first. The rear lenses are never swapped out by a fold, and a camera the
  user chose stays until its direction changes. `CameraModel` decides, once a photo in flight is done; a
  source only lists its cameras and uses the one it is given.
- Whether a front camera offers RAW is known only once it is connected. One that doesn't is reported
  once, the previous camera returns, and it is never offered again.
- `CaptureInfo.lens` records a Duo front camera as `ultraWide`, its device type; nothing says yet that
  it was a front camera. RAW from Duo's front cameras, the time a switch takes and the outer display's
  picture orientation are unverified: they need a Duo.

## CameraSource

- `frames()`: viewfinder frames, newest only: a slow consumer skips frames instead of queueing them.
  `events()`: interruptions, unrecoverable errors and system pressure, every event in order, since
  each changes what the camera screen shows. Each call to either starts a new stream and finishes
  the previous one (`SourceStream`); the consumer's loop ends when the source goes away.
- `start(lens:)` falls back to the wide lens if the device lacks the requested one, and asks for
  camera access first if the user hasn't decided yet.
- `focusAndExpose(at:)` takes a point of the upright frame as displayed: 0…1, top-left origin.
  `FrameGeometry` converts it to the sensor-native point of interest `AVCaptureDevice` expects
  ((0,0) top-left, (1,1) bottom-right per `focusPointOfInterest`).
- `attachViewfinder` hands over the viewfinder's layer so frames can be turned upright for the
  interface orientation it's shown in. `ViewfinderLayer` is `@unchecked Sendable` because the
  camera never touches the layer itself: it only passes it to `AVCaptureDevice.RotationCoordinator`,
  which keeps it weakly and reports on the main queue (AVCaptureDevice.h), as Apple's AVCam sample
  does from its capture actor.

## HighlightBracket

Dark frames for measuring clipped highlights (MOV-158; docs/ENGINE.md, "Measured clipped highlights"). Off by default
(`AppSettings.highlightBracket`); rendering from stored maps is a separate switch (`rendersMeasuredHighlights`, off
until the measured path is calibrated on a device). Nothing here has run on a phone: every capability is checked at
runtime, every failure ends in "no map" with the reason in `HighlightCaptureReport`, and the main photo is kept.

- **Main shot unchanged.** `AVCameraSource.capture` sets it up without reading the bracket; dark frames are a second
  request after the main photo is delivered, so they never delay or alter it.
- **Frames.** Bayer RAW (listed beside ProRAW once ProRAW is enabled, AVCapturePhotoOutput.h), `.speed` (required for
  Bayer), about 12 MP (the measurement develops at 2048 px), zoom 1 (required for Bayer). `DarkFramePlan` shortens the
  exposure first, then lowers ISO, within the active format's limits; it never changes the aperture, so dark frames see
  the main frame's lens opening (the target phone's aperture is variable and mechanical). Unreachable stops are taken as
  far as they go and recorded as requested and planned. Planned from the device's exposure after the main shot; the
  measurement uses both frames' Exif (t·ISO/N²), falling back to the planned stops without it.
- **With the lab's pairs** (`CaptureInfo`, Bayer then ProRAW): dark frames follow the pair's last frame only, so none
  sits inside the pair's measured gap, and only that frame's photo gets a map (`aPairTakesItsDarkFramesAfterTheLastFrameOnly`).
- **`.bracket`:** one `AVCapturePhotoBracketSettings` of manual-exposure settings, at most
  `maxBracketedCapturePhotoCount` (the lighter frames are kept when it allows fewer). That count is read in the
  configuration captures use (ProRAW enabled); whether it differs with ProRAW off, and whether manual brackets honour
  the requested exposure on the variable aperture, must be read on a device. No zero shutter lag for brackets.
- **`.singleShots`:** plain Bayer captures with the device locked to each exposure (`setExposureModeCustom`, aperture
  kept); the viewfinder shows the dark exposure meanwhile. The previous exposure comes back afterwards, also on
  failure or timeout: a locked or custom one at its own duration and ISO (`ExposureRestore`), an automatic one by its
  mode. The configuration lock is never held across a wait.
- **Bounded.** `capture` waits at most `DarkFrameDeadline.timeout` for the dark frames, then returns the main photo
  with `darkFramesTimedOut`; a late camera callback resumes nothing.
- **Hypotheses, second-hand:** manual exposure is fully respected only for speed-prioritized captures; an iOS 26 forum
  report (Apple Developer Forums thread 812325) of bracketed frames' highlights compressed in processed output (these
  frames are RAW, which may avoid it). The report's per-frame Exif, planned values and gaps are the first device check.
- **Storage.** The dark frames stay in memory until measured on `RenderService`'s actor (MOV-147), then only the map is
  written, as `<original>.highlights`; HDR gain-map imports are measured the same way, only while renders use maps (at import, else on first open). Deleting a photo deletes its map.

## CaptureInfo

- How a photo was captured, for the experimental lab build (MOV-179): format, the resolution asked
  for, the RAW size delivered (`AVCaptureResolvedPhotoSettings.rawPhotoDimensions`), lens, hardware
  identifier, the Exif exposure, the flash mode and whether the flash fired
  (`AVCaptureResolvedPhotoSettings.isFlashEnabled`, read in `PhotoCaptureDelegate`; the mock fires for On only), and
  for a pair its frame and the gap from the first frame by `AVCapturePhoto.timestamp`. No location or other personal
  data. Fields added later (`flashMode`, `flashFired`) are optional, so older records decode with nil.
- `PhotoRecord` and the library index don't store it: `CameraModel.lastCaptures` carries it, and an
  app that wants to keep it sets `captureRecorder` (the lab build writes its own sidecar; the normal
  app sets none, so nothing is stored).
- **Unverified on a device** (the Apple docs don't say, and no supported iPhone was at hand): whether
  Bayer RAW can be captured with ProRAW enabled, alternating per capture; whether Bayer RAW comes at
  48 MP; quality-prioritization limits per RAW type beyond the header's Bayer rule; the real gap
  between the frames of a pair; whether `isFlashEnabled` on the delivered photo's resolved settings reports an Auto
  flash that fired. The code discovers formats at run time, never assumes them, and
  records what was delivered, so the lab build's sidecars answer these.

## CameraEvent

Events happen to a running camera on its own, not at the app's request. `interrupted` resumes by
itself (`interruptionEnded`); `failed` is an error the camera couldn't recover from, and starting it
again may work. Interruption reasons map `AVCaptureSession.InterruptionReason`:
`multipleForegroundApps` is another app on screen beside this one, where the session lacks multitasking
camera access ("AVCameraSource", MOV-142); `other` covers the rest (the app moved to the background, a
call took the audio). Pressure levels map `AVCaptureDevice.SystemPressureState.Level`.

## CameraFrame

The rotation (0, 90, 180 or 270 degrees, clockwise) travels with the frame instead of being applied
by the capture connection: rotating video data output buffers rebuilds the capture pipeline
(AVCaptureSession.h, `videoRotationAngle`), which would stall the viewfinder on every interface
rotation. `init(drawing:)` draws on the CPU into a BGRA buffer tagged sRGB, like a camera frame
tagged with its color space, so the stand-in camera and tests make no GPU context (MOV-127).

## CameraModel

- Owns the camera screen's state: starts and stops the camera, switches lenses, focuses where the
  user taps, shows the recipe live in the viewfinder, and adds each capture to the library as an
  untouched original whose edit starts as the recipe shown at the shutter press.
- `status` combines `lifecycle` (what the app asked for and how that went; never `interrupted`) with
  a pause the system imposed. An interruption queued before `stop` is ignored, so the next start
  reports a camera that's still taken instead of looking paused.
- `start` prepares the renderer and the viewfinder's tables while the camera starts, so the first
  frame doesn't wait. A renderer that can't be prepared fails on the first frame instead; the
  camera still starts. Denied or restricted access is shown by the screen, without an alert.
  A session that fails before `start` finishes ends it as unavailable, so Try Again shows (MOV-226).
  Only the latest start or stop decides the outcome: a start outdated by either reports nothing, and stops
  the source only if no newer start is using it (MOV-227).
- `stop` also stops a camera that failed while running, so a later recovery can't restart it behind
  the app. It forgets an interruption: a camera that's still taken reports it again on the next
  start.
- **Hardware shutter (MOV-61):** `handlesHardwareShutter` decides when the camera screen takes over Camera Control and
  the volume buttons (`onCameraCaptureEvent`). While it is false the system gets the buttons back, as Apple asks of an app
  that can't respond. It ignores the waits in `acceptsInput`. A press during a lens or exposure change is taken when the
  change ends; one while an exposure ruler is dragged applies the stop shown first (`dialedExposure`); one while
  the shutter is held (seconds, with dark frames on) or the buffer is full is dropped, as on the on-screen shutter. AirPods stem presses are capture events too
  (AVCaptureEvent.h). The system sends events only to an app using a real camera; no button is checked on a phone yet.
- Lens switches are ignored while a photo is in flight, so the capture finishes on its lens.
- **Back to back (MOV-245):** each press is a task that takes its photos, waits for the press before it, then stores them, so
  the library keeps the order pressed, each with its own press's look. `acceptsShutter` opens when the camera can take
  another photo (`CameraSource.capture`'s `onReady`, else delivery) and the buffer has room ("CaptureBuffer"); `acceptsInput`
  (lens, zoom, exposure, camera) also waits until no photo is in flight. A failed save is counted in
  `CameraError.saveFailed` and the rest still save.
- `stop` waits for the photos in flight before it stops the source: stopping the session under one loses it. It leaves
  the source alone if the camera was started again meanwhile.
- A press the camera hasn't answered after `photoTimeout` (for each press in flight, up to three) is reported as failed and no longer
  holds up the controls, `stop` or the saves behind it. If its photos arrive after all, they are stored then.
  `AVCameraSource` itself refuses lens and exposure changes, and new photos if that capture never released the shutter,
  until it ends or the camera is stopped.
- **Capture format:** `AppSettings.captureFormat` is resolved by `CameraCapabilities.formats(for:flashMode:)` (the flash
  mode is required, so no caller forgets it);
  `.automatic` (the default) is one frame of `rawFormat`, as before. `.both` takes Bayer RAW, then
  ProRAW (Bayer first: it is the speed-prioritized frame), each stored as its own photo, sharing a
  `CaptureInfo.Pair`. A choice the lens lacks falls back to what it offers;
  `unavailableReason(for:flashMode:)` says why so the UI can disable it (one rule: `isAvailable`, every format of
  `CaptureFormatChoice.requiredFormats` offered). A pair is captured whole first, then stored in order, so
  writing the first DNG is neither inside the measured gap nor delaying the second frame; it briefly holds both
  RAW files in memory. If the second frame fails, the first is still stored and the error shown. `isCapturing` holds until the
  last frame is taken; `captureCount` counts
  shutter presses.
- **Flash with Both:** Both is unavailable while the flash is On (`formats(for:flashMode:)` falls back to one frame
  and `unavailableReason(for:flashMode:)` names the flash, in one sentence with the zoom or lens when Both also lacks a
  format there: "Both needs Bayer RAW, which is available at 1× only, and the flash off."), since a second flash a
  moment later lights a different scene. With
  flash Auto, Both stays available: the first frame uses Auto and the second is captured with the flash off, which
  each frame's `CaptureInfo.flashMode` records. `.automatic` is one frame with the chosen flash mode, as in the
  normal app.
- `viewfinderTiming` is filled only while `recordsViewfinderTiming` is on (the debug overlay), so a
  release build doesn't change an observed property 30 times a second.
- A viewfinder that can't render (the engine failed to load) reports `unavailable` once instead of
  staying black without a word.
- Artistic: the viewfinder's grain seed changes every frame, so grain looks alive rather than like a
  pattern fixed on the glass.

## MockCameraSource

A stand-in camera for the Simulator (which has none) and tests: the bundled sample photos as a live
viewfinder, one per lens, panning slowly so it visibly moves. Capture returns the sample's JPEG:
there's no DNG to bundle, since the samples are synthetic renders, not camera files. Frames are drawn
on the CPU, so the stand-in makes no GPU context of its own: the renderer's stays the only one
(MOV-127). Frames are 768 × 1024 (portrait 3:4, like a phone held upright) at about 30 fps; crops
use whole pixels inside the sample so every frame is exactly that size. Emitted interruptions pause
frames, as a real session's do. It offers both RAW formats unless a test restricts them, and makes up
a fixed, plausible `CaptureInfo` (sizes, exposure) for the JPEG it returns.

## PhotoStore

- Originals live in one folder (Application Support by default) with an index of their
  non-destructive edits (`library.json`). The index is written before the library changes, so what
  the app shows is what the next launch finds.
- `lastError` holds problems no caller could be told about directly (loading, saving an edit,
  deleting). A failed save is reported once until a save succeeds, so a full disk isn't reported on
  every slider rest.
- **Imports:** the original is prepared off the main actor (`OriginalImporter`), then committed
  against the latest library with no suspension between reading the current photos, committing and
  publishing, so imports cannot restore a deleted record or overwrite an intervening edit.
  Cancellation before the commit removes only this import's files; a committed import succeeds even
  if its caller is cancelled immediately afterward. Staging folders are nested (`.import-…`) so they
  are never mistaken for recoverable originals, and any left by a closed app are removed at launch.
  The final move fails rather than overwrite an existing file.
- **Recovery:** an index that can't be read right now (file protection) is not corrupt: it is kept
  as it is and never overwritten. A corrupt index is moved aside as `library-unreadable-….json` so its
  edits can still be recovered, and records that still decode keep their edits; other originals
  are listed again with the default look. The recovered list is written at once, so the next launch
  finds it rather than no index.
- **Exposure anchors:** saved anchors are handed to the render service at launch; it measures again
  for an original that changed. A newly measured anchor is saved at once, then any others measured
  within `exposureAnchorSaveDelay` are batched, so opening a library of unmeasured RAWs writes the
  index about once a second, not once per photo.

## PhotoRecord and StoredExposureAnchor

Only a record's ID and file name are required: any other field missing from the index gets a
default, so adding a field never makes an existing library unreadable (MOV-128). The exposure anchor
(MOV-134) is RAW only, saved after the first develop so a relaunch develops with it instead of
measuring the file again (MOV-141). It is a cache: one that doesn't decode is measured again rather
than failing the record. It belongs to the file it was measured from: `Source` records the file's
size and modification date, read from the file system each time because `URL.resourceValues`
caches on the URL, which would hide a change.

`created` is when a photo was taken with the app, or joined the library if it was imported; the contact sheet's rolls follow it. The library keeps the order of saving. `captureDate`
(MOV-233) comes from the file's Exif and is only what the app says about the photo, through `dateTaken`, on the clock where it was taken. Libraries from before
it was stored show the date a photo joined.

A failed measurement is an error and is never saved (MOV-224). Before that it was saved as 0, which
is also a real value (files without a gain table), so a saved 0 without `failuresAreErrors` is
measured once more and saved again.

## Adjustments defaults

Grain seeds are whole numbers below 2^23 (`Adjustments.grainSeedCount`), which a float holds exactly in the grain
kernel. A photo's seed is derived from its ID so re-renders, exports and resets match, and photos
differ.

## RecipeStore and RecipeTransfer

The Lab offers its provisional look in memory by stable ID (MOV-201). Only saved and imported looks
go into the recipe index. Deleting a built-in sets a preference for that ID. The old Lab wrote a
random-ID copy with an empty summary. On first use the store remembers the first exact match by
original name, empty summary and original adjustments, and hides it without rewriting the index.
A readable old index without that match counts as a deletion, even if the old Lab never seeded it.
The old file cannot distinguish an identical user copy from the seed. Later copies stay independent.

Saved looks are separate from the photo library. A failed read never enables an overwrite; a missing
file is a new collection, not an unreadable one. Reads are bounded even when a provider doesn't
report a reliable file size. An imported recipe gets a new identity, so it never overwrites a saved
or curated look, and importing doesn't apply it. Shared recipes are written to a unique temporary
folder each time, so concurrent shares stay independent; the system purges temporary files.

## TemperatureScale

The Temperature ruler's scale is negative mired (−10⁶ / kelvin). Equal steps in mired are roughly
equal visible steps at any temperature, where equal steps in kelvin are coarse at tungsten and
imperceptible at shade. It is negated so the ruler increases with the kelvin setting, which renders
warmer, the way Warmth does.

## RenderService

- **Measured highlights (MOV-158):** with `rendersMeasuredHighlights` on, a photo's stored map is attached to its
  preview develop, thumbnail and export (`Negative.withHighlightEnergy`); off, renders are byte-identical to before.
  The open photo's map and the last few read stay decoded (`keptHighlightMaps`; each up to about 16 MB decoded); the thumbnail cache keys on whether a render used one.
- **Preview size:** editor previews are developed and rendered no larger than
  `maxPreviewDimension` (2560 px). A phone screen's long edge is about that (2622 px on iPhone 17
  Pro), and a larger window, such as a 5K Mac display, only scales the preview up: before the cap, 12
  cached develops at a 5K window held about 585 MB. Exports are always full size.
- **Preview cache:** develops are kept within `previewCacheBytes` (half-float RGBA, 8 bytes a pixel),
  least recently used first, instead of 12 by count; the newest is always kept.
- **Order:** library work runs on this actor one job at a time. Thumbnails ask at `.utility`
  (`priority(forMaxDimension:)`) and the editor at `.userInitiated`, and the actor's default executor
  runs higher-priority jobs first, so a slider step jumps queued thumbnails: 343–383 ms → 10–23 ms
  behind eight 12 MP thumbnails (`RenderQueueProbe`, Mac). That is runtime behaviour, not a documented
  guarantee; the probe shows if it changes. A thumbnail stored on disk is read
  before the actor is asked, so it never waits behind a render. A render checks for cancellation
  again after its develop, so a superseded slider step skips its look render.
- **Exports stay on the actor** (MOV-163), at the editor's priority: once running, an export holds
  the actor until it's done, and a slider step asked for meanwhile waits for the rest of it. A
  `.utility` export was tried and dropped: it also runs on slower threads, so saving took longer. Running exports beside previews would mean a full-size
  RAW decode at the same time as a preview's decode of the same file, which MOV-147 found unsafe in
  some decoder states, and both peaks at once (2.2–2.3 GB for a 48 MP export). Revisit after
  MOV-147's owned-buffer develop lands, with peak memory measured on a device.
- **Variants:** `image`/`refinableImage(_:_:maxDimension:variant:)` take a `RenderVariant` (the lab's tuning, comparison
  and one-effect view, NOTES "Lab"). Nothing isolated is the `tuning:` call itself, caches included; `.standard` is
  today's render. One effect alone is never cached nor written as a thumbnail, and applies to film edits only: a digicam
  edit renders whole.

## ScopeMeter
Waveform, RGB parade, vectorscope and false color for the Mac app (MOV-69), measured from the frame the viewer shows and never fed back into a render.

- **What the numbers are.** The frame is converted to 8-bit sRGB, as `RGBHistogram` does, and every pixel is counted. The waveform is Rec. 709 luma of the code values, the parade is the codes themselves, and the vectorscope is Rec. 709 Cb and Cr (128 is neutral). False color uses linear luminance in stops from 18% gray *as displayed*, after the print; it is not scene exposure. Display white is 2.47 stops above 18%.
- **How it counts.** Core Image writes each pixel's cell number (column × 256 + level, or Cb × 256 + Cr) into a 32-bit float texture, and Apple's `MPSImageHistogram` counts all 65,536 cells in one pass, so there is no kernel of our own. Cell numbers carry an extra ½ because whole numbers sat on bin edges and two bins miscounted. Use one channel per pass: with 65,536 entries a four-channel texture counts all channels into the first (measured on an M4 Max, macOS 27.2).
- **False color** adds one `CIColorThreshold` step per zone, in linear light, so zone edges don't follow a table's spacing. It reads the 8-bit sRGB texture, not the `CGImage`: Core Image linearized code 13 of a `CGImage` 3% too dark, which moved it a zone down.
- **Timings:** `EMULSION_PERF=1 swift test -c release -Xswiftc -enable-testing --filter ScopeProbe`. At the largest preview (2560 × 1920) on an M4 Max each took 3 to 8 ms, depending on what else the Mac was doing.

## ThumbnailFiles

- Rendered thumbnails (up to 512 px) are kept as JPEG files in Caches/Emulsion/Thumbnails, so a
  relaunched library shows them without developing every visible photo again; the system may
  delete the folder when space is short.
- A file's name covers the photo (its URL) and, hashed, its file's size and modification date, the
  whole edit and the rendered size (`RenderService.previewDimension`), so any change misses instead
  of showing a stale thumbnail. A folder per build (app version and executable), so a new engine
  never shows an old build's renders; other builds' folders are removed on the first write.
- Bounded at `byteLimit`: past it, the least recently shown files (by modification date, touched on
  every read) are deleted down to three quarters of it.
- JPEG at quality 0.9 is a deliberate, artistic trade: a stored thumbnail is not bit-identical to a
  fresh render, which only the library grid shows. Reading happens off the main actor; `cachedThumbnail`
  only looks in memory.

## LatestRenderCache

Keeps the latest editor-sized render of each photo, so a photo view rebuilt in a new layout (folding
or unfolding iPhone Duo, opening the editor from the library preview) shows the photo at once while
it renders again at its new size. It never holds an original. Thumbnail-sized renders are skipped:
the grid would otherwise push out the photo being edited, and `ThumbnailCache` already keeps those.
The app's store is an `NSCache` the system may purge whenever memory is short.

## AppSettings

The camera's recipe is kept as a snapshot (its encoded JSON), like a photo's edit, so it survives
the recipe being deleted from the saved looks; missing or unreadable reads as the first curated look.
`CuratedLooks` is a constant, non-empty list (EmulsionCore's `RecipeTests`), so the precondition on
it can't fail.

`capturesToSave` is `CaptureAutoSaver`'s line, not a preference; it is here so it is stored with the setting it serves.

## CaptureBuffer

- Photos taken but not stored yet, limited by bytes, since a 48 MP RAW is about three times a 12 MP one. A press reserves
  Apple's typical ProRAW size for its frames; what arrived replaces that. An empty buffer takes any press.
- 300 MB, or a quarter of the memory iOS still allows when the camera screen opens if that is less: a judgment, not
  measured on a phone. It counts delivered files, not AVFoundation's own buffers for photos being processed.
- The app asks for background time while anything is unsaved (`BackgroundTime`, iPhone app). iOS decides how long that is;
  photos still unsaved if it then ends the app are lost.

## CaptureAutoSaver

- Camera captures are developed at full size and added to Photos one at a time, as Save to Photos does, after the
  library has stored them; the shutter never waits. Exports hold `RenderService`'s actor, but viewfinder frames run
  beside it, so the camera stays live. Imports are never auto-saved.
- iOS refuses GPU work in the background, so `pause()` puts the photo being developed back in line and its render is
  discarded; `resume()` develops it again, also after a relaunch (`AppSettings.capturesToSave`).
- A photo leaves the stored line before it is developed: if a full-size develop ends the app (memory), the next launch
  skips it instead of failing the same way. That photo is then only in Emulsion's library. Once developed it goes back in
  line until Photos has it, so an app ended in between adds it at the next launch; ended just after, Photos can get it twice.
- An export holds up the editor's preview, so the line waits while a photo is open there (`PhotoStore.openPhoto`), and
  opening one cancels the export under way and puts its photo back in line. The export stops at its next step, not at once.
  A new photo in the unfolded Duo's library preview does the same, but the line goes on once it has rendered.
- Exports run at the thumbnails' priority after a short head start, so new photos appear in the library first.
- Turning the setting off drops the captures still waiting. A photo deleted while it develops is not added.
- Photos dates each one by when it was taken (`PhotoRecord.created`), however late it develops.
- Refused access turns the setting off, so it reports once rather than at every shot.
- **Unverified on a device:** the viewfinder's frame rate while a 48 MP capture develops, and memory with the camera running.

## PhotoExport

- The file is developed when the share sheet asks for it, not when it opens, so opening the sheet costs nothing and the
  file has the latest edit. Save to Files is the share sheet's own action.
- The iPhone share sheet is a popover underneath, so its `ShareLink` must sit in a menu or button of ours, not in the
  toolbar's `.secondaryAction` overflow, which crashed it.

## Lab

The lab build (MOV-179) is an internal research tool, never a product: it judges engine parameters on a real phone so
the findings can become the main app's defaults. Every lab-only type lives in target `EmulsionLab`
(`Sources/EmulsionLab/`, library product `EmulsionLab`; tests in `Tests/EmulsionKitTests/Lab/`,
`@testable import EmulsionLab`), so deleting both folders and the target removes it; the lab's file names are
`LabFileName` there; EmulsionKit never imports it, and only the iOS lab build links it (`Apps/iOS/AGENTS.md`, "Lab
build"). What stays in EmulsionKit is shared: `EditControl`, `EditSession.appliedLook`,
`MemoryProbe` (the render probes use it), the defaulted `tuning:` and `comment:` parameters of `RenderService`,
`RenderVariant` (below), and
`FileManager.setAside(_:prefix:)` (`FileManager+SetAside`, also `PhotoStore`'s; keeps the file's extension). `package`
access, for the lab target only (the same package; the apps and EmulsionUI can't see them): `PhotoStore.folder` and
`renderService`, `DeviceModel.identifier`, `Adjustments.restingEdit`, `Adjustments.defaults(for:look:)`,
`EditSession.saveDelay`, `CaptureInfo.shutterSpeed(_:locale:)`, `setAside`. Lab strings are plain English, not localized; lab files
have no format stability or migration.

- **Data:** `LabEdit` is the photo's ordinary `Adjustments` plus the `LabTuning` being judged. The tuning never enters
  `Adjustments`, a `Recipe`, `PhotoRecord` or the library index: `LabSidecarStore` keeps it, with the A/B `LabSlots`,
  the `LabHoldMode`, the `CaptureInfo` and the look the photo was left on (`lookID`), per photo in `lab-sidecar.json`
  beside the index, as `LabCoding` JSON (debounced atomic writes encoded and written off the main actor; `flush()`
  writes on the caller and may briefly wait for a write under way; an unreadable file is moved aside once).
  `record(_:for:)` fits `CameraModel.captureRecorder`. Deleted photos are forgotten: every `LabSession` prunes the
  sidecar to the library's photos (`prune(keeping:)`) and shows only pair mates still in the library.
- **Pairs:** a pair's gap is from its first frame to this one, by the camera's clock, else the delivery dates; a gap
  that isn't positive and finite is stored as nil (unknown), since a zero-shutter-lag ProRAW frame may carry a
  timestamp from before the first frame (unverified on device).
- **Controls:** `LabControlGroup` (halation, grain, light leak) lists `LabControl`s, which conform to `EditControl`
  like the editor's `AdjustmentControl`, so a ruler generic over `EditControl` can draw both. `LabSession.controls(for:)`
  returns them resting on `LabSession.reference` (`resting(on:)`), so the ruler's reset and detent, the readout's stars
  and "Reset to approved" agree: the look's values with the approved tuning, on the edit's stock. A control without a
  reference rests at the editor's resting edit with the approved tuning. Every key path is valid to write: the frame width snaps to the offered
  widths (`allowedValues`; a picker suits it better than a ruler), the light leak variation rounds to a whole number,
  and the green share at the stock's own value stores nil. The digicam process has no lab controls. Adding a grain
  parameter is one `grain(...)` line in `LabControlGroup`. Every halation control is rendered (`Halation+Tuning` in
  EmulsionCore) except the clip start and full shares (`notYetRendered`, their notes say "Not yet rendered."): they set
  the clipped light, which `RenderService` measures once per photo from a full-size develop and shares between renders
  (`Renderer.measureClippedLight`, `ClippedHighlights`), so tuning them would need a measurement per tuning;
  `LabTuning.effective(for:)` sets them back to approved, so moving only them keeps the approved render and caches. A support
  radius past 0.78 mm coarsens the glow's grid (51 µm at 1 mm) so its kernel stays within 20 taps; its note says so.
  Moving thickness, exponent or support integrates a new kernel per step on the CPU (about 17 ms at a 1 mm support,
  Mac, under load); the last four are cached.
- **Rendering:** `RenderService.image`, `refinableImage`, `cachedThumbnail`, `latestRender` and `export` take a trailing
  `tuning` (default `.approved`). At approved, and for digicam edits (the renderer ignores the tuning there), every
  cache key is exactly the main app's (the rule is `LabTuning.effective(for:)`): `ThumbnailCache.Key.labTuning` is nil
  and `LatestRenderCache` keys on the URL alone. Any other tuning keys thumbnails by the clamped tuning and is never
  written to disk (`ThumbnailFiles` has no file for it); `LatestRenderCache` keeps one tuned stand-in in total (URL,
  tuning, image), replaced by each new tuned render, matched exactly, cleared by `remove`. `latestRender(_:_:tuning:)`
  takes the edit, so its tuning is keyed by the same rule as the stored render (a digicam edit's is approved);
  `latestRender(_:)` is the main app's. Develops (`previews`) don't depend on the tuning and are shared.
  `export(..., comment:)` writes the comment as the Exif user comment, beside the original's capture date and
  camera data (`ExportMetadata`, MOV-91).
- **What the screens bind to:** `LabSession`, one open photo. It wraps an `EditSession`, so ordinary edits still reach
  the library. `init(editor:store:sidecar:measurements:)` shares the editor screen's own session, so both edit the
  same photo and `close()` leaves it open; `init(photo:...)` makes its own, which `close()` closes. `capture` and
  `pairMates` are read once at init. The session: `edit`, `groups`, `controls(for:)`, `resetToApproved`, `reseed`, `shuffleLeak`, `apply` (`LabLooks`),
  `save(to:)` and `toggleSlot`, `holdMode`, `render` (a `RenderVariant`: the tuning, the comparison edit for the hold
  mode, the isolated effect and gain), `readoutText` and `copyableReadout()`, `settingsFile()` and
  `exportWithSettings`. `look` is one rule, observed: the look last applied in the editor (`EditSession.appliedLook`,
  set by `apply`, cleared by `reset()`, so the editor's own Looks picker counts), else the first lab or curated look the edit matches, else the look this photo was
  left on (the sidecar's `lookID`, written by `apply` and `close()`). `reference` is that look's values.
  `settingsFile().exifComment()` is always whole JSON within `maximumCommentLength`: past it, only the tuning that
  differs from approved with the look and device, and past that a pointer to the settings file.
  `LabMeasurements.measurePreview` times the lab's own previews, through `image(_:_:maxDimension:render:)`, so a
  one-effect view is timed as shown; `measureExport` times an export with its peak memory
  (`MemoryProbe`) and logs it to `LabMeasurementLog` (`lab-measurements.jsonl`, bounded: past the limit it keeps the
  newest 80%, so a full log isn't rewritten each append; `fileURL` to share). Lab JSON shares `LabCoding`.
- **Shared photo views:** `RenderVariant` (EmulsionKit, engine types only: tuning, comparison edit and tuning, the
  effect isolated and its gain) is what `RenderedPhoto` renders besides the plain edit, so EmulsionUI never imports the
  lab; `LabSession.render` builds it directly (MOV-196). `RenderService.image` and
  `refinableImage(_:_:maxDimension:variant:)` with nothing isolated are exactly the `tuning:` calls, so `.standard` is
  the main app's render and cache path; with an effect, the uncached one-effect path below.
  `RenderVariant.rendersWholeEdit(of:)` is the one rule for which applies; `RenderedPhoto` asks it before showing a
  cached render.
- **Owned by the UI session (MOV-189):** the SwiftUI environment key carrying the variant, and `RenderedPhoto` rendering
  it and showing `comparison` in place of the original. Nothing in EmulsionUI changed here.
- **One effect alone:** `LabViewMode` (normal, halation, grain or light leak only) maps directly to
  `RenderVariant.isolating`; `RenderService.image(_:_:maxDimension:variant:)` renders the ordinary image or, for a film
  edit, `refinableIsolatedImage` (internal: two renders through `Renderer.render(_:_:isolating:...)`, never cached, on
  the same preview develop as `render`). The digicam process has no one-effect views (the renderer throws for it), so a
  digicam edit renders whole, and `LabSession.render` shows the normal view for it (its `viewMode` is kept).
  `refinableImage(_:_:maxDimension:variant:)` also returns the clipped-light measurement to await when the render was
  made without it, for one effect too, so a screen renders once more when it lands, as
  `RenderedPhoto` does for the editor. Known, lab-only: a
  one-effect view renders again on every gain change.
- **Privacy:** readouts, the Exif comment and the log hold the device model, OS version, camera settings and engine
  values, never a location, user name or file path. The settings file adds the `CaptureInfo`, capture time included.
