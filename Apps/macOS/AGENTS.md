# macOS app

Native macOS 26 SwiftUI shell. Models, edit sessions, imports and rendering come from `EmulsionKit`; reusable views come from `EmulsionUI`.

- Read `Packages/EmulsionUI/AGENTS.md` for shared view rules. Keep Mac navigation and window layout here, without duplicating model or render code.
- Use a native sidebar and resizable photo/control split. A single window owns the open edit until coordinated multi-window editing is designed.
- The window is a contact sheet (`LibraryScreen`, `Library/`) or the open photo (`PhotoEditor`: viewer, filmstrip, `GradeInspector`). `LibraryScreen` owns the one `EditSession` and the ratings; views below it get values and closures.
- `LibraryScreen` keeps the chosen scopes (`ScopeDisplay`), since `PhotoEditor` is rebuilt for each photo. False color covers the photo only on screen; it never reaches an export.
- Menu bar commands (`LibraryCommands`) act through `LibraryActions`, which `LibraryScreen` publishes as a focused scene value; put a new shortcut there, not on a toolbar button too.
- `PhotoSelection` (EmulsionKit) decides what clicks and arrow keys select in the contact sheet. `LibrarySelection` holds it as a reference: SwiftUI keeps calling the `onKeyPress` closure made when a view took focus, so a value or `@Binding` read there is stale. Read live state through a reference in key handlers.
- Film stocks are named by what they are balanced for (Daylight, Tungsten), never by speed-and-balance codes, which are a manufacturer's product names (MOV-92).
- Star ratings (`PhotoRatings`) live in app preferences, keyed by photo ID, never in the library index.
- Build with `xcodebuild -project Apps/macOS/Emulsion.xcodeproj -scheme Emulsion -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build`.
- Run the built app, add sample photos, edit, compare, switch photos and reopen to verify persistence. Keep screenshots for PR Proof. Also rerun the iOS walkthrough after shared UI changes.
