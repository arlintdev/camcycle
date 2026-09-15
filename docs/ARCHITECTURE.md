# CamCycle 2.0 — Architecture

Project: `/Users/austin/Documents/Production/Apps/camcycle`, branch `feat/main-app-2.0`.
Scope: the `CamCycle` app target only. `CamCycleExtension/` and `Shared/CamCycleConstants.swift`
are not modified; the extension stays at 1.7 and needs no re-approval. The app moves 1.8 → 2.0.

This document is the build spec for three sequential implementers (§20). Everything an
implementer needs to make a seam compile — type names, published properties, method
signatures, queue labels, UserDefaults keys, pbxproj IDs — is stated here. Where two
reasonable designs disagreed, §1 records the decision and why, so nobody relitigates it.

Measured baseline (Xcode 26.5 SDK, `MACOSX_DEPLOYMENT_TARGET 14.0`, `SWIFT_VERSION 5.0`):
the 1.8 tree compiles from clean with **zero Swift warnings** and `BUILD SUCCEEDED` under
the exact gate command in §19. Every step must end in that same state.

**2.1 (branch `feat/framing`) adds the safe area**: a global `Framing` value in
`EffectSettings` (§6.1) that anchors the overlay inset and the name tag to the part of the
frame cropping consumers keep (§7), an optional fit mode in the processor (§8), a preview-only
guide (§12.2) and a *Framing* card in the Effects pane (§15.6). The extension stays at 1.7;
the app moves 2.0 → 2.1 (§18). With the default `.widescreen` the pipeline's output is
byte-identical to 2.0.

**2.3 (branch `feat/layers`) replaces the single overlay with layers**: `EffectSettings.overlay`
becomes `EffectSettings.layers: [OverlayLayer]` (up to three, composited in list order, each
with a corner *or* a free position, its own rotation and mirror); `CaptureEngine` owns three
overlay slots; the Overlay pane is retired and *Preview & Cameras* becomes the one page where a
shot is built — layer cards that expand to the camera's controls, and insets that are dragged
into place on the preview. §22 is the spec; the sections it supersedes are amended in place
and point there. The extension stays at 1.7; the app moves 2.2 → 2.3 (§18).

**2.4 (branch `feat/screen-source`) starts with the frame rate**: measured on 2.3, one camera
held 29–30 fps but the main camera plus two overlay cameras fell to ~14 fps. §23 records the
diagnosis from the code and the changes: each overlay camera now runs the smallest 16:9 format
that covers its inset instead of 720p, capped at 30 fps (`CaptureFormatChooser`, §11); the
per-frame artwork is IOSurface-backed so CoreImage reads it without a copy (§8); and
`PipelineHealth` splits every frame into capture wait / graph / draw / emit, publishes the split
in `PipelineStats` and logs it once a second at debug level (§10). Output, behaviour and every
security property are unchanged.

**2.4 then adds the screen as a source** (§24): a `Source` is a camera *or* a display, window or
application, named by a `SourceID` whose camera spelling is the bare `uniqueID` every 2.3 key already
stores; `CameraCatalog` becomes `SourceCatalog`; each of the four feed slots pairs the untouched
`CameraFeed` with a `ScreenSourceFeed` over ScreenCaptureKit; a screen frame is held rather than
aged and a screen main source is clocked by the `FrameTicker`; Screen Recording joins Camera on
Extension & Status; windows and apps come from `SCContentSharingPicker`. The extension stays at 1.7;
the app moves 2.3 → 2.4 (§18).

---

## 0. Hard constraints (restated, non-negotiable)

- No commits, pushes, signing, notarizing, installing, or running the built app.
- Nothing under `CamCycleExtension/` changes; `Shared/CamCycleConstants.swift` is not touched
  (nothing in this design needs a Shared addition).
- Hand-written pbxproj (`objectVersion 56`), 23-character IDs. Every new `.swift` file gets a
  `PBXFileReference`, a `PBXBuildFile`, a group entry and a Sources-phase entry in
  `E0000001000000000000001`, using exactly the IDs allocated in §3.3. `plutil -lint` after
  every edit.
- Swift 5 language mode, macOS 14 deployment target, no third-party code, no SwiftPM.
- Zero errors, zero Swift warnings at the gate (§19.1) at the end of every step.
- Style: doc comments say *why*; small focused types; no TODO/placeholder/mock code; no dead
  code; existing UserDefaults keys keep their names.
- Security properties that must survive: the Accessibility event tap stays opt-in and off by
  default; no network code anywhere (`URLSession`, `Network`, `NW*`, `CFNetwork` greps stay
  empty); Vision and CoreImage run in-process; the extension's sink authorization is untouched;
  Pause still stops every `AVCaptureSession` so the camera indicator goes out.

---

## 1. Decisions and their reasons

The pipeline-first design is the base. The following table lists every point where the two
designs disagreed and what this document does.

| Topic | Decision | Why |
| --- | --- | --- |
| App entry point | AppKit-owned: `@main enum CamCycleMain` builds `NSApplication`, sets an `AppDelegate`, installs a code-built `NSMenu`, runs. The SwiftUI `App`/`Settings` scene is removed. | The window is already AppKit-owned; Start hidden, status-item activation, occlusion gating and a single reopenable window all need the `NSWindow`. A code-built menu can carry any key equivalent (F-keys, arrows) derived from the shortcut table; SwiftUI `KeyboardShortcut` cannot, and its default menu for a windowless `Settings` scene is toolchain-dependent. |
| Be Right Back emission | **Timer-driven** (`FrameTicker`, 30 fps on the processing queue) emitting one cached 420v card buffer. Camera frames are dropped at the delegate while BRB is on. | Works with Pause + BRB (cameras released, card still goes out, extension's stall detector stays satisfied) and with no camera at all. A camera-clocked card stops when the camera stops. |
| Preview presentation | `AVSampleBufferDisplayLayer.sampleBufferRenderer` fed a **separate per-frame `CMSampleBuffer` wrapper carrying `kCMSampleAttachmentKey_DisplayImmediately`**. No control timebase. | Deterministic: no frame can be judged late and dropped. The wrapper is one small CF object per frame and never touches the buffer the sink receives. |
| Blur opt-in | `BackgroundBlur.enabled` is **session-only** (excluded from `CodingKeys`, false at launch). Strength and quality persist. | The brief says "opt-in per session and off by default". |
| Auto-switch vs overlay camera | Rotation and ⌃⌘0 cycling **skip** every camera that is an enabled overlay layer. 2.0–2.2: an explicit selection of the overlay camera **swapped** main and overlay. **2.3 (§22.3): an explicit selection of an overlay's camera *disables that layer*** (its settings survive; the row says why) — nothing is reassigned. **2.4 (§24.3): rotation and cycling run over sources, and a screen source takes part only once its rotation box is ticked.** | Skipping is deterministic and visible. With three layers a swap has no obvious target, and a silent reassignment would move a shot the user arranged by hand. A timer must never put a desktop on the air by default. |
| Overlay session preset | 2.0–2.3: `.hd1280x720` when supported, else the session default. **2.4 (§23): the device's `activeFormat` is chosen per slot — the smallest 16:9 format at least the inset's size, preferring native 420v and keeping the 720p format's Center Stage / Portrait / Studio Light / Reactions support — and the frame rate is capped at 30; `.hd1280x720` remains the fallback for a camera with no such format.** | A 40 % inset is ≤ 512 px wide but must stay 16:9; `.vga640x480` would crop the field of view. Choosing a format explicitly keeps the aspect ratio and the features the preset gave while capturing four to nine times fewer pixels per overlay. |
| Segmentation input | The **raw camera buffer** is submitted to Vision (orientation `.up`), one in flight, retained by the segmenter only until the request completes. | Avoids a per-frame 512×288 pre-render and a second pool. Vision downsamples internally. The mask is aligned by applying the same framing transform as the video. |
| Mask temporal smoothing | The segmenter keeps the previous mask buffer; the processor blends `CIMix(previous, current, 0.5)` **inside the composite graph** when both masks have the same size. | Removes `.fast` flicker at zero extra renders and without a second `CIContext` on another queue. |
| Shortcut table ownership | `HotKeyManager.bindings` **remains the single source of truth**, now `static let bindings = ShortcutBindingsStore()` (main-thread `ObservableObject`, persisted). Both mechanisms read `bindings.current`. | The brief asks for exactly this. A store gives the UI a `@Published` value and the mechanisms a change signal. |
| Legacy mirror key | `MirrorOutgoingImage` is **read-only**: it seeds `isMirrored` for any camera that has no preset. It is never written again. | Writing it on every toggle would silently flip other cameras that have no preset yet. |
| BRB image bookmark | Stored under its own key `BeRightBackImageBookmark`, not inside the JSON blob. | Slider edits must not re-encode a bookmark; a missing image degrades to the solid card without touching the rest. |
| Sidebar rows | Custom `Button`s with a `ButtonStyle`, `.focusable()`, `onMoveCommand` for arrows, `.isSelected` trait, grouped under OUTPUT / AUTOMATION / SYSTEM headers. | Full control of the Discord look (List's selection chrome on macOS fights custom row backgrounds); ⌘1–⌘6 remain the primary keyboard path. |
| Preview placement | Pinned under the pane header on **every** pane, collapsible to a 36 pt strip (state persisted). | Editing an effect without seeing the output is the failure mode of every camera tool. |
| Dialogs | Sheets on the main window when it is visible, `runModal` otherwise; `NSApp.activate()` (macOS 14) instead of `activate(ignoringOtherApps:)`. | Sheets inherit the window's dark appearance; the modern activation call is the one Apple recommends at this deployment target. |
| File layout | New files go in three physical subfolders/groups: `CamCycle/Pipeline`, `CamCycle/Window`, `CamCycle/Shortcuts`. `AppModel+*.swift` extensions stay in the root group. | 37 new files in one flat group is unnavigable; three groups cost three `PBXGroup` entries. |
| Icon | Draw each of the ten PNGs directly at its pixel size; simplified glyph ≤ 32 px; menu bar keeps the SF Symbol template. | Downsampled arcs turn to mush at 16 px; the SF Symbol adapts to menu bar contrast for free. |

---

## 2. What exists today and what changes

| Component | Today (1.8) | 2.0 |
| --- | --- | --- |
| `AppModel` | Main-thread source of truth; UI reads it, intents go through it | Same role. Gains effects/presets/overlay/BRB/preview/appearance/shortcut state. Intents split into `AppModel+Effects.swift` (Step 1) and `AppModel+Shortcuts.swift` (Step 3). |
| `CaptureEngine` | One `AVCaptureSession`; renders 720p 420v on the delegate queue; `sink.send` | Pipeline coordinator: two `CameraFeed`s (main, overlay), `FrameProcessor`, `PersonSegmenter`, `PreviewRelay`, `FrameTicker`, `PipelineHealth`. Rewritten in place. **2.3: one main feed plus three overlay slot feeds (§22.6). 2.4: four `SourceSlot`s, each a `CameraFeed` plus a `ScreenSourceFeed` (§24.6).** |
| `VirtualCameraSink` | Lock-guarded enqueue, drop-on-full, stall detection | **Untouched.** |
| `HotKeyManager` | Static tuple `bindings`, Carbon registration | Step 1: adds `.toggleBeRightBack` (⌃⌘B). Step 3: `static let bindings = ShortcutBindingsStore()`, re-registration on change, `unavailable` + `onUnavailableChange`, `suspend()/resume()`; `unregisterAll()` is gone — releasing the instance unregisters (deinit). |
| `GameModeHotKeys` | Reads `HotKeyManager.bindings`; ⌃⌘-only match | Step 3: exact-modifier match against `bindings.current`; `isSuspended` pass-through while recording; held-key autorepeats are swallowed but not performed. Still opt-in, off by default. |
| `CameraCatalog` | Selection, rotation membership | Gains `skipping:` parameters so cycling/rotation avoid the overlay camera. **2.4: `SourceCatalog` — cameras, displays and picked windows/apps in one list (§24.3).** |
| `AutoSwitcher` | Timer | Gains `nextSwitchDate` for the countdown. |
| `ExtensionStatusMonitor`, `SystemExtensionManager`, `SystemSettingsPane` | — | Unchanged. |
| `Dialogs` | `runModal` alerts | Sheet-when-window-visible variants; `NSApp.activate()`. |
| `AppDelegate` | Status item, settings window, ⌘,/⌘W local monitor | Lifecycle (reopen, Dock menu, terminate policy, Start hidden), status item via `StatusMenuBuilder`, main window. Local key monitor removed (the real menu carries ⌘, and ⌘W). |
| `CamCycleApp.swift` | SwiftUI `App` with `Settings { EmptyView() }` | `@main enum CamCycleMain` AppKit entry point. |
| `SettingsView.swift`, `SettingsWindowController.swift` | The settings window | **Deleted in Step 2** (files and their four pbxproj entries). |
| `Info.plist` | `LSUIElement = true` | `LSUIElement` removed; nothing else changes. |

---

## 3. Module and file layout

### 3.1 Groups

Three new `PBXGroup`s under `C0000002000000000000001 /* CamCycle */`, each with a physical folder:

| Group ID | Name / `path` | Contents |
| --- | --- | --- |
| `C0000006000000000000001` | `Pipeline` | frame pipeline, effect settings, persistence |
| `C0000007000000000000001` | `Window` | theme, window, sidebar, preview chrome, panes, menus |
| `C0000008000000000000001` | `Shortcuts` | key combos, bindings store, formatter, recorder |

`AppModel+Effects.swift` and `AppModel+Shortcuts.swift` are added to the root `CamCycle` group next to `AppModel.swift`.

### 3.2 Files by step

**Step 1 — Pipeline** (`CamCycle/Pipeline/` unless noted)

| File | Responsibility |
| --- | --- |
| `LatestValue.swift` | `final class LatestValue<Value>` — `OSAllocatedUnfairLock`-guarded latest-wins slot. |
| `EffectSettings.swift` | All `Codable` value types (§6). No CoreImage imports. |
| `EffectSettingsStore.swift` | UserDefaults persistence with coalesced writes; legacy mirror seed; BRB bookmark. |
| `FileBookmark.swift` | Create/resolve bookmarks (security-scoped when the OS grants it, plain otherwise), bracketed access, downscaled `CGImage` decode. |
| `FrameGeometry.swift` | Pure math: framing transform, pan travel, inset rect, name-tag anchor (§7). |
| `PixelBufferPool.swift` | Pool wrapper with minimum count and allocation threshold. |
| `CardRenderer.swift` | CoreGraphics/CoreText rasterisation: name tag, PiP mask + border ring, BRB card. |
| `PersonSegmenter.swift` | Vision scheduling on its own queue; one request in flight; latest + previous mask. |
| `PipelineHealth.swift` | Counters written on the processing queue; 1 Hz `PipelineStats` snapshot. |
| `PreviewRelay.swift` | Owns the `AVSampleBufferDisplayLayer`; visibility gate; `DisplayImmediately` wrappers. |
| `FrameTicker.swift` | 30 fps `DispatchSourceTimer` on the processing queue for BRB emission. |
| `FrameProcessor.swift` | The effects chain: one `CIContext`, reused filters, cached artwork, pooled output. |
| `CameraFeed.swift` | One `AVCaptureSession` + `AVCaptureVideoDataOutput`; input swapping; pause; 2.4: the minimum source size and the format it implies. |
| `CaptureFormat.swift` (2.4) | `CaptureFormatChooser`: the required source size for an inset and the cheapest device format that covers it (§23). |
| `ScreenSource.swift` (2.4) | `SourceID`, `ScreenSource`, `Source`, `ScreenSourceStore` — identity and the persisted screen records (§24.2). |
| `ScreenSourceFeed.swift` (2.4) | `ScreenRecordingAccess`, `ScreenTarget`, `ScreenStreamPlanner`, `ScreenSourceFeed` — one `SCStream` per slot (§24.4, §24.5). |
| `CamCycle/AppModel+Effects.swift` | Effects/preset/overlay/BRB/preview intents. |
| `CamCycle/AppModel+Screens.swift` (2.4) | Picker, permission, cursor and removal intents (§24.8). |
| `CamCycle/ScreenSourcePicker.swift` (2.4) | `SCContentSharingPicker` observer (§24.9). |
| *(renamed, 2.4)* `CamCycle/CameraCatalog.swift` → `SourceCatalog.swift` | The merged list (§24.3); same `PBXFileReference`. |
| *(rewritten)* `CamCycle/CaptureEngine.swift` | Coordinator (§11). |

**Step 2 — App shell** (`CamCycle/Window/` unless noted)

| File | Responsibility |
| --- | --- |
| `Theme.swift` | Design tokens (§15.1) and the `\.palette` environment key. |
| `DesignComponents.swift` | `Card`, `SettingRow`, `RowDivider`, `GroupHeader`, `Footnote`, `KbdChip`, `PillBadge`, `Banner`, `IconButton`, `ValueSlider`, `ChoiceChips`/`ChoiceChip`, `SidebarRowStyle`, `ValueFormat`. |
| `AppSection.swift` | The sections enum: title, subtitle, symbol, group, ⌘-key. |
| `WindowState.swift` | `ObservableObject`: selected section, preview collapsed (persisted). |
| `MainWindowController.swift` | The one window; appearance; occlusion → preview activity; frame autosave; `show(section:)`. |
| `MainMenu.swift` | Code-built main menu (App, File, Edit, Camera, View, Window). |
| `StatusMenuBuilder.swift` | Builds the status-item menu, Dock menu and Camera-menu items from the model. |
| `MainWindowView.swift` | Sidebar + header + preview + pane layout; palette selection; banners. |
| `SidebarView.swift` | Grouped sections, attention dots, status footer with Pause/BRB. |
| `PreviewPanel.swift` | `PreviewLayerView` (`NSViewRepresentable`) + chrome: badges, fps, collapse, quick actions. |
| `CamerasPane.swift` | Preview & Cameras: banners, camera list, and the `BeRightBackEditor` card. **2.4: renamed `SourcesPane.swift` — rows over `Source`, unavailable rows, the picker row (§24.10).** |
| `BeRightBackEditor.swift` | BRB card editor (toggle, solid/image, colour, title, subtitle, image chooser). Delivered in Step 2 because every model seam it needs already existed. |
| `EffectsPane.swift` | Framing, colour, blur, name tag cards; *Reset effects* header action. Delivered in Step 2 for the same reason. |
| `OverlayPane.swift` | Overlay camera, corner, size, radius, border. Delivered in Step 2. **Deleted in 2.3 (§22.14, UI step).** |
| `CameraCard.swift` (2.3) | One camera's row on Preview & Cameras: role control, badges, reorder, the expanding framing/overlay controls, arrow-key nudging (§22.10). **2.4: renamed `SourceCard.swift`, one row per `Source` (§24.10); `CamerasPane.swift` likewise becomes `SourcesPane.swift`.** |
| `PreviewInsets.swift` (2.3) | Transparent drag handles over the preview, one per drawn inset, in layer order (§22.9). |
| `AutoSwitchPane.swift` | Rotation toggle, countdown, interval chips, membership list. |
| `ShortcutsPane.swift` | Step 2: read-only table + Games card + in-app keys. Step 3: recorders, reset. |
| `ExtensionStatusPane.swift` | Extension card with checklist, virtual camera card, camera access, diagnostics. |
| `PreferencesPane.swift` | Appearance, startup, reset effects, about. |
| *(rewritten)* `CamCycle/CamCycleApp.swift` | `@main enum CamCycleMain`. |
| *(deleted)* `CamCycle/SettingsView.swift`, `CamCycle/SettingsWindowController.swift` | — |
| `Scripts/make-icon.swift` | Icon generator (not in any target). |

**Step 3 — Features**

| File | Responsibility |
| --- | --- |
| `CamCycle/Shortcuts/KeyCombo.swift` | `Modifiers`, `KeyCombo`, Carbon/CG/NSEvent conversions. |
| `CamCycle/Shortcuts/ShortcutBindings.swift` | `ShortcutAction`, `ShortcutBindings`, `ShortcutValidationError`, `ShortcutBindingsStore`. |
| `CamCycle/Shortcuts/KeyComboFormatter.swift` | Symbols via `UCKeyTranslate`; `NSMenuItem` key equivalents. |
| `CamCycle/Shortcuts/ShortcutRecorder.swift` | Recorder view + `ShortcutRecordingSession` (local `NSEvent` monitor). |
| `CamCycle/AppModel+Shortcuts.swift` | Recording suspension, rebind/reset intents, labels. |

(`EffectsPane.swift`, `OverlayPane.swift` and `BeRightBackEditor.swift` were originally planned here and moved to Step 2; their IDs in §3.3 are unchanged.)

### 3.3 pbxproj ID allocation

File references continue from `A000001A000000000000001`, build files from `B0000016000000000000001`. IDs are hexadecimal and 23 characters; the suffix `000000000000001` is constant.

| File | PBXFileReference | PBXBuildFile | Group |
| --- | --- | --- | --- |
| LatestValue.swift | A000001A000000000000001 | B0000016000000000000001 | Pipeline |
| EffectSettings.swift | A000001B000000000000001 | B0000017000000000000001 | Pipeline |
| EffectSettingsStore.swift | A000001C000000000000001 | B0000018000000000000001 | Pipeline |
| FileBookmark.swift | A000001D000000000000001 | B0000019000000000000001 | Pipeline |
| FrameGeometry.swift | A000001E000000000000001 | B000001A000000000000001 | Pipeline |
| PixelBufferPool.swift | A000001F000000000000001 | B000001B000000000000001 | Pipeline |
| CardRenderer.swift | A0000020000000000000001 | B000001C000000000000001 | Pipeline |
| PersonSegmenter.swift | A0000021000000000000001 | B000001D000000000000001 | Pipeline |
| PipelineHealth.swift | A0000022000000000000001 | B000001E000000000000001 | Pipeline |
| PreviewRelay.swift | A0000023000000000000001 | B000001F000000000000001 | Pipeline |
| FrameTicker.swift | A0000024000000000000001 | B0000020000000000000001 | Pipeline |
| FrameProcessor.swift | A0000025000000000000001 | B0000021000000000000001 | Pipeline |
| CameraFeed.swift | A0000026000000000000001 | B0000022000000000000001 | Pipeline |
| AppModel+Effects.swift | A0000027000000000000001 | B0000023000000000000001 | CamCycle |
| Theme.swift | A0000028000000000000001 | B0000024000000000000001 | Window |
| DesignComponents.swift | A0000029000000000000001 | B0000025000000000000001 | Window |
| AppSection.swift | A000002A000000000000001 | B0000026000000000000001 | Window |
| WindowState.swift | A000002B000000000000001 | B0000027000000000000001 | Window |
| MainWindowController.swift | A000002C000000000000001 | B0000028000000000000001 | Window |
| MainMenu.swift | A000002D000000000000001 | B0000029000000000000001 | Window |
| StatusMenuBuilder.swift | A000002E000000000000001 | B000002A000000000000001 | Window |
| MainWindowView.swift | A000002F000000000000001 | B000002B000000000000001 | Window |
| SidebarView.swift | A0000030000000000000001 | B000002C000000000000001 | Window |
| PreviewPanel.swift | A0000031000000000000001 | B000002D000000000000001 | Window |
| CamerasPane.swift (2.4: SourcesPane.swift) | A0000032000000000000001 | B000002E000000000000001 | Window |
| AutoSwitchPane.swift | A0000033000000000000001 | B000002F000000000000001 | Window |
| ShortcutsPane.swift | A0000034000000000000001 | B0000030000000000000001 | Window |
| ExtensionStatusPane.swift | A0000035000000000000001 | B0000031000000000000001 | Window |
| PreferencesPane.swift | A0000036000000000000001 | B0000032000000000000001 | Window |
| KeyCombo.swift | A0000037000000000000001 | B0000033000000000000001 | Shortcuts |
| ShortcutBindings.swift | A0000038000000000000001 | B0000034000000000000001 | Shortcuts |
| KeyComboFormatter.swift | A0000039000000000000001 | B0000035000000000000001 | Shortcuts |
| ShortcutRecorder.swift | A000003A000000000000001 | B0000036000000000000001 | Shortcuts |
| EffectsPane.swift | A000003B000000000000001 | B0000037000000000000001 | Window |
| OverlayPane.swift | A000003C000000000000001 | B0000038000000000000001 | Window |
| BeRightBackEditor.swift | A000003D000000000000001 | B0000039000000000000001 | Window |
| AppModel+Shortcuts.swift | A000003E000000000000001 | B000003A000000000000001 | CamCycle |
| AppModel+Layers.swift (2.3) | A000003F000000000000001 | B000003B000000000000001 | CamCycle |
| CameraCard.swift (2.3; 2.4: SourceCard.swift) | A0000040000000000000001 | B000003C000000000000001 | Window |
| PreviewInsets.swift (2.3) | A0000041000000000000001 | B000003D000000000000001 | Window |
| CaptureFormat.swift (2.4) | A0000042000000000000001 | B000003E000000000000001 | Pipeline |
| ScreenSource.swift (2.4, §24) | A0000043000000000000001 | B000003F000000000000001 | Pipeline |
| ScreenSourceFeed.swift (2.4, §24) | A0000044000000000000001 | B0000040000000000000001 | Pipeline |
| AppModel+Screens.swift (2.4, §24) | A0000045000000000000001 | B0000041000000000000001 | CamCycle |
| ScreenSourcePicker.swift (2.4, §24) | A0000046000000000000001 | B0000042000000000000001 | CamCycle |

Renamed in 2.4 (§24.14), IDs kept: `A0000003000000000000001` `CameraCatalog.swift` → `SourceCatalog.swift` (Pipeline step); `A0000040000000000000001` `CameraCard.swift` → `SourceCard.swift` and `A0000032000000000000001` `CamerasPane.swift` → `SourcesPane.swift` (UI step). A rename edits the reference's `path` and the three comments that quote the file name (the reference, its `PBXBuildFile`, the group child); the Sources-phase entry's comment quotes the build file's and changes with it.

Removed in 2.3 (§22.14, UI step): `A000003C000000000000001`/`B0000038000000000000001` (OverlayPane.swift) — the file reference, the build file, the `Window` group child and the Sources entry. The IDs are retired, not reused.

Removed in Step 2: `A0000016000000000000001`/`B0000012000000000000001` (SettingsView.swift) and `A0000017000000000000001`/`B0000013000000000000001` (SettingsWindowController.swift) — delete the file reference, the build file, the group child and the Sources entry for each.

A `PBXFileReference` for a file inside a subgroup uses `path = <FileName>.swift; sourceTree = "<group>";` — the group supplies the folder. Every new `PBXBuildFile` is appended to `E0000001000000000000001 /* Sources */` only; nothing new goes into the extension's phase `E0000005000000000000001`.

---

## 4. Threading model

| Queue | Label | QoS | Confined state |
| --- | --- | --- | --- |
| Main thread | — | — | `AppModel`, `WindowState`, `ShortcutBindingsStore`, all SwiftUI/AppKit, `EffectSettingsStore` writes, `PipelineStats` publication, event-tap callback (its run-loop source is on the main run loop) |
| Main session queue | `dev.arlint.CamCycle.session` | default | main `AVCaptureSession` configure/start/stop (as today) |
| **Processing queue** | `dev.arlint.CamCycle.frames` | `.userInitiated` | main feed delegate; `FrameProcessor` (CIContext, pools, filters, caches); `PreviewRelay.enqueue/flush`; `FrameTicker` handler; `PipelineHealth` writes; the `FrameProcessor.beRightBackImage` slot |
| Overlay session queues (2.3: three) | `dev.arlint.CamCycle.session.overlay.0` … `.overlay.2` | default | one overlay `AVCaptureSession` per layer slot |
| Overlay frame queue (shared by the three slots) | `dev.arlint.CamCycle.frames.overlay` | `.userInitiated` | overlay delegates; each does nothing but `overlaySlots[i].store(...)` |
| Screen sample queues (2.4: four) | `dev.arlint.CamCycle.screen.main`, `dev.arlint.CamCycle.screen.overlay.0` … `.overlay.2` | `.userInitiated` | one `SCStream` sample callback each; does nothing but one `LatestValue.store` (§24.5). Stream control (`startCapture`/`stopCapture`/`updateConfiguration`) runs on main. |
| Segmentation queue | `dev.arlint.CamCycle.segmentation` | `.userInitiated` | `VNImageRequestHandler.perform`, mask slot store |
| Global utility | — | `.utility` | sink discovery/reconnect (unchanged); BRB image decode |

Rules:

1. `FrameProcessor` is **not** thread-safe and does not need to be: every method runs on the processing queue. `CaptureEngine` guarantees this by dispatching every mutation (`apply`, `setBeRightBackImage`, ticker start/stop, flush) onto that queue.
2. Cross-thread communication uses only `LatestValue<T>` slots and `PipelineHealth` (both `OSAllocatedUnfairLock`, O(1) critical sections, no allocation inside the lock).
3. The processing queue never waits on anything: no semaphores, no sync dispatch, no locks other than the two above.
4. `VirtualCameraSink.state` is read from the processing queue exactly as today.

```swift
/// LatestValue.swift
final class LatestValue<Value> {
    init(_ initial: Value)
    func store(_ value: Value)                      // any thread
    func peek() -> Value                            // any thread
    func update(_ body: (inout Value) -> Void)      // any thread
}
```
Slots in `CaptureEngine`: `settingsSlot: LatestValue<EffectSettings>`, `overlaySlots: [LatestValue<SourceFrame?>]` (2.3: one per layer slot, three; 2.0–2.2 had a single `overlaySlot`; 2.4 renames `OverlayFrame` to `SourceFrame`), `heldMain: LatestValue<SourceFrame?>` (2.4: a screen main source's latest frame, §24.6); in `PersonSegmenter`: `maskSlot: LatestValue<MaskSample?>`; in `PreviewRelay`: `activeSlot: LatestValue<Bool>`.

---

## 5. The frame pipeline

### 5.1 Topology

```
main camera ─AVCaptureVideoDataOutput─► processing queue (dev.arlint.CamCycle.frames)
                                          │ settings = settingsSlot.peek()
                                          │ BRB active?  → return (ticker owns output)
                                          │ gate: sink.state == .connected || relay.isActive, else health.recordIdle(); return
                                          │ blur on?     → segmenter.submit(source, at: now)   (non-blocking; false if busy)
                                          │ processor.render(FrameInput(source, overlaySlots.map { $0.peek() }, segmenter.latestMask(), now), settings)
                                          │      → 1280×720 420v pooled buffer (709-tagged)
                                          │ emit(buffer, now)
                                          │    ├─ CMSampleBufferCreateReadyWithImageBuffer → sink.send      (unchanged path)
                                          │    ├─ relay.enqueue(buffer, hostTime, formatDescription)        (skipped when inactive)
                                          │    └─ health.recordFrame(renderNanoseconds)
overlay camera i (0…2) ─► overlay frame queue ─► overlaySlots[i].store(SourceFrame(buffer, id, hostTime, isHeld: false))   (latest wins, per layer; 2.3)
overlay screen i (0…2) ─► screen queue i ─► overlaySlots[i].store(SourceFrame(…, isHeld: true))   (2.4: only on change; a held frame never goes stale)
main screen ─► screen queue main ─► heldMain.store(SourceFrame(…, isHeld: true))                  (2.4)
segmentation queue ─► Vision → maskSlot.store(MaskSample(current, previous, capturedAt, size))
FrameTicker (30 fps, processing queue; runs while BRB is on or the main source is a screen, §24.6)
   ├─ BRB on:            emit(processor.beRightBackFrame(settings.beRightBack), now)
   └─ main is a screen:  renderAndEmit(heldMain.peek().buffer)   — the same render as a camera frame, clocked by us
```

One hop between camera and sink, as today. Frames are never queued between stages; every stage is synchronous on the processing queue or a latest-wins slot.

### 5.2 Delegate algorithm (normative)

```swift
// CaptureEngine, on the processing queue
private func handleMainFrame(_ source: CVPixelBuffer, capturedAt captureTime: CMTime) {
    let settings = settingsSlot.peek()
    guard !isPaused, !settings.beRightBack.active else { return }
    guard sink.state == .connected || relay.isActive else { health.recordIdle(); return }
    let now = CMClockGetTime(CMClockGetHostTimeClock())
    if settings.blur.enabled { segmenter.submit(source, at: now) }
    // 2.4: the stage split for PipelineHealth (§10). The capture wait is
    // now − captureTime, recorded only when it is between 0 and 1 s, so a
    // timestamp that is not on the host clock cannot pose as latency.
    var timings = FrameTimings(captureWait: plausible(now - captureTime))
    let started = DispatchTime.now().uptimeNanoseconds
    // 2.3: one latest frame per layer slot, no sync between them (§22.6).
    let input = FrameInput(source: source, overlays: overlaySlots.map { $0.peek() },
                           mask: segmenter.latestMask(), now: now)
    guard let rendered = processor.render(input, settings: settings) else {   // 2.4: RenderedFrame (§8)
        health.recordPoolExhausted(); return
    }
    let renderedAt = DispatchTime.now().uptimeNanoseconds
    emit(rendered.buffer, at: now)
    timings.render = renderedAt - started; timings.graph = rendered.graphNanoseconds
    timings.emit = DispatchTime.now().uptimeNanoseconds - renderedAt
    health.recordFrame(timings: timings,
                       overlayAges: input.overlays.map { $0.map { (now - $0.hostTime).seconds } },
                       maskAge: input.mask.map { now - $0.capturedAt })
}

private func emit(_ buffer: CVPixelBuffer, at hostTime: CMTime) {
    // identical to 1.8: duration = frameDuration, PTS = hostTime, formatDescription from CamCycleConstants
    sink.send(sampleBuffer)
    relay.enqueue(buffer, hostTime: hostTime, formatDescription: description)
}
```

The ticker handler: `guard settingsSlot.peek().beRightBack.active, sink.state == .connected || relay.isActive`, then `emit(processor.beRightBackFrame(settings.beRightBack), at: now)` and `health.recordFrame(timings: FrameTimings(), …)` (all zero: the card renders nothing). **2.4 (§24.6):** `handleMainFrame` takes a `SourceFrame` and additionally guards `frame.sourceID == mainSourceID`; the render-and-emit half is `renderAndEmit(_:captureWait:settings:)`, and the ticker (`emitClockedFrame`) calls it with the held screen frame when the main source is a screen and BRB is off.

### 5.3 Back-pressure

1. Camera → processing: `alwaysDiscardsLateVideoFrames = true` (existing). A slow render makes AVFoundation drop the next frame; latency is bounded at one render.
2. Processing → sink: unchanged drop-on-full with stall detection.
3. Processing → preview: `renderer.isReadyForMoreMediaData == false` → skip.
4. Processing → segmenter: `submit` returns `false` while a request is in flight; the frame is blended with the previous mask.
5. Overlay → processing: latest-wins slot; never waits.
6. Output pool: `PixelBufferPool(minimumCount: 4, allocationThreshold: 8)`; when the extension stops draining and 8 buffers are outstanding, `makeBuffer()` returns nil and the frame is dropped instead of growing memory.

### 5.4 Buffer ownership

| Buffer | Allocated by | Held by | Released when |
| --- | --- | --- | --- |
| Main camera frame | AVFoundation | the delegate callback; the segmenter for ≤ 1 request | end of callback / Vision completes |
| Overlay camera frame (one per layer slot, 2.3) | AVFoundation | `overlaySlots[i]` (one each) + the processor during one render | replaced by the next frame from that slot's camera, or `overlaySlots[i].store(nil)` when the layer is disabled/removed/reordered, on pause, or on device change |
| Mask (`OneComponent8`) | Vision | `maskSlot` (current + previous) | replaced; `clear()` on blur off / camera change / quality change |
| Output frame (1280×720 420v, IOSurface, 709-tagged) | `PixelBufferPool` (attributes from `CamCycleConstants.pixelBufferPoolAttributes`) | sink queue → extension → consumers; preview renderer | consumers and renderer release |
| BRB card frame (same attributes) | a dedicated single `CVPixelBufferCreate`, not the live pool | processor cache | card settings or image change |

Per-frame heap traffic: `CIImage` graph nodes, one `CMSampleBuffer` for the sink, one for the preview when active, one pooled output buffer. `CIFilter` instances are reused (set `inputImage` per frame). Artwork is rasterised only when the relevant settings sub-struct changes (`!=` against the last applied value, on the processing queue).

### 5.5 Budgets (design targets, Apple silicon, 720p)

| Stage | Target |
| --- | --- |
| Framing + colour | ≤ 2 ms |
| + name tag + overlay | ≤ 3.5 ms |
| + background blur (half-res gaussian + mask blend) | ≤ 8 ms |
| Segmentation `.balanced` | 10–20 ms, off the critical path |
| Preview | same frame as the sink, one vsync |

`OSSignposter` intervals `"render"` (around `processor.render`) and `"segment"` (around `perform`) so the user can measure in Instruments what this environment cannot.

### 5.6 Degradation (policy in `AppModel`, mechanism in the pipeline)

`AppModel` samples `capture.snapshotStats()` at 1 Hz (main-thread `Timer`, tolerance 0.2 s) into `@Published pipelineStats`. The timer runs only while something consumes the figures — the preview is active or blur is enabled — so a hidden window with blur off costs nothing (`updateStatsSampling()`), and a snapshot equal to the previous one is not re-published, which keeps the status menu from being rebuilt every second while idle.

- **Blur too slow**: blur enabled and `renderMilliseconds > 26` for three consecutive samples → `blur.reducedTo` steps down one level (`.accurate → .balanced → .fast`), `blurQualityReduced = true`; the Effects pane shows "Reduced to keep the frame rate". The stored `quality` is untouched; `reducedTo` is transient and cleared when the user toggles blur or changes quality. Blur is never switched off automatically.
- **Overlay stale**: the processor does not draw a layer's inset when `now − overlay.hostTime > 1 s`; `pipelineStats.overlayFrameAges[i]` (2.3: one per layer slot) drives that layer card's "Not delivering video" pill.
- **Mask stale**: the processor bypasses blur (unblurred output, never a wrong composite) when there is no mask or the newest mask is older than 2 s; `pipelineStats.maskAge` drives "Preparing…" for the first second and "Segmentation stalled" after two.
- **No frames**: `framesPerSecond == 0` for 2 s while live → the LIVE badge turns amber "No frames".

### 5.7 When frames are processed

The processor runs when `sink.state == .connected || relay.isActive`, so the preview works before the extension is installed (first-run value in the first second). When neither is true the callback returns after `health.recordIdle()` — zero rendering, zero allocations.

---

## 6. `EffectSettings` and persistence

### 6.1 Value model (`EffectSettings.swift`)

All types are `Equatable`, `Codable`, `Sendable`. Foundation + CoreGraphics only. Every persisted struct implements `init(from:)` with `decodeIfPresent(…) ?? default` per field, so a 2.1 that adds a field never wipes a 2.0 user's settings; a decode that fails outright logs and falls back to defaults. `clamped()` is applied on read and on every write.

```swift
struct EffectSettings {
    var camera = CameraPreset()            // per camera; NOT in CodingKeys (composed at runtime)
    var framing = Framing()                // global (2.1); absent from 2.0 blobs → default
    var color = ColorAdjustments()         // global
    var blur = BackgroundBlur()            // strength/quality global; `enabled` session-only
    var nameTag = NameTag()                // global
    var layers: [OverlayLayer] = []        // global (2.3); ≤ 3, composited in order. 2.0–2.2: `var overlay = OverlayLayout()`, migrated on decode (§22.2)
    var beRightBack = BeRightBackCard()    // card config global; `active` session-only
    func clamped() -> EffectSettings
}

// 2.1 — the safe area: the part of the 16:9 frame a cropping consumer keeps.
enum SafeArea: String, Codable, CaseIterable { case widescreen, standard, square
    var title: String                      // "Widescreen" / "4:3" / "Square"
    var guideLabel: String                 // "16:9" / "4:3" / "Square (Slack)"
    var aspectRatio: CGFloat               // 16/9, 4/3, 1
    func rect(in output: CGRect) -> CGRect // full height, centred: 1280×720 / 960×720 at x 160 / 720×720 at x 280;
                                           // `.widescreen` returns `output` itself, so the default cannot drift
}
enum SafeAreaFill: String, Codable, CaseIterable { case blurred, black }
struct Framing {
    var safeArea: SafeArea = .widescreen
    var showsGuide = true                  // preview-only guide; honoured when safeArea ≠ .widescreen
    var fitsInsideSafeArea = false         // fit mode (§8 stage 2)
    var fill: SafeAreaFill = .blurred      // the bands outside the safe area in fit mode
    var guideIsVisible: Bool               // safeArea ≠ .widescreen && showsGuide
    var isFitActive: Bool                  // safeArea ≠ .widescreen && fitsInsideSafeArea
}

enum Rotation: Int, Codable, CaseIterable { case degrees0 = 0, degrees90 = 90, degrees180 = 180, degrees270 = 270
    var isSideways: Bool }
enum SidewaysFraming: String, Codable { case fit, fill }      // only meaningful for 90/270

struct CameraPreset {
    var zoom: Double = 1                   // 1…4
    var panX: Double = 0                   // −1…1, fraction of the pan travel available at this zoom (+ = show the right)
    var panY: Double = 0                   // −1…1 (+ = show the top)
    var rotation: Rotation = .degrees0
    var sidewaysFraming: SidewaysFraming = .fill
    var isMirrored = false
    static func initial(legacyMirror: Bool) -> CameraPreset
    var isDefault: Bool                    // drives the "custom framing" glyph in the camera list
}

struct ColorAdjustments {
    var brightness: Double = 0             // −1…1
    var contrast: Double = 0               // −1…1
    var saturation: Double = 0             // −1…1
    var warmth: Double = 0                 // −1…1
    var sharpness: Double = 0              // 0…1
    var isIdentity: Bool
}

enum SegmentationQuality: String, Codable, CaseIterable { case fast, balanced, accurate }

struct BackgroundBlur {
    var enabled = false                    // transient: not in CodingKeys
    var strength: Double = 0.6             // 0…1
    var quality: SegmentationQuality = .balanced
    var reducedTo: SegmentationQuality?    // transient: set by the degradation policy
    var activeQuality: SegmentationQuality { reducedTo ?? quality }
}

enum TagPosition: String, Codable, CaseIterable { case topLeading, topTrailing, bottomLeading, bottomCenter, bottomTrailing }
enum TagStyle: String, Codable, CaseIterable { case pill, bar }
struct NameTag {
    var enabled = false
    var title = ""
    var subtitle = ""
    var position: TagPosition = .bottomLeading
    var style: TagStyle = .pill
}

enum Corner: String, Codable, CaseIterable { case topLeading, topTrailing, bottomLeading, bottomTrailing }
struct OverlayBorder { var enabled = true; var width: Double = 3 /* 2…6 px */; var color = CodableColor.white }
// 2.0–2.2 only. In 2.3 this shape survives solely as the decode-only `LegacyOverlayLayout`
// that migrates a 2.2 blob into `layers[0]`; the live type is `OverlayLayer` (§22.2).
struct OverlayLayout {
    var enabled = false
    var cameraUniqueID: String?
    var corner: Corner = .bottomTrailing
    var sizeFraction: Double = 0.25        // 0.15…0.40 of the safe area's width
    var cornerRadius: Double = 12          // 0…24 px
    var border = OverlayBorder()
}

enum BeRightBackMode: String, Codable { case solid, image }
struct BeRightBackCard {
    var active = false                     // transient: not in CodingKeys
    var mode: BeRightBackMode = .solid
    var background = CodableColor(red: 0.118, green: 0.122, blue: 0.133, alpha: 1)   // #1e1f22
    var title = "Be right back"
    var subtitle = ""
    var hasImage = false                   // true when a bookmark is stored; the image itself lives outside the settings
}

struct CodableColor: Codable, Equatable, Sendable { var red, green, blue, alpha: Double
    var cgColor: CGColor; static let white: CodableColor }
```

Mapping to CoreImage happens in the processor, never in the model:

| Setting | CI parameter |
| --- | --- |
| `brightness` | `CIColorControls.brightness = brightness × 0.3` |
| `contrast` | `CIColorControls.contrast = 1 + contrast × 0.5` |
| `saturation` | `CIColorControls.saturation = 1 + saturation` |
| `warmth` | `CITemperatureAndTint.neutral = (6500, 0)`, `targetNeutral = (6500 − warmth × 2000, 0)` — sign verified by the colour probe in §19.2 (Step 1): with `neutral` at 6500 K a *lower* target renders mid-grey with R > B, i.e. warmer; identity at 6500 |
| `sharpness` | `CISharpenLuminance.sharpness = sharpness × 1.5` |
| `blur.strength` | gaussian radius `4 + strength × 20` output px (applied at half resolution as `radius / 2`) |

Transient fields (`blur.enabled`, `blur.reducedTo`, `beRightBack.active`) are excluded from `CodingKeys`, so they always start false/nil at launch.

### 6.2 UserDefaults keys

| Key | Type | Status |
| --- | --- | --- |
| `SelectedCameraUniqueID`, `ExcludedFromRotation`, `AutoSwitchInterval`, `AutoSwitchEnabled`, `ShortcutsWorkInGames` | as today | unchanged; 2.4: the selection holds a `SourceID.rawValue` (a bare camera ID or `screen:…`), the exclusions stay cameras-only (§24.11) |
| `MirrorOutgoingImage` | Bool | **read-only** seed for cameras without a preset |
| `GlobalEffectSettings` | JSON `EffectSettings` (without `camera` and transients) | new; 2.4: `layers[].cameraUniqueID` holds a `SourceID.rawValue` under the unchanged key (§24.2) |
| `CameraPresets` | JSON `[String: CameraPreset]` keyed by `AVCaptureDevice.uniqueID` | new; 2.4: keyed by `SourceID.rawValue`, so cameras keep their keys and screens gain entries |
| `ScreenSources` | JSON `[ScreenSource]` | new in 2.4 (§24.2): picked windows/apps, and displays only while their cursor setting is off |
| `ScreenSourcesInRotation` | `[String]` | new in 2.4: the screens that take part in Auto-Switch and ⌃⌘0 (inclusion, not exclusion — §24.1) |
| `ScreenRecordingRequested` | Bool | new in 2.4: whether the Screen Recording prompt has been raised, since CoreGraphics cannot say (§24.4) |
| `BeRightBackImageBookmark` | `Data` | new |
| `ShortcutBindings` | JSON `ShortcutBindings` | new (Step 3) |
| `StartHidden` | Bool, default false | new |
| `AppearanceFollowsSystem` | Bool, default false (dark) | new |
| `PreviewCollapsed` | Bool, default false | new |
| `LastSection` | Int (`AppSection.rawValue`) | new; 2.3 renumbers the sections (§22.10), so a value saved by 2.2 may open a neighbouring pane once |
| `ExpandedCameraID` | String? (`AVCaptureDevice.uniqueID`) | new in 2.3: which layer card is open; 2.4: a `SourceID.rawValue`, key unchanged |
| window frame autosave `CamCycleMainWindow` | AppKit | new name; the old `CamCycleSettings` frame is 520 pt wide and would violate the new minimum |

### 6.3 `EffectSettingsStore`

```swift
final class EffectSettingsStore {
    init(defaults: UserDefaults = .standard)
    var legacyMirrorDefault: Bool                       // reads MirrorOutgoingImage
    func loadGlobal() -> EffectSettings                 // camera = default, transients false
    func saveGlobal(_ settings: EffectSettings)         // coalesced 250 ms DispatchWorkItem
    func loadPresets() -> [String: CameraPreset]
    func savePresets(_ presets: [String: CameraPreset]) // coalesced
    func loadBookmark() -> Data?
    func saveBookmark(_ data: Data?)                    // immediate
    func flush()                                        // applicationWillTerminate
}
```

Composition lives in `AppModel` (§13): `effects` is the composed value; `presets` is the dictionary; on camera change the preset lookup happens **before** `capture.use(device)` so the first frame from the new camera already has its framing. A camera with no preset gets `CameraPreset.initial(legacyMirror: store.legacyMirrorDefault)`; a preset is materialised in the dictionary only when the user changes something.

`resetEffects()` resets `color`, `blur` (strength, quality, enabled, reducedTo), `nameTag`, and removes the **current** camera's preset. Overlay layers and the BRB card are configuration, not effects; each layer card (2.3: *Reset layer*, §22.8) and the BRB editor have their own small Reset.

### 6.4 BRB image (`FileBookmark`)

```swift
enum FileBookmark {
    static func make(for url: URL) throws -> Data        // .withSecurityScope, retried with [] if refused
    static func resolve(_ data: Data) -> (url: URL, refreshed: Data?)?   // stale → re-created
    static func loadImage(at url: URL, maxPixelSize: Int) -> CGImage?    // CGImageSource thumbnail, access bracketed
}
```
`AppModel.chooseBeRightBackImage(url:)` (after an `NSOpenPanel` limited to `UTType.image`) stores the bookmark, decodes on a utility queue with `maxPixelSize: 1280`, publishes `beRightBackImage: CGImage?` on main and calls `capture.setBeRightBackImage(_:)`. At launch the bookmark is resolved the same way; failure sets `beRightBackImageUnavailable = true`, the card falls back to `.solid`, and the editor shows "Image no longer available — choose again". The file is read once; never per frame.

---

## 7. `FrameGeometry` (pure math, testable without a camera)

CoreImage coordinates: origin bottom-left, y up.

```swift
enum FrameGeometry {
    /// The rect the picture is framed into and whether it must fit whole: (output, false)
    /// unless `framing.isFitActive`, then (safeArea.rect(in: output), true). Shared by the
    /// processor and `AppModel.panTravel` so drag-to-pan and the render agree.
    static func pictureFrame(framing: Framing, output: CGRect) -> (rect: CGRect, fitsWhole: Bool)
    /// Maps the source image (extent origin 0,0) into `output` under the preset.
    static func framing(sourceExtent: CGRect, preset: CameraPreset, output: CGRect, fitsWhole: Bool = false) -> CGAffineTransform
    /// Half the overflow per axis in output px at this zoom; 0 means no pan on that axis.
    static func panTravel(sourceExtent: CGRect, preset: CameraPreset, output: CGRect, fitsWhole: Bool = false) -> CGSize
    /// True when the framed image covers `output` completely (no bars needed).
    static func coversOutput(sourceExtent: CGRect, preset: CameraPreset, output: CGRect, fitsWhole: Bool = false) -> Bool
    /// Anchored to `safeArea`; width = safeArea.width × sizeFraction; margin scaled by safeArea.width / output.width.
    /// 2.3: takes an `OverlayLayer` (corner or free placement) — signature and the placement functions in §22.4.
    static func insetRect(layer: OverlayLayer, safeArea: CGRect, output: CGRect, margin: CGFloat = 24) -> CGRect
    static func tagOrigin(position: TagPosition, tagSize: CGSize, safeArea: CGRect, output: CGRect, margin: CGFloat = 32) -> CGPoint
}
```

Safe-area anchoring (2.1): `insetRect` and `tagOrigin` take the safe rectangle as well as the
frame. Corners and bottom-centre are the safe rectangle's; the inset's width is a fraction of
the safe rectangle's width, so "25 %" reads the same inside a square as inside the frame; and
the fixed margins (24 px inset, 32 px tag) shrink by `safeArea.width / output.width`, rounded,
so the layout inside a square is the widescreen layout scaled down rather than one with
oversized gaps. When `safeArea == output` the scale factor is skipped entirely and every value
is what 2.0 produced. The bar-style tag is text-sized (it never spanned the frame), so
anchoring alone keeps it inside the safe area.

`framing` is built in this order, each step composed onto the previous:

1. **Rotation** about the origin by `preset.rotation` radians, then translate so the rotated extent's origin returns to (0,0). Rotated size `(rw, rh)` = `(h, w)` for 90/270, else `(w, h)`.
2. **Mirror** (in the rotated frame, so "mirror" always flips what the viewer sees horizontally): `scale(−1, 1)` then `translate(rw, 0)`.
3. **Base scale** `s = max(W/rw, H/rh)` (fill). For 90/270 with `.fit`, or whenever `fitsWhole` is true (fit mode): `s = min(W/rw, H/rh)`.
4. **Zoom**: `s *= preset.zoom`.
5. **Pan/centre**: `sw = rw·s, sh = rh·s`; `travelX = max(0, (sw − W)/2)`, `travelY = max(0, (sh − H)/2)`; `tx = output.minX + (W − sw)/2 − panX·travelX`, `ty = output.minY + (H − sh)/2 − panY·travelY`.

Because pan is a fraction of the available travel, the visible rect is inside the source by construction; there is no runtime clamp that could jitter. `panTravel` is what enables each pan slider: a 4:3 camera in a 16:9 output has vertical travel even at 1.0×.

For `.fit` (bars) the framed image is composited over `CIImage(color: .black).cropped(to: output)`; for every other case coverage is guaranteed and no backdrop is added.

The same `framing` transform, with the same `output`, is applied to the segmentation mask (after scaling the mask from Vision's size to `sourceExtent`), so mask and image can never desynchronise. An overlay inset uses `framing(sourceExtent: overlayExtent, preset: layer.insetPreset, output: insetRect)` — 2.3: the *layer's* rotation and mirror at zoom 1 (§22.2); 2.0–2.2 used the overlay camera's stored `CameraPreset`.

---

## 8. `FrameProcessor` — the effects chain

```swift
struct OverlayFrame { let buffer: CVPixelBuffer; let hostTime: CMTime }
// 2.3 added `cameraUniqueID`; 2.4 renames the type `SourceFrame { buffer, sourceID: SourceID, hostTime, isHeld }` (§24.6) —
// a held (screen) frame is drawn regardless of age.
struct MaskSample { let current: CVPixelBuffer; let previous: CVPixelBuffer?; let capturedAt: CMTime; let size: CGSize }
struct FrameInput { let source: CVPixelBuffer; let overlays: [OverlayFrame?]; let mask: MaskSample?; let now: CMTime }
// 2.3: `overlays` is indexed by layer slot (count `OverlayLayer.maximumCount`); 2.0–2.2 had `let overlay: OverlayFrame?`.

// 2.4: the frame plus the CPU time the graph took before the draw, for the health split (§10).
struct RenderedFrame { let buffer: CVPixelBuffer; let graphNanoseconds: UInt64 }

final class FrameProcessor {                      // processing-queue confined
    init()
    // 2.0–2.2 had `var overlayCameraPreset = CameraPreset()`; 2.3 reads each layer's own rotation/mirror from `settings.layers`.
    var beRightBackImage: CGImage?                // set by CaptureEngine.setBeRightBackImage; invalidates the card cache
    func render(_ input: FrameInput, settings: EffectSettings) -> RenderedFrame?   // 2.0–2.3 returned the CVPixelBuffer
    func beRightBackFrame(_ card: BeRightBackCard) -> CVPixelBuffer?      // cached; re-rendered on change
}
```

`render` order (each stage is skipped entirely when its settings are identity):

0. **Safe rect** (2.1): `safeRect(for: settings.framing.safeArea)` — a one-entry cache `(SafeArea, CGRect)` refreshed only when the choice changes; `.widescreen` is `output` itself. Every anchored stage below reads this rect.
1. **Source**: `CIImage(cvPixelBuffer: source)` — camera-native format, as today.
2. **Framing**: `image.transformed(by: FrameGeometry.framing(...)).cropped(to: output)`; black backdrop only for `.fit`.
   **Fit mode** (2.1, when `framing.isFitActive`): the picture is framed into the *safe rect* with `fitsWhole: true` (letterboxed over black inside it if its shape demands), then composited over a full-frame backdrop: `.black` → `CIImage(color: black).cropped(to: output)`; `.blurred` → the aspect-filled full frame (`framed(source, preset, into: output)`) → `clampedToExtent()` → scale 0.5 → reused `CIGaussianBlur(radius: 40)` → scale 2 → reused `CIColorMatrix` (RGB × 0.45, alpha 1) → `cropped(to: output)`. The backdrop is one graph built once per frame, not per element, and the filters are set up in `init`. The framing transform handed to the blur stage is the picture's (safe-rect) transform, so the mask still lands on the picture.
3. **Colour**: reused `CIColorControls` → `CITemperatureAndTint` → `CISharpenLuminance` (each skipped at neutral). Skipped when `color.isIdentity`, so the default chain is identical to 1.8. In fit mode it applies to picture and bands alike.
4. **Background blur** (when `blur.enabled`, a mask exists, and `now − mask.capturedAt ≤ 2 s`):
   - mask = `CIImage(cvPixelBuffer: current, options: [.colorSpace: NSNull()])`; if `previous` exists with the same dimensions, `CIMix(previous, current, amount 0.5)`;
   - scale to `sourceExtent` (`w/mw, h/mh`), apply the **same** framing transform, `clampedToExtent()`, `CIGaussianBlur(radius: 2)` (feather), `cropped(to: output)`;
   - background = `framed.clampedToExtent()` → scale 0.5 → `CIGaussianBlur(radius/2)` → scale 2 → `cropped(to: output)`;
   - `CIBlendWithMask(inputImage: framed, backgroundImage: blurred, maskImage: mask)`.
5. **Overlay insets** (2.3, §22.5 — one pass per layer, in list order so a later layer draws over an earlier one; 2.0–2.2 drew the single `overlay`): for each `(i, layer)` in `settings.layers.enumerated()` where `layer.enabled`, `input.overlays[i]` exists and `now − hostTime < 1 s`: `CIImage(cvPixelBuffer:)` → framing into `insetRect(layer:safeArea:output:)` with `layer.insetPreset` → `cropped(to: insetRect)` → masked by that slot's cached rounded-rect mask (`CIBlendWithMask` over the running composite, slot-owned filter) → that slot's cached border ring `sourceOver`.
6. **Name tag**: cached `CIImage` from `CardRenderer.nameTag(_:)` composited at `FrameGeometry.tagOrigin(position:tagSize:safeArea:output:)`.
7. **Render**: `ciContext.render(image, to: destination, bounds: output, colorSpace: itur_709)` into a pool buffer tagged with `CamCycleConstants.attachColorMetadata` **before** rendering — exactly today's colour path, in fit mode too.

The preview guide is **not** a stage: it is SwiftUI chrome in `PreviewPanel` (§12.2) and never reaches the processor or the sink.

`CIContext(options: [.cacheIntermediates: false, .name: "CamCycle.pipeline"])` — created once; the preview does not render through CoreImage, and the segmenter renders nothing.

Caches (keyed by value equality, checked on the processing queue): safe rect ↔ `SafeArea`; name-tag image ↔ `NameTag`; inset mask and ring **per layer slot** ↔ `(insetRect, cornerRadius, border)` (2.3: three entries); BRB buffer ↔ `(BeRightBackCard, ObjectIdentifier(beRightBackImage))`.

Determinism: the settings snapshot is taken once per frame; there are no timers or randomness in the processor; identical inputs + settings ⇒ identical output.

`CardRenderer` (CoreGraphics + CoreText, premultiplied BGRA `CGContext`, no AppKit):

```swift
enum CardRenderer {
    static func nameTag(_ tag: NameTag, scale: CGFloat = 2) -> (image: CIImage, size: CGSize)?  // rendered 2×, scaled 0.5 in CI; nil when title and subtitle are both empty
    static func insetMask(rect: CGRect, cornerRadius: CGFloat) -> CIImage?
    static func insetBorder(rect: CGRect, cornerRadius: CGFloat, border: OverlayBorder) -> CIImage?
    static func beRightBackCard(_ card: BeRightBackCard, image: CGImage?, size: CGSize) -> CGImage?  // solid or image aspect-fit
}
```
The inset mask and ring are drawn at the inset's own size and translated into output space; CoreImage samples zero outside a mask's extent, which is exactly "show the background", so nothing full-frame is rasterised. Every renderer returns nil only when a `CGContext` cannot be created; the processor then skips that element rather than the frame. The name tag picks white or near-black text for the BRB card from the background's luminance so a light card stays legible.

**2.4 — the per-frame artwork is IOSurface-backed.** `nameTag`, `insetMask` and `insetBorder` draw through a private `Canvas`: a `CGContext` over the base address of an IOSurface-backed `CVPixelBuffer` (`32BGRA` premultiplied in sRGB, or `OneComponent8` for the mask; the memory is zeroed first, since an IOSurface arrives with whatever was there before), finished with `CIImage(cvPixelBuffer:)` — the mask with `.colorSpace: NSNull()`, as before. CoreImage reads an IOSurface as a texture with no copy on every render, whereas a `CIImage(cgImage:)` is pulled through the `CGImage`'s data provider and uploaded whenever the context needs it — three masks, three rings and a tag per frame with three layers. Pixels and layouts are unchanged, so the composite is the same; only the per-frame cost of reusing the cache moved to zero. The BRB card is rendered once into its own 420v buffer and keeps the plain `CGContext`/`CGImage` path (`makeContext`).
The BRB card `CGImage` becomes a `CIImage` and is rendered by the shared `CIContext` into a dedicated 420v buffer with the usual tag, so the card takes the same colour path as live frames. Title 56 pt semibold, subtitle 26 pt, centred; image mode draws the background colour then the image aspect-fit and centred.

`PixelBufferPool`:
```swift
final class PixelBufferPool {
    init?(attributes: [String: Any], minimumCount: Int, allocationThreshold: Int)
    func makeBuffer() -> CVPixelBuffer?   // CVPixelBufferPoolCreatePixelBufferWithAuxAttributes; nil at the threshold
}
```

---

## 9. `PersonSegmenter`

```swift
final class PersonSegmenter {
    init(health: PipelineHealth)
    func setQuality(_ quality: SegmentationQuality)      // applied on the segmentation queue between requests
    @discardableResult func submit(_ buffer: CVPixelBuffer, at time: CMTime) -> Bool   // false while busy
    func latestMask() -> MaskSample?
    func clear()                                          // mask nil; in-flight result discarded via a generation counter
}
```

- One `VNGeneratePersonSegmentationRequest`, reused; `qualityLevel` from settings; `outputPixelFormat = kCVPixelFormatType_OneComponent8`. Vision is instantiated lazily on the first `submit`.
- `submit`: `guard !inFlight.exchange(true)` (an `OSAllocatedUnfairLock<Bool>`), then `queue.async { VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up).perform([request]); on success maskSlot.store(MaskSample(current: observation.pixelBuffer, previous: lastMask, capturedAt: time, size: …)); health.recordSegmentation(nanoseconds); inFlight = false }`. Errors are logged (rate-limited) and the previous mask stays.
- At most one request in flight ⇒ segmentation runs at most once per frame and never queues. If inference takes 40 ms the mask refreshes every other frame; the processor reuses the last one in between.
- `clear()` on: blur turned off, main camera change, quality change, BRB start. Re-enabling never shows a stale silhouette; the processor's 2 s staleness rule covers the gap.
- The mask's resolution may differ per quality level; the processor always scales from `MaskSample.size`, and mixing with `previous` happens only when sizes match.

---

## 10. `PipelineHealth` and `PipelineStats`

```swift
struct PipelineStats: Equatable {
    var framesPerSecond: Int            // frames emitted in the last second (sink + preview path)
    var renderMilliseconds: Double      // EMA of processor.render wall time (graph + draw) — the degradation policy's input, unchanged
    var graphMilliseconds: Double       // 2.4: the CPU part of render — building the CIImage graph before the draw
    var drawMilliseconds: Double        // 2.4: the CIContext.render part — GPU work and the wait for it
    var captureWaitMilliseconds: Double // 2.4: camera timestamp → delegate entry, what AVFoundation and the queue cost before the frame was ours
    var emitMilliseconds: Double        // 2.4: sink wrapper + send and the preview enqueue
    var segmentationMilliseconds: Double?
    var droppedByPool: Int
    var idleFrames: Int                 // camera frames that arrived while neither the sink nor the preview was consuming
    var overlayFrameAges: [TimeInterval?] // 2.3: one per layer slot (count 3); nil where no frame was consulted. 2.0–2.2: `overlayFrameAge: TimeInterval?`
    var maskAge: TimeInterval?          // nil when blur is off
    var lastFrameAge: TimeInterval      // since the last emit; > 2 s while live means "No frames"
}

// 2.4: one frame's stage times in nanoseconds, measured on the processing queue; all zero for a BRB tick.
struct FrameTimings {
    var captureWait: UInt64?            // nil when the camera timestamp is not on the host clock (outside 0…1 s)
    var render: UInt64                  // processor.render, call to return
    var graph: UInt64                   // the graph-building part of render; `draw` is the remainder
    var emit: UInt64
}

final class PipelineHealth {
    func recordFrame(timings: FrameTimings, overlayAges: [TimeInterval?], maskAge: CMTime?)   // 2.4 signature; 2.3: `renderNanoseconds:`
    func recordIdle()
    func recordPoolExhausted()
    func recordSegmentation(nanoseconds: UInt64)
    func snapshot() -> PipelineStats    // main thread, 1 Hz; resets the per-second counters
}
```

All five stage figures are EMAs with the same 0.1 weight as `renderMilliseconds`; the capture wait keeps its own sample count so frames without a usable timestamp do not drag it to zero. **Debug line (2.4):** once a second, from `recordFrame` on the processing queue and independent of whether the UI is sampling, `PipelineHealth` logs one line at debug level under category `pipeline` — `29 fps · capture wait 3.1 ms · graph 1.4 ms · draw 4.2 ms · render 5.6 ms · emit 0.3 ms [· segmentation 8.1 ms] · overlays [0.02 s, 0.03 s, –] · pool drops 0` — where `fps` counts the frames since the previous line. The `Report` is copied out under the lock and formatted outside it; `os_log` evaluates nothing when debug logging is off. `log stream --predicate 'subsystem == "dev.arlint.CamCycle" AND category == "pipeline"' --level debug` shows it; `AppModel.diagnosticSummary`'s "Pipeline:" line carries the same split.

---

## 11. `CameraFeed` and `CaptureEngine`

```swift
final class CameraFeed: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    init(name: String, sessionQueueLabel: String, deliveryQueue: DispatchQueue,
         preferredPreset: AVCaptureSession.Preset?)
    var onFrame: ((CVPixelBuffer, String, CMTime) -> Void)?   // on deliveryQueue: buffer, the producing camera's uniqueID (2.3), the frame's PTS; set once before use(_:)
    func use(_ device: AVCaptureDevice?)                 // any thread → session queue; nil removes the input and stops
    func setMinimumDimensions(_ dimensions: CMVideoDimensions)   // 2.4: the smallest source the consumer can use; the feed runs the format it implies
    func setPaused(_ paused: Bool)                       // stopped session = camera released
    func stop()
}
```
Behaviour is today's `CaptureEngine.use/setPaused/updateRunState` verbatim (420v requested, `alwaysDiscardsLateVideoFrames`, `beginConfiguration/commit`, `shouldRun = input != nil && !paused`). 2.0–2.3: the overlay feed additionally set `sessionPreset = .hd1280x720` when `canSetSessionPreset` said so. **`CameraFeed` is not modified by the 2.4 sources work**: §24.6 wraps it in a `SourceSlot` beside a `ScreenSourceFeed` (§24.5).

**2.4 — format selection.** A feed that has been given a minimum size (`setMinimumDimensions`, session queue, ignored when unchanged) runs `applyFormat(to:)` whenever a device is attached, whenever the minimum changes while one is attached, and before every `startRunning` (a no-op when nothing would change, so a resume costs nothing; it exists so a format the session may reset while stopped is put back before frames flow). `applyFormat` asks `CaptureFormatChooser.format(for:minimum:frameRate:)`; with a result it locks the device, sets `activeFormat` only if the active one differs (`CMFormatDescriptionEqual`), then `activeVideoMinFrameDuration = 1/30` when the format has a range containing 30 fps — after the format, because a format change resets the durations — and logs `overlay 2: Logitech C920 at 640×360 for a 320×180 inset` at info level. The session preset is left alone: `.inputPriority` does not exist on macOS, and a format set on the device outranks the preset there. Without a minimum, or when the chooser returns nil, the preset path runs exactly as before (guarded by `sessionPreset != preset` so it is not re-applied on every start). The main feed never receives a minimum and is unchanged.

`CaptureFormatChooser` (`CaptureFormat.swift`, pure functions over `AVCaptureDevice.Format`):

- `requiredDimensions(insetSize:rotation:)` — the inset's rendered size rounded up, swapped for a sideways layer (fill framing then maps the source's height across the inset's width). At or above it, zoom-1 fill never upsamples.
- `format(for:minimum:frameRate:)` — *usable* formats are video, within 2 % of 16:9 (so a smaller format scales the same picture the 720p preset showed rather than cropping it; 424×240 passes, 4:3 does not) and able to deliver 30 fps. The *reference* is the best usable format at least 1280×720 — what the preset ran — or the largest usable one when the camera has nothing that big; a candidate must support every feature the reference supports (`isCenterStageSupported`, `isPortraitEffectSupported`, `isStudioLightSupported`, `reactionEffectsSupported`), because those are switched on per device in Control Center and silently stop working on a format that lacks them. Among candidates at least `minimum` in both dimensions the smallest area wins; ties go to native 420v, then 420f, then 4:2:2 uncompressed, then anything else, with JPEG/H.264/HEVC last (each of those frames is decoded before it is converted); a further tie goes to the higher maximum frame rate. Nothing at least `minimum` → the reference itself. No usable format at all → nil, and the caller falls back to the preset.

```swift
final class CaptureEngine {                                   // main-thread API
    init(sink: VirtualCameraSink)
    var previewLayer: AVSampleBufferDisplayLayer { relay.layer }
    func requestAccess(_ completion: @escaping (Bool) -> Void) // unchanged
    func use(_ device: AVCaptureDevice?)                      // main feed. 2.4 (§24.6): `use(_ target: FeedTarget?)` — a camera or a ScreenTarget
    func useOverlay(_ device: AVCaptureDevice?, at slot: Int) // 2.3: layer slot 0…2; nil releases that camera and clears overlaySlots[slot]. 2.0–2.2: `useOverlay(_:)`. 2.4: `useOverlay(_ target: FeedTarget?, at:)`
    func setShowsCursor(_ shows: Bool, at slot: FeedSlot)     // 2.4 (§24.6)
    var onScreenFeedStateChange: ((FeedSlot, ScreenSourceFeed.State) -> Void)?   // 2.4, main thread
    func setPaused(_ paused: Bool)                            // every feed: main and all three overlay slots (2.4: both feeds of every slot, and the held main slot is cleared)
    func apply(_ settings: EffectSettings)                    // 2.3: layers carry their own rotation/mirror, so the `overlayCameraPreset:` parameter is gone
    func setBeRightBackImage(_ image: CGImage?)
    func setPreviewActive(_ active: Bool)
    func snapshotStats() -> PipelineStats
    func stop()
}
```

`apply` stores into `settingsSlot` immediately; **2.4:** then, still on the caller's thread, gives each enabled layer's slot feed its minimum source size — `CaptureFormatChooser.requiredDimensions(insetSize: FrameGeometry.insetRect(layer:safeArea:output:).size, rotation: layer.rotation)` — so the slot's camera runs the cheapest format that covers the inset (the feed ignores a size it already has, and the chosen format changes only at a handful of size thresholds, so a size-slider drag reconfigures a camera at most a few times); then on the processing queue: ~~sets `processor.overlayCameraPreset`~~ (2.0–2.2 only); compares old/new `beRightBack.active` to start/stop the `FrameTicker` (and `relay.flush()` on either transition so the last live frame is not left looking live; BRB start also calls `segmenter.clear()`); compares `blur.enabled`/`activeQuality` to call `segmenter.clear()`/`setQuality`. `setPaused(_:)` sets a processing-queue `isPaused` flag that `handleMainFrame` checks first, and on pause also dispatches `relay.flush()` and a `store(nil)` into every overlay slot there (2.3: all three; 2.0–2.2: the one `overlaySlot`), so a frame already in flight when the session stops can neither race the flush nor land in the preview after it. `use(_:)` on the main feed dispatches `segmenter.clear()`. `useOverlay(_:at:)` clears that slot synchronously (the slot is a lock, not queue-confined) before switching that slot's feed.

Overlay run state: slot `i`'s feed runs only when `i < layers.count && layers[i].enabled && layers[i]'s device is connected && !paused` (§22.6). BRB does **not** stop any feed (instant resume). Disabling or removing a layer, reordering it into another slot, pausing, or the device disappearing releases that slot's camera (indicator off). 2.4: the same sentence holds for a screen source with "device is connected" read as "the catalog can build a `ScreenTarget` for it" — listed, available, and Screen Recording granted (§24.8) — and "released" meaning the `SCStream` is stopped and dropped.

Selection rules (in `AppModel`, because they are about selection, not capture). **The 2.0–2.2 rules below are superseded by §22.3 in 2.3**; kept for the record:

- ~~The overlay picker never offers the main camera; `setOverlayCamera(device)` ignores `device == selectedCamera`.~~ 2.3: the role control disables *Overlay* and *Off* on the main camera's row.
- ~~On `catalog.onSelectionChange(new)`: if `new.uniqueID == effects.overlay.cameraUniqueID`, set `overlay.cameraUniqueID = previousMainCameraID` (swap)…~~ 2.3: the layer whose camera became main is **disabled**, never reassigned.
- `CameraCatalog.selectNext(skipping: Set<String>)` and `selectNextInRotation(skipping:)` receive the set of every *enabled* layer's camera ID (`overlaySkipSet`), so ⌃⌘0 and Auto-Switch never land on an overlay. Unchanged mechanism.
- If a layer's device disconnects, its `ResolvedLayer.device` becomes nil, the inset disappears and the Cameras card shows a *not connected* row for that layer with **Remove**; `cameraUniqueID` is kept and the slot re-attaches when the device returns.
- 2.4 (§24.3): selection, cycling, rotation and the disconnect fallback run over `Source`s; a screen source joins cycling and rotation only when ticked, and the fallback never lands on one.

---

## 12. Preview

### 12.1 `PreviewRelay` (pipeline side, no UI)

```swift
final class PreviewRelay {
    let layer: AVSampleBufferDisplayLayer     // created on main in init; videoGravity = .resizeAspect; black background
    var isActive: Bool                        // activeSlot.peek()
    func setActive(_ active: Bool)            // main
    func enqueue(_ buffer: CVPixelBuffer, hostTime: CMTime, formatDescription: CMFormatDescription)  // processing queue
    func flush()                              // processing queue
}
```
`enqueue`: `guard isActive, renderer.isReadyForMoreMediaData` → `CMSampleBufferCreateReadyWithImageBuffer` (same timing as the sink's) → set `kCMSampleAttachmentKey_DisplayImmediately = true` in the first dictionary of `CMSampleBufferGetSampleAttachmentsArray(createIfNecessary: true)` → `layer.sampleBufferRenderer.enqueue`. `renderer.status == .failed` → `flush()` and log once. Inactive means: no wrapper, no enqueue — zero work.

Why this and not an `MTKView`/`CIContext` view: the renderer consumes the very `CVPixelBuffer` the extension receives, zero-copy over its IOSurface, converts YCbCr with the BT.709 tags the buffer carries (preview colour equals Zoom's), presents on the display's refresh with no timer of ours, and opens no capture session.

### 12.2 `PreviewPanel` (SwiftUI)

- `PreviewLayerView: NSViewRepresentable` — a layer-hosting `NSView` (`wantsLayer = true; layer = relay.layer`). Created once in `MainWindowView` and kept mounted across pane changes; only its frame changes.
- Height: `min(availableWidth × 9/16, 40 % of window height)` with a 180 pt floor, video aspect-fit in a black rounded panel (radius 12). Collapsed: a 36 pt strip with only the state badge and fps.
- Chrome: `LIVE 30 fps` badge (green; amber "No frames"), `PAUSED` (grey), `BRB` (accent), top-right chip "Not reaching other apps" when the sink is not connected (click → Extension pane), camera name, quick actions Pause / BRB / Mirror / Blur with kbd chips, collapse chevron. Under Pause the layer is flushed and a themed card "Paused — cameras released" with a **Resume** button covers it.
- Drag-to-pan (Step 3, delivered): `AppModel.panTravel` (from `selectedCameraExtent`, the device's active format — travel depends only on aspect ratio, so the session's eventual format cannot change it) is non-zero on an axis → a transparent `panSurface` the size of the aspect-fit video sits under the chrome with a `DragGesture(minimumDistance: 2)`. The pan at drag start is remembered and the drag's *total* translation is applied to it (no accumulation): `panX = start.x − Δx·scale/travel.width`, `panY = start.y + Δy·scale/travel.height`, `scale = 1280 / displayedVideoWidth`, written through `updateEffects` which clamps. Signs: dragging the picture right reveals more of the left (lower `panX`); dragging it down reveals more of the top (higher `panY`). Cursor open hand on hover, closed hand while dragging; the surface is absent while paused, in BRB, or collapsed, and is `accessibilityHidden` (the sliders are the accessible path; the preview's hint says "Drag to pan the zoomed picture").
- Safe-area guide (2.1): when `effects.framing.guideIsVisible` and the panel is neither collapsed nor paused, a `SafeAreaGuide` view the size of the aspect-fit video sits between the layer view and the pan surface: an even-odd fill dims everything outside `safeArea.rect(in: videoRect)` with 35 % black, the safe rectangle carries a 1.5 pt accent stroke with 2 pt corners, and a small accent label (`SafeArea.guideLabel`: "Square (Slack)" / "4:3") sits centred along the guide's top edge — the LIVE badge owns the top-left, the "Not reaching other apps" chip the panel's top-right, and the bottom bar both lower corners. `allowsHitTesting(false)` and `accessibilityHidden(true)`; it is chrome only and never rendered into a frame.
- Drag-to-place (2.3, §22.9): every enabled, connected layer gets a transparent `PreviewInsets` handle the size and position of its inset, mapped through the same `FrameGeometry` the processor uses and the aspect-fit letterbox; the handles sit *above* the pan surface so a drag that starts inside an inset moves that layer and a drag anywhere else pans, and the panel owns one cursor state for both.
- Accessibility: `accessibilityLabel("Live preview of the outgoing video")`, `accessibilityValue("\(fps) frames per second, \(stateDescription)")`; badges are text.

Activity: `MainWindowController` observes `NSWindow.didChangeOcclusionStateNotification`, `willMiniaturizeNotification`/`didDeminiaturizeNotification`, `willCloseNotification`, and `NSApplication.didHideNotification`/`didUnhideNotification`; `isActive = window.isVisible && occlusionState.contains(.visible) && !isMiniaturized && !NSApp.isHidden && !windowState.previewCollapsed` → `model.setPreviewActive(_:)`.

---

## 13. `AppModel` in 2.0

New published state. The ones written by the intents in `AppModel+Effects.swift` have internal setters — a `private(set)` cannot be written from an extension in another file — and are marked as such in `AppModel.swift`; everything else stays `private(set)`:

```swift
@Published var effects: EffectSettings                    // composed: presets[selected] + global + session flags
@Published var isMirrored: Bool                           // = effects.camera.isMirrored (kept for the menu)
@Published var isBeRightBack: Bool                        // = effects.beRightBack.active
@Published var layers: [ResolvedLayer]                    // 2.3: effects.layers with each camera resolved (§22.8). 2.0–2.2: `overlayCamera: AVCaptureDevice?`. 2.4: `ResolvedLayer.source: Source?` (§24.8)
// 2.4 (§24.8): `cameras`/`selectedCamera` become `sources: [Source]`/`selectedSource: Source?`; plus `screensInRotation`,
// `screenRecordingAccess`, `screenFeedStates: [FeedSlot: ScreenSourceFeed.State]`, `sourcePickerError`.
@Published var beRightBackImage: CGImage?
@Published var beRightBackImageUnavailable: Bool
@Published var pipelineStats: PipelineStats
@Published var blurQualityReduced: Bool
@Published var isPreviewActive: Bool
@Published var startHidden: Bool
@Published var followsSystemAppearance: Bool
@Published var nextAutoSwitchDate: Date?
// Step 3
@Published var shortcuts: ShortcutBindings                // mirrors HotKeyManager.bindings.current (assign(to:))
@Published var unavailableShortcuts: Set<ShortcutAction>  // Carbon registration failures; [] in game mode
@Published var recordingShortcut: ShortcutAction?         // which recorder is open; isRecordingShortcut is computed from it
```

`hotKeys` has a `didSet` that mirrors `unavailable` (and `[]` when nil); `makeHotKeyManager()` wires `onUnavailableChange` and starts the manager suspended if a recorder is open. `setShortcutDeliverySuspended(_:)` (in `AppModel.swift`, where the private mechanisms are reachable) suspends/resumes Carbon and sets the tap's `isSuspended`. `selectedCameraExtent` and `panTravel` live in `AppModel+Effects.swift` and feed both the Effects sliders and drag-to-pan.

Intents (`AppModel+Effects.swift`):

```swift
func updateEffects(_ change: (inout EffectSettings) -> Void)   // the one write path; splits camera → presets, rest → global
func setMirror(_ mirrored: Bool) / toggleMirror()               // existing names; now edit the current camera's preset
func resetEffects()
func resetCameraPreset()
// 2.0–2.2: setOverlayCamera(_:) / resetOverlayLayout(). 2.3: the layer intents in `AppModel+Layers.swift` (§22.8).
func setBeRightBack(_ active: Bool) / toggleBeRightBack()
func chooseBeRightBackImage(url: URL) / removeBeRightBackImage()
func setPreviewActive(_ active: Bool)
func reconnectVirtualCamera()                                   // sink.forceReconnect(reason: "user requested")
func setStartHidden(_:) / setFollowsSystemAppearance(_:)
func perform(_ action:)                                         // gains .toggleBeRightBack
```

`updateEffects` algorithm (2.3 form; the 2.0–2.2 form differed only in the overlay steps): copy → apply change → `clamped()` → `enforceRoles(&next)` (§22.3) → if `blur.enabled` or `blur.quality` changed, clear `blur.reducedTo` → if unchanged return → publish → if the camera preset changed, `presets[selectedID] = next.camera` (or remove the entry when it equals the initial preset, so the legacy mirror seed keeps applying) and `store.savePresets(presets)` → `store.saveGlobal(next)` → `capture.apply(next)` → if `next.layers != previous.layers`, `syncOverlayFeeds()`.

Internal helpers in the same file: `mainCameraChanged(to:)` (compose preset, disable the layer whose camera became main, `apply` → `syncOverlayFeeds` → `use`; §22.8), `syncOverlayFeeds()` (publishes `layers` resolved from the catalog and gives each of the three overlay slots a device only while that layer is enabled and its camera is connected — also run when the camera list changes), `preset(for:)`, `initialPreset`, `overlaySkipSet` (every enabled layer's camera), `restoreBeRightBackImage()` (launch), `updateStatsSampling()` and the 1 Hz `sampleStats()` with the blur step-down policy. The 2.0–2.2 `overlayCameraPreset` and `syncOverlayFeed()` are gone.

Status wording gains: "Be Right Back — sending your card" (sink connected, BRB on), "Be Right Back — no camera in use" (paused + BRB), "Preview only — camera extension not installed" (preview active, sink not connected).

`stop()` additionally calls `store.flush()`.

---

## 14. App shell

### 14.1 Entry point (`CamCycleApp.swift`)

```swift
@main enum CamCycleMain {
    private static let delegate = AppDelegate()      // NSApplication.delegate is unowned
    static func main() {
        let app = NSApplication.shared
        app.delegate = delegate
        app.mainMenu = MainMenu.build(target: delegate)
        app.run()
    }
}
```

### 14.2 `Info.plist`

Remove `LSUIElement`. Nothing else changes. actool merges `CFBundleIconName`/`CFBundleIconFile` from the asset catalog into the built product's Info.plist; §19.4 verifies that.

### 14.3 `AppDelegate`

| Event | Behaviour |
| --- | --- |
| `applicationDidFinishLaunching` | status item (`StatusMenuBuilder`), `model.start()`, `if !model.startHidden { mainWindow.show() }` |
| `applicationShouldHandleReopen(_:hasVisibleWindows:)` | `if !flag { mainWindow.show() }`; return `true` — Dock click reopens |
| `applicationShouldTerminateAfterLastWindowClosed` | `false`; the app stays running with its menu bar (Discord/Slack). The old `NSApp.hide` on close is gone. |
| `applicationDockMenu(_:)` | `StatusMenuBuilder.dockMenu()`: Open CamCycle, cameras, Pause/Resume, Be Right Back |
| `applicationWillTerminate` | `model.stop()` |
| Menu rebuilds | `model.objectWillChange` → status menu rebuilt (as today); the Camera menu's `NSMenuDelegate.menuNeedsUpdate` repopulates lazily |

The local ⌘,/⌘W monitor is deleted: the real menu carries both.

`@objc` actions: existing ones plus `openMainWindow`, `toggleBeRightBack`, `resetEffects`, `showSection(_:)` (tag = `AppSection.rawValue`), `reconnectVirtualCamera`, `copyDiagnostics`.

### 14.4 `MainMenu`

| Menu | Items |
| --- | --- |
| CamCycle | About CamCycle, Preferences… ⌘, (→ Preferences pane), Hide ⌘H, Hide Others ⌥⌘H, Show All, Quit CamCycle ⌘Q |
| File | Close ⌘W (`performClose:`) |
| Edit | Undo, Redo, Cut, Copy, Paste, Select All — standard first-responder selectors so hosted text fields work |
| Camera (2.4: titled **Source**, §24.10) | Pause/Resume Sharing, Be Right Back, Cycle to Next Camera (2.4: "… Next Source"), Auto-Switch, Mirror Image, Reset Effects, separator, cameras 1–9 (checkmark; 2.4: every source, with its glyph) — key equivalents from the shortcut table |
| View | the six sections ⌘1–⌘6, Toggle Preview |
| Window | Minimize ⌘M, Zoom, Open CamCycle, Bring All to Front |

Global hot keys and menu key equivalents share combos on purpose: Carbon (or the tap) consumes the keystroke first, so there is no double fire; if a global registration fails the menu item still works while CamCycle is frontmost.

`MainMenu` itself needed no Step 3 change: the Camera menu's items are produced by `StatusMenuBuilder.cameraMenuItems()` on open (2.4: the menu is titled *Source* and the method is `sourceMenuItems()`, §24.14), and every other key equivalent in the main menu is a fixed in-app key. `StatusMenuBuilder.action(_:_:shortcut:)` takes a `ShortcutAction` and asks `model.menuKeyEquivalent(for:)`; the fixed `⌘,` and `⌘Q` use the `key:modifiers:` overload.

### 14.5 Status item and Dock menu (`StatusMenuBuilder`)

```swift
struct StatusMenuBuilder {
    init(model: AppModel, target: AppDelegate)
    func statusMenu() -> NSMenu
    func dockMenu() -> NSMenu
    func cameraMenuItems() -> [NSMenuItem]      // 2.4: sourceMenuItems()
}
```
2.4 (§24.10): the "Cameras" header, "No cameras found", "Cycle to Next Camera" and the Auto-Switch submenu's "Cameras in Rotation" say *source(s)*, and the list covers every `Source` with its glyph as the item image. Otherwise the status menu reproduces today's items and order, plus **Open CamCycle** directly under the headline, **Be Right Back** (checkmark, ⌃⌘B) directly under Pause, and (2.1) a **Safe Area: …** submenu under Mirror Image with Widescreen / 4:3 / Square (checkmark on the current one; `AppDelegate.setSafeArea(_:)` reads the `SafeArea` raw value from `representedObject`). The Auto-Switch "shortcut beside whichever item the toggle would perform" logic is preserved. Key equivalents come from the static labels in Step 2 and from `KeyComboFormatter` in Step 3.

### 14.6 `Dialogs`

```swift
enum Dialogs {
    static func confirmRemovingExtension(in window: NSWindow?, completion: @escaping (Bool) -> Void)
    static func explainAccessibilityRequirement(in window: NSWindow?)
    static func show(_ error: Error, in window: NSWindow?)
}
```
Sheet (`beginSheetModal`) when `window?.isVisible == true`, else `NSApp.activate()` + `runModal`. Wording unchanged.

---

## 15. Window and theme

### 15.1 Tokens (`Theme.swift`) — no colour literal anywhere else

```swift
struct Palette {
    let rail, sidebar, content, card, cardBorder, hover, selected, control,
        accent, accentHover, textPrimary, textSecondary, textMuted,
        success, warning, danger, previewBackground: Color
}
enum Theme {
    static let dark = Palette(rail: #1e1f22, sidebar: #2b2d31, content: #313338, card: #2b2d31, cardBorder: #1e1f22,
        hover: #35373c, selected: #404249, control: #1e1f22, accent: #5865f2, accentHover: #4752c4,
        textPrimary: #f2f3f5, textSecondary: #b5bac1, textMuted: #949ba4,
        success: #23a55a, warning: #f0b232, danger: #f23f43, previewBackground: #000000)
    static let light = Palette(rail: #e3e5e8, sidebar: #f2f3f5, content: #ffffff, card: #f2f3f5, cardBorder: #e3e5e8,
        hover: #e3e5e8, selected: #d7d9dc, control: #ffffff, accent: #5865f2, accentHover: #4752c4,
        textPrimary: #313338, textSecondary: #4e5058, textMuted: #5c5e66,
        success: #248046, warning: #c48a00, danger: #da373c, previewBackground: #000000)
    enum Spacing { static let xs: CGFloat = 4, s = 8, m = 12, l = 16, xl = 24, xxl = 32 }
    enum Radius  { static let control: CGFloat = 6, card = 8, preview = 12, pill = 999 }
    enum Typography {
        static let title = Font.system(size: 20, weight: .bold)
        static let groupHeader = Font.system(size: 11, weight: .semibold)   // uppercase, tracking 0.6
        static let body = Font.system(size: 13), secondary = Font.system(size: 12), caption = Font.system(size: 11)
        static let kbd = Font.system(size: 11, weight: .semibold, design: .monospaced)
        static let value = Font.system(size: 12).monospacedDigit()
    }
    static func motion(reduce: Bool) -> Animation? { reduce ? nil : .easeOut(duration: 0.15) }
}
```
`\.palette` is an `EnvironmentKey`; `MainWindowView` sets it from `@Environment(\.colorScheme)` (which follows the window appearance). Native `TextField`, `Slider`, `Toggle(.switch)`, `Picker(.menu)`, `ColorPicker`, `Button` are used unstyled except `.tint(palette.accent)`; the window's dark appearance makes them match. All animation goes through `Theme.motion(reduce:)` with `@Environment(\.accessibilityReduceMotion)`.

### 15.2 Appearance

`AppearanceFollowsSystem == false` (default) → `window.appearance = NSAppearance(named: .darkAqua)`; `true` → `window.appearance = nil` and the light palette when the system is light. Window-level, not app-level, so the status item menu, Dock menu and system dialogs keep the system look.

### 15.3 Window (`MainWindowController`)

```swift
final class MainWindowController: NSWindowController, NSWindowDelegate {
    init(model: AppModel, windowState: WindowState)
    func show(section: AppSection? = nil)     // NSApp.activate(); showWindow; makeKeyAndOrderFront
    func applyAppearance(followsSystem: Bool)
}
```
`styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]`, `titlebarAppearsTransparent = true`, `titleVisibility = .hidden`, `isReleasedWhenClosed = false`, `contentMinSize = 920×620`, default `1100×760`, `setFrameAutosaveName("CamCycleMainWindow")`, `windowDidBecomeKey → model.refreshEnvironment()` (kept). The sidebar runs under the traffic lights with 38 pt top padding.

`WindowState`: `@Published var section: AppSection` (persisted `LastSection`), `@Published var previewCollapsed: Bool` (persisted `PreviewCollapsed`).

### 15.4 Navigation (`AppSection`, `SidebarView`)

| Group | Section | Symbol | ⌘ (2.3) | Raw value (2.3) | ⌘ / raw value (2.0–2.2) |
| --- | --- | --- | --- | --- | --- |
| OUTPUT | Preview & Cameras (default; 2.4: **Preview & Sources**, §24.10) | `video.fill` | ⌘1 | 1 | ⌘1 / 1 |
| | Effects | `wand.and.stars` | ⌘2 | 2 | ⌘2 / 2 |
| | ~~Overlay~~ (retired in 2.3) | `pip` | — | — | ⌘3 / 3 |
| AUTOMATION | Auto-Switch | `arrow.triangle.2.circlepath` | ⌘3 | 3 | ⌘4 / 4 |
| | Shortcuts | `keyboard` | ⌘4 | 4 | ⌘5 / 5 |
| SYSTEM | Extension & Status | `puzzlepiece.extension` | ⌘5 | 5 | ⌘6 / 6 |
| | Preferences | `gearshape` | ⌘6 | 6 | ⌘7 / 7 |

Step 2 shipped the enum with seven sections and a pane for each. 2.3 retires *Overlay* and renumbers (§22.10): the ⌘-key is still the raw value, so `LastSection` is re-read as `AppSection(rawValue:) ?? .cameras` — a 2.2 value may open a neighbouring pane on the first launch, once.

Sidebar: 220 pt, `palette.sidebar`; app mark; group headers in `Typography.groupHeader` uppercase `textMuted`; rows 32 pt, radius 8, hover `hover`, selected `selected` with `textPrimary`, icon 16 pt `textMuted` (primary when selected). Rows are `Button`s with `SidebarRowStyle`, `.focusable()`, arrows via `.onMoveCommand`, `.accessibilityAddTraits(.isSelected)` when current. Attention dots: red on *Extension & Status* when not installed/disabled, amber when awaiting approval; amber on *Shortcuts* when `unavailableShortcuts` is non-empty. Footer, always visible: coloured dot, two lines ("Live · FaceTime HD Camera" / "30 fps → CamCycle", or "Paused — no camera in use", or "Be Right Back", or "Extension not installed"), and two `IconButton`s **Pause** and **Be Right Back** with tooltips that include their shortcuts.

Content column: header (pane title in `Typography.title`, one-line subtitle in `textSecondary`, optional right-aligned pane action), `PreviewPanel`, then a `ScrollView` of `Card`s. Pane switches use `.transition(.opacity)` under `Theme.motion`.

### 15.5 State feedback model

| State | Always visible | Explained / acted on |
| --- | --- | --- |
| Live, fps | preview LIVE badge + footer | — |
| Paused | preview "Paused — cameras released" card with Resume; footer grey dot; status item "Resume Sharing" | BRB editor footnote contrasts Pause vs BRB |
| Be Right Back | preview shows the actual card with a BRB badge; footer accent dot | BRB editor on the Cameras pane |
| Extension not installed / awaiting / disabled / update available | sidebar dot; preview chip "Not reaching other apps"; first-run banner on the Cameras pane with **Install** | Extension & Status pane checklist |
| Camera access denied | banner with *Open Privacy Settings…*; empty camera list | Extension & Status → Camera access card |
| No frames > 2 s while live | LIVE badge amber "No frames" | tooltip |
| Segmentation warming / stalled | blur toggle "Preparing…" (≤ 1 s) / "Segmentation stalled" | — |
| Blur quality reduced | Effects pane hint | — |
| Overlay not delivering | that layer's card: "Not delivering video" pill (2.3; 2.0–2.2: Overlay pane hint) | — |
| Overlay layer disabled because its camera is now the main camera (2.3) | preview chip "Overlay N off"; the camera's row explains | choose *Overlay* on that row once another camera is main |
| Shortcut conflict / not registrable | inline text under the recorder; amber sidebar dot | "In use by another app" |
| Auto-Switch running | footer "Next switch in 12 s"; pane countdown | — |
| Screen Recording not granted / picked window not found / display disconnected / stream stopped (2.4) | that source's row (§24.10 table) | *Open Privacy Settings…*, *Choose again…*, *Remove*; the *Screen Recording* card on Extension & Status |

No modal alerts for state; alerts remain only for the Remove-extension confirmation and the Accessibility explanation, as sheets.

### 15.6 Panes

**Preview & Cameras** (default) — **2.0–2.2 (superseded by §22.10):** Card *Cameras*: one row per camera: accent selection dot, type glyph (built-in / external / Continuity / Desk View), name, tags `main` / `overlay`, a "sliders" glyph when `!preset.isDefault` (tooltip "Custom zoom, rotation or mirror"), "In rotation" checkbox, `KbdChip` with the shortcut. Click or Return selects; selecting while paused resumes (existing semantics). Empty states: *No cameras found* with a Continuity Camera hint; access-denied banner. Card *Be Right Back* (`BeRightBackEditor`, Step 3): toggle "Show the Be Right Back card" (⌃⌘B); segmented Solid colour / Image; `ColorPicker`, Title, Subtitle; image: 96 pt thumbnail, **Choose Image…**, **Remove**; footnote "Your camera stays on so coming back is instant. To turn the camera light off, use Pause." In Step 2 the card holds only the toggle and footnote. **2.3:** the rows become layer cards with a role control and an expanding controls area (§22.10); the BRB editor moves to the Effects pane. **2.4:** the pane is *Preview & Sources*, the card *Sources*; displays and picked windows/apps are rows like cameras with *Show cursor* in the expanded controls, unavailable sources get the not-connected treatment with *Choose again…*/*Remove*, and a *Choose a window or app…* row closes the list (§24.10).

**Effects** (header action *Reset effects*) — Card *Framing* (2.1, first): Safe area segmented Widescreen / 4:3 / Square with a per-choice note naming Slack (square) and Meet/Zoom tiles (4:3); *Show guide in preview* toggle; *Keep the whole picture inside the safe area* toggle; *Sides* Blurred / Black shown only while fit is active; the two toggles are disabled at Widescreen; own *Reset* (the safe area is configuration, like the overlay layout, and is not touched by *Reset effects*). The Name tag card's Position row and each layer card's Position row carry a one-line note that positions are relative to the safe area when one is set. ~~Card *Framing — saved for {camera}*: Zoom 1.0–4.0× with value, Pan H / Pan V (enabled per axis by `panTravel`, hint "Zoom in to pan" otherwise), Rotation segmented 0/90/180/270, Fit/Fill segmented when sideways, Mirror, *Reset this camera*.~~ **2.3: these controls live in the main camera's expanded card on Preview & Cameras (§22.10).** Card *Colour*: Brightness, Contrast, Saturation, Warmth, Sharpness `ValueSlider`s with numeric values and a per-row reset glyph on hover. Card *Background blur*: toggle, Strength, Quality segmented Fast/Balanced/Accurate with a one-line cost note, segmentation ms readout, reduced/stalled hints, privacy line "Runs on-device with Vision. Nothing leaves your Mac." Card *Name tag*: toggle, Title, Subtitle, Position 3×2 grid picker, Style Pill/Bar. **2.3: Card *Be Right Back* (`BeRightBackEditor`, unchanged) closes the pane.**

**Overlay** — **retired in 2.3** (its controls are each layer card's expanded area, §22.10). 2.0–2.2: Card *Overlay camera*: toggle "Show a second camera", camera popup (main camera listed disabled with "(main)"), Corner 2×2 grid, Size 15–40 %, Corner radius 0–24, Border toggle + width 2–6 + colour, info line "If you switch the main camera to this one, the two swap. Auto-Switch skips it.", not-connected hint, *Reset*. Fewer than two cameras → empty state.

**Auto-Switch** — Card *Rotation*: toggle (⌃⌘A) with "Next switch in N s" (from `nextAutoSwitchDate`, ticked by a 1 Hz timer only while running), interval chips (5 s · 10 s · 15 s · 30 s · 1 m · 2 m · 5 m). Card *Cameras in rotation*: checklist; footnote on the all-excluded fallback.

**Shortcuts** (header action *Restore defaults*) — Card *Global shortcuts*: rows for Camera 1…9, Cycle, Auto-Switch, Pause, Be Right Back — action, description, `ShortcutRecorder` (Step 3; `KbdChip` read-only in Step 2), reset glyph when non-default, inline validation text, "In use by another app" state. Card *Games*: "Shortcuts work in games" toggle, Accessibility status and button, the existing explanation text from `Dialogs`. Card *In the app*: ⌘, Preferences · ⌘1–⌘6 sections (2.3; ⌘1–⌘7 before) · ⌘W close.

**Extension & Status** — Card *Camera extension*: coloured status bar, `statusHeadline`, `extensionDescription`, failure line, primary button (Install / Update to 1.7 / Reinstall), *Remove…*, *Open Camera Extensions Settings…*, three-step checklist (1 Install · 2 Approve in System Settings · 3 Pick "CamCycle" in your app — step 3 checked when `sinkState == .connected`). Card *Virtual camera*: `feedDescription`, installed vs bundled versions, **Reconnect**. Card *Camera access*: state + *Open Privacy Settings…*. **2.4: Card *Screen Recording*** (§24.10): state pill, *Allow…* while not yet requested, *Open Privacy Settings…* while not granted, the relaunch note when a feed reports it; nothing existing is renamed. Card *Diagnostics*: fps, render ms, segmentation ms, dropped; **Copy diagnostic summary** (versions, extension status, sink state, selected/overlay cameras — 2.4: sources with their kind, and the Screen Recording state — effects on/off → pasteboard).

**Preferences** — *Appearance*: Follow system appearance. *Startup*: Open at Login; Start hidden ("CamCycle stays in the Dock and menu bar; the window opens when you click the Dock icon."). *Effects*: Reset effects. *About*: app version (build) from the bundle, bundled extension 1.7, licence.

### 15.7 Polish rules

Everything reachable by Tab; sliders respond to arrows; recorders operate with Space/Return/Esc. VoiceOver labels on icon-only buttons ("Pause sharing, shortcut Control Command P"); `accessibilityValue` on sliders in human units ("1.5 times", "plus 20 percent"). Hover lightens rows and icon buttons; pointing-hand cursor only on link-like text. Every colour comes from `\.palette`.

---

## 16. Custom shortcuts (Step 3)

```swift
struct Modifiers: OptionSet, Codable, Hashable {                 // framework-independent encoding
    static let control = Modifiers(rawValue: 1), option = 2, shift = 4, command = 8
    var carbon: UInt32; var nsFlags: NSEvent.ModifierFlags          // CGEventFlags is only ever read, never produced
    init(cgFlags: CGEventFlags); init(nsFlags: NSEvent.ModifierFlags)
    var hasPrimaryModifier: Bool                                    // control, option or command
}
struct KeyCombo: Codable, Hashable { var keyCode: UInt32; var modifiers: Modifiers }

enum ShortcutAction: Hashable, Codable, CaseIterable {             // encoded as "camera.1"…"camera.9", "cycle", "autoSwitch", "pause", "brb"
    case selectCamera(Int), cycleNext, toggleAutoSwitch, togglePause, toggleBeRightBack
    var title: String; var detail: String                           // 2.4 (§24.10): "Source n" / "Switch to source n in the list order"; identifiers and cases unchanged
}
struct ShortcutBindings: Codable, Equatable {
    private(set) var combos: [ShortcutAction: KeyCombo]
    static let defaults: ShortcutBindings   // ⌃⌘1–9 (18,19,20,21,23,22,26,28,25), ⌃⌘0 (29), ⌃⌘A (0), ⌃⌘P (35), ⌃⌘B (11)
    func combo(for action: ShortcutAction) -> KeyCombo?
    func action(for combo: KeyCombo) -> ShortcutAction?
    func isDefault(_ action: ShortcutAction) -> Bool
    var isConsistent: Bool                  // no two actions share a combo
    mutating func set(_:for:); mutating func reset(_:)   // unvalidated; the store validates
}
enum ShortcutValidationError: Error, Equatable { case needsModifier, duplicate(ShortcutAction), reserved
    var message: String }                   // "Add Control, Option or Command." / "Already used by …." / "Reserved by macOS."

final class ShortcutBindingsStore: ObservableObject {              // main thread; persisted under "ShortcutBindings"
    @Published private(set) var current: ShortcutBindings
    init(defaults: UserDefaults = .standard)
    func validate(_ combo: KeyCombo, for action: ShortcutAction) -> ShortcutValidationError?
    func set(_ combo: KeyCombo, for action: ShortcutAction) throws
    func reset(_ action: ShortcutAction) throws              // throws .duplicate when the default now belongs to another action
    func resetAll()
}
enum KeyComboFormatter {
    static func symbols(for combo: KeyCombo) -> String              // ⌃⌥⇧⌘ order + key via UCKeyTranslate (uppercased) or a named key
    static func spoken(for combo: KeyCombo) -> String               // "Control Command P", for VoiceOver
    static func menuKeyEquivalent(for combo: KeyCombo) -> (key: String, mask: NSEvent.ModifierFlags)?
    static func modifierSymbols(_ modifiers: Modifiers) -> String  // the recorder's live "⌃⌘…"
    static func keyName(for keyCode: UInt32) -> String
}
```

Reserved combos: ⌘Q, ⌘W, ⌘H, ⌘Tab, ⌘Space. The JSON form is `{"camera.1": {"keyCode": 18, "modifiers": 9}, …}` (`Modifiers` raw bits: control 1, option 2, shift 4, command 8). Actions missing from a decoded table get their default; unknown identifiers are ignored; decoding failure or a table with a duplicate → defaults. The key is removed from UserDefaults when the table equals the defaults. `reset` throws rather than silently stealing a default back from the action the user moved it to. Key names come from the current ASCII-capable layout (`TISCopyCurrentASCIICapableKeyboardLayoutInputSource` + `UCKeyTranslate`, `kUCKeyActionDisplay`); non-printing keys use a fixed table (↩ ⇥ Space ⌫ ⎋ ⌧ ⌅ Help ↖ ⇞ ⌦ ↘ ⇟ arrows F1–F20) whose menu key equivalents are the `NS*FunctionKey` scalars.

Consumers:

- `HotKeyManager`: `static let bindings = ShortcutBindingsStore()`. The instance registers every combo in `bindings.current` with that combo's own Carbon modifiers and subscribes to `bindings.$current.dropFirst()` — using the value the publisher delivers, since `@Published` emits before the property changes — to unregister and re-register (skipped while suspended; `resume()` reads the store). Registration failures populate `private(set) var unavailable: Set<ShortcutAction>` with `onUnavailableChange`. `suspend()` unregisters without dropping the handler; `resume()` re-registers. The instance's deinit unregisters and removes the handler, which is how the game-mode switch hands the combinations over (`hotKeys = nil`). `HotKeyManager.Action` is replaced by `ShortcutAction` everywhere; the static label helpers are removed and every label comes from `KeyComboFormatter` through the model.
- `GameModeHotKeys`: match is exact — `KeyCombo(keyCode:, modifiers: Modifiers(cgFlags: event.flags))` looked up with `HotKeyManager.bindings.current.action(for:)` (read on the main run loop, where the tap's source lives). `var isSuspended = false` makes the callback pass everything through. A matched `keyDown` with `kCGKeyboardEventAutorepeat` set is swallowed but not performed, so holding ⌃⌘P does not flip Pause back and forth. Swallow semantics, opt-in and default-off are unchanged.
- `AppModel+Shortcuts.swift`: `beginShortcutRecording(for:)` (suspends both mechanisms on the first recorder; a second recorder just takes over the session), `endShortcutRecording(for:)` (no-op unless that action is the one recording), `rebind(_:to:) throws`, `resetShortcut(_:) throws`, `resetAllShortcuts()`, `shortcutsAreDefault`, `shortcutLabel(for:)`, `shortcutSpokenLabel(for:)`, `defaultShortcutLabel(for:)`, `shortcutLabel(forCameraAt:)`, `menuKeyEquivalent(for:)`. `shortcuts` mirrors the store so the menus and chips update everywhere at once.

Recorder (`ShortcutRecorder.swift`): a key-cap chip button; click, Space or Return enters recording ("Type shortcut…" or the live `⌃⌘…` as modifiers are held, accent border and tint; `Theme.motion` so Reduce Motion gets a static change). `ShortcutRecordingSession` (`@StateObject` per recorder) installs local `NSEvent` monitors for `.flagsChanged` (updates `liveModifiers`, passes the event on) and `.keyDown` (classified and swallowed): no modifiers + Escape → cancel, no modifiers + Delete/Forward Delete → reset to default, `hasPrimaryModifier` → candidate (Shift may accompany), anything else → "Add Control, Option or Command." and the session stays open. A candidate goes through `model.rebind`; a `ShortcutValidationError` is shown under the chip ("Already used by …", "Reserved by macOS.") and nothing is committed; success stops the session, and `resume()` then registers the new table. Rows for actions in `unavailableShortcuts` show "In use by another app" under the chip. The monitors are removed on every exit path: commit, cancel, reset, a second recorder taking over (`onChange(of: model.recordingShortcut)`), and `onDisappear`. VoiceOver: label "Shortcut for \(action.title)", value = spoken combo (or "recording"), hint "Press to record a new shortcut".

---

## 17. App icon (`Scripts/make-icon.swift`)

Run as `swift Scripts/make-icon.swift` from the repo root (paths resolved from `#filePath`). CoreGraphics + ImageIO only, `UTType.png`.

- Draws each of the ten sizes directly at its pixel size (16, 32, 32, 64, 128, 256, 256, 512, 512, 1024) — no downsampling.
- Apple's macOS grid: body inset 9.8 % of the canvas, corner radius 22.5 % of the body, no outer shadow (the system adds one). Diagonal linear gradient `#6875f5 → #4752c4` with a soft radial highlight top-left; 1 px inner light stroke at ≥ 128 px.
- Glyph in white at 95 %, drawn with `CGMutablePath` only: camera body (rounded rect 46 % × 30 % of canvas, radius 6 %), viewfinder bump, lens (dark-accent disc radius 8.5 % with a white inner ring), and two 60° arcs around the lens with filled triangular arrowheads — the "cycle". ≤ 32 px: body + lens only with heavier strokes. Subtle glyph shadow (blur 2 % of size, 25 % black).
- Writes `icon_16x16.png`, `icon_16x16@2x.png`, `icon_32x32.png`, `icon_32x32@2x.png`, `icon_128x128.png`, `icon_128x128@2x.png`, `icon_256x256.png`, `icon_256x256@2x.png`, `icon_512x512.png`, `icon_512x512@2x.png` into `CamCycle/Assets.xcassets/AppIcon.appiconset/` and rewrites `Contents.json` with `filename` entries. `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon` already exists; no pbxproj change.
- Menu bar: the SF Symbol `arrow.triangle.2.circlepath.camera` template stays. At 18 pt the arcs become sub-pixel lines, and the symbol adapts to light/dark/increased-contrast for free.

---

## 18. Versioning and README

- `MARKETING_VERSION = 2.4` and `CURRENT_PROJECT_VERSION = 5` in `F1000001000000000000001` and `F1000002000000000000001` (project level) — 2.0 in the original 2.0 release, 2.1 for the safe area, 2.2 for the aperture icon, 2.3 for layers (§22.12), 2.4 for the frame-rate work and screen sources (§24.12; set in the §24.14 UI step). The extension's `F1000005…`/`F1000006…` keep `MARKETING_VERSION = 1.7`, `CURRENT_PROJECT_VERSION = 2` — the safe area, the layers and the screen feeds live entirely on the app side of the sink.
- README rewrite (Step 3): user-facing sections for 2.0 — what CamCycle is now (Dock app + menu bar), window tour, live preview, effects (framing per camera, colour, blur, name tag), overlay camera, Be Right Back vs Pause, custom shortcuts (defaults table + how to re-record), Start hidden and appearance, privacy (still no network code; Vision on-device). Technical sections updated: pipeline diagram gains `FrameProcessor`, the overlay feed and the preview relay; persistence keys; the layout table; the versioning example becomes "2.0 changed only the app, so the extension stayed at 1.7"; a "Testing 2.0" section carries the manual acceptance plan from §19.5. Install steps, NV12, sink guarding, building/signing, reconnect and debugging sections stay accurate as written.

---

## 19. Verification (the app cannot be launched here)

### 19.1 Build gate — after every step, exactly

```
cd /Users/austin/Documents/Production/Apps/camcycle && xcodebuild -project CamCycle.xcodeproj -scheme CamCycle -configuration Release -destination 'generic/platform=macOS' CODE_SIGNING_ALLOWED=NO build 2>&1 | grep -E "error:|warning: .*\.swift|BUILD"
```
Must print `BUILD SUCCEEDED` with zero errors and zero Swift warnings. Because the grep only surfaces warnings whose message mentions `.swift`, also run the build once per step with `grep -E "warning:" | grep -v appintentsmetadataprocessor` and require it empty — the baseline is empty, so any line is a regression. Plus `plutil -lint CamCycle.xcodeproj/project.pbxproj`, `plutil -lint CamCycle/Info.plist`, and `python3 -c 'import json; json.load(open("CamCycle/Assets.xcassets/AppIcon.appiconset/Contents.json"))'` — `plutil -lint` does not accept JSON, so the asset catalog manifest is checked with a JSON parser (actool is the real check: it fails the build on a bad manifest).

macOS 14 API checklist (avoid the deprecated form): `NSApp.activate()` not `activate(ignoringOtherApps:)`; two-parameter `onChange(of:) { old, new in }`; `.foregroundStyle` not `.foregroundColor`; `clipShape` not `.cornerRadius`; `sampleBufferRenderer` not `AVSampleBufferDisplayLayer.enqueue`; `UTType.png` not `kUTTypePNG`; `CoreImage.CIFilterBuiltins` for filters.

### 19.2 API-assumption probes (scratch scripts under `Scripts/`, run with `swift`/`swiftc`, **deleted before the step ends**)

- `probe-segmentation.swift`: `VNGeneratePersonSegmentationRequest` on a synthetic 1280×720 420v buffer per quality level → confirms `OneComponent8` output, mask dimensions, wall-clock ms.
- `probe-blur.swift`: `CIBlendWithMask` + half-res gaussian + `CIMix` graph rendered into a 420v IOSurface buffer with `itur_709` → confirms the blur path renders and measures ms; confirms the `.colorSpace: NSNull()` mask option keeps the mask floor at 0.
- `probe-color.swift`: mid-grey through `CITemperatureAndTint` with warmth +1 → asserts R > B (sign of the mapping); identity at neutral.
- `probe-bookmark.swift`: `.withSecurityScope` bookmark creation in a non-sandboxed process → whether the fallback path triggers.
- `probe-preview.swift`: `AVSampleBufferDisplayLayer.sampleBufferRenderer` accepts a 420v sample buffer carrying `DisplayImmediately` (compile + enqueue status).

Step 1 findings (Apple silicon, Xcode 26.5 SDK, one `VNImageRequestHandler` per frame as the app does): segmentation `.fast` ≈ 3 ms with a 256×192 mask, `.balanced` ≈ 8 ms at 512×384, `.accurate` ≈ 27 ms at 2016×1512 (larger than the 720p input — the processor scales from `MaskSample.size`, so this is fine); the first request per level pays ≈ 30–45 ms of model load. Reusing one handler for several `perform` calls returns cached results in 0.1 ms, so timings must use a fresh handler. The blur graph (mix → feather → half-res gaussian → blend) renders into a 709-tagged 420v IOSurface buffer in under 1 ms on this GPU against 0.4 ms for the plain scale; a 0/255 mask blends to exactly 0/255 with or without `.colorSpace: NSNull()`, so the option costs nothing and keeps intermediate values linear. `CITemperatureAndTint`: target 8500 K renders mid-grey cooler (R 121, B 141), target 4500 K warmer (R 141, B 103), 6500 K identity — the `6500 − warmth × 2000` mapping stands. `.withSecurityScope` bookmarks are created and resolved by a non-sandboxed process, `startAccessingSecurityScopedResource` returns true, and a moved file resolves with `isStale == true`, so the plain-bookmark fallback exists but does not trigger here. The renderer reports `.rendering` after one `DisplayImmediately` enqueue. The Swift spelling of the renderer's flush is `flush(removingDisplayedImage:completionHandler:)`.

### 19.3 Pure-logic checks (scratch scripts compiled together with the real source files, then deleted)

- `FrameGeometry` + `EffectSettings`: zoom 1 at 0° → travel is zero for a 16:9 source; zoom 4 with pan ±1 → the mapped source corners stay inside the source and the output is fully covered under fill; 90° fit → bar width as expected; 180° maps the source centre to the output centre; mirror composes with rotation (spot values).
- `EffectSettings` Codable: round-trip every persisted struct; `{}` decodes to defaults; a missing field keeps the others; transient fields are absent from the JSON; `clamped()` bounds; legacy-mirror seeding.
- `ShortcutBindings` (Step 3): defaults contain 13 combos with no duplicates; encode/decode stable; duplicate and reserved detection; `Modifiers` ↔ Carbon ↔ `CGEventFlags` ↔ `NSEvent.ModifierFlags` round-trips; formatter output for the defaults is `⌃⌘1 … ⌃⌘0 ⌃⌘A ⌃⌘P ⌃⌘B`.

### 19.4 Static checks

- `grep -rnE "URLSession|import Network|NWConnection|CFNetwork" CamCycle Shared` → empty.
- `git diff --stat -- CamCycleExtension Shared` → empty.
- `grep -n MARKETING_VERSION CamCycle.xcodeproj/project.pbxproj` → `2.4` twice after the §24.14 UI step (2.3 before it; 2.1/2.2 in the earlier releases), `1.7` twice (extension).
- `plutil -extract LSUIElement raw CamCycle/Info.plist` fails (key absent).
- PBX IDs unique: `grep -oE '^\s+[A-G][0-9A-F]{22}' CamCycle.xcodeproj/project.pbxproj | sort | uniq -d` → empty. Every new `.swift` appears exactly once in `PBXFileReference`, once in `PBXBuildFile`, once in a group, once in `E0000001000000000000001`.
- Legacy UserDefaults keys still present by name (grep each of the six).
- Icon: all ten PNGs exist with the right pixel sizes (`sips -g pixelWidth -g pixelHeight`); after the build, `plutil -p <built app>/Contents/Info.plist | grep -i icon` shows `CFBundleIconName`/`CFBundleIconFile`.

### 19.5 Manual acceptance plan for the user (goes in the README)

1. Launch → window opens, Dock icon, ⌘Tab presence. 2. Close the window → app stays; Dock click reopens at the same section and frame. 3. Start hidden on → relaunch → no window; Dock click opens it. 4. Preview shows LIVE 30 fps and matches Zoom/Meet frame-for-frame (turn on the name tag as a reference). 5. Each effect, then Reset effects; per-camera zoom restored after switching cameras. 6. Blur Balanced ≥ 25 fps on Apple silicon (fps badge); Fast/Accurate; the "reduced" hint if it steps down. 7. Overlay corners/sizes; ~~swap via ⌃⌘n and via a click~~ (2.3: ⌃⌘n on an overlay's camera turns that layer off and the row says so; see §22.13 for the layer plan); Auto-Switch and ⌃⌘0 skip the overlay cameras. 8. BRB: camera light stays on, resume is instant, image card, Pause + BRB shows the card. 9. Rebind ⌃⌘P to ⌥⌘P → chips update everywhere, old combo does nothing, game mode honours the new one, duplicate and modifier-less combos are rejected. 10. Extension update path (older installed) still offers Update and reconnects; Reconnect button. 11. Reduce Motion, VoiceOver over sidebar/preview/sliders/recorders, Follow system appearance. 12. ⌘Q releases the cameras.

---

## 20. Implementation plan — three steps, each ends with the §19.1 gate green

### Step 1 — Pipeline (engine complete; old UI still compiles)

**Owns (new):** all `CamCycle/Pipeline/*` files from §3.2 (13) and `CamCycle/AppModel+Effects.swift`, with IDs `A000001A…A0000027` / `B0000016…B0000023` and the `Pipeline` group `C0000006`.
**Owns (modified):** `CaptureEngine.swift` (rewrite per §11), `AppModel.swift` (state in §13, composition, overlay swap, `skipping:` sets, 1 Hz stats + degradation, `stop()` flushes the store), `CameraCatalog.swift` (`selectNext(skipping:)`, `selectNextInRotation(skipping:)`), `AutoSwitcher.swift` (`nextSwitchDate`), `HotKeyManager.swift` (`.toggleBeRightBack`, key code 11, label "B", `beRightBackShortcutLabel`), `GameModeHotKeys.swift` (nothing beyond compiling against the new case), `AppDelegate.swift` (status menu gains **Be Right Back** under Pause and **Open CamCycle** under the headline — the latter opens the existing settings window for now), `SettingsView.swift` (one added toggle "Be Right Back" in the Sharing section so the new state is reachable in the intermediate build).
**Does not touch:** `Info.plist`, versions, icon, window code, README.

Delivered in full, including the blur and overlay pipeline mechanics (`PersonSegmenter`, the overlay `CameraFeed`, the blur and inset stages, the swap and skip rules); Step 3 adds only their UI. `SettingsView` gained the Be Right Back toggle and shortcut row; the status menu gained **Open CamCycle** and **Be Right Back**.

Seams handed to Step 2: `CaptureEngine.previewLayer`, `AppModel.setPreviewActive(_:)`, `AppModel.pipelineStats`, `AppModel.isBeRightBack`/`toggleBeRightBack()`, `AppModel.updateEffects`, `AppModel.overlayCamera`/`setOverlayCamera`, `AppModel.startHidden`/`followsSystemAppearance` and their setters, `AppModel.nextAutoSwitchDate`, `AppModel.reconnectVirtualCamera()`.

Exit criteria: defaults reproduce 1.8 output in intent (identity chain skips every filter, same 709 render); mirror still works through the preset store with the legacy key as seed; BRB toggles from the menu and the old window; probes in §19.2 run and their findings recorded in the step summary; pure-logic checks in §19.3 pass; gate green.

### Step 2 — App shell (Dock app, window, theme, preview, icon, version)

**Owns (new):** `CamCycle/Window/*` files listed under Step 2 in §3.2 (18) with IDs `A0000028…A0000036` / `B0000024…B0000032` plus `A000003B…A000003D` / `B0000037…B0000039` for `EffectsPane`, `OverlayPane` and `BeRightBackEditor`, and the `Window` group `C0000007`; `Scripts/make-icon.swift` and the ten PNGs + `Contents.json`.
**Owns (modified):** `CamCycleApp.swift` (rewrite per §14.1), `AppDelegate.swift` (per §14.3; status item through `StatusMenuBuilder`; local key monitor removed), `Dialogs.swift` (per §14.6), `Info.plist` (drop `LSUIElement`), `project.pbxproj` (versions per §18; add Window files; **delete** `SettingsView.swift` and `SettingsWindowController.swift` and their four entries), `AppModel.swift` (two wording helpers: `appVersionDescription`, `diagnosticSummary`).
**Owns (deleted):** `SettingsView.swift`, `SettingsWindowController.swift`.

Delivered: all seven sections with full panes. Effects, Overlay and the BRB editor moved forward from Step 3 because every model seam they need (`updateEffects`, `setOverlayCamera`, `chooseBeRightBackImage`, `pipelineStats`) was already in place after Step 1, and shipping a section without its pane would have meant a sidebar row that goes nowhere. The Shortcuts pane is read-only with labels from the static `HotKeyManager` helpers. The `AppModel.effectsBinding(_:)` helper (in `MainWindowView.swift`) is the one way a SwiftUI control writes into `effects`, so every slider takes the `updateEffects` path. Sidebar rows move with ↑/↓ via `onMoveCommand` relative to the current section. The preview's layer view stays mounted while collapsed (height and opacity change) so the display layer is never re-parented between `NSView`s.

Seams handed to Step 3: `ShortcutsPane` (replace `KbdChip` with `ShortcutRecorder`, add *Restore defaults* header action in `PaneHeader`), `StatusMenuBuilder`/`MainMenu` (switch key equivalents to `KeyComboFormatter`), `PreviewPanel` (add drag-to-pan), `SidebarView` (attention dot for `unavailableShortcuts`), `EffectsPane` (no change expected).

Exit criteria (met): window opens on launch unless Start hidden; Dock reopen; close keeps running; ⌘Q quits; preview gated by occlusion/miniaturize/hide/collapse; footer Pause/BRB; dark and light palettes; window frame autosaved; icon compiles and `CFBundleIconName`/`CFBundleIconFile` appear in the built Info.plist; gate green with zero warnings.

### Step 3 — Features (effects UI, overlay UI, BRB editor, custom shortcuts, README)

**Owns (new):** `CamCycle/Shortcuts/*` (4) and `AppModel+Shortcuts.swift` with IDs `A0000037…A000003A`, `A000003E` / `B0000033…B0000036`, `B000003A` and the `Shortcuts` group `C0000008`. (`EffectsPane`, `OverlayPane` and `BeRightBackEditor` already exist from Step 2.)
**Owns (modified):** `HotKeyManager.swift` and `GameModeHotKeys.swift` (per §16), `AppModel.swift` (`perform` on `ShortcutAction`; `shortcuts`, `unavailableShortcuts`, `isRecordingShortcut`), `SidebarView.swift`, `ShortcutsPane.swift`, `MainWindowView.swift` (header action), `StatusMenuBuilder.swift`, `MainMenu.swift`, `PreviewPanel.swift`, `README.md`.

Exit criteria: all seven sections; recorder validation (modifier-less, duplicate, reserved); both hot-key mechanisms follow re-bound combos; registration failures surfaced; BRB image chooser with bookmark persistence and the unavailable state; Reset effects / Reset this camera / Restore defaults; degradation hints visible; §19.3 shortcut checks pass; README accurate; §19.4 static checks all green; gate green.

Delivered: `CamCycle/Shortcuts/` (4 files) and `AppModel+Shortcuts.swift` with the IDs above and group `C0000008`; `HotKeyManager`/`GameModeHotKeys` per §16; `ShortcutsPane` with a `ShortcutRecorder` per action and *Restore defaults* in the header; `StatusMenuBuilder` key equivalents from the table; sidebar dot and footer labels from the model; drag-to-pan in `PreviewPanel`; README rewritten. The §19.3 shortcut checks (107 assertions compiled against the real `KeyCombo`, `ShortcutBindings`, `KeyComboFormatter` and `CamCycleConstants` sources, with a throw-away UserDefaults suite for the store) all passed and the script was deleted. Blur, overlay and the name tag needed no further code: their pipeline (Step 1) and panes (Step 2) already matched the brief, and were re-read against it. Doc corrections made while implementing: `reset(_:) throws`; `recordingShortcut: ShortcutAction?` instead of a bare Bool; `MainMenu` unchanged; `unregisterAll()` replaced by deinit; autorepeat handling in the tap; `panTravel`/`selectedCameraExtent` on the model.

---

## 21. Risks and their mitigations

- **Performance cannot be measured here.** The ≥ 25 fps target with `.balanced` blur rests on design choices (half-resolution gaussian, one Vision request in flight, cached artwork, no per-frame allocations beyond graph nodes) and on the §19.2 probe timings. The quality step-down (§5.6), the fps badge and the signposts are the safety net.
- **Security-scoped bookmarks in a non-sandboxed hardened-runtime app** may be refused or behave as plain bookmarks; `FileBookmark` falls back and treats `startAccessingSecurityScopedResource` as advisory. TCC may prompt once for Desktop/Documents/Downloads after a relaunch.
- **`CIBlendWithMask` mask interpretation**: the `.colorSpace: NSNull()` option is required so colour management does not lift the mask floor; the blur probe verifies it before the stage is wired.
- **Mask resolution changes mid-session** when quality steps down; the processor scales from `MaskSample.size` and mixes only same-size pairs.
- **Removing `LSUIElement` changes activation**: `NSApp.activate()` is cooperative on macOS 14; opening the window from the status item while another app is full-screen must be checked by the user for focus behaviour.
- **Overlay sessions on USB-bandwidth-limited hubs or Intel Macs** may fail to add an input — more likely with three of them (2.3); the feed logs, that inset is not drawn, and the layer card shows "Not delivering video". Hot-unplug paths cannot be exercised here.
- **Hand-edited pbxproj** (37 additions, 2 removals, 3 groups): `plutil -lint` catches syntax, not orphans; the per-step build is the real check, together with the uniqueness grep.
- **Carbon registration of a combo another app owns** fails silently at the OS level; it is now surfaced as `unavailable` and the menu item still works while CamCycle is frontmost.
- **Per-camera mirror migration**: a user who had mirror on keeps it on every camera (seeded), but toggling mirror now affects only the selected camera; the Framing card subtitle makes the scope explicit.
- **`DisplayImmediately` preview**: if a renderer enters `.failed` on some GPUs the relay flushes and continues; the manual plan covers it.

---

## 22. 2.3 — Layers

Branch `feat/layers`. The app moves 2.2 → 2.3; the extension stays at 1.7 and nothing under
`CamCycleExtension/` or `Shared/` changes. Output stays 1280×720 NV12. This section is the
build spec for two sequential implementers (§22.14); the sections above that it supersedes
have been amended in place to point here, so where an older paragraph and this one disagree,
this one wins.

### 22.0 What changes, in one table

| Component | 2.2 | 2.3 |
| --- | --- | --- |
| `EffectSettings` | `overlay: OverlayLayout` (one camera, a corner) | `layers: [OverlayLayer]`, ≤ 3, composited in list order; each a corner **or** a free position, with its own rotation and mirror. A 2.2 blob's `overlay` migrates into `layers[0]` on decode. |
| `FrameGeometry` | `insetRect(layout:…)` | `insetRect(layer:…)` plus the free-placement maths: centre clamp, snap, corner detection (§22.4). The preview hit-test uses the same functions. |
| `FrameProcessor` | one inset stage, one mask/ring cache, `overlayCameraPreset` | one pass per enabled layer in list order, three slot-owned caches and blend filters, the layer's own rotation/mirror (§22.5). Still one `CIContext`, one pooled render. |
| `CaptureEngine` | one overlay `CameraFeed`, one `overlaySlot` | three overlay slot feeds and three slots keyed by layer index; `useOverlay(_:at:)`; `apply(_:)` (§22.6). Pause still stops every session. |
| `PipelineHealth` | `overlayFrameAge` | `overlayFrameAges: [TimeInterval?]` per slot (§22.7). |
| `AppModel` | `overlayCamera`, `setOverlayCamera`, swap-on-select | `layers: [ResolvedLayer]`, roles and the layer intents in `AppModel+Layers.swift`, disable-on-select (§22.3, §22.8). |
| Preview | drag-to-pan | drag-to-pan **and** drag-to-place for insets, one cursor authority, "Overlay N off" chip (§22.9). |
| Preview & Cameras | camera rows + BRB editor | layer cards with role control, badges, reorder and an expanding controls area; BRB editor moves to Effects (§22.10). |
| Effects | Safe area, per-camera Framing, Colour, Blur, Name tag | Safe area, Colour, Blur, Name tag, Be Right Back — the per-camera Framing card is gone (§22.10). |
| Overlay pane | exists | deleted with its `AppSection` case; sections renumbered ⌘1–⌘6 (§22.10). |
| Versions | app 2.2 (3) | app 2.3 (4); extension 1.7 (2) unchanged (§22.12). |

### 22.1 Decisions and their reasons

| Topic | Decision | Why |
| --- | --- | --- |
| Selecting an overlay's camera as main | The layer is **disabled** (`enabled = false`), kept in place with its settings, and re-enabled only by choosing *Overlay* on that row again. Nothing is swapped or reassigned. | The brief asks for it; with three layers a swap has no obvious target, and a shot placed by hand must not move by itself. A disabled layer is the one visible trace of what happened. |
| What "Off" means | *Off* on a camera with a layer **removes** the layer. Disabled layers arise only from the main-selection conflict. | Two kinds of "not showing" would need two explanations. Disabled ⇔ "its camera is (or was) the main camera" keeps the state derivable and the row's wording honest. |
| Rotation and mirror of an inset | Per **layer** (`OverlayLayer.rotation`, `.isMirrored`), at zoom 1, fill. The camera's `CameraPreset` is no longer read for insets. | The brief lists them per layer. A camera's main-role zoom and pan describe a full-frame shot and do not translate to a 16:9 card; keeping presets for the main role only makes the two rows' controls mean what they say. A migrated layer inherits the rotation and mirror of the overlay camera's 2.2 preset (or the legacy-mirror seed when it had none), because 2.2 framed the inset with them and an upgrade must not flip a shot; zoom and pan are not carried because they do not translate to a card. |
| A layer without a camera | Not representable: `cameraUniqueID` is non-optional. A 2.2 blob whose overlay had no camera yields `layers == []`. | A camera holds one role; a layer is a role. A camera-less layer would have no row to live in and would occupy one of three slots for nothing. |
| A layer whose camera is unplugged | Kept (`cameraUniqueID` survives), shown as a *not connected* row with **Remove**, re-attached when the device returns. | Same as 2.2's "not connected" behaviour, made visible where the slots are counted so the user can free one. |
| Free-position coordinates | The inset's **centre**, normalised to the safe rectangle, **top-down** (`x` 0 = left, `y` 0 = top). `FrameGeometry` flips to CoreImage once. | The preview, the arrow keys and every user's mental picture are top-down; one flip in one place is cheaper than two conventions. |
| Free-position clamp | The centre is clamped so the inset, **including the scaled 24 px margin**, stays inside the safe rectangle. | Then a corner anchor and a fully-dragged free position coincide exactly, and snapping to an edge lands on the same pixels the corner picker produces. |
| Snap distance | 8 preview points, converted to output pixels by the panel (`× 1280 / displayedVideoWidth`). | "Within ~8 px" should feel the same at every window size. |
| Dropping on a corner | A drag that ends snapped on both axes stores `.corner(...)`, not `.free`. During the drag the placement is always `.free`. | The picker then shows the corner rather than *Custom* for a position that *is* the corner, and the render is identical either way. |
| Overlay sessions keyed by | Layer **index** (slot 0…2), three `CameraFeed`s created in `init`. Reordering hands the devices to different slots. | The brief says so; three idle `AVCaptureSession`s cost nothing. Reordering costs a reconfiguration blip on the two slots involved, which is rare and visible. |
| Per-frame overlay input | `FrameInput.overlays: [OverlayFrame?]`, one three-element array built per frame from the slots. | Bounded and simple. A fixed tuple would save one small allocation per frame against a `CIImage` graph that allocates far more. |
| Blend filters | Three `CIFilter.blendWithMask()` instances, one per slot, reused across frames. | A single instance re-parameterised mid-graph is legal but reads as a bug; three cost nothing. |
| Role control | Three `ChoiceChip`s (*Main* / *Overlay* / *Off*), not a segmented `Picker`. | SwiftUI's segmented picker cannot disable one segment or give it a tooltip; the brief needs both ("three overlays are the limit"). |
| Layer order in the list | Index order (badge 1 = bottom-most, 3 = top-most); ↑ "Send backward", ↓ "Bring forward". | The badge and the z-order then agree ("higher numbers draw on top"), and the footnote says so once. |
| Default corner of a new layer | The first of bottom-right, bottom-left, top-right, top-left not already used by an enabled corner-placed layer. | Two new layers must not land on top of each other. |
| BRB editor location | Moves from Preview & Cameras to the end of Effects. | The brief lists BRB under what Effects keeps, and the shot page should hold only the shot. Toggle, shortcut and the footer/preview buttons are unchanged. |
| `LastSection` | Raw values renumber 1…6; a 2.2 value is read with `AppSection(rawValue:) ?? .cameras`. | The brief renumbers ⌘1…; keeping the ⌘-key equal to the raw value keeps `AppSection` trivial. One possible mis-open, once, is the whole cost. |
| Layer identity in SwiftUI | `ResolvedLayer.id == layer.cameraUniqueID`. | Unique by the role rules, stable across reorders, so move animations animate the right row. |
| Keyboard nudge | Arrow keys on a focused layer card move the centre 1 % of the safe rectangle (Shift: 5 %), converting a corner to `.free` first. Shift is read from `NSEvent.modifierFlags`. | `onMoveCommand` carries no modifiers; the class property is the current keyboard state on the main thread. |

### 22.2 Model (`EffectSettings.swift`)

```swift
/// Where a layer's inset sits inside the safe rectangle.
enum LayerPlacement: Equatable, Codable, Sendable {
    /// Anchored to a corner with the scaled 24 px margin — exactly the 2.2 placement.
    case corner(Corner)
    /// The inset's centre, normalised to the safe rectangle, top-down:
    /// (0, 0) is the safe rectangle's top-left, (1, 1) its bottom-right.
    /// Clamped (§22.4) so the whole inset, margin included, stays inside.
    case free(x: Double, y: Double)

    // Encoded flat, never with Swift's synthesised nested form:
    //   {"kind":"corner","corner":"bottomTrailing"}   {"kind":"free","x":0.5,"y":0.5}
    private enum CodingKeys: String, CodingKey { case kind, corner, x, y }
    // decode: kind "corner" → .corner(decodeIfPresent(Corner, .corner) ?? .bottomTrailing)
    //         kind "free"   → .free(x: decodeIfPresent(Double, .x) ?? 0.5, y: … ?? 0.5)
    //         missing/unknown kind → .corner(.bottomTrailing)
}

struct OverlayLayer: Equatable, Codable, Sendable {
    static let maximumCount = 3
    static let sizeRange: ClosedRange<Double> = 0.15...0.40
    static let cornerRadiusRange: ClosedRange<Double> = 0...24

    var cameraUniqueID: String                    // required; a layer is a camera's role. 2.4: `sourceID: SourceID`, encoded under this same key (§24.2)
    var enabled = true                            // false only when its camera is (or was) the main camera (§22.3)
    var placement: LayerPlacement = .corner(.bottomTrailing)
    var sizeFraction: Double = 0.25               // inset width as a fraction of the safe rectangle's width; always 16:9
    var rotation: Rotation = .degrees0
    var isMirrored = false
    var cornerRadius: Double = 12                 // px
    var border = OverlayBorder()                  // unchanged type: enabled, width 2…6, colour

    init(cameraUniqueID: String, placement: LayerPlacement = .corner(.bottomTrailing))

    /// The framing the processor applies inside the inset: the layer's rotation
    /// and mirror at zoom 1, filled. Zoom/pan/sideways-fit are main-role ideas.
    var insetPreset: CameraPreset                 // CameraPreset() with rotation and isMirrored set

    /// Everything but camera and enabled at its default — drives "Reset layer".
    var hasDefaultAppearance: Bool

    /// Clamps size, radius and border; clamps a free centre so the inset stays inside `safeArea` (§22.4).
    func clamped(safeArea: CGRect, output: CGRect) -> OverlayLayer

    /// The first corner in [bottomTrailing, bottomLeading, topTrailing, topLeading] not in `taken`; bottomTrailing when all are.
    static func defaultCorner(avoiding taken: Set<Corner>) -> Corner

    private enum CodingKeys: String, CodingKey {
        case cameraUniqueID, enabled, placement, sizeFraction, rotation, isMirrored, cornerRadius, border
    }
    // init(from:): `cameraUniqueID` is decoded with `decode` (a layer without it is malformed and the
    // whole `layers` array falls back to [] through the outer decodeIfPresent-catch, see below);
    // every other field is decodeIfPresent ?? default, like every 2.x struct.
}
```

`EffectSettings` becomes:

```swift
struct EffectSettings {
    var camera = CameraPreset()
    var framing = Framing()
    var color = ColorAdjustments()
    var blur = BackgroundBlur()
    var nameTag = NameTag()
    var layers: [OverlayLayer] = []
    var beRightBack = BeRightBackCard()

    /// The virtual camera's frame, for clamping placements. `CamCycleConstants` only — no CoreImage here.
    static let outputRect = CGRect(x: 0, y: 0, width: CGFloat(CamCycleConstants.frameWidth), height: CGFloat(CamCycleConstants.frameHeight))

    func clamped() -> EffectSettings   // layers = Array(layers.prefix(OverlayLayer.maximumCount)).map { $0.clamped(safeArea: framing.safeArea.rect(in: Self.outputRect), output: Self.outputRect) }

    private enum CodingKeys: String, CodingKey {
        case framing, color, blur, nameTag, layers, beRightBack
        /// Decode-only: the 2.0–2.2 single overlay.
        case overlay
    }
}
```

`init(from:)` — the migration, normative:

1. `if let decoded = try? container.decodeIfPresent([OverlayLayer].self, forKey: .layers)` → `layers = Array(decoded.prefix(3))`. (A `try?` here, unlike the other fields: one malformed layer must not discard the rest of the blob; it discards the layers only.)
2. Else `if let legacy = try container.decodeIfPresent(LegacyOverlayLayout.self, forKey: .overlay), let id = legacy.cameraUniqueID` → `layers = [OverlayLayer(cameraUniqueID: id, placement: .corner(legacy.corner))]` with `enabled = legacy.enabled`, `sizeFraction`, `cornerRadius`, `border` copied, and the transient `migratedLegacyOverlay = true`. The decoder cannot see the presets, so `AppModel.init` finishes the migration: it sets `layers[0].rotation` / `.isMirrored` from `presets[cameraUniqueID] ?? CameraPreset.initial(legacyMirror:)` — exactly the preset 2.2 framed the inset with — clears the flag and calls `saveGlobal` at once, so the blob is rewritten in the new shape on that launch rather than re-migrated (against a preset the user may since have changed) on every launch until the next edit (§22.1).
3. Else `layers = []`.

`encode(to:)` is synthesised from `CodingKeys` minus `overlay` — implement it by hand (six `encode` calls) so `.overlay` is never written; a 2.3 blob carries `layers` only. Reading a 2.3 blob with 2.2 gives 2.2 its defaults (no `overlay` key → `OverlayLayout()`), which is the same graceful degradation every 2.x version has had.

`LegacyOverlayLayout` is a `private struct … : Decodable` at the bottom of `EffectSettings.swift` with exactly 2.2's `OverlayLayout` decoding (`enabled`, `cameraUniqueID`, `corner`, `sizeFraction`, `cornerRadius`, `border`, each `decodeIfPresent ?? default`). `OverlayLayout` itself is deleted; `OverlayBorder`, `Corner` stay as they are.

Clamping runs where it always has: `EffectSettingsStore.loadGlobal()` and every `updateEffects`. Because `clamped()` sees `framing.safeArea`, changing the safe area re-clamps every free centre in the same write, and the processor's own clamp (§22.4) is a second line that can never disagree.

Transient fields: `migratedLegacyOverlay` only — outside `CodingKeys`, never encoded, consumed and cleared by `AppModel.init`. `enabled` is persisted — a layer switched off because its camera became main stays off across launches until the user says otherwise.

### 22.3 Roles and their enforcement

A camera holds **one role**: main, one overlay layer, or none. (2.4: read "source" for "camera" throughout this section — `SourceRole`, `Source`-typed signatures, `SourceID` sets; the rules are unchanged, §24.8.)

```swift
enum CameraRole: Equatable {
    case main
    case overlay(index: Int, enabled: Bool)     // index into effects.layers / model.layers
    case none
}
/// What the role control offers.
enum RoleChoice: CaseIterable { case main, overlay, off }
```

Rules:

1. `effects.layers` never contains the main camera **enabled**, never contains a camera twice, and never exceeds three. This is enforced in exactly one place: `AppModel.enforceRoles(_ settings: inout EffectSettings)`, called by `updateEffects` right after `clamped()` and by `init` right after `loadGlobal()` (with `mainCameraID = catalog.selected?.uniqueID` already set). It (a) drops duplicates keeping the first occurrence, (b) truncates to three, (c) sets `enabled = false` on any layer whose `cameraUniqueID == mainCameraID`. Every write path — bindings, intents, drag, keyboard, migration — goes through `updateEffects`, so no other code needs to know the rules.
2. Selecting a camera as main (click, ⌃⌘n, menu, Auto-Switch, ⌃⌘0) runs `mainCameraChanged(to:)` (§22.8), which disables that camera's layer if it has an enabled one. The layer is **not** removed and **not** given another camera.
3. `overlaySkipSet` = the camera IDs of every **enabled** layer. `cycle()` and the `AutoSwitcher` advance pass it to `CameraCatalog.selectNext(skipping:)` / `selectNextInRotation(skipping:)` exactly as 2.2 did, and the catalog's disconnect fallback reads it through `fallbackSkipping` — when the main camera unplugs, `refresh()` prefers the first camera with no role and lands on an overlay's camera only when nothing else is connected. A disabled layer's camera is therefore back in the rotation; a hot key can still name an overlay camera explicitly, which is what rule 2 handles.
4. `roleChoice(of:)` reports `.main` for the selected camera, `.overlay` for a camera with an **enabled** layer, `.off` otherwise (including a disabled layer — the row's badge and note carry the rest).
5. The role control's options are enabled per row:
   - *Main*: enabled unless already main.
   - *Overlay*: disabled on the main camera's row (help "Choose another main camera first"); disabled when the camera has no layer and `layers.count == 3` (help "Three overlays are the limit. Turn one off first." — or, when one of the three is disabled, "Three overlays are the limit — remove one. Overlay N is off on {camera}'s row.", because the row holding a parked slot is the main row, where *Off* cannot be chosen); otherwise enabled. Choosing it on a camera that has a disabled layer re-enables that layer in its slot.
   - *Off*: disabled on the main camera's row (help "There is always a main camera"); otherwise enabled; removes the camera's layer if it has one.
6. Sessions follow roles: slot `i` runs `layers[i]`'s device only while `layers[i].enabled` and the device is connected (§22.6). Because rule 1 keeps the main camera's layer disabled, a camera is never opened by two feeds on purpose.

### 22.4 `FrameGeometry` additions

Conventions: CoreImage space, origin bottom-left, y up, for everything in output pixels. Normalised free centres are **top-down** (§22.1). `S` is the safe rectangle (`framing.safeArea.rect(in: output)`), `O` the output, `m = scaledMargin(24, S, O)` (the existing private helper), `f` the layer's `sizeFraction`.

Inset size: `w = round(S.width × f)`, `h = round(w × 9 / 16)` — unchanged from 2.2.

**Travel rectangle** `T` — where the inset's *centre* may be:

```
T.minX = S.minX + m + w/2      T.maxX = S.maxX − m − w/2
T.minY = S.minY + m + h/2      T.maxY = S.maxY − m − h/2
```
If `T.maxX < T.minX` the x-range collapses to `S.midX` (same for y): an inset that cannot fit is centred rather than pushed out.

**Corner centres** (in `T`, so they are the 2.2 anchors exactly):

| Corner | centre |
| --- | --- |
| `topLeading` | `(T.minX, T.maxY)` |
| `topTrailing` | `(T.maxX, T.maxY)` |
| `bottomLeading` | `(T.minX, T.minY)` |
| `bottomTrailing` | `(T.maxX, T.minY)` |

**Normalised ↔ output px**: `cx = S.minX + nx × S.width`, `cy = S.maxY − ny × S.height`; inverse `nx = (cx − S.minX) / S.width`, `ny = (S.maxY − cy) / S.height`. A pixel centre (a drag) is clamped in px: `cx` into `[T.minX, T.maxX]`, `cy` into `[T.minY, T.maxY]`. A *normalised* centre (a stored `.free`, a nudge) is clamped in normalised units against `T`'s bounds converted once — `[nx(T.minX), nx(T.maxX)]`, `[ny(T.maxY), ny(T.minY)]` — held as `ClosedRange`s, not a `CGRect` (whose `maxX` is `minX + width` and can be an ulp off). Clamping a normalised value through px and back is *not* exactly idempotent; clamping it in its own units is, which is what keeps a stored placement a fixed point of load → save → load (delivered form; §22.14).

**Rect from a centre**: `CGRect(x: round(cx − w/2), y: round(cy − h/2), width: w, height: h)`. For a corner centre this reproduces 2.2's `insetRect` to the pixel (`w` and `m` are integers, so `cx − w/2` is the integer `S.maxX − m − w` etc.). §22.13 asserts it.

**Snap**: with `d` in output px, `if |cx − T.minX| ≤ d → cx = T.minX (snappedX)`, else `if |cx − T.maxX| ≤ d → cx = T.maxX (snappedX)`; same for y against `T.minY` / `T.maxY`. Snapping happens after clamping and can only move the centre onto a `T` edge.

API (all `static`, all pure; the old `insetRect(layout:…)` is removed):

```swift
/// Output-px rect of a layer's inset. Corner → the 2.2 anchor; free → the clamped centre.
static func insetRect(layer: OverlayLayer, safeArea: CGRect, output: CGRect, margin: CGFloat = 24) -> CGRect
/// The inset's centre in output px for a placement, clamped into the travel rectangle.
static func insetCenter(placement: LayerPlacement, sizeFraction: Double, safeArea: CGRect, output: CGRect, margin: CGFloat = 24) -> CGPoint
/// A corner's centre as a normalised top-down point — what `.free` would store for the same spot.
static func normalizedCenter(of corner: Corner, sizeFraction: Double, safeArea: CGRect, output: CGRect, margin: CGFloat = 24) -> CGPoint
/// A normalised top-down centre clamped so the inset stays inside; used by `OverlayLayer.clamped` and the nudge.
static func clampedNormalizedCenter(_ center: CGPoint, sizeFraction: Double, safeArea: CGRect, output: CGRect, margin: CGFloat = 24) -> CGPoint
/// A dragged centre (output px) → clamped, snapped, and reported as normalised plus which axes snapped.
static func droppedCenter(_ center: CGPoint, sizeFraction: Double, safeArea: CGRect, output: CGRect, snapDistance: CGFloat, margin: CGFloat = 24)
    -> (normalized: CGPoint, snappedX: Bool, snappedY: Bool)
/// The corner whose anchor is `center` (output px) within half a pixel, if any — the drop-on-corner rule.
/// The tolerance absorbs the round trip through a normalised `.free` value; a centre snapped on both axes
/// is on an anchor by construction, so it can never name the wrong corner.
static func corner(atCenter center: CGPoint, sizeFraction: Double, safeArea: CGRect, output: CGRect, margin: CGFloat = 24) -> Corner?
```

All six derive from one private `InsetSpace(sizeFraction:safeArea:output:margin:)` struct (`size`, `travelX`/`travelY`, `normalizedX`/`normalizedY`, `center(of:)`, `toPixels(normalized:)`, `toNormalized(pixels:)`, `clamped(pixels:)`, `clamped(normalized:)`, `rect(center:)`) the way `Placement` backs the framing functions, so they cannot disagree. `OverlayLayer.clamped(safeArea:output:)` calls `clampedNormalizedCenter` for `.free` and leaves `.corner` alone. `tagOrigin` and `scaledMargin` are unchanged.

### 22.5 `FrameProcessor` — composite order

```swift
struct FrameInput { let source: CVPixelBuffer; let overlays: [OverlayFrame?]; let mask: MaskSample?; let now: CMTime }
```
`overlays.count == OverlayLayer.maximumCount`; index `i` is layer slot `i`. `overlayCameraPreset` is deleted.

`render` stages 0–4 and 6–7 are unchanged (§8). Stage 5 becomes, in this order and nothing else between:

```
for (i, layer) in settings.layers.enumerated() where layer.enabled {
    guard i < input.overlays.count, let frame = input.overlays[i],
          (input.now − frame.hostTime).seconds < overlayStaleness /* 1 s */ else { continue }
    let inset = FrameGeometry.insetRect(layer: layer, safeArea: safeArea, output: Self.output)
    let artwork = insetArtwork(slot: i, rect: inset, cornerRadius: layer.cornerRadius, border: layer.border)
    let framedInset = framed(CIImage(cvPixelBuffer: frame.buffer), preset: layer.insetPreset, into: inset).image
    if let mask = artwork.mask {                   // slot-owned CIBlendWithMask: inset over the running composite
        insetBlends[i].inputImage = framedInset; insetBlends[i].backgroundImage = image; insetBlends[i].maskImage = mask
        image = insetBlends[i].outputImage ?? image
    }
    if layer.border.enabled, let ring = artwork.border { image = ring.composited(over: image) }
}
```

List order is z-order: layer 2 is drawn last and so on top of layers 0 and 1 where they overlap. Frames are combined **latest per layer** — each slot's newest frame, whatever its age relative to the others; only the 1 s staleness gate applies, per layer. A layer with no fresh frame is simply skipped, the ones after it still draw.

State: `insetBlends: [CIFilter & CIBlendWithMask]` (three, created in `init`), `insetCaches: [InsetCacheEntry?]` (three; `(key: InsetKey(rect, cornerRadius, border), mask, border)` — the 2.2 `insetCache` per slot). `CardRenderer.insetMask/insetBorder` are unchanged. Nothing else in the processor changes; the default chain with `layers == []` is byte-for-byte 2.2's.

Cost: three extra `CIImage` nodes and one `CIBlendWithMask` per enabled layer in the same single `ciContext.render`; artwork is still rasterised only when `(rect, radius, border)` changes for that slot. A drag rasterises a new mask and ring on every position change — that is one 320×180 gray context and one BGRA context per event, well under a millisecond, and it stops when the drag stops.

### 22.6 `CaptureEngine` — overlay slots

```swift
private let overlayFrameQueue = DispatchQueue(label: "dev.arlint.CamCycle.frames.overlay", qos: .userInitiated)   // shared
private let overlayFeeds: [CameraFeed]                     // 3; name "overlay 1…3", session queue "dev.arlint.CamCycle.session.overlay.\(i)", preferredPreset .hd1280x720 (2.4: the fallback behind the per-slot format from `apply`, §11/§23)
private let overlaySlots: [LatestValue<OverlayFrame?>]     // 3

func useOverlay(_ device: AVCaptureDevice?, at slot: Int)  // overlaySlots[slot].store(nil) synchronously, then overlayFeeds[slot].use(device); late frames from the old camera are dropped by the processor's camera check
func setPaused(_ paused: Bool)                             // mainFeed + all three overlay feeds; on pause also relay.flush() and every slot ← nil on the processing queue
func apply(_ settings: EffectSettings)                     // as 2.2 minus the overlay preset
func stop()                                                // every feed
```

- Each overlay feed's `onFrame` stores into its own slot with the host time and the producing camera's `uniqueID`, on the shared overlay frame queue — the delegate does nothing else, so one queue for three feeds is fine. `OverlayFrame.cameraUniqueID` makes a slot self-validating: clearing the slot in `useOverlay` is synchronous, but the old camera keeps delivering until its session queue has committed the swap, and each of those frames lands back in the slot. Rather than order two queues, the processor draws a slot only when `frame.cameraUniqueID == layer.cameraUniqueID` (§22.5), so a reorder or a quick Off → Overlay on the same slot never shows the previous camera at the new layer's placement.
- **Start / stop / replace per slot** is decided by `AppModel.syncOverlayFeeds()` (§22.8) and executed by `useOverlay(_:at:)`: a device opens the slot's session (input swap + `startRunning` inside `CameraFeed.use`), `nil` removes the input and stops it, which releases the camera. `CameraFeed` reads the camera from the frame's own connection (`connection.inputPorts.first?.input`), not from `currentInput`, because a swap is committed on the session queue while frames from the outgoing input may still be queued for delivery; and because a port's back-reference to its input is unowned, the removed `AVCaptureDeviceInput` is released on the delivery queue behind those frames rather than on the session queue.
- **Release on disable / remove / reorder / disconnect**: any of these changes the device the slot should run; the sync hands it `nil` or the new device. **Release on pause**: `setPaused(true)` stops all four sessions and clears all three slots, as 2.2 did for its one — the camera indicator goes out for every camera, and a frame already in flight can neither land in the preview after the flush nor be drawn from a cleared slot. BRB does not touch any feed.
- `handleMainFrame` builds `overlays: overlaySlots.map { $0.peek() }` and reports `overlayAges: input.overlays.map { $0.map { (now − $0.hostTime).seconds } }`.

### 22.7 `PipelineHealth` / `PipelineStats`

`PipelineStats.overlayFrameAges: [TimeInterval?]` (count 3, all nil by default — `PipelineHealth.noOverlayAges`, which the Be Right Back tick also reports) replaces `overlayFrameAge`; `recordFrame(renderNanoseconds:overlayAges:maskAge:)` stores the array, built by the caller so nothing is allocated under the lock. `AppModel.layerNotDelivering(at index: Int) -> Bool` is 2.2's `overlayNotDelivering` per layer: enabled, device connected, preview active, not paused, **not in Be Right Back** (the card's ticker keeps `framesPerSecond > 0` while no overlay is consulted, which 2.2 misread as a stalled camera), `framesPerSecond > 0`, `(overlayFrameAges[index] ?? .infinity) > 1`.

### 22.8 `AppModel` — state and intents

Published (in `AppModel.swift`, internal setter like the other effects state):

```swift
/// A layer with its camera resolved against the catalog; nil device = not connected right now.
struct ResolvedLayer: Identifiable, Equatable {
    let index: Int
    let layer: OverlayLayer
    let device: AVCaptureDevice?                  // 2.4: `source: Source?` — nil when not listed, `!isAvailable` for a picked window/app not found (§24.8)
    var id: String { layer.cameraUniqueID }       // 2.4: layer.sourceID.rawValue
    // == compares index, layer and device?.uniqueID
}
@Published var layers: [ResolvedLayer] = []       // replaces overlayCamera
var overlayFeedDeviceIDs: [String?]               // 3; the device each slot was last given (replaces overlayFeedDeviceID). 2.4: `overlayFeedIdentities` (FeedTarget.identity)
```

Intents — `CamCycle/AppModel+Layers.swift` (new, Pipeline step):

```swift
extension AppModel {
    func role(of device: AVCaptureDevice) -> CameraRole
    func roleChoice(of device: AVCaptureDevice) -> RoleChoice
    func layerIndex(for device: AVCaptureDevice) -> Int?
    /// Why a role option is unavailable for this camera; nil when it can be chosen. Drives `.disabled` and `.help`.
    func roleUnavailableReason(_ choice: RoleChoice, for device: AVCaptureDevice) -> String?

    func setRole(_ choice: RoleChoice, for device: AVCaptureDevice)
    func setLayerPlacement(_ placement: LayerPlacement, at index: Int)
    func setLayerSize(_ fraction: Double, at index: Int)
    func setLayerRotation(_ rotation: Rotation, at index: Int)
    func setLayerMirror(_ mirrored: Bool, at index: Int)
    func setLayerCornerRadius(_ radius: Double, at index: Int)
    func setLayerBorder(_ border: OverlayBorder, at index: Int)
    func moveLayer(from source: Int, to destination: Int)
    func resetLayer(at index: Int)                          // placement, size, rotation, mirror, radius, border → defaults; camera and enabled kept
    func removeLayer(at index: Int)                         // the not-connected row's Remove; also what setRole(.off) does
    func nudgeLayer(at index: Int, dx: Double, dy: Double)  // normalised units; corner → free first, then clamped
    func layerNotDelivering(at index: Int) -> Bool

    var overlaySkipSet: Set<String>                          // moved here from AppModel+Effects
    func enforceRoles(_ settings: inout EffectSettings)      // §22.3 rule 1; forwards to the static form with `mainCameraID`
    static func enforceRoles(_ settings: inout EffectSettings, mainCameraID: String?)   // for `init`, where `self` is not yet usable
    func syncOverlayFeeds()                                  // below
    /// The normalised centre a layer occupies now — the corner's, or the free value — for the nudge and the drag start.
    func layerCenter(at index: Int) -> CGPoint
    /// `effects.framing.safeArea.rect(in: EffectSettings.outputRect)` — the space every placement is in; the preview's hit-test reads it too.
    var safeAreaRect: CGRect
}
```

`setRole` guards `!isSelected(device)` once for all three choices (the main camera's row can choose nothing). `nudgeLayer` writes `.free(center + (dx, dy))` and lets `updateEffects`' `clamped()` pull it inside rather than clamping twice. `Corner` gains `title` ("Top left" …) for the picker and the diagnostics line.

Every setter is `guard effects.layers.indices.contains(index) else { return }` then `updateEffects { $0.layers[index].… = … }`. `setRole`:

```
switch choice {
case .main:    guard !isSelected(device) else { return }; selectCamera(device)            // explicit-choice semantics as today
case .overlay: guard !isSelected(device) else { return }
               updateEffects { s in
                   if let i = s.layers.firstIndex(where: { $0.cameraUniqueID == device.uniqueID }) { s.layers[i].enabled = true }
                   else if s.layers.count < OverlayLayer.maximumCount {
                       let taken = Set(s.layers.compactMap { l -> Corner? in if l.enabled, case .corner(let c) = l.placement { return c }; return nil })
                       s.layers.append(OverlayLayer(cameraUniqueID: device.uniqueID, placement: .corner(OverlayLayer.defaultCorner(avoiding: taken))))
                   }
               }
case .off:     guard !isSelected(device) else { return }
               updateEffects { $0.layers.removeAll { $0.cameraUniqueID == device.uniqueID } }
}
```

`updateEffects` (in `AppModel+Effects.swift`) changes in three lines: `enforceRoles(&next)` after `clamped()`; `capture.apply(next)`; `if next.layers != previous.layers { syncOverlayFeeds() }`. `setOverlayCamera`, `resetOverlayLayout`, `overlayCameraPreset` and `syncOverlayFeed` are deleted.

`mainCameraChanged(to:)` (normative):

```
mainCameraID = device?.uniqueID              // `previousID` is no longer needed: nothing is swapped
let previous = effects
var next = previous
next.camera = preset(for: device)
enforceRoles(&next)                          // disables the layer whose camera just became main
if next != previous { effects = next; isMirrored = next.camera.isMirrored }
if next.layers != previous.layers { effectsStore.saveGlobal(next) }   // the preset itself is not persisted here, as in 2.2
capture.apply(next)
syncOverlayFeeds()                           // the displaced slot lets go of the device …
capture.use(device)                          // … before the main feed is asked to open it (both async; macOS tolerates the overlap)
```

`syncOverlayFeeds()` (normative; also called when `catalog.$cameras` changes, as 2.2 called `syncOverlayFeed`):

```
let resolved = effects.layers.enumerated().map { i, layer in
    ResolvedLayer(index: i, layer: layer, device: cameras.first { $0.uniqueID == layer.cameraUniqueID }) }
if resolved != layers { layers = resolved }
for slot in 0..<OverlayLayer.maximumCount {
    let desired: AVCaptureDevice? = slot < resolved.count && resolved[slot].layer.enabled ? resolved[slot].device : nil
    guard desired?.uniqueID != overlayFeedDeviceIDs[slot] else { continue }
    overlayFeedDeviceIDs[slot] = desired?.uniqueID
    capture.useOverlay(desired, at: slot)
}
```
Pause is not consulted here — `CameraFeed.setPaused` keeps the input and stops the session, exactly as 2.2, so resume needs no reconfiguration.

`diagnosticSummary`'s "Overlay camera:" line becomes "Overlays:" with one entry per layer — `"1 Desk View · bottom right · 25 %"`, `"2 Studio Cam · custom (0.62, 0.31) · 30 % · off (main camera)"`, or `"none"`. The status menu's camera item tooltip becomes "Overlay N. Selecting it turns that overlay off." (`StatusMenuBuilder.cameraItems`, via `role(of:)`); the status menu gains no other items. `AutoSwitchPane`'s membership badge reads `overlay N · skipped` from `role(of:)`.

`AppModel.init`: after `loadGlobal()`, call `Self.enforceRoles(&composed, mainCameraID: selectedID)` before assigning `effects` (the instance method cannot run before every stored property is set); `overlayFeedDeviceIDs` defaults to three nils at its declaration; `capture.apply(effects)`; `syncOverlayFeeds()`.

### 22.9 Preview — hit-testing and dragging (`PreviewInsets.swift`, `PreviewPanel.swift`)

Geometry shared with the processor: `output = FrameProcessor.output`, `safe = model.effects.framing.safeArea.rect(in: output)`; the displayed video is aspect-fit at `videoSize` (existing), so `scale = output.width / videoSize.width` output px per preview point and there is no other letterbox term (the panel's `videoSize` already is the letterbox). For layer `i` (enabled, `device != nil`): `r = FrameGeometry.insetRect(layer:safeArea:output:)`; its preview rect is `(r.minX / scale, (output.height − r.maxY) / scale, r.width / scale, r.height / scale)` — one y-flip, since the inset is not centred the way the guide is.

`PreviewInsets` is a `ZStack(alignment: .topLeading)` the size of `videoSize`, centred in the panel like the pan surface, containing one handle per such layer **in index order** (later = on top, so hit-testing picks the layer the processor drew on top). A handle is `Color.clear.contentShape(Rectangle()).frame(width:height:).offset(x:y:)` with:

- `onHover` → `panel.hoveredInset = inside ? i : (hoveredInset == i ? nil : hoveredInset)`.
- `DragGesture(minimumDistance: 2)`: on the first change, remember `startCenter = FrameGeometry.insetCenter(placement:sizeFraction:safeArea:output:)` (output px) and set `panel.draggingInset = i`; on every change, `center = (startCenter.x + Δx × scale, startCenter.y − Δy × scale)` → `FrameGeometry.droppedCenter(center, …, snapDistance: 8 × scale)` → `model.setLayerPlacement(.free(x: n.x, y: n.y), at: i)`; on end, take the last `droppedCenter` result: if `snappedX && snappedY`, `corner(atCenter:)` names the corner → `setLayerPlacement(.corner(c), at: i)`; then `draggingInset = nil`.
- While `draggingInset == i`: a `RoundedRectangle(cornerRadius: layer.cornerRadius / scale)` `strokeBorder(palette.accent, lineWidth: 1.5)` overlay on the handle, shown/hidden through `Theme.motion(reduce:)` so Reduce Motion gets a plain switch. Nothing is drawn otherwise.
- `.accessibilityHidden(true)` on the whole stack; the cards are the accessible path.

Layering in `PreviewPanel.body`: layer view → safe-area guide → **pan surface** → **`PreviewInsets`** → chrome. A drag that begins inside a handle is the handle's; anywhere else on the video it is the pan surface's, which is "pan only when the pointer is not over an inset" for free. The pan surface keeps its existing `canPan` condition; `PreviewInsets` is present under the same visibility condition minus the travel test (`!collapsed && !isPaused && !isBeRightBack`). The bottom bar's gradient background gets `.allowsHitTesting(false)` so it stops swallowing drags that start under it; its controls and the camera name keep theirs. (Delivered form: the top row's `Spacer` needed nothing — a `Spacer` is already transparent to hit-testing — and the chrome `VStack` has no `contentShape`, so the middle of the panel passes drags through to the handles and the pan surface.)

**Cursor authority**: `PreviewPanel` holds `@State hoveredInset: Int?`, `@State draggingInset: Int?`, `@State panHovering: Bool`, `@State panDragging: Bool` (the last replaces `panAtDragStart != nil` as the cursor input; `panAtDragStart` stays for the pan maths) and derives one cursor — closed hand while dragging either, open hand while hovering an inset or the pannable surface, arrow otherwise — applied in a single `.onChange(of: cursor(canPan:))` with `NSCursor.set()` (delivered as a private `Cursor` enum with an `nsCursor` accessor, so the `onChange` value is `Equatable`). The pan surface and the handles only write those states; neither calls `NSCursor` itself. That is what stops the two surfaces from fighting when the pointer crosses from one to the other. `PreviewInsets` keeps one `dragStart`/`lastDrop` pair for the whole stack rather than one per handle: only one drag runs at a time, and the pair is cleared on every `onEnded`.

Chip: while any `layers` entry is disabled, the top row shows `PillBadge("Overlay \(i+1) off", tone: .neutral, dot: true)` after the LIVE badge with help "Its camera is the main camera. Choose Overlay on that camera's row to turn it back on." while `mainCameraID == layer.cameraUniqueID`, and "Turned off. Choose Overlay on its camera's row to turn it back on." otherwise — a layer stays disabled after the main camera moves on, and a 2.2 overlay that was switched off migrates disabled, so the chip (and `layerDescription`'s "off (main camera)" / "off") name the cause that holds. The preview-side half of "the state says so"; the row is the other half.

Stale cursor inputs: SwiftUI delivers neither `onHover(false)` nor a `DragGesture`'s `onEnded` to a view that is removed, and the pan surface, `PreviewInsets` and each handle are all conditionally present (Pause or Be Right Back by hotkey, ⌥⌘P, Auto-Switch landing on an overlay's camera, the camera unplugging). Each therefore clears what it wrote in `.onDisappear`: the pan surface `panHovering`/`panDragging`/`panAtDragStart`, the stack `hoveredInset`/`draggingInset`, and a handle its own index plus the shared `dragStart`/`lastDrop` — otherwise the derived cursor stays a hand over a paused preview and a cut-short drag seeds the next.

### 22.10 Preview & Cameras — the shot page

`CamerasPane.swift` keeps its banners and empty states and loses the BRB editor. Card *Cameras* (subtitle "Pick the main camera, add up to three overlays, and open a row to frame it. Drag an overlay on the preview to place it."). Rows, in this order:

1. The main camera (`model.selectedCamera`).
2. For each layer index 0…2 in order: if its camera is connected and not main, its `CameraCard`; if not connected, a *not-connected row* ("Overlay N — camera not connected", `PillBadge` warning, **Remove** → `removeLayer(at:)`); if it is the main camera (a disabled layer), nothing here — row 1 already carries the note.
3. Every other connected camera in catalog order (role *Off*).

`CameraCard.swift` (new) — one row, `@ObservedObject model`, `@ObservedObject windowState`, `device`, `position` (catalog index + 1, for the `KbdChip` as today):

- **Header** (always): disclosure chevron (`chevron.right`, rotated 90° when open, hidden when the row cannot expand), type glyph, name, then badges — `main` (accent) for the main camera, a small square number badge `1`/`2`/`3` (accent when enabled, muted with "off" when disabled) for a camera with a layer, the existing "sliders" glyph when `presets[id] != nil` — `Spacer`, **role control** (three `ChoiceChip`s *Main* / *Overlay* / *Off*, each `.disabled(reason != nil)` and `.help(reason ?? "")`, `accessibilityLabel("Role")`), for overlay rows two `IconButton`s ↑ `chevron.up` "Send backward" / ↓ `chevron.down` "Bring forward" (`moveLayer(from: i, to: i∓1)`, disabled at the ends), the **In rotation** checkbox (kept, unchanged binding), the `KbdChip`. The header is a `Button` (`.buttonStyle(.plain)`, `.focusable()`) whose action toggles `windowState.expandedCameraID` between this camera's ID and nil; Return does the same. The role, reorder and rotation controls sit outside that button so a click on them does not toggle expansion. A row in role *Off* is not expandable (nothing to frame yet) and shows no chevron.
- **Disabled-layer note** under the header of the main camera's row when it has a disabled layer: "Overlay N is off while this is the main camera." and under an *Off* row whose camera has a disabled layer: "Overlay N is off — choose Overlay to turn it back on." Both carry a **Remove overlay N** button (`removeLayer(at:)`): the main row's *Off* chip is disabled, so without it a slot parked by the main-camera conflict could only be freed by making yet another camera main first. The note, the muted badge and the accessibility suffix are all derived from `layerIndex` + `layer.enabled`, not from `role(of:)`, which reports `.main` for the main camera even while it still owns a layer.
- **Expanded area** — `if windowState.expandedCameraID == device.uniqueID`, inside `.animation(Theme.motion(reduce:), value: expandedCameraID)` with `.transition(.opacity)`; one row open at a time because the state is a single ID; persisted as `ExpandedCameraID` (`WindowState`, `@Published var expandedCameraID: String?`; 2.4: `expandedSourceID`, holding a `SourceID` raw value under the unchanged key, §24.11).
  - *Main camera*: the 2.2 Effects *Framing — saved for {camera}* card's content, verbatim: Zoom, Pan H, Pan V (`isEnabled` from `model.panTravel`), footnote ("You can also drag the preview to pan." / "Zoom in to pan."), `RowDivider`, Rotation segmented, Sideways framing when sideways, Mirror toggle, and a trailing **Reset this camera** (`resetCameraPreset()`, disabled when `camera == initialPreset`). All bindings are `model.effectsBinding(\.camera.…)` as before.
  - *Overlay layer i*: **Position** — the 2×2 corner `ChoiceChip` grid (`setLayerPlacement(.corner(c), at: i)`, selected when `placement == .corner(c)`) plus a fifth chip *Custom* that is present and selected only while `placement` is `.free` (it is a state, not a button: `.disabled(true)` with `.help("Dragged on the preview")`); footnote "Drag the inset on the preview to place it anywhere. With this row focused, arrow keys nudge it by 1 % (Shift: 5 %). Positions are relative to the safe area when one is set in Effects." **Size** `ValueSlider` 15–40 % (`layerBinding(\.sizeFraction, at: i)`), **Rotation** segmented, **Mirror** toggle, `RowDivider`, **Corner radius** 0–24 px, **Border** toggle, **Width** 2–6, **Colour** `ColorPicker` (the 2.2 `borderColorBinding` logic on the layer), status pills (`layerNotDelivering(at: i)` → "Not delivering video"), and a trailing **Reset layer** (`resetLayer(at: i)`, disabled when `hasDefaultAppearance`).
- **Keyboard**: `.onMoveCommand` on the header button of an overlay row → `nudgeLayer(at: i, dx:dy:)` with ±0.01 (±0.05 when `NSEvent.modifierFlags.contains(.shift)`); `.up` is `dy = −step`. On other rows the command is ignored (no `onMoveCommand`, so nothing swallows it).
- Accessibility: header label "Camera 2, Desk View, overlay 1" / "…, main camera" / "…, overlay 1 off"; hint "Press to show its controls"; the badges are `accessibilityHidden` because the label says it.

`layerBinding` — next to `effectsBinding` in `MainWindowView.swift`:

```swift
func layerBinding<Value: Equatable>(_ keyPath: WritableKeyPath<OverlayLayer, Value>, at index: Int) -> Binding<Value>
// get: effects.layers.indices.contains(index) ? effects.layers[index][keyPath] : OverlayLayer(cameraUniqueID: "")[keyPath]
// set: guard indices.contains(index); updateEffects { $0.layers[index][keyPath: keyPath] = value }
```
(The getter's fallback exists only for the frame in which a row is removed while its slider is still mounted; the setter never writes it.)

**Effects pane**: `framingCard` and `camera` are deleted from `EffectsPane.swift`; `body` is `safeAreaCard, colourCard, blurCard, nameTagCard, BeRightBackEditor(model:)`. `safeAreaNote` wording keeps "overlay inset" → "overlay insets". Nothing else changes; *Reset effects* still resets the current camera's preset (the controls moved, the behaviour did not).

**Sidebar and sections**: `AppSection` loses `.overlay`; raw values become `cameras = 1, effects = 2, autoSwitch = 3, shortcuts = 4, extensionStatus = 5, preferences = 6`; `group`, `title`, `subtitle`, `symbol` drop the overlay case; `subtitle` for `.cameras` becomes "Build the shot: the main camera, up to three overlays, and what each one looks like." `MainWindowView.paneBody` drops the `.overlay` case; `MainMenu.viewMenu` and `SidebarView` need no change (they iterate `allCases`); `ShortcutsPane.appKeys` says "⌘1 – ⌘6"; `WindowState` reads `LastSection` through `AppSection(rawValue:) ?? .cameras` as it already does and gains `expandedCameraID` (persisted, key `ExpandedCameraID`, `nil` when unset).

### 22.11 Persistence

| Key | 2.3 |
| --- | --- |
| `GlobalEffectSettings` | JSON with `layers` (array of `OverlayLayer`, `placement` flat-encoded) instead of `overlay`; a 2.2 blob is read once through the migration in §22.2 and rewritten in the new shape on that launch |
| `CameraPresets` | unchanged; no longer consulted for insets |
| `LastSection` | renumbered (§22.10) |
| `ExpandedCameraID` | new, `String?` |
| every other key | unchanged, names untouched |

Sample 2.3 blob fragment:
```json
"layers": [
  {"cameraUniqueID": "0x1424…", "enabled": true, "placement": {"kind": "corner", "corner": "bottomTrailing"},
   "sizeFraction": 0.25, "rotation": 0, "isMirrored": false, "cornerRadius": 12,
   "border": {"enabled": true, "width": 3, "color": {"red": 1, "green": 1, "blue": 1, "alpha": 1}}},
  {"cameraUniqueID": "0x1425…", "enabled": true, "placement": {"kind": "free", "x": 0.62, "y": 0.31}, "sizeFraction": 0.3, …}
]
```

### 22.12 Versioning, README

- `MARKETING_VERSION = 2.3`, `CURRENT_PROJECT_VERSION = 4` in `F1000001000000000000001` and `F1000002000000000000001`. `F1000005…`/`F1000006…` stay `1.7` / `2`.
- README (UI step): the opening paragraph says "up to three cameras as picture-in-picture layers"; the shortcut table says `⌘1` … `⌘6`; *The window* lists six sections and describes **Preview & Cameras** as where the shot is built (roles, expanding rows, drag-to-place, arrow keys, z-order); the *Effects* section drops per-camera framing and gains Be Right Back; a new **Building the shot** section carries the per-camera framing text and the layer text (placement — corner or dragged anywhere inside the safe area, snapping to its edges; size; rotation and mirror per layer; border; three layers, later on top; what happens when you select an overlay's camera as main; Auto-Switch skips overlay cameras); the *Overlay camera* section is replaced by it; *Live preview* mentions dragging insets; *What is stored* says "overlay layers"; the pipeline diagram shows `overlay cameras (up to 3)`; *Versioning* adds "2.3 (layers) is another app-only release"; *Layout* says "six panes"; *Testing* step 7 becomes the layer plan from §22.13.

### 22.13 Verification additions

Gate: §19.1, unchanged, after each step; plus `plutil -lint` on the pbxproj after every edit and the ID-uniqueness grep from §19.4.

Pure-logic checks (§19.3 style — a scratch `main.swift` compiled with the real `EffectSettings.swift`, `FrameGeometry.swift` and `Shared/CamCycleConstants.swift`, deleted before the step ends):

- For every `Corner`, `f ∈ {0.15, 0.25, 0.40}`, `SafeArea ∈ {widescreen, standard, square}`: `insetRect(layer: corner)` equals the 2.2 formula (recompute it inline in the script); `insetCenter(.free(normalizedCenter(of: corner)))` reproduces the same rect; `corner(atCenter:)` round-trips.
- Free centres at (0, 0), (1, 1), (0.5, 0.5), (−3, 7): the rect lies inside `safeArea.insetBy(m)`; the clamp is idempotent; at `f = 0.40` in `.square` the y-range still has room (`T.maxY ≥ T.minY`).
- Snap: a centre 7 px from `T.minX` snaps, 9 px does not; a centre snapped on both axes yields a `Corner`.
- Codable: a literal 2.2 blob string (`"overlay": {"enabled": true, "cameraUniqueID": "X", "corner": "topLeading", "sizeFraction": 0.3, "cornerRadius": 4, "border": {"enabled": false}}`) decodes to one layer with those values, `rotation == .degrees0`, `isMirrored == false`; the same blob with `"cameraUniqueID"` absent decodes to `layers == []`; a blob with both `layers` and `overlay` uses `layers`; encoding never emits `"overlay"`; a layer with `"placement"` missing decodes to `.corner(.bottomTrailing)`; four layers decode to three; `clamped()` keeps ≤ 3 and pulls a free centre inside.
- `EffectSettings.clamped()` on a 2.2-migrated value is a fixed point (no drift on load → save → load).

Static checks (§19.4 additions): `grep -rn "OverlayLayout\|overlayCamera\b\|setOverlayCamera\|resetOverlayLayout\|useOverlay(_ device: AVCaptureDevice?)$" CamCycle` → empty after the UI step (only `LegacyOverlayLayout` remains, private, in `EffectSettings.swift`); `grep -rn "AppSection.overlay\|case overlay" CamCycle/Window` → empty; `OverlayPane.swift` absent from disk and from all four pbxproj places; `MARKETING_VERSION` → `2.3` ×2, `1.7` ×2; `git diff --stat -- CamCycleExtension Shared` → empty; the network grep still empty.

Manual acceptance (replaces README testing step 7): add a second camera as *Overlay* — it appears bottom-right; a third — bottom-left; drag one anywhere, watch it snap to the safe rectangle's edges and the picker say *Custom*; drop it in a corner and the picker names the corner; set the safe area to *Square* and confirm every inset stays inside the guide and Slack shows them whole; reorder with ↑/↓ and watch which one draws on top where they overlap; rotate and mirror a layer; press ⌃⌘n for an overlay's camera — the layer turns off, the row and the preview chip say why, Auto-Switch keeps skipping the other overlay; choose *Overlay* on it again once another camera is main; unplug an overlay camera — its row says not connected, Remove frees the slot; Pause turns every camera light off, Resume brings all insets back; the fourth *Overlay* option is greyed with its tooltip; arrow keys nudge a focused overlay row; Reduce Motion: the expansion and the drag outline switch without animating; VoiceOver over the role chips and the expanded controls.

### 22.14 Implementation plan — two steps, each ends with the §19.1 gate green

#### Step 1 — Pipeline (model, geometry, processor, engine, intents; the existing UI keeps compiling)

**Owns (new):** `CamCycle/AppModel+Layers.swift` — `A000003F000000000000001` / `B000003B000000000000001`, root `CamCycle` group, appended to `E0000001000000000000001`.

**Owns (modified):**
- `CamCycle/Pipeline/EffectSettings.swift` — §22.2 in full (`LayerPlacement`, `OverlayLayer`, `layers`, migration, `LegacyOverlayLayout`, `outputRect`, `clamped`).
- `CamCycle/Pipeline/FrameGeometry.swift` — §22.4 (`InsetSpace`, the six functions, `insetRect(layer:)`; remove `insetRect(layout:)`).
- `CamCycle/Pipeline/FrameProcessor.swift` — §22.5.
- `CamCycle/Pipeline/PipelineHealth.swift` — §22.7.
- `CamCycle/CaptureEngine.swift` — §22.6.
- `CamCycle/AppModel.swift` — `layers`, `overlayFeedDeviceIDs`, `ResolvedLayer`, `CameraRole`, `RoleChoice` (declared here next to the other model enums), `init` changes, `diagnosticSummary`; `overlayCamera`/`overlayFeedDeviceID` removed.
- `CamCycle/AppModel+Effects.swift` — `updateEffects`, `mainCameraChanged`, `resetEffects` doc comment; remove `setOverlayCamera`, `resetOverlayLayout`, `overlayCameraPreset`, `overlaySkipSet` (moves), `syncOverlayFeed`.
- `CamCycle/Window/MainWindowView.swift` — add `layerBinding(_:at:)` beside `effectsBinding`. No other change.
- **Compile fixes only** (mechanical, kept minimal because Step 2 replaces them): `CamCycle/Window/OverlayPane.swift` becomes a layer-0 editor — the camera menu calls `setRole(.overlay/.off, for:)`, the toggle binds `layerBinding(\.enabled, at: 0)`, sliders/chips bind through `layerBinding(…, at: 0)`, the corner grid writes `setLayerPlacement(.corner(c), at: 0)`, "not connected"/"not delivering" read `model.layers.first` and `layerNotDelivering(at: 0)`, *Reset* calls `resetLayer(at: 0)`; `CamCycle/Window/CamerasPane.swift` — `isOverlay` reads `model.role(of:)`; `CamCycle/Window/AutoSwitchPane.swift` — badge from `role(of:)`; `CamCycle/Window/StatusMenuBuilder.swift` — tooltip from `role(of:)`; `CamCycle/Window/PreviewPanel.swift` — nothing (it reads only `panTravel`).
- `CamCycle.xcodeproj/project.pbxproj` — the four entries for `AppModel+Layers.swift`; nothing else.

**Does not touch:** `CamCycle/Window/AppSection.swift`, `WindowState.swift`, `EffectsPane.swift`, `SidebarView.swift`, `MainMenu.swift`, versions, README, `docs/`. `CameraCatalog.swift`, `CameraFeed.swift`, `CardRenderer.swift`, `PreviewRelay.swift` need no change.

**Exit criteria:** gate green; the §22.13 pure-logic script passes and is deleted; `layers == []` renders the 2.2 default chain; a 2.2 blob (paste one into a throw-away `UserDefaults` suite in the script) loads as one layer; Pause releases every session (read `CaptureEngine.setPaused`); the interim Overlay pane drives layer 0 end to end.

**Delivered.** Everything above, with the gate green (zero errors, zero Swift warnings) and the §22.13 pure-logic script — 297 assertions compiled against the real `EffectSettings.swift`, `FrameGeometry.swift` and `CamCycleConstants.swift` — passing and deleted. The script covered: every corner × {0.15, 0.25, 0.40} × every safe area reproduces the 2.2 rect to the pixel, both as `.corner` and as the equivalent `.free`, with `corner(atCenter:)` round-tripping; free centres at (0, 0), (1, 1), (0.5, 0.5), (−3, 7) stay inside `S.insetBy(m)` and clamp idempotently; 7 px snaps and 9 px does not; a double snap names its corner and the middle names none; the literal 2.2 blob migrates to one layer with rotation 0°/unmirrored at decode (the overlay camera's preset rotation and mirror are applied by `AppModel.init`, §22.2 — added after review) and is a fixed point under `clamped()` and under encode → decode; encoding never emits `"overlay"` and flattens `placement`; `layers` beats `overlay`; a missing or unknown `kind` yields bottom-right; four layers become three; a malformed layer drops the layers and keeps the rest of the blob; changing the safe area to Square re-clamps a free centre into the square in the same write. Corrections made while implementing, all recorded in the sections above: the normalised clamp runs in normalised units against `ClosedRange` bounds (§22.4 — the first cut clamped through px and was one ulp off for two corners in `.square`); `corner(atCenter:)` carries a half-pixel tolerance (§22.4); `enforceRoles` has a static form for `init` (§22.8); `AppModel.safeAreaRect` and `Corner.title` were added (§22.8); `layerNotDelivering` also excludes Be Right Back (§22.7); `FrameProcessor.output` is now `EffectSettings.outputRect` rather than a second copy of the same rect; `PipelineHealth.noOverlayAges` names the all-nil array; `CaptureEngine.init` reads `overlayFrameQueue` into a local before the feed-building closure (capturing `self` there is an error). One file outside the step's list changed by one word: `ShortcutBindings.swift`'s ⌃⌘0 detail now reads "Skips overlay cameras". The interim `OverlayPane` drives layer 0: *None* calls `removeLayer(at: 0)` (what `setRole(.off)` does, without needing a connected device), the camera menu calls `setRole(.overlay, for:)` and disables entries through `roleUnavailableReason`, the toggle and sliders bind through `layerBinding(_:at: 0)`, the corner grid calls `setLayerPlacement(.corner(_), at: 0)`, and *Reset* calls `resetLayer(at: 0)`; the appearance card is shown only while layer 0 exists.

Seams handed to Step 2: `model.layers`, `role(of:)`, `roleChoice(of:)`, `roleUnavailableReason(_:for:)`, `setRole`, the seven layer setters, `moveLayer`, `resetLayer`, `removeLayer`, `nudgeLayer`, `layerCenter(at:)`, `layerNotDelivering(at:)`, `layerBinding(_:at:)`, `FrameGeometry.insetRect(layer:)`, `insetCenter`, `droppedCenter`, `corner(atCenter:)`, `normalizedCenter(of:)`, `pipelineStats.overlayFrameAges`.

#### Step 2 — UI (the shot page, the preview, the retired pane, sections, versions, docs)

**Owns (new):** `CamCycle/Window/CameraCard.swift` — `A0000040000000000000001` / `B000003C000000000000001`; `CamCycle/Window/PreviewInsets.swift` — `A0000041000000000000001` / `B000003D000000000000001`; both in the `Window` group and `E0000001000000000000001`.

**Owns (modified):**
- `CamCycle/Window/CamerasPane.swift` — §22.10 (row ordering, not-connected rows, BRB editor removed; `CameraRow` deleted in favour of `CameraCard`).
- `CamCycle/Window/EffectsPane.swift` — remove `framingCard`/`camera`; append `BeRightBackEditor`.
- `CamCycle/Window/PreviewPanel.swift` — §22.9 (insets mounted above the pan surface, cursor authority, hit-testing on chrome, "Overlay N off" chip).
- `CamCycle/Window/AppSection.swift`, `CamCycle/Window/WindowState.swift`, `CamCycle/Window/MainWindowView.swift` (drop the `.overlay` case), `CamCycle/Window/ShortcutsPane.swift` (⌘1 – ⌘6).
- `CamCycle.xcodeproj/project.pbxproj` — remove the four `OverlayPane.swift` entries; add the eight for the two new files; `MARKETING_VERSION = 2.3`, `CURRENT_PROJECT_VERSION = 4` in `F1000001…`/`F1000002…` only.
- `README.md` — §22.12.
- `docs/ARCHITECTURE.md` — the "Delivered" notes under §22.14 and any signature the implementation had to correct, recorded here the way §20 records the 2.0 corrections.

**Owns (deleted):** `CamCycle/Window/OverlayPane.swift`.

**Does not touch:** anything under `CamCycle/Pipeline/`, `CaptureEngine.swift`, `AppModel.swift`, `AppModel+Effects.swift`, `AppModel+Layers.swift` (if a seam is missing, the fix is recorded here and made in that file as a one-line, documented exception rather than worked around in a view), `StatusMenuBuilder.swift`, `MainMenu.swift`, `SidebarView.swift`, the extension, `Shared/`.

**Exit criteria:** gate green with zero warnings; six sidebar sections and ⌘1–⌘6; the Cameras card orders main → layers → unused, one row expanded at a time and remembered across launches; role chips enable/disable per §22.3 rule 5 with their tooltips; ↑/↓ reorder and the badge numbers follow; the preview drags insets, pans elsewhere, shows one cursor at a time and the accent outline while dragging; arrow keys nudge a focused overlay row; the static checks in §22.13 all pass; README accurate; `git diff --stat -- CamCycleExtension Shared` empty.

**Delivered.** Everything above, with the gate green (zero errors, zero Swift warnings, and the broader `warning:` grep empty), `plutil -lint` clean on the pbxproj, `OverlayPane.swift` gone from disk and from all four pbxproj places, `CameraCard.swift`/`PreviewInsets.swift` added under their allocated IDs, and `MARKETING_VERSION = 2.3` / `CURRENT_PROJECT_VERSION = 4` on the project configurations only (the extension's `1.7` / `2` untouched; `git diff --stat -- CamCycleExtension Shared` is empty). No file outside this step's list changed apart from two comments: `DesignComponents.swift`'s "seven panes" is now "six", and `BeRightBackEditor.swift`'s header says it closes the Effects pane. No model seam was missing, so nothing under `Pipeline/` or in `AppModel*.swift` was touched. Choices made while implementing, recorded here where they refine the text above:

- **Row header.** A row that cannot expand (role *Off*) renders its header as plain text rather than a disabled `Button`, so it neither dims nor promises controls; the header is a focusable `Button` only for the main camera and an *enabled* overlay. A camera holding a *disabled* layer therefore stays closed too — its controls come back with the layer — and carries the note from §22.10 instead. `onMoveCommand` is attached through a small `NudgeCommands` modifier that is a no-op without a handler, which is how "no `onMoveCommand` on other rows" is expressed in one view.
- **Badges.** The layer badge is a 16 pt square (`LayerBadge`): accent with a white digit while enabled, `control` background with a muted digit followed by a small "off" while disabled. Badges sit under the camera name (as 2.2's pills did) so the header fits at the 920 pt minimum window width with the three role chips, two reorder buttons, the rotation checkbox and the shortcut chip beside it.
- **Role chips.** Unavailable chips are `.disabled` with `.help(reason)` and drawn at 45 % opacity, since `ChoiceChip` has no disabled look of its own. The reorder `IconButton`s are dimmed the same way at the ends of the list.
- **Position picker.** The 2×2 corner grid with the *Custom* chip to its right; *Custom* is a selected, disabled `ChoiceChip` present only while the placement is `.free`, with its own VoiceOver label.
- **Rows.** `CamerasPane` builds a `[Row]` (`.camera(device, position:)` / `.missingLayer(ResolvedLayer)`) whose IDs are camera unique IDs, listing each camera once whatever its role, and animates the `VStack` on the row-ID array so a reorder moves the row. The card ends with one footnote carrying the z-order rule ("higher numbers on top"), the skip rule and the disable-on-select rule; the not-connected row's *Remove* has a tooltip saying that plugging the camera back in keeps its settings instead.
- **Expanded controls** sit under a small title/detail line with the Reset button trailing (*Framing — saved for this camera* / *Overlay N*), indented to the camera name, so the row reads as one card even when open.
- **Preview.** The layer view's accessibility hint now names both drags when both are possible ("Drag an overlay to move it; drag elsewhere to pan the zoomed picture"). The "Overlay N off" chips are a `ForEach` over the disabled `layers`, placed between the LIVE badge and the spacer.
- **`WindowState.expandedCameraID`** removes the `ExpandedCameraID` key when set to nil rather than writing a null.
- **README** rewritten per §22.12 (*Building the shot* replaces *Overlay camera*; testing step 7 is the layer plan; *What is stored* lists `ExpandedCameraID` and the 2.2 → layers rewrite).

The §22.13 static-check greps could not be executed by the implementer's tooling in this environment (the shell's file-search commands were refused by the session's permission classifier); the build is the authoritative check for every retired symbol — a surviving `OverlayPane`, `AppSection.overlay` or `case .overlay` reference cannot compile — and the pbxproj entry counts (each new file exactly once in `PBXFileReference`, `PBXBuildFile`, the `Window` group and `E0000001000000000000001`) were verified by the script that made the edit.

---

## 23. 2.4 — Performance: three overlays at frame rate

Branch `feat/screen-source`. Measured on the 2.3 build, Apple silicon: one camera 29–30 fps; the
main camera (MacBook Pro Camera) plus two overlay cameras (iPhone Continuity Camera, Logitech
C920) ~14 fps. Nothing about the output changes in 2.4; the extension stays at 1.7; every
security property of §0 holds (Pause still stops all four sessions; BRB touches none; no network
code; the tap stays opt-in; the sink is untouched). The app cannot be run here, so this section
is a diagnosis from the code, the changes it led to, what each one saves, and the instrumentation
that makes the next measurement precise.

### 23.1 What was checked and ruled out

Each suspect in the brief, against the code as it stood:

| Suspect | Finding |
| --- | --- |
| Overlay feeds capturing at `.hd1280x720` | **Confirmed — the one cost that scales with the number of overlays and is ours to change.** Every overlay session ran 1280×720 at the camera's default rate (§1 "Overlay session preset") for an inset that is at most 512×288 and by default 320×180: 4–9× the pixels the inset can show, per overlay, per frame, paid three times over — by the camera (the iPhone's encoder and radio; the C920's USB link, which at 720p means MJPEG and a JPEG decode per frame), by AVFoundation's conversion into the 420v the data output asks for, and by CoreImage sampling the source. At 720p a Continuity Camera format may also run 60 fps, doubling the decode for frames the latest-wins slot then discards. |
| Overlay delegates and the main delegate contending on one queue | Not the case: the main feed delivers on `dev.arlint.CamCycle.frames`, the three overlay feeds on `dev.arlint.CamCycle.frames.overlay`, and an overlay callback does one `LatestValue.store` (a few instructions under an unfair lock) and nothing else. Unchanged. |
| CIImage graph rebuilt per frame with uncached filters; masks/rings recomputed per frame | The graph is rebuilt per frame by design (CoreImage graphs are immutable); the filters are instances reused across frames; masks, rings and the tag are rasterised only when their key changes. **What was per frame:** each cached artwork was a `CIImage(cgImage:)`, which CoreImage pulls through the `CGImage`'s data provider and uploads when it renders — with three layers that is three masks, three rings and a tag on every frame (§23.2 b). |
| `alwaysDiscardsLateVideoFrames` unset; frames queuing behind a slow render | Set on every output (`CameraFeed.init`). The main delegate runs synchronously on the processing queue, so AVFoundation drops a frame that arrives during a render instead of queuing it, and overlay frames overwrite a slot. No queue can form. Unchanged. |
| Preview relay converting or copying on the processing queue | It wraps the very pooled buffer in a `CMSampleBuffer` (one small CF object) and enqueues it; inactive, it returns before that. Unchanged. |
| `CVPixelBufferPool` exhaustion | `droppedByPool` already counts it; it is now also in the debug line, so a slow consumer shows up as drops rather than as a mystery. No change to the pool. |
| GPU | Not the bottleneck by construction: an overlay's YCbCr conversion and downscale run at inset resolution (CoreImage applies the affine as a sampler transform), and the blends and source-overs are per-pixel kernels CoreImage concatenates into the one 720p pass it already did with one camera. |

The picture that emerges: the processing queue's own work grows only slightly with layers; what
grew fourfold was the pixel traffic the overlay cameras generated on the way in — in the cameras,
in the capture services and in AVFoundation's conversion inside this process — competing with
the pipeline for the same cores, plus a per-frame artwork re-upload the processor did not need
to do. 2.3 recorded only "render ms", so none of that was visible from inside the app.

### 23.2 Changes

**(a) Overlay cameras run the smallest 16:9 format that covers their inset** (`CaptureFormatChooser`, `CameraFeed.setMinimumDimensions`, `CaptureEngine.apply`; §11). The engine derives each enabled layer's required source size from the same `FrameGeometry.insetRect` the processor draws with (rounded up; swapped for a sideways layer) and hands it to that slot's feed on every `apply`; the feed picks the device format per §11 and reconfigures only when the chosen format or the frame-rate cap would change. Saves, per overlay, per frame: for the default 25 % inset (320×180) a C920 goes from 1280×720 MJPEG to 424×240 or 480×270 uncompressed — 7–9× fewer pixels *and* no JPEG decode; a Continuity Camera drops to its smallest 16:9 format at or above the inset (640×360 where offered; 720p stays where 720p is the smallest, and then only the 30 fps cap applies). What is preserved: the field of view (aspect ratio matched to the 720p reference), Center Stage / Portrait / Studio Light / Reactions (a candidate must support what the reference supports), and the inset's appearance (a source at least the inset's size is downsampled exactly as the 720p one was, never upsampled). Cost: a sub-second reconfiguration of that one camera when a size slider crosses a format boundary or a layer is rotated sideways; the slot keeps drawing its last frame for up to the 1 s staleness window, so the inset freezes briefly rather than disappearing.

**(b) Per-frame artwork is IOSurface-backed** (`CardRenderer.Canvas`; §8). The tag, masks and rings are drawn straight into IOSurface-backed pixel buffers and read through `CIImage(cvPixelBuffer:)`, which CoreImage uses as textures with no copy. Saves the per-render data-provider read and upload of up to seven small images (≈ 2 MB with three 512×288 layers) on the processing queue. Identical pixels and layouts; the BRB card, rendered once, is unchanged.

**(c) Overlay frame rate capped at the pipeline's 30** (`CameraFeed.applyFormat`). Only where the chosen format has a range containing 30 fps. A camera whose default was 60 now decodes half the frames; the output was 30 fps either way.

**(d) Timing breakdown** (`FrameTimings`, `PipelineStats`, the 1 Hz debug line; §10). Capture wait (camera timestamp → delegate), graph (CPU, inside the processor), draw (`CIContext.render`), render (graph + draw, the old figure — the blur step-down policy still reads it), emit (sink + preview), segmentation, per-slot overlay ages and pool drops. `renderMilliseconds` keeps its meaning, so the 26 ms blur threshold (§5.6) is untouched. The Diagnostics card is unchanged; *Copy diagnostic summary* carries the split.

Not changed, deliberately: the main feed's format (its resolution is the picture; `.high` on the built-in camera is 720p); the pool size; the queues; the processor's stage order and every filter parameter; `alwaysDiscardsLateVideoFrames`; the relay.

### 23.3 Reading the next measurement

With the window open (or blur on), the debug line and `pipelineStats` tell the four cases apart:

- **`capture wait` high, `render` low** — the frame is old before the delegate runs: AVFoundation, the capture services or the cameras are starved. If overlays are on, check the feeds' info lines say the small formats were chosen (`overlay N: … at 640×360 …`); a camera that logs 1280×720 has no smaller 16:9 format or lost the feature filter.
- **`graph` high** — CPU in CoreImage's graph build: more nodes than expected (a layer drawn every frame with a changing key rasterises artwork every frame; the `InsetKey` cache should hold still when nothing is dragged).
- **`draw` high** — GPU or its wait; blur quality and the fit-mode band blur are the only heavy stages.
- **`fps` low with all four low** — frames are not arriving: the main camera itself, or `pool drops` > 0 (the extension not draining).

Target: ≥ 25 fps with three overlays on Apple silicon. Everything above is byte-for-byte the same output as 2.3 for the same inputs; if the target is still missed with the small formats confirmed in the log, the remaining lever is the main feed's own format, which this release leaves alone.

### 23.4 Files

New: `CamCycle/Pipeline/CaptureFormat.swift` (`A0000042000000000000001` / `B000003E000000000000001`, `Pipeline` group, `E0000001000000000000001`). Modified: `CameraFeed.swift`, `CaptureEngine.swift`, `FrameProcessor.swift` (`RenderedFrame`, graph timing), `CardRenderer.swift` (`Canvas`), `PipelineHealth.swift`, `AppModel.swift` (`diagnosticSummary` line), `README.md`, this document (preamble, §1, §3, §5.2, §8, §10, §11, §22.6). Gate: §19.1, green with zero Swift warnings; `plutil -lint` clean; nothing under `CamCycleExtension/` or `Shared/` touched.

---

## 24. 2.4 — Sources and screen capture

Branch `feat/screen-source`, after the §23 frame-rate work on the same branch. The app moves 2.3 →
2.4; the extension stays at 1.7 and nothing under `CamCycleExtension/` or `Shared/` changes.
Output stays 1280×720 NV12 (420v, BT.709). This section is the build spec for two sequential
implementers (§24.14); the sections above that it supersedes have been amended in place to point
here, so where an older paragraph and this one disagree, this one wins. It is numbered 24 because
§23 already records the performance changes this branch shipped first.

The product idea: a display or a window is "one of the cams". It can be the main picture or any
overlay layer, it has a row on the shot page like a camera, it is framed by the same preset, it
can be dragged into place, and every rule that applied to a camera — one role per source, the
role rules, the disable-on-select conflict, Pause releasing everything, BRB touching nothing —
applies to it unchanged. What is new is a second kind of feed behind the same slot, a catalog
that lists three kinds of thing, a permission the app did not need before, and a picker.

### 24.0 What changes, in one table

| Component | 2.3 | 2.4 |
| --- | --- | --- |
| Identity | `AVCaptureDevice.uniqueID` strings everywhere | `SourceID` (§24.2): a camera's raw value is still the bare `uniqueID`, so every 2.3 key decodes; screens are `screen:display:<UUID>`, `screen:window:<UUID>`, `screen:app:<bundleID>`. |
| `CameraCatalog` | cameras | `SourceCatalog` (§24.3): cameras + one automatic source per connected display + the user's picked windows/apps, one ordered list, one selection, rotation membership for all of them. |
| Permission | Camera | + Screen Recording (§24.4): read with `CGPreflightScreenCaptureAccess`, asked with `CGRequestScreenCaptureAccess`, surfaced on Extension & Status. |
| Feeds | `CameraFeed` ×4 | `SourceSlot` ×4 (§24.6), each a `CameraFeed` plus a `ScreenSourceFeed` (§24.5) of which at most one runs. The camera path is byte-for-byte 2.3/§23. |
| Frames | `OverlayFrame(buffer, cameraUniqueID, hostTime)` | `SourceFrame(buffer, sourceID, hostTime, isHeld)`; a held (screen) frame is never stale (§24.7). |
| Clock | camera delegate; `FrameTicker` for BRB | + the ticker also clocks a screen main source, whose stream delivers only on change (§24.6). |
| `OverlayLayer` | `cameraUniqueID: String` | `sourceID: SourceID`, encoded under the unchanged JSON key `cameraUniqueID` (§24.2). |
| `AppModel` | `cameras`, `selectedCamera`, `mainCameraID`, roles by device | `sources`, `selectedSource`, `mainSourceID`, roles by `Source`; `AppModel+Screens.swift` for the picker, permission, cursor and removal intents (§24.8). |
| Picker | — | `ScreenSourcePicker` over `SCContentSharingPicker` (§24.9); naming the pick needs macOS 15.2 (delivered note, §24.14). |
| Preview & Cameras | camera rows | *Preview & Sources*: the same rows for every source, a display/window glyph, *Show cursor* in the expanded controls, a *Choose a window or app…* row at the end, unavailable rows with *Choose again…* / *Remove* (§24.10). |
| Extension & Status | Camera access card | + *Screen Recording* card with *Open Privacy Settings…* (§24.10). |
| Versions | app 2.3 (4) | app 2.4 (5); extension 1.7 (2) unchanged (§24.12). |

### 24.1 Decisions and their reasons

| Topic | Decision | Why |
| --- | --- | --- |
| Section number | §24, appended after the §23 performance section. | §23 is cross-referenced from §1, §3, §5, §8, §10, §11 and §22.6; renumbering it would break every one of those to save a number. |
| Camera IDs | `SourceID.camera(uniqueID).rawValue == uniqueID`, no prefix. The `cam:` spelling exists only in `description` for logs and diagnostics. | `SelectedCameraUniqueID`, `ExcludedFromRotation`, `CameraPresets`, `ExpandedCameraID` and every `layers[].cameraUniqueID` in every 2.3 blob are bare unique IDs. A camera ID never begins with `screen:`, so the two forms cannot collide and no migration is needed. |
| Window source ID | `screen:window:<UUID>` minted when the picker returns, not the `CGWindowID`. The record carries the last known `windowID` plus the owning bundle ID and title for re-matching. | The brief says so itself: window IDs are not stable across launches. A layer must keep pointing at "that Safari window" when the window comes back with a new ID, which only a token of ours can do. |
| Stream pixel format | **BGRA** (`kCVPixelFormatType_32BGRA`, sRGB), not 420v. | ScreenCaptureKit's native surface is BGRA; asking it for 420v makes it subsample chroma once on the GPU, the processor converts back to RGB to composite, and the output subsamples again — two chroma passes over text and UI edges. With BGRA the only subsampling is the output's. `CIImage(cvPixelBuffer:)` reads either, so the processor does not care, and the switch to 420v is one line (`pixelFormat` plus `colorMatrix`) if a future measurement wants it. |
| Framing a screen | Exactly a camera's: fill at zoom 1 under the source's `CameraPreset`, pan where the aspect leaves travel, safe-area fit mode for a letterbox. No new geometry. | A 16:10 display in a 16:9 frame loses 5 % top and bottom under fill, and the existing pan slider (vertical travel appears by itself) or fit mode addresses it. Generalising `sidewaysFraming` to non-sideways sources would change what a stored `.fit` on a 4:3 camera at 0° does today, and 2.4 changes no existing behaviour. Noted in §24.15 as the obvious follow-up. |
| Static screens | A screen frame is **held**: it stays valid until replaced or the stream stops, and a screen main source is clocked by the `FrameTicker` at 30 fps. | `SCStream` delivers a frame only when the content changed. Under 2.3's rules a slide that has not moved for a second would vanish from its inset, and a screen main source would starve the sink until the extension showed its placeholder. The ticker is the same mechanism BRB already uses; re-rendering the same buffer costs one 720p pass, which the pipeline does per frame anyway. |
| Overlay stream size | A three-step ladder of widths — 320, 480, 640 — the first at or above what the inset needs, height by the source's aspect, never above the source's own pixel size. Main: the source fitted inside 1280×720. Reconfigured with `updateConfiguration`, never re-created. | The brief asks for the inset's rendered size, rounded up, ≤ 640 wide, re-created on size class change; a ladder *is* the size class, and it bounds reconfigurations to the two crossings a size drag can make. `updateConfiguration` keeps the stream and the permission indicator where they are. |
| Rotation membership for screens | **Opt-in.** `ExcludedFromRotation` keeps its meaning for cameras; screens are listed in a new inclusion key `ScreenSourcesInRotation`. ⌃⌘0 walks the same set. | The catalog's exclusion default puts a newly plugged camera into the rotation on its own, which is right for a camera and a leak for a desktop: a timer must never put a screen on the air that the user did not tick. |
| Disconnect fallback | Never lands on a screen source. | Same reason: losing the main camera must not share the desktop by default. A screen source can be main only by an explicit choice. |
| Restoring a screen main source at launch | Restored like a camera. | The user left it that way and the selection key already says so; the permission indicator makes it visible the moment the window opens. |
| Picker availability | Window and app sources need macOS 15.2 (`#available`); below it the picker row says so and displays still work. | `SCContentFilter.includedWindows` / `includedApplications`, which name what the user picked, are annotated `API_AVAILABLE(macos(15.2))` in the macOS 26.5 SDK (this spec first said 14.4; the header won). Below that the only way to learn which window a filter is would be matching its `contentRect` against the window list, which is a guess. |
| App sources | Captured with `SCContentFilter(display:including:exceptingWindows:)` on the display holding the app's frontmost window (main display otherwise). | Application capture in ScreenCaptureKit is per display; the frontmost window is where the app is. |
| Cursor | `showsCursor` per source, default on, in the expanded controls. | The brief. A display record is persisted only while it differs from the default, so an untouched display writes nothing. |
| `CameraFeed` | Untouched. | The camera path is the one that was measured in §23; it stays as it was. The slot wraps it. |
| Late main frames | The engine draws a main frame only when it names the current main source. | A camera frame can still be queued behind a switch to a screen (or another camera); 2.3 tolerated that for camera→camera because the next frame corrected it, but a held screen main has no "next frame" to correct with. The check is the same `sourceID` comparison the overlay path already makes. |
| Files | `CameraCatalog.swift` → `SourceCatalog.swift` (Pipeline step), `CameraCard.swift` → `SourceCard.swift` and `CamerasPane.swift` → `SourcesPane.swift` (UI step), each an in-place edit of its existing `PBXFileReference` (`path` and the three comments), no new IDs. | A type and its file disagreeing outlives every reader's patience; the pbxproj cost is three lines per file. |

### 24.2 Identity and the screen source record (`ScreenSource.swift`, Pipeline group)

```swift
/// What a role, a layer, a preset, a rotation entry or a shortcut names. The raw value is the
/// persisted spelling; for a camera it is the bare `AVCaptureDevice.uniqueID`, so every 2.3
/// value decodes as a camera without a migration.
struct SourceID: Hashable, Codable, Sendable, RawRepresentable, CustomStringConvertible {
    enum Kind: Hashable, Sendable {
        case camera(uniqueID: String)
        case display(uuid: String)          // CGDisplayCreateUUIDFromDisplayID, uppercase string
        case window(token: String)          // a UUID minted by the picker flow
        case application(bundleIdentifier: String)
    }
    let rawValue: String
    var kind: Kind                          // parsed from rawValue; "screen:" prefix → screen kinds, else camera
    init(rawValue: String)                  // never fails: an unknown "screen:…" spelling is `.window(token: rest)`,
                                            // so a value from a newer version degrades to "unavailable", never to a crash
    static func camera(_ uniqueID: String) -> SourceID          // rawValue = uniqueID
    static func display(uuid: String) -> SourceID               // "screen:display:<uuid>"
    static func window(token: String) -> SourceID               // "screen:window:<token>"
    static func application(bundleIdentifier: String) -> SourceID   // "screen:app:<bundleID>"
    var isScreen: Bool
    var description: String                 // "cam:<uniqueID>" / the raw value — logs and diagnostics only
    // Codable: a single string value (encode rawValue; decode via init(rawValue:))
}

/// A display, window or application the user can share. Displays are automatic — the catalog
/// makes one per connected screen — windows and applications come from the picker and persist.
struct ScreenSource: Equatable, Codable, Sendable, Identifiable {
    enum Target: Equatable, Sendable {
        case display(uuid: String)
        /// `windowID` is the last one seen; nil after a launch until re-matched (§24.3).
        case window(bundleIdentifier: String, title: String, windowID: CGWindowID?)
        case application(bundleIdentifier: String)
    }
    let id: SourceID
    var target: Target
    /// "Display 1", "Display 2 (Studio Display)", "Apple — Safari", "Keynote". Displays are
    /// renamed on every refresh; picked sources keep the name the picker saw.
    var name: String
    var showsCursor = true

    init(display uuid: String, name: String)
    init(window: SCWindow)                       // token = UUID().uuidString; name = "\(title) — \(app)"; needs ScreenCaptureKit, see below
    init(application: SCRunningApplication)

    var isDisplay: Bool
    var kindTitle: String                        // "Display" / "Window" / "App", for accessibility labels

    // Flat encoding — one shape per kind, decoded field by field with defaults like every 2.x struct:
    //   {"id":"screen:display:37D8…","kind":"display","uuid":"37D8…","name":"Display 2 (Studio Display)","showsCursor":false}
    //   {"id":"screen:window:6F1C…","kind":"window","bundleIdentifier":"com.apple.Safari","title":"Apple","windowID":1234,"name":"Apple — Safari","showsCursor":true}
    //   {"id":"screen:app:com.apple.iWork.Keynote","kind":"application","bundleIdentifier":"com.apple.iWork.Keynote","name":"Keynote","showsCursor":true}
    private enum CodingKeys: String, CodingKey { case id, kind, uuid, bundleIdentifier, title, windowID, name, showsCursor }
    // init(from:): `id` and `kind` are decoded with `decode` (a record without them is malformed and the
    // store drops that record, not the array); an unknown kind throws for the same reason; the rest is
    // decodeIfPresent ?? default. `windowID` is decoded but treated as a hint only.
}
```

`ScreenSource.swift` imports `ScreenCaptureKit` for the two convenience initialisers only; the
value types themselves are Foundation + CoreGraphics so the §19.3-style scripts can compile them
with `EffectSettings.swift`.

```swift
/// One thing in the sources list: a connected camera, a connected display, or a picked window
/// or application (available or not).
struct Source: Identifiable, Equatable {
    enum Kind: Equatable {
        case camera(AVCaptureDevice)
        case screen(ScreenSource)
    }
    let kind: Kind
    let id: SourceID
    let displayName: String              // camera: `device.displayName` (the de-duplicated name, as today); screen: `screen.name`
    /// False only for a picked window/app whose target cannot be found right now. Cameras and
    /// displays are listed only while connected, so for them this is always true.
    let isAvailable: Bool

    init(_ device: AVCaptureDevice)      // isAvailable = true
    init(_ screen: ScreenSource, isAvailable: Bool)

    var device: AVCaptureDevice?         // nil for a screen
    var screen: ScreenSource?            // nil for a camera
    var isScreen: Bool
    var symbolName: String               // camera: the 2.3 type glyph; display "display"; window "macwindow"; app "macwindow.on.rectangle"
    var kindDescription: String          // "Camera 2" / "Display" / "Window" / "App" — the first word of the row's accessibility label
    // == compares `id` and `isAvailable`; the device is identified by its uniqueID, which is the id.
}
```

`OverlayLayer` (§22.2) changes one stored property and nothing about its bytes:

```swift
struct OverlayLayer {
    var sourceID: SourceID               // 2.3: `cameraUniqueID: String`
    init(sourceID: SourceID, placement: LayerPlacement = .corner(.bottomTrailing))
    private enum CodingKeys: String, CodingKey {
        case sourceID = "cameraUniqueID"  // the JSON key does not change; a 2.3 blob decodes as camera IDs
        case enabled, placement, sizeFraction, rotation, isMirrored, cornerRadius, border
    }
}
```
`sourceID` is decoded with `decode(String.self)` then `SourceID(rawValue:)`, keeping the 2.3 rule
that a layer without its identity is malformed. `LegacyOverlayLayout` and the 2.2 migration are
untouched (`SourceID.camera(legacy.cameraUniqueID)`). `CameraPreset` is unchanged: a screen source
is framed by one too, stored under its raw ID in `CameraPresets` — zoom and pan on a shared display
are exactly the "zoom into the part of the screen that matters" the user expects, and the mirror
toggle is harmless.

`ScreenSourceStore` (same file, main thread, `UserDefaults` like `EffectSettingsStore` but
immediate — these are single deliberate acts):

```swift
final class ScreenSourceStore {
    init(defaults: UserDefaults = .standard)
    func load() -> [ScreenSource]                     // key "ScreenSources"; one malformed record is dropped, the rest kept
    func save(_ sources: [ScreenSource])              // display records are written only while showsCursor == false
    var screensInRotation: Set<String>                // key "ScreenSourcesInRotation", [String] of raw IDs
    func saveScreensInRotation(_: Set<String>)
    var screenRecordingRequested: Bool                // key "ScreenRecordingRequested"
    func markScreenRecordingRequested()
}
```

### 24.3 `SourceCatalog` (`SourceCatalog.swift`, renamed from `CameraCatalog.swift`)

```swift
final class SourceCatalog: ObservableObject {
    @Published private(set) var sources: [Source]                    // 2.3: `cameras: [AVCaptureDevice]`
    @Published private(set) var selected: Source?                    // 2.3: `AVCaptureDevice?`
    @Published private(set) var excludedFromRotation: Set<String>    // cameras; key "ExcludedFromRotation", unchanged
    @Published private(set) var screensInRotation: Set<String>       // screens; key "ScreenSourcesInRotation" (§24.2)
    @Published private(set) var screenRecordingAccess: ScreenRecordingAccess   // §24.4
    private(set) static var displayNames: [String: String]           // camera de-duplication, unchanged

    var onSelectionChange: ((Source?) -> Void)?
    var fallbackSkipping: (() -> Set<SourceID>)?

    func refresh()                                                   // cameras + displays + picked availability; synchronous
    func refreshShareableContent()                                   // async re-match of picked sources; no-op unless access is granted
    var cameras: [AVCaptureDevice]                                   // sources.compactMap(\.device); the camera subset
    func source(withID id: SourceID) -> Source?

    func select(_ source: Source?)                                   // ⌃⌘n goes through AppModel.selectSource(at:), which refuses an unavailable source
    func selectNext(skipping: Set<SourceID>)
    func selectNextInRotation(skipping: Set<SourceID>)
    var rotationSources: [Source]                                    // cameras not excluded + screens included; all cameras if that is empty
    func isInRotation(_ source: Source) -> Bool
    func setRotation(_ included: Bool, for source: Source)

    // Picked sources (window / application) and per-source options
    func add(_ screen: ScreenSource)                                 // appends, persists, refreshes availability
    func replaceTarget(of id: SourceID, with screen: ScreenSource)   // "Choose again…": same id, new target/name/windowID
    func remove(screenID id: SourceID)                               // picked only; a display cannot be removed
    func setShowsCursor(_ shows: Bool, for id: SourceID)
    func screenSource(withID id: SourceID) -> ScreenSource?          // displays included, connected or not (for row copy)

    // What a feed needs (main thread; nil when the source is unavailable right now)
    func screenTarget(for id: SourceID) -> ScreenTarget?             // §24.5
    func requestScreenRecordingAccess()                              // §24.4
}
```

**Merge and order.** `sources` is rebuilt by `refresh()` as three runs in a fixed order:

1. **Cameras** — the 2.3 discovery list (`AVCaptureDevice.DiscoverySession`, the CamCycle device filtered out, names de-duplicated), in discovery order. Unchanged.
2. **Displays** — one per `NSScreen.screens` entry, main display first as AppKit lists it. ID from `CGDisplayCreateUUIDFromDisplayID(displayID)` where `displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! CGDirectDisplayID` (`CFUUIDCreateString`, uppercase). Name: `"Display \(n)"` for the built-in panel (`CGDisplayIsBuiltin(displayID) != 0`), `"Display \(n) (\(screen.localizedName))"` otherwise, `n` being the 1-based position in `NSScreen.screens` — so a MacBook with a Studio Display lists *Display 1* and *Display 2 (Studio Display)*. A display record in the store (one with `showsCursor == false`) supplies `showsCursor`; otherwise a fresh record with the default. Displays need no permission to be listed: `NSScreen` is not gated.
3. **Picked sources** — every window/application record from `ScreenSourceStore`, in stored order, `isAvailable` from the last `refreshShareableContent()` (false until the first one completes).

`refresh()` is triggered as today by `AVCaptureDevice.wasConnected/wasDisconnected`, and additionally by `NSApplication.didChangeScreenParametersNotification` (displays come and go) — both on `.main`. It compares the new ID list with the old and publishes only on change (the 2.3 guard, on `sources.map(\.id)` plus availability). The 2.3 fallback rule runs after every refresh: `if selected == nil || !sources.contains(where: { $0.id == selected?.id && $0.isAvailable })` → `select(fallbackSource)`, where `fallbackSource` is the first **camera** not in `fallbackSkipping()`, else the first camera, else nil — never a screen (§24.1). A selected picked window that has just become unavailable therefore hands the main role to a camera, exactly as an unplugged camera does; its layer, if it was one, is kept unavailable.

**Shareable content.** `refreshShareableContent()` runs `Task { @MainActor in … }` around `try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)`; the result is kept as `private var shareable: SCShareableContent?` and each picked record is re-matched:

- window: the first `SCWindow` with `owningApplication?.bundleIdentifier == bundleIdentifier && windowID == lastWindowID`; failing that, the first with that bundle ID, `title == title`, `isOnScreen`, `windowLayer == 0`; failing that, if exactly one on-screen layer-0 window of that app exists, that one (a browser whose tab title changed is still the window the user meant); otherwise unavailable. A match writes the new `windowID` back into the record and the store.
- application: `applications.first { $0.bundleIdentifier == bundleIdentifier }`; unavailable when the app is not running.
- display: not matched here — `SCDisplay`s are looked up by `displayID` when a filter is built.

Every error is logged once at info level and leaves availability as it was; `SCStreamError.Code.userDeclined` additionally sets `screenRecordingAccess = .denied`. The call is made only when `screenRecordingAccess == .granted` (it would otherwise raise the system prompt from a background refresh), and it is triggered by: `refresh()` (so a display change or a camera plug re-checks windows too), `NSWorkspace.didLaunchApplicationNotification` / `didTerminateApplicationNotification` / `didActivateApplicationNotification`, `AppModel.refreshEnvironment()` (app activation — the user has just been in another app, possibly opening the window they want), the moment access becomes granted, and after the picker returns. ScreenCaptureKit has no "content changed" notification; these are the moments content changes. Consecutive calls within one second are coalesced.

**Selection persistence.** `SelectedCameraUniqueID` (name unchanged) stores `selected?.id.rawValue`. `init` reads it *before* the first `refresh()` — that refresh's fallback selects a camera and writes it under the same key, which is how 2.3 (and the first cut of 2.4) restored the first camera instead of the user's choice — and `restoreSelection(_ savedID:)` then selects the listed source it names when that source is available, or is a picked source still *pending*: Screen Recording is granted, so a fetch is coming, and the first fetch has not answered yet, so its availability is unknown rather than known to be gone. The fallback rule in `rebuildSources` honours the same pending state and runs on every rebuild, whether or not the list changed; the grace ends when the first fetch answers with content or with an error (`resolveSelectionAwaitingContent`), which either confirms a restored window main or hands main to a camera — never a blank window held for good. **Rotation.** `isInRotation`: camera → `!excludedFromRotation.contains(rawValue)`; screen → `screensInRotation.contains(rawValue)`. `setRotation` writes whichever set applies and persists it; `rotationSources` filters `sources` to the ticked sources that can be captured right now (`canCapture`: a camera always, a screen only with Screen Recording granted — a timer landing on a screen without it would release the main slot and blank the output for a whole interval) and falls back to *all cameras* (not all sources) when that is empty, so the all-excluded fallback of 2.x cannot put a screen in the rotation either. `selectNext`/`selectNextInRotation`/`advance(through:skipping:)` are the 2.3 code over `[Source]` with `Set<SourceID>` — `selectNext` walks `sources.filter { canCapture($0) && (!$0.isScreen || isInRotation($0)) }` so ⌃⌘0 cycles onto a screen only when the user has admitted it to the rotation (§24.1) and it can be captured; unavailable sources are skipped by both.

`AVCaptureDevice.displayName` stays as it is.

### 24.4 Screen Recording permission (`ScreenRecordingAccess`, in `ScreenSourceFeed.swift`)

```swift
enum ScreenRecordingAccess: Equatable {
    case granted, denied, notDetermined
    /// `CGPreflightScreenCaptureAccess()`; false is `.denied` once a request has been made in this or an earlier
    /// launch (`ScreenSourceStore.screenRecordingRequested`), `.notDetermined` before.
    static func current(requested: Bool) -> ScreenRecordingAccess
    /// `CGRequestScreenCaptureAccess()`: shows the system prompt the first time, returns the current state; the
    /// prompt's answer arrives later through `current(requested:)` on the next refresh.
    static func request() -> ScreenRecordingAccess
    var title: String            // "Allowed" / "Denied" / "Not yet requested"
}
```

CoreGraphics has no "not determined" answer, which is why the store remembers that a request was made. The catalog holds the published value and re-reads it in `refresh()` and in `AppModel.refreshEnvironment()` (already run on `didBecomeActive`, which is when the user returns from System Settings). When it flips to `.granted`, the catalog runs `refreshShareableContent()` and the model runs `syncSourceFeeds()` so a role that was waiting starts.

**Prompting.** The intents that prompt are giving a screen source a role and ticking one into the rotation: `AppModel.setRole(.main/.overlay, for: screenSource)`, `selectSource` on a screen and `setRotation(true, for: screenSource)` call `ensureScreenRecordingAccess()` first, which returns immediately when granted and otherwise calls `request()` and marks the store. The role or the tick is kept regardless: the layer or selection is persisted, its feed is started when access arrives, and until then the row says why (§24.10); a ticked screen stays out of the rotation and the cycle until access is granted (§24.3). `CGRequestScreenCaptureAccess()` returns before the prompt is answered — a first request comes back false with the dialog still on screen — so `SourceCatalog.requestScreenRecordingAccess()` keeps publishing `.notDetermined` in that case rather than flipping to `.denied`: the row says *Waiting for Screen Recording* and the status card keeps its neutral pill, and the answer is read by `refreshScreenRecordingAccess()` on the next `didBecomeActive`, when `current(requested: true)` yields `.denied` or `.granted`. Nothing spins: a feed asked to start without access fails once with `SCStreamError.userDeclined`, reports `.stopped(.needsPermission)` and waits for the next `syncSourceFeeds()`. Displays are listed and selectable before permission exists; the first `SCShareableContent` call would also raise the prompt, which is why the catalog never makes it unprompted.

**The relaunch quirk.** macOS applies a newly granted Screen Recording permission to a running process inconsistently (System Settings offers *Quit & Reopen* for a reason): `CGPreflightScreenCaptureAccess()` may already say true while `startCapture` still fails with `userDeclined`. The feed reports that combination as `.stopped(.needsRelaunch)` and the row says "Relaunch CamCycle to finish turning on Screen Recording." Recorded here so nobody debugs it twice.

`SystemSettingsPane.openScreenRecordingPrivacy()` opens
`x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture`.

### 24.5 `ScreenSourceFeed` (`ScreenSourceFeed.swift`, Pipeline group)

```swift
/// What a feed needs to capture one screen source: the filter, the source's own pixel size (for the
/// stream size) and the flags that shape the configuration. Built by the catalog on the main thread.
struct ScreenTarget {
    let sourceID: SourceID
    let filter: SCContentFilter
    let pixelSize: CGSize            // display: SCDisplay.width/height × NSScreen.backingScaleFactor; window: SCWindow.frame.size × scale of its screen; app: its display's
    let isWindow: Bool               // scalesToFit + opaque background apply to window filters
    let showsCursor: Bool
    /// What must differ for the engine to restart the stream rather than reconfigure it: the raw ID plus
    /// the window ID / display ID / bundle ID the filter was built from.
    let identity: String
}

/// The stream's output size for a role. Pure; the model calls it too (for `selectedSourceExtent`).
enum ScreenStreamPlanner {
    static let mainBox = CMVideoDimensions(width: 1280, height: 720)
    static let overlayWidths: [Int32] = [320, 480, 640]
    /// Main: the source fitted inside `mainBox`, never upscaled. Overlay: the first ladder width at or above what
    /// covers `minimum` in both dimensions (scale = max(minW/srcW, minH/srcH)), else 640, height by aspect, both
    /// capped at the source's own size. Even numbers.
    static func size(for role: FeedRole, minimum: CMVideoDimensions?, sourcePixelSize: CGSize) -> CMVideoDimensions
}
enum FeedRole: Equatable { case main, overlay }

final class ScreenSourceFeed: NSObject, SCStreamOutput, SCStreamDelegate {
    enum StopReason: Equatable { case released, paused, needsPermission, needsRelaunch, contentGone, failed(String), userStopped }
    enum State: Equatable { case idle, starting, running, stopped(StopReason) }

    init(name: String, queueLabel: String, role: FeedRole)
    var onFrame: ((SourceFrame) -> Void)?              // on the feed's queue; the frame is `isHeld == true`
    var onStateChange: ((State) -> Void)?              // main thread
    private(set) var state: State                      // main thread

    func use(_ target: ScreenTarget?)                  // any thread → main; nil stops, releases the stream and reports .stopped(.released)
    func setMinimumDimensions(_ dimensions: CMVideoDimensions)   // overlay only; re-plans the size; ignored when unchanged
    func setShowsCursor(_ shows: Bool)
    func setPaused(_ paused: Bool)                     // stopCapture / startCapture; the stream object is kept
    func stop()
}
```

**Lifecycle.** All stream calls are made on the main thread inside `Task { @MainActor in … }` (ScreenCaptureKit's start/stop/update calls are async; serialising them on main keeps the state machine readable and matches where the model already is). `use(target)`: if a stream exists for a different `identity`, stop and drop it; build `SCStreamConfiguration` per below; `stream = SCStream(filter:configuration:delegate: self)`; `try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)`; `state = .starting`; `try await stream.startCapture()` → `.running`. Errors map to `StopReason`: `SCStreamError.Code.userDeclined` → `.needsPermission` when `CGPreflightScreenCaptureAccess()` is false, `.needsRelaunch` when it is true; `.noWindowList`, `.noDisplayList`, `.noCaptureSource`, `.failedNoMatchingApplicationContext` → `.contentGone`; `.userStopped` → `.userStopped` (the macOS 14 menu-bar *Stop sharing*); anything else → `.failed(localizedDescription)`. `use(nil)`, `stop()` and Pause call `stopCapture()` (errors from stopping an already-stopped stream are ignored). The feed never retries by itself: a stopped feed stays stopped until the model calls `use` again, which it does from `syncSourceFeeds()` on every refresh trigger in §24.3 — that is the "retry when shareable content changes" of the brief, and it is bounded by those triggers.

**Configuration** (`makeConfiguration(target:size:)`):

| Property | Value | Why |
| --- | --- | --- |
| `width`, `height` | `ScreenStreamPlanner.size(...)` | §24.1 |
| `pixelFormat` | `kCVPixelFormatType_32BGRA` | §24.1 |
| `colorSpaceName` | `CGColorSpace.sRGB` | what the screen is; the processor's render into the 709-tagged output does the conversion |
| `minimumFrameInterval` | `CMTime(value: 1, timescale: 30)` | the pipeline's rate; SCStream delivers only on change below that |
| `queueDepth` | 5 | SCK's floor is 3; the slot holds one frame and the processor may be reading another while the slot is replaced, so two are ours |
| `showsCursor` | `target.showsCursor` | per source |
| `scalesToFit` | `target.isWindow` | a window is scaled into the frame preserving aspect; a display already has the frame's aspect by construction |
| `shouldBeOpaque`, `backgroundColor` | `true`, `.black` | a window's transparent regions and any letterbox arrive as black rather than as alpha the 420v output would drop unpredictably |
| `capturesAudio` | `false` (default) | no audio anywhere in CamCycle |

**Frames.** `stream(_:didOutputSampleBuffer:of:)` on the feed's own serial queue (`dev.arlint.CamCycle.screen.main`, `…screen.overlay.0…2`, `.userInitiated`): read `SCStreamFrameInfo.status` from the first attachment dictionary; only `.complete` frames carry new pixels — `.idle`, `.blank`, `.suspended`, `.started`, `.stopped` return at once (`.blank` is a window that is fully occluded or minimised; the slot keeps the last real frame, which is the honest picture). Then `CMSampleBufferGetImageBuffer` → `onFrame(SourceFrame(buffer:, sourceID:, hostTime: CMClockGetTime(CMClockGetHostTimeClock()), isHeld: true))`. The delegate does nothing else; the slot is a lock, so there is no second hop. **Window resizes:** the same callback reads `SCStreamFrameInfo.contentRect` and `.scaleFactor`; when the content's aspect differs from the current configuration's by more than 2 %, and at most once every 0.5 s, it dispatches to main a re-plan with the new pixel size and `try await stream.updateConfiguration(newConfiguration)`. `setMinimumDimensions` and `setShowsCursor` take the same `updateConfiguration` path; neither restarts the stream.

**Stops.** `stream(_:didStopWithError:)` (any thread) → main → `state = .stopped(reason)` with the mapping above and one log line at error level naming the source. The stream object is dropped. Nothing is scheduled.

### 24.6 `CaptureEngine` — source-agnostic slots

```swift
/// A frame from any source. `isHeld` is the one difference between kinds the pipeline cares about:
/// a camera frame goes stale after a second; a screen frame is the screen until the next one.
struct SourceFrame {                 // replaces OverlayFrame (§8, §22.5)
    let buffer: CVPixelBuffer
    let sourceID: SourceID
    let hostTime: CMTime
    let isHeld: Bool
}

enum FeedTarget {
    case camera(AVCaptureDevice)
    case screen(ScreenTarget)
    var sourceID: SourceID
    var identity: String             // camera: uniqueID; screen: ScreenTarget.identity
}
enum FeedSlot: Hashable { case main, overlay(Int) }

/// One role's feeds. At most one runs; switching kinds hands the other `nil` first, so a camera is
/// released before a stream starts and a stream is stopped before a camera opens.
final class SourceSlot {
    init(name: String, sessionQueueLabel: String, screenQueueLabel: String, role: FeedRole,
         deliveryQueue: DispatchQueue, preferredPreset: AVCaptureSession.Preset?)
    var onFrame: ((SourceFrame) -> Void)?                     // camera frames arrive on deliveryQueue with isHeld false; screen frames on the screen queue with isHeld true
    var onScreenStateChange: ((ScreenSourceFeed.State) -> Void)?
    func use(_ target: FeedTarget?)
    func setMinimumDimensions(_ dimensions: CMVideoDimensions) // both feeds; each ignores an unchanged value
    func setShowsCursor(_ shows: Bool)
    func setPaused(_ paused: Bool)                            // both
    func stop()                                               // both
}
```

`CameraFeed` is not modified; the slot wraps its `onFrame` (`buffer, uniqueID, pts`) into
`SourceFrame(buffer, .camera(uniqueID), pts, isHeld: false)`. The main slot's `CameraFeed` still
has `preferredPreset: nil` and never receives a minimum; the overlay slots' keep `.hd1280x720`
and the §23 format chooser.

```swift
final class CaptureEngine {                                   // main-thread API, as before
    init(sink: VirtualCameraSink)
    var previewLayer: AVSampleBufferDisplayLayer
    var onScreenFeedStateChange: ((FeedSlot, ScreenSourceFeed.State) -> Void)?   // main thread; set once by the model
    func requestAccess(_ completion: @escaping (Bool) -> Void) // camera; unchanged
    func use(_ target: FeedTarget?)                            // main; 2.3: use(_ device: AVCaptureDevice?)
    func useOverlay(_ target: FeedTarget?, at slot: Int)      // 2.3: useOverlay(_ device:at:)
    func setShowsCursor(_ shows: Bool, at slot: FeedSlot)
    func setPaused(_ paused: Bool)                             // every slot, both feeds; flush + clear as 2.3, plus the held main slot
    func apply(_ settings: EffectSettings)                     // unchanged signature; sizing reaches both feeds of each slot
    func setBeRightBackImage(_:), setPreviewActive(_:), snapshotStats(), stop()
}
```

State on the processing queue gains `mainSourceID: SourceID?` (set by `use`, dispatched), `heldMain: LatestValue<SourceFrame?>` (a lock, like the overlay slots), and `clockNeeds: Set<ClockNeed>` with `enum ClockNeed { case beRightBack, heldMain }`. The single `FrameTicker` runs while `clockNeeds` is non-empty (`updateClock()` after every change); 2.3's start/stop on `beRightBack.active` becomes insert/remove of `.beRightBack`, and `use(.screen)` / `use(.camera)` / `use(nil)` insert/remove `.heldMain` (and `heldMain.store(nil)` on leaving a screen).

The main slot's `onFrame`:

```swift
mainSlot.onFrame = { [weak self] frame in
    guard let self else { return }
    if frame.isHeld { self.heldMain.store(frame) }            // any thread; the ticker draws it
    else { self.handleMainFrame(frame) }                      // processing queue, as today
}
```

`handleMainFrame(_ frame: SourceFrame)` is §5.2 with one added guard after the pause/BRB check:
`guard frame.sourceID == mainSourceID else { return }` (§24.1, late frames), and the render/emit
half extracted into `renderAndEmit(_ source: CVPixelBuffer, captureWait: UInt64?, settings:)` so
the tick can share it. The tick handler (`emitClockedFrame`, replacing `emitBeRightBackFrame`):

```
let settings = settingsSlot.peek()
guard !isPaused, sink.state == .connected || relay.isActive else { return }
if settings.beRightBack.active { emit(processor.beRightBackFrame(settings.beRightBack), at: now); health.recordFrame(FrameTimings(), noOverlayAges, nil); return }
guard clockNeeds.contains(.heldMain), let held = heldMain.peek(), held.sourceID == mainSourceID else { return }
if settings.blur.enabled { segmenter.submit(held.buffer, at: now) }
renderAndEmit(held.buffer, captureWait: nil, settings: settings)    // FrameTimings.captureWait nil: there is no camera clock to measure against
```

So a screen main source produces exactly 30 output frames a second whether or not the screen
changes, the overlays keep compositing over it at their own pace, and `framesPerSecond` counts
them, which keeps the LIVE badge and the sidebar honest. A stream that stops for any reason takes
its held frame with it: the engine's `onScreenStateChange` handlers store `nil` into `heldMain` or
the overlay slot on every `.stopped` state before forwarding it to the model, so a main screen
falls to *No frames* (and the extension's placeholder) and an overlay disappears — the same
behaviour a camera has after its staleness window. Once macOS has told the user sharing stopped,
or the window has closed, the last picture must not keep going out (the same principle
`setPaused` states for a paused screen). The clear is safe: the feed cuts the stream off
(`context ← nil`) before it reports, so no later frame of that stream can land, and the slots are
locks. A stream superseded by a restart of the same slot reports nothing — `didStopWithError`
filters on `self.stream === stream` — so a same-identity restart keeps its picture. The model
additionally asks the catalog for a shareable-content refresh when a slot goes from `.running` to
`.stopped(.contentGone)` (`screenFeedStateChanged`), because closing a window inside the frontmost
app fires none of §24.3's triggers; guarding on `.running` keeps a target that fails at start from
refreshing, retrying and failing once a second. The row and the stream state say why, and §24.8
shows it.

`apply(_:)`: the §23 per-slot minimum is handed to `overlaySlots[i].setMinimumDimensions(...)`,
which the slot forwards to both feeds — the camera feed picks a device format as in §23, the screen
feed re-plans its stream size. `setPaused(true)`: every slot's both feeds are paused (sessions
stopped, streams `stopCapture`d — the camera light and the purple screen-recording indicator both go
out), then on the processing queue `isPaused = true`, `relay.flush()`, every overlay slot and
`heldMain` ← nil. `setPaused(false)` resumes both feeds of every slot; a screen feed calls
`startCapture` on the stream it kept. BRB touches no feed, as before. `stop()` stops every slot.

Screen state changes from a slot are forwarded as `onScreenFeedStateChange(slot, state)` on main.

Queues (amends §4): `dev.arlint.CamCycle.screen.main` and `dev.arlint.CamCycle.screen.overlay.0…2`
(`.userInitiated`), one per `ScreenSourceFeed`, carry only the SCStream sample callback, whose
whole job is one `LatestValue.store`. Stream control runs on main.

### 24.7 `FrameProcessor` and `PipelineHealth`

`FrameInput.overlays: [SourceFrame?]`. Stage 5's guard becomes

```
guard slot < input.overlays.count, let frame = input.overlays[slot],
      frame.sourceID == layer.sourceID,
      frame.isHeld || (input.now - frame.hostTime).seconds < Self.overlayStaleness
else { continue }
```

Nothing else in the processor changes: a BGRA screen buffer enters `CIImage(cvPixelBuffer:)` like a
420v camera buffer, is framed by `layer.insetPreset` (or the main preset), and is rendered into the
same 709-tagged 420v output. `PersonSegmenter` accepts a BGRA main buffer (Vision does), so blur on
a screen is merely odd, not broken. `PipelineHealth` and `PipelineStats` are unchanged; the engine
reports `overlayAges[i] = nil` for a held frame (there is no meaningful age), so the age-based pill
never fires for a screen layer — §24.8 replaces it with the stream state — and `captureWait` is nil
for clocked frames, which the EMA already tolerates.

### 24.8 `AppModel` — state and intents

Published, in `AppModel.swift`:

```swift
@Published private(set) var sources: [Source]                 // 2.3: cameras: [AVCaptureDevice]
@Published private(set) var selectedSource: Source?           // 2.3: selectedCamera
@Published private(set) var screensInRotation: Set<String>    // assigned from the catalog like excludedFromRotation
@Published private(set) var screenRecordingAccess: ScreenRecordingAccess
/// Per feed slot, the screen feed's state; absent while the slot runs a camera or nothing.
@Published var screenFeedStates: [FeedSlot: ScreenSourceFeed.State] = [:]
/// The last picker failure, for the picker row; cleared on the next attempt.
@Published var sourcePickerError: String?
var mainSourceID: SourceID?                                    // 2.3: mainCameraID
var overlayFeedIdentities: [String?]                           // 2.3: overlayFeedDeviceIDs; FeedTarget.identity per slot
var mainFeedIdentity: String?
let screenStore = ScreenSourceStore()
```

`SourceRole` replaces `CameraRole` with the same three cases; `RoleChoice` is unchanged.
`ResolvedLayer` becomes `{ index, layer, source: Source? }` with `id = layer.sourceID.rawValue`;
`source` is nil when the catalog does not list the source (camera unplugged, display disconnected)
and non-nil but `!isAvailable` for a picked window/app that cannot be found. Both read as "not
delivering" to the feeds and as an unavailable row to the UI.

`AppModel+Layers.swift` — every signature that took `AVCaptureDevice` takes `Source`; the bodies
compare `id`s instead of `uniqueID`s and are otherwise the 2.3 code:

```swift
func role(of source: Source) -> SourceRole
func roleChoice(of source: Source) -> RoleChoice
func layerIndex(for source: Source) -> Int?
func roleUnavailableReason(_ choice: RoleChoice, for source: Source) -> String?   // + "Choose the window again first" for an unavailable picked source on .main/.overlay
func setRole(_ choice: RoleChoice, for source: Source)     // screen: ensureScreenRecordingAccess() first (§24.4)
var overlaySkipSet: Set<SourceID>
static func enforceRoles(_ settings: inout EffectSettings, mainSourceID: SourceID?)
func syncSourceFeeds()                                      // 2.3: syncOverlayFeeds
func layerNotDelivering(at index: Int) -> Bool
```

`syncSourceFeeds()` (normative):

```
let resolved = effects.layers.enumerated().map { i, layer in ResolvedLayer(index: i, layer: layer, source: sources.first { $0.id == layer.sourceID }) }
if resolved != layers { layers = resolved }
for slot in 0..<OverlayLayer.maximumCount {
    let desired: FeedTarget? = slot < resolved.count && resolved[slot].layer.enabled ? feedTarget(for: resolved[slot].source) : nil
    guard desired?.identity != overlayFeedIdentities[slot] else { continue }
    overlayFeedIdentities[slot] = desired?.identity
    if desired == nil { screenFeedStates[.overlay(slot)] = nil }
    capture.useOverlay(desired, at: slot)
}
```

`feedTarget(for source: Source?) -> FeedTarget?`: nil → nil; camera → `.camera(device)`; screen →
`catalog.screenTarget(for: id).map(FeedTarget.screen)` — nil when the source is unavailable or
Screen Recording is not granted, so an unavailable layer's slot is handed nil (released) and picked
up again on the refresh that makes it available. Because `identity` includes the window ID, a
window re-matched after a relaunch, or re-chosen by the user, restarts its stream without the
model knowing why.

`mainCameraChanged(to:)` becomes `mainSourceChanged(to source: Source?)` (in `AppModel+Effects.swift`),
the 2.3 body with `mainSourceID = source?.id`, `next.camera = preset(for: source)`, and at the end
`mainFeedIdentity = target?.identity; capture.use(feedTarget(for: source))`. The catalog's
`onSelectionChange` delivers a `Source?`. `selectSource(_:)` / `selectSource(at:)` replace
`selectCamera(_:)` / `selectCamera(at:)`; `selectSource` refuses an unavailable source first —
`guard source.isAvailable` before anything resumes from Pause or stops the rotation, since the
`⌃⌘n` hotkey bypasses the disabled menu item and the greyed *Main* chip — and on a screen calls
`ensureScreenRecordingAccess()` before `catalog.select`. `cycle()` passes `overlaySkipSet`.
`isSelected(_ source: Source)`, `isInRotation(_:)`, `setRotation(_:for:)` take `Source`;
`setRotation(true, for:)` on a screen calls `ensureScreenRecordingAccess()` (§24.4).
`presets` stays `[String: CameraPreset]` keyed by `SourceID.rawValue`; `preset(for source:)`.
`selectedSourceExtent` (2.3: `selectedCameraExtent`): camera → the device's active format as
today; screen → `ScreenStreamPlanner.size(for: .main, minimum: nil, sourcePixelSize:)` from the
catalog's pixel size — the same function the feed used, so `panTravel` and the render agree.

`layerNotDelivering(at:)`: for a camera layer, the 2.3 rule; for a screen layer,
`screenFeedStates[.overlay(index)]` is a `.stopped` other than `.released`/`.paused`, or `.starting`
for more than two seconds (the model stamps the transition time). `screenFeedDescription(for slot:)`
turns a state into the row's pill: "Screen Recording is off" (`.needsPermission`, reachable only in
the revocation race, and worded as the refusal `availabilityNote` reports once the catalog has
caught up), "Relaunch to finish enabling", "Window closed", "Stopped from the menu bar", "Not
delivering video". "Waiting for Screen Recording" is `availabilityNote`'s copy for
`.notDetermined` — the prompt is open — and "Screen Recording is off" its copy for `.denied`
(§24.4).

`AppModel+Screens.swift` (new, root group, Pipeline step):

```swift
extension AppModel {
    var supportsWindowSources: Bool                          // #available(macOS 15.2, *) — see §24.14 Delivered
    /// Opens the system picker; `role` is what the chosen source gets when the picker returns (nil: listed, no role).
    func presentSourcePicker(role: RoleChoice?)
    /// Re-picks the target of an unavailable picked source; the id, its layer and its selection are kept.
    func rechooseSource(_ id: SourceID)
    /// Removes a picked source and its layer; if it was main, the catalog falls back to a camera.
    func removeScreenSource(_ id: SourceID)
    func setShowsCursor(_ shows: Bool, for source: Source)   // catalog + capture.setShowsCursor for every slot running it
    func requestScreenRecordingAccess()                      // the Extension & Status button
    @discardableResult func ensureScreenRecordingAccess() -> ScreenRecordingAccess
    /// The row copy for a source that is not delivering: nil when there is nothing to say.
    func availabilityNote(for source: Source) -> String?     // "Not connected", "Window not found — choose again", "Screen Recording is off", "Relaunch CamCycle …"
    var screenRecordingDescription: String                   // for the status card and diagnostics
}
```

`presentSourcePicker` / `rechooseSource` own one `ScreenSourcePicker` instance (`lazy var` in
`AppModel.swift` next to the other components) and a `pendingPick: (role: RoleChoice?, replacing: SourceID?)`;
the picker's completion (§24.9) turns the filter into a `ScreenSource` and then: replacing →
`catalog.replaceTarget(of:with:)`; new → `catalog.add(_:)`; then `setRole(role, for:)` when a role
was requested; then `catalog.refreshShareableContent()`. A cancelled picker clears `pendingPick`.

`AppModel.init`: `catalog.$sources.assign(to: &$sources)`, `$selected → $selectedSource`,
`$screensInRotation`, `$screenRecordingAccess`; `catalog.$sources.dropFirst().sink { syncSourceFeeds() }`
(the 2.3 camera-list hook, now covering displays and picked availability);
`capture.onScreenFeedStateChange = { [weak self] slot, state in self?.screenFeedStates[slot] = state }`;
`Self.enforceRoles(&composed, mainSourceID: catalog.selected?.id)`; the 2.2 migration reads
`composed.layers.first?.sourceID.rawValue` for the preset lookup. `start()`: after the camera
access callback, `catalog.refresh()` and `syncSourceFeeds()` as today; additionally the four
`NSWorkspace` observers from §24.3 are installed here (they call `catalog.refreshShareableContent()`).
`refreshEnvironment()`: also re-reads Screen Recording access; when it becomes `.granted`,
`catalog.refreshShareableContent()` and `syncSourceFeeds()`. `stop()`: unchanged (`capture.stop()`
stops streams too).

Wording: `feedHeadline` "Feeding “CamCycle” from \(selectedSource?.displayName ?? "no source")";
`feedDescription` likewise; `diagnosticSummary` gains `"Screen Recording: \(screenRecordingDescription)"`
after the camera-access line, "Main camera:" becomes "Main source:" with the kind in brackets
(`"Display 2 (Studio Display) [display]"`), and `layerDescription` names the source the same way;
`layerDescription` appends `· not found` for an unavailable picked source.

### 24.9 The picker (`ScreenSourcePicker.swift`, root group)

```swift
final class ScreenSourcePicker: NSObject, SCContentSharingPickerObserver {   // available on 14.0; the 15.2 check is inside (§24.14 Delivered)
    enum Outcome { case picked(ScreenSource, ScreenMatch), cancelled, failed(String) }
    static var supportsNamedContent: Bool             // #available(macOS 15.2, *)
    override init()                                   // adds itself as observer of SCContentSharingPicker.shared once
    var onOutcome: ((Outcome) -> Void)?               // main thread
    /// Configures the shared picker for a single window or application and presents it.
    func present()
}
```

`present()`: `let picker = SCContentSharingPicker.shared`; `picker.configuration = configuration` where
`configuration.allowedPickerModes = [.singleWindow, .singleApplication]` (displays are already in the
list; multiple selections have no row to live in), `configuration.excludedBundleIDs = [Bundle.main.bundleIdentifier!]`
(sharing CamCycle's own window into CamCycle is the feedback loop the catalog already filters for the
virtual camera), `configuration.allowsChangingSelectedContent = false`; `picker.maximumStreamCount = nil`
is left alone; `picker.isActive = true`; `picker.present()`. Observer callbacks are hopped to main:

- `contentSharingPicker(_:didUpdateWith filter: SCContentFilter, for stream: SCStream?)`: `switch filter.style` — `.window` → `filter.includedWindows.first.map(ScreenSource.init(window:))`; `.application` → `filter.includedApplications.first.map(ScreenSource.init(application:))`; anything else (a display, which the modes exclude, or an empty selection) → `.failed("Nothing usable was chosen.")`. Outcome `.picked`.
- `contentSharingPicker(_:didCancelFor:)` → `.cancelled`.
- `contentSharingPickerStartDidFailWithError(_:)` → `.failed(error.localizedDescription)`; the model publishes it as `sourcePickerError` and the picker row shows it under the button.

After every outcome `picker.isActive = false`, so the system's picker affordance does not linger
while CamCycle is not asking. The picker needs Screen Recording access; `presentSourcePicker` runs
`ensureScreenRecordingAccess()` first and, when the answer is not `.granted`, shows the picker row's
permission note instead of presenting (the system would otherwise present an empty picker).

### 24.10 UI

**Preview & Sources** (`SourcesPane.swift`, renamed; `AppSection.cameras.title` becomes
"Preview & Sources", `subtitle` "Build the shot: the main picture, up to three overlays, and what each
one looks like — cameras, displays and windows alike."). Card *Sources* (subtitle "Pick the main
source, add up to three overlays, and open a row to frame it. Drag an overlay on the preview to place
it."). Rows, in §22.10's order over sources: the main source; each layer slot — its `SourceCard` when
its source is listed and available, otherwise an *unavailable row*; every other listed source in
catalog order; then the **picker row**. The 2.3 footnote gains one sentence: "Screens join Auto-Switch
only when you tick them." Empty state: "No sources found" is impossible once a display is connected,
so it stays for the no-display, no-camera case with the 2.3 hint.

**Unavailable rows** (the 2.3 not-connected treatment, generalised): glyph `video.slash` for a camera,
`display.trianglebadge.exclamationmark` for a display, `macwindow.badge.plus` for a window/app; text
"Overlay N — \(source name)" when the source is listed — the pill beside it states the problem once,
and a window name that already carries an em-dash is not given a second — or "Overlay N — camera not
connected" / "… — display not connected" when the catalog no longer lists it and the name went with
it; `PillBadge` warning with the note from `availabilityNote(for:)`; actions: **Remove** (`removeLayer(at:)`,
tooltip as 2.3) for every kind, plus **Choose again…** (`rechooseSource(id)`) for a picked source, and
for a picked source in role *Off* that is unavailable (no layer) the row still lists it with **Choose
again…** and **Remove source** (`removeScreenSource(id)`). A picked source that *is* available is a
`SourceCard`, whose context menu offers the same **Choose again…** / **Remove source** in every role,
with a trash `IconButton` in the header of an *Off* row for discoverability — otherwise a window that is
still open could be forgotten only by quitting its app first. Displays have neither. When
Screen Recording is not granted, every screen row that holds a role carries the pill "Screen Recording
is off" with an **Open Privacy Settings…** button (`SystemSettingsPane.openScreenRecordingPrivacy()`),
and after a grant that has not reached the process, "Relaunch CamCycle to finish".

**`SourceCard`** (`SourceCard.swift`, renamed from `CameraCard.swift`; `source: Source` instead of
`device`): the header's type glyph is `source.symbolName`; the name is `source.displayName`; badges,
role control, reorder, *In rotation* and the `KbdChip` are unchanged (position = index in `sources` +
1). Expanded controls: main → the 2.3 framing controls verbatim (`Framing — saved for this source`);
overlay → the 2.3 layer controls; **both** gain, for a screen source, a `SettingRow("Show cursor",
detail: "Draw the pointer into the picture.")` with a switch bound to `setShowsCursor(_:for:)`, placed
after Mirror image. The "In rotation" checkbox's tooltip on a screen row: "Screens stay out of the
rotation until you tick this." Accessibility label: "\(source.kindDescription), \(name), main source" —
"Camera 2, Desk View, overlay 1" as before, "Display, Display 2 (Studio Display), main source",
"Window, Apple — Safari, overlay 2". `NudgeCommands`, `LayerBadge`, the placement picker and the
bindings are untouched.

**Picker row** (in `SourcesPane`): glyph `plus.rectangle.on.rectangle`, text "Choose a window or app…",
and two `ChoiceChip`s **Main…** / **Overlay…** (`presentSourcePicker(role:)`; *Overlay…* disabled with
the 2.3 limit tooltip when three layers exist) plus the row itself as a button for `role: nil`. Under
it, `Footnote`: when `!supportsWindowSources` "Window and app sources need macOS 15.2 or later. Displays
are listed above."; when access is not granted "Sharing a window needs Screen Recording access." with
the settings button; `sourcePickerError` in the danger colour when set.

**Extension & Status** (`ExtensionStatusPane.swift`): a new card between *Camera access* and
*Diagnostics*: `Card("Screen Recording", subtitle: "Needed only to share a display or window as a source.
CamCycle captures it into the virtual camera and nowhere else.")` with a `PillBadge` of
`screenRecordingAccess.title` (success / danger / neutral), **Open Privacy Settings…** when not granted,
**Allow…** (`requestScreenRecordingAccess()`) when `.notDetermined`, and the relaunch note when a feed
reports `.needsRelaunch`. Nothing existing is renamed. Sidebar attention dot: none for this (a missing
permission for a feature not in use is not attention-worthy; a screen source holding a role without it
is shown on its own row and the preview).

**Preview** (`PreviewPanel.swift`): the bottom bar and the collapsed strip show
`selectedSource?.displayName ?? "No source"`; the state `.noCamera` becomes `.noSource` with badge
"No source"; `PreviewInsets` filters on `resolved.source?.isAvailable == true`. While the main source
is a screen whose feed is not `.running`, the LIVE badge's help says the feed state, and so does the
*No frames* badge's — a screen whose stream never started, or whose stream stopped and took its held
frame with it (§24.6), lands there — falling back to the generic sentence only for a camera. No other
change: insets from screen layers are dragged like any other.

**Sidebar** (`SidebarView.swift`): footer "Live · \(source.displayName)"; "No camera / Connect a camera
to start" becomes "No source / Connect a camera or a display"; "Pausing releases every camera" →
"… every camera and screen".

**Menus** (`StatusMenuBuilder.swift`, `MainMenu.swift`, `AppDelegate.swift`): the status menu header
"Cameras" → "Sources"; items over `model.sources` with the source's glyph as `image` (16 pt template
symbol) so a display is recognisable in a list of names; "No cameras found" → "No sources found";
"Cycle to Next Camera" → "Cycle to Next Source"; the Auto-Switch submenu header "Cameras in Rotation" →
"Sources in Rotation" over all sources; the overlay tooltip unchanged; the main menu's *Camera* menu is
titled **Source**; `AppDelegate.selectCamera(_:)` → `selectSource(_:)`, `toggleRotationMembership`
looks the source up by `SourceID(rawValue:)`. The Dock menu follows the status menu.

**Auto-Switch** (`AutoSwitchPane.swift`): card "Sources in rotation", rows over `model.sources`
with the glyph; footnote adds "Screens are out of the rotation until you tick them, and the fallback when
every source is unticked rotates through the cameras only."

**Shortcuts** (`ShortcutBindings.swift`, `ShortcutsPane.swift`): `ShortcutAction.selectCamera(n)` keeps
its case name and its stored identifier `camera.n`; `title` "Source n", `detail` "Switch to source n in
the list order"; `.cycleNext.detail` "Skips overlay sources and screens not in the rotation".
`shortcutLabel(forCameraAt:)` is renamed `shortcutLabel(forSourceAt:)`.

**Effects**: nothing. **Preferences**: nothing.

State feedback (amends §15.5):

| State | Always visible | Explained / acted on |
| --- | --- | --- |
| Screen Recording prompt open while a screen source holds a role | that row's pill "Waiting for Screen Recording"; the status card's neutral pill | answer the prompt; the next activation reads the answer |
| Screen Recording refused while a screen source holds a role | that row's pill "Screen Recording is off"; preview badge help | row button and the Extension & Status card → Privacy Settings |
| Picked window/app not found | unavailable row "window not found" / "app not running"; "Overlay N off"-style chip is **not** shown (the layer is enabled, only starved) | *Choose again…* / *Remove* |
| Display disconnected | unavailable row "not connected" (as a camera) | *Remove*; re-attaches when the display returns |
| Screen stream stopped from the menu bar | row pill "Stopped from the menu bar"; its held frame is dropped, so a main screen reads *No frames* and an overlay disappears | choosing the role again restarts it |
| Screen stream stopped because the window closed | held frame dropped as above; the model asks for a content re-match at once, so a window main falls back to a camera within the coalescing second | *Choose again…* / *Remove* on the unavailable row; reopening the window re-attaches |

### 24.11 Persistence

| Key | 2.4 |
| --- | --- |
| `SelectedCameraUniqueID` | `SourceID.rawValue`: a bare camera unique ID (as 2.3 wrote it) or `screen:…` |
| `ExcludedFromRotation` | cameras only, unchanged |
| `ScreenSourcesInRotation` | new, `[String]` of screen raw IDs that take part in Auto-Switch and ⌃⌘0 |
| `CameraPresets` | keyed by `SourceID.rawValue`; screen sources gain entries when framed |
| `GlobalEffectSettings` | `layers[].cameraUniqueID` (JSON key unchanged) holds a `SourceID.rawValue` |
| `ExpandedCameraID` | `SourceID.rawValue`; `WindowState.expandedSourceID` in code (UI step), key unchanged |
| `ScreenSources` | new, JSON `[ScreenSource]` — picked windows/apps always; a display only while `showsCursor == false` |
| `ScreenRecordingRequested` | new, Bool |
| every other key | unchanged, names untouched |

Reading a 2.4 store with 2.3: a `screen:` selection is not a camera and falls to the fallback; a
screen layer resolves to no device and shows 2.3's not-connected row — the same degradation every
2.x version has offered the one before it.

### 24.12 Versioning and README

- `MARKETING_VERSION = 2.4`, `CURRENT_PROJECT_VERSION = 5` in `F1000001000000000000001` and
  `F1000002000000000000001` only. `F1000005…`/`F1000006…` stay `1.7` / `2`.
- README (UI step): the opening paragraph says "up to three cameras, displays or windows as
  picture-in-picture layers"; a new section **Share your screen as a source** after *Building the shot*
  — displays are listed automatically, *Choose a window or app…* opens the system picker (macOS 15.2+),
  a screen can be the main picture or an overlay, framing works the same, *Show cursor*, screens stay
  out of Auto-Switch until ticked, what the unavailable rows mean, that a static screen keeps going out
  at 30 fps; a **permission note**: Screen Recording is asked for when a screen first gets a role,
  System Settings ▸ Privacy & Security ▸ Screen Recording, the relaunch quirk, and that nothing is
  recorded; *The window* names the section *Preview & Sources* and the *Screen Recording* card; the
  shortcut table says "source 1–9" and "next source"; *Privacy* adds the screen sentence; *What is
  stored* adds the three keys; the pipeline diagram gains `displays / windows ─► ScreenSourceFeed`;
  *Versioning* adds 2.4 to the app-only list; *Layout* lists the new files and the renamed ones;
  *Testing* gains step 13 from §24.13.

### 24.13 Verification additions

Gate: §19.1 after each step, `plutil -lint` after every pbxproj edit, the ID-uniqueness grep, the
network grep, `git diff --stat -- CamCycleExtension Shared` empty.

Pure-logic script (§19.3 style, compiled with `ScreenSource.swift`, `EffectSettings.swift`,
`FrameGeometry.swift`, `CaptureFormat.swift`, `Shared/CamCycleConstants.swift`; deleted before the
step ends):

- `SourceID(rawValue: "0x1424…")` is `.camera` with the same raw value; `"screen:display:ABC"`,
  `"screen:window:t"`, `"screen:app:com.x"` round-trip through `kind` and back; an unknown
  `"screen:future:…"` is a `.window` token and never traps; Codable round-trips as a plain string.
- A literal 2.3 `layers` array decodes with `sourceID == .camera("…")`; encoding writes the key
  `cameraUniqueID`; the 2.2 `overlay` migration still yields one camera layer.
- `ScreenSource` round-trips for all three kinds; a record missing `kind` is dropped by the store and
  the others survive; a display record with `showsCursor == true` is not written.
- `ScreenStreamPlanner`: main 3456×2234 → 1114×720; main 1440×900 → 1152×720; main 800×1400 → 412×720;
  a 640×400 window → 640×400 (never upscaled); overlay minimum 320×180 from a 16:10 display → 320×200;
  minimum 512×288 → 640×400; minimum 320×180 from a 3:1 window 3000×1000 → 640×214 (height coverage
  forces the next ladder step); every result even.
- Rotation membership: a screen is out until included; the all-excluded fallback contains cameras only.

API-assumption probe (`Scripts/probe-screencapture.swift`, compile-only here — running it would raise
the Screen Recording prompt on this machine and cannot be answered): `SCContentFilter.includedWindows`
under `#available(macOS 15.2, *)` (the SDK's annotation, not the 14.4 this spec first assumed), `SCStreamConfiguration.shouldBeOpaque`/`backgroundColor`,
`SCContentSharingPickerConfiguration.allowedPickerModes`, `SCStreamFrameInfo.status` extraction,
`CGDisplayCreateUUIDFromDisplayID`, `SCStreamError.Code.userStopped`. The implementer records which
compiled; any that does not is a spec correction to make here before the code.

Static checks (§19.4 additions): `grep -rn "cameraUniqueID" CamCycle` → only the `CodingKeys` line in
`EffectSettings.swift` and `LegacyOverlayLayout`; `grep -rn "CameraCatalog\|CameraRole\|selectedCamera\b\|mainCameraID\|overlayFeedDeviceIDs\|OverlayFrame\b" CamCycle` → empty after the Pipeline step; `grep -rn "CameraCard\|CamerasPane\|selectCamera(" CamCycle` → empty after the UI step; `grep -rn "Privacy_ScreenCapture" CamCycle` → exactly one hit in `SystemSettingsPane.swift`; `MARKETING_VERSION` → `2.4` ×2, `1.7` ×2; the file renames present in all three pbxproj places for each (`PBXFileReference` path, its comment in `PBXBuildFile`, the group child).

Manual acceptance (README step 13): with two displays connected, *Display 1* and *Display 2 (…)*
appear after the cameras before any permission is granted; choose *Overlay* on Display 2 — the Screen
Recording prompt appears, the row says it is waiting, allow it (relaunch if the row says so) and the
desktop appears in the inset, cursor visible; turn *Show cursor* off; leave the desktop still for ten
seconds and confirm the inset stays; choose *Main* on Display 1 — the preview shows the display at 30 fps
with nothing moving, the purple indicator is in the menu bar, pan the 16:10 picture up and down;
*Choose a window or app…* → *Overlay…* → pick a Safari window: it appears bottom-left; resize the window
and watch the inset keep its aspect; close the window: the row says window not found, the inset goes,
the layer stays; reopen Safari to the same page: the inset comes back by itself within a few seconds;
quit and relaunch CamCycle: the window layer re-attaches; Pause: camera lights and the purple indicator
go out together, Resume brings both back; BRB keeps them; Auto-Switch never lands on a display until it
is ticked, ⌃⌘0 likewise, ⌃⌘n for a display's position selects it; unplug Display 2: its layer row says
not connected, plug it back: the inset returns; Extension & Status shows the *Screen Recording* card;
VoiceOver reads "Display, Display 2 (Studio Display), overlay 1"; Reduce Motion unchanged.

### 24.14 Implementation plan — two steps, each ends with the §19.1 gate green

#### Step 1 — Pipeline (identity, catalog, feeds, engine, model; the existing UI keeps compiling)

**Owns (new):**
- `CamCycle/Pipeline/ScreenSource.swift` — `A0000043000000000000001` / `B000003F000000000000001`, `Pipeline` group: `SourceID`, `ScreenSource`, `Source`, `ScreenSourceStore` (§24.2).
- `CamCycle/Pipeline/ScreenSourceFeed.swift` — `A0000044000000000000001` / `B0000040000000000000001`, `Pipeline` group: `ScreenRecordingAccess`, `ScreenTarget`, `FeedRole`, `ScreenStreamPlanner`, `ScreenSourceFeed` (§24.4, §24.5).
- `CamCycle/AppModel+Screens.swift` — `A0000045000000000000001` / `B0000041000000000000001`, root `CamCycle` group (§24.8).
- `CamCycle/ScreenSourcePicker.swift` — `A0000046000000000000001` / `B0000042000000000000001`, root `CamCycle` group (§24.9).
All four appended to `E0000001000000000000001`.

**Owns (renamed):** `CamCycle/CameraCatalog.swift` → `CamCycle/SourceCatalog.swift`; `A0000003000000000000001`'s `path` and the comments on it, on `B0000003000000000000001` and in the `CamCycle` group child list change; no ID changes.

**Owns (modified):**
- `CamCycle/SourceCatalog.swift` — §24.3 in full.
- `CamCycle/Pipeline/EffectSettings.swift` — `OverlayLayer.sourceID` with the unchanged coding key; `LegacyOverlayLayout` migration wraps the ID (§24.2).
- `CamCycle/Pipeline/FrameProcessor.swift` — `SourceFrame`, `FrameInput.overlays`, the stage-5 guard (§24.7).
- `CamCycle/CaptureEngine.swift` — `FeedTarget`, `FeedSlot`, `SourceSlot`, the held main slot, the clock set, `use`/`useOverlay`/`setShowsCursor`/`setPaused`/`apply` (§24.6).
- `CamCycle/AppModel.swift` — `SourceRole`, `ResolvedLayer.source`, the published state and components in §24.8, `init`/`start`/`refreshEnvironment`/wording/`diagnosticSummary`; `cameras`, `selectedCamera`, `mainCameraID`, `overlayFeedDeviceIDs`, `CameraRole` removed.
- `CamCycle/AppModel+Layers.swift`, `CamCycle/AppModel+Effects.swift` — the `Source`-typed signatures, `syncSourceFeeds`, `mainSourceChanged`, `selectedSourceExtent` (§24.8).
- `CamCycle/AppModel+Shortcuts.swift` — `shortcutLabel(forSourceAt:)`.
- `CamCycle/Shortcuts/ShortcutBindings.swift` — `ShortcutAction` titles/details (§24.10); identifiers unchanged.
- `CamCycle/SystemSettingsPane.swift` — `openScreenRecordingPrivacy()`.
- `CamCycle/AppDelegate.swift` — `selectSource(_:)`, `toggleRotationMembership` by `SourceID`; the picker observers need nothing here.
- **Compile fixes only** in views (mechanical; Step 2 rewrites them): `CameraCard.swift` keeps `device: AVCaptureDevice` and wraps it once as `private var source: Source { Source(device) }` for every model call; `CamerasPane.swift` builds rows from `model.sources.compactMap(\.device)` for now and `ResolvedLayer.source?.device`; `PreviewInsets.swift` and `PreviewPanel.swift` read `resolved.source != nil` and `selectedSource?.displayName`; `SidebarView.swift`, `StatusMenuBuilder.swift`, `AutoSwitchPane.swift` iterate `model.sources.compactMap(\.device)` / `model.sources` and call the `Source`-typed model methods; `ExtensionStatusPane.swift` unchanged. A screen source therefore already works end to end through the status menu (it lists every source) while the shot page still lists cameras only.
- `CamCycle.xcodeproj/project.pbxproj` — the sixteen entries for the four new files, the rename; **not** the versions.

**Does not touch:** `CamCycle/Pipeline/CameraFeed.swift`, `CaptureFormat.swift`, `CardRenderer.swift`, `PipelineHealth.swift`, `PreviewRelay.swift`, `PersonSegmenter.swift`, `FrameTicker.swift`, `LatestValue.swift`, `FrameGeometry.swift`; `AppSection.swift`, `WindowState.swift`, `MainMenu.swift`, `EffectsPane.swift`, `ShortcutsPane.swift`; versions; README; `docs/`; the extension; `Shared/`.

**Exit criteria:** gate green with zero warnings and the broader `warning:` grep empty; the §24.13 script passes and is deleted; the probe compiles and its findings are recorded under "Delivered" here; a 2.3 defaults suite (a pasted `GlobalEffectSettings` blob, `SelectedCameraUniqueID`, `CameraPresets`, `ExpandedCameraID`) loads with every camera layer, selection and preset intact; the status menu lists displays after the cameras with no permission granted, selecting one raises the prompt exactly once and never spins; Pause stops every session and every stream (read `CaptureEngine.setPaused` and `SourceSlot.setPaused`); BRB touches no feed; `git diff --stat -- CamCycleExtension Shared` empty.

Seams handed to Step 2: `model.sources`, `selectedSource`, `screenRecordingAccess`, `screenFeedStates`, `sourcePickerError`, `supportsWindowSources`, `role(of:)`/`roleChoice(of:)`/`roleUnavailableReason(_:for:)`/`setRole(_:for:)` over `Source`, `presentSourcePicker(role:)`, `rechooseSource(_:)`, `removeScreenSource(_:)`, `setShowsCursor(_:for:)`, `requestScreenRecordingAccess()`, `availabilityNote(for:)`, `screenFeedDescription(for:)`, `screenRecordingDescription`, `needsRelaunchForScreenRecording`, `feedSlot(for:)`, `Source.symbolName`/`kindDescription`, `SystemSettingsPane.openScreenRecordingPrivacy()`, `selectSource(_:)`/`selectSource(at:)`, `shortcutLabel(forSourceAt:)`.

**Delivered (Step 1).** Gate green, zero errors, zero Swift warnings; `plutil -lint` OK; the §24.13
static greps pass (`cameraUniqueID` survives only in `EffectSettings.swift` as the coding key and the
2.2 legacy struct; the old names are gone; one `Privacy_ScreenCapture` hit); `git diff --stat --
CamCycleExtension Shared` empty; the pure-logic script ran against the real `ScreenSource.swift`,
`ScreenSourceFeed.swift`, `EffectSettings.swift` and `SourceCatalog.swift` and every §24.13 check
passed (the 2.3 `layers` literal decodes as camera IDs and re-encodes under `cameraUniqueID`, the 2.2
`overlay` still migrates, all three record kinds round-trip, a malformed record is dropped alone, a
default display record is not written, every planner figure matches, screens are out of the rotation
until included). Where the implementation had to correct this section, the correction is recorded
here and wins over the paragraph above it:

- **Picker availability is macOS 15.2, not 14.4.** The probe was the build itself: the macOS 26.5 SDK
  annotates `SCContentFilter.includedWindows`/`includedApplications`/`includedDisplays`
  `API_AVAILABLE(macos(15.2))`; `style` and `contentRect` are 14.0, `shouldBeOpaque` 14.0,
  `backgroundColor` unversioned, `capturesAudio` 13.0, `SCStreamErrorUserStopped` 12.3, the three
  `SCContentSharingPickerConfiguration` properties unversioned (14.0 with the class). §24.0, §24.1,
  §24.8, §24.9, §24.10, §24.12 and §24.15 are amended in place. `ScreenSourcePicker` is therefore an
  ordinary macOS 14 class — a stored property cannot carry `@available` — with the 15.2 check inside
  `supportsNamedContent` and `outcome(for:)`; below 15.2 the picker is never presented.
- **`ScreenSourcePicker.Outcome.picked` carries a `ScreenMatch`** (`enum ScreenMatch { case window(SCWindow), application(SCRunningApplication) }`,
  in `SourceCatalog.swift`): the catalog's `add(_:matching:)` and `replaceTarget(of:with:matching:)`
  seed the match, so a freshly picked window is available and its filter buildable before the next
  content fetch confirms it, instead of being listed unavailable for a moment.
- **The catalog owns the store.** `SourceCatalog(store: ScreenSourceStore = ScreenSourceStore())`;
  `AppModel` has no `screenStore` and reaches permission state through `catalog.requestScreenRecordingAccess()`
  / `refreshScreenRecordingAccess()`. The three `NSWorkspace` observers live in the catalog's `init`
  next to the display and camera observers, not in `AppModel.start()`.
- **`onShareableContentChange`.** A display filter needs an `SCDisplay`, which exists only after the
  first `SCShareableContent` fetch, and that fetch changes nothing the `$sources` publisher can see.
  The catalog therefore fires `onShareableContentChange` after every successful fetch and the model
  runs `syncSourceFeeds()` from it. `screenPixelSize(for:)` on the catalog is what
  `selectedSourceExtent` reads.
- **`Source ==`** also compares `displayName` and the `ScreenSource` record, so a renamed display, a
  re-chosen window or a cursor toggle publishes a new list; without that, SwiftUI would not redraw
  the row.
- **`feedTarget(for:)` answers nil for a camera until camera access is granted**, which is what lets
  `syncSourceFeeds()` run in `init` (2.3 called `capture.use` only from `start()`); the access
  callback's `syncSourceFeeds()` hands the camera over once. `syncMainFeed()` is the main slot's half of
  `syncSourceFeeds()` and the only caller of `capture.use`; `mainSourceChanged` ends in
  `syncSourceFeeds()` rather than calling `capture.use` itself, which keeps the 2.3 order (overlays
  release first, then main opens).
- **Retry policy, made precise.** `syncSourceFeeds()` re-hands a target whose slot is
  `.stopped(.needsPermission | .needsRelaunch | .contentGone | .failed)` even when the identity is
  unchanged — so a refresh trigger retries those, and only those. `.userStopped` (the menu-bar *Stop
  sharing*) is restarted only by an explicit act: choosing the source's current role again, or
  selecting the already-selected main source, both through `restartScreenFeedIfUserStopped(_:)`.
  `screenFeedStateChanged(_:at:)` records the state and the moment a start began;
  `screenFeedNotDelivering(at:)` times a `.starting` out after two seconds; a `.stopped(.released)`
  report is dropped so an absent entry keeps meaning "no screen here".
- **Pause drops the stream and resume rebuilds it.** Restarting a stopped `SCStream` is not something
  the API documents, so `setPaused(false)` goes through the same `restart()` as `use(_:)`. The stream
  calls run on one serial task chain per feed with a generation counter: a start that completes for a
  superseded intent stops what it started, so two streams never run for one slot and none is leaked.
- **Window resizes are measured from the window list, not the frame info.** `SCStreamFrameInfo.contentRect`
  supplies only the aspect (its units are not worth depending on); when the aspect drifts more than 2 %
  from the configured stream, at most twice a second, the feed reads the window's bounds with
  `CGWindowListCopyWindowInfo` for its `windowID`, scales by the backing scale of the screen under
  the window's centre (`NSScreen.backingScale(atWindowServerPoint:)`, shared with the catalog), and
  `updateConfiguration`s. `ScreenTarget` carries `windowID` for that.
- **A display target's identity includes its pixel size** (`…#<displayID>@WxH`), so a resolution or
  scale change restarts the stream that was sized from it; a window's identity is still `…#<windowID>`.
- **Display capture excludes CamCycle's own windows** (`SCContentFilter(display:excludingApplications:exceptingWindows:)`
  with the app's own `SCRunningApplication`): the preview showing the preview is the same feedback loop
  the picker's `excludedBundleIDs` avoids.
- **`FeedTarget.isScreen`** exists alongside `sourceID`/`identity`; `SourceFrame` lives in
  `FrameProcessor.swift` where `OverlayFrame` was, since it is the processor's input type.
- **The planner's overlay default** — before `apply` has said how big the inset is — is the smallest
  16:9 step (320×180), not 320×320, so an untold overlay from a 16:10 display plans 320×200.
- **Compile-only view fixes** went slightly past the letter of the list where the letter would have
  been wrong: `StatusMenuBuilder` lists every source and disables an unavailable one, `AutoSwitchPane`
  iterates `Source`s, `CamerasPane` still shows only cameras and camera-less layer placeholders (a
  screen layer is not listed there until Step 2), `CameraCard` wraps its device as `Source(device)`.
  `PreviewPanel`'s `.noCamera` case and every "camera" string in the views are Step 2's.

#### Step 2 — UI (the shot page, the picker row, the status card, wording, versions, docs)

**Owns (renamed):** `CamCycle/Window/CameraCard.swift` → `SourceCard.swift` (`A0000040000000000000001`), `CamCycle/Window/CamerasPane.swift` → `SourcesPane.swift` (`A0000032000000000000001`); path and comments in place, no ID changes.

**Owns (modified):**
- `CamCycle/Window/SourcesPane.swift`, `CamCycle/Window/SourceCard.swift` — §24.10 in full (rows over `Source`, unavailable rows, the picker row, *Show cursor*, accessibility).
- `CamCycle/Window/ExtensionStatusPane.swift` — the *Screen Recording* card.
- `CamCycle/Window/PreviewPanel.swift`, `PreviewInsets.swift`, `SidebarView.swift`, `StatusMenuBuilder.swift`, `MainMenu.swift`, `AutoSwitchPane.swift`, `ShortcutsPane.swift`, `AppSection.swift` (title/subtitle), `WindowState.swift` (`expandedSourceID`, key unchanged), `MainWindowView.swift` (`SourcesPane`) — wording and the `Source`-typed rows per §24.10.
- `CamCycle.xcodeproj/project.pbxproj` — the two renames; `MARKETING_VERSION = 2.4`, `CURRENT_PROJECT_VERSION = 5` in `F1000001…`/`F1000002…` only.
- `README.md` — §24.12.
- `docs/ARCHITECTURE.md` — the "Delivered" notes under §24.14 and any signature the implementation had to correct, recorded here the way §22.14 records the 2.3 corrections.

**Does not touch:** anything under `CamCycle/Pipeline/`, `CaptureEngine.swift`, `SourceCatalog.swift`, `AppModel*.swift`, `ScreenSourcePicker.swift`, `AppDelegate.swift`, `Dialogs.swift`, the extension, `Shared/`. If a seam is missing, the fix is recorded here and made in that file as a one-line, documented exception rather than worked around in a view.

**Exit criteria:** gate green with zero warnings; *Preview & Sources* lists cameras, displays and picked sources with the right glyphs, the picker row last; unavailable rows offer *Choose again…* / *Remove* per kind; *Show cursor* appears only on screen rows; the *Screen Recording* card and every "Open Privacy Settings…" deep link open the right pane; menus and the sidebar say "source" wherever they mean it; the §24.13 static checks pass; README accurate; `git diff --stat -- CamCycleExtension Shared` empty.

**Delivered (Step 2).** Gate green, zero errors, zero Swift warnings, the broader `warning:` grep
empty; `plutil -lint` OK; both renames present in all three pbxproj places under their existing IDs;
`MARKETING_VERSION = 2.4` / `CURRENT_PROJECT_VERSION = 5` on `F1000001…`/`F1000002…` only, the
extension's `1.7` / `2` untouched; `git diff --stat -- CamCycleExtension Shared` empty; the network
grep and the ID-uniqueness grep empty; `Privacy_ScreenCapture` has its one hit. README carries the
§24.12 list in full. Where the implementation refined or had to correct §24.10, the record is here
and wins over the paragraph above it:

- **Two one-line exceptions outside the view files, both naming only.** `AppModel+Layers.swift`:
  `overlayLimitReason` lost its `private` so the picker row's *Overlay…* chip can carry the same
  "three overlays are the limit" tooltip as a source row — the row has no `Source` to ask
  `roleUnavailableReason(_:for:)` about, and duplicating the parked-slot sentence in a view would
  drift. `AppDelegate.swift`: `cycleCamera()` → `cycleSource()` and `menus.cameraMenuItems()` →
  `sourceMenuItems()`, because the builder's method was renamed with the menu it fills and an
  `@objc` selector that says "camera" for a source-cycling action would be the kind of
  file-versus-name disagreement §24.1 renames files to avoid. No behaviour changed in either file.
- **Rows.** `SourcesPane` builds `[Row]` with four cases — `.source(Source, position:)`,
  `.unavailableLayer(ResolvedLayer)`, `.unavailableSource(Source)` (a picked source with no role
  that cannot be found, listed so it can be re-chosen or removed) and `.picker` — IDs being the
  source's raw ID (`resolved.id` for a layer row, `"picker"` for the last), animated on the ID
  array as in 2.3. The main source is always a full `SourceCard` even in the frame where it has
  just become unavailable, because the catalog's fallback moves the main role to a camera on the
  same refresh. One `UnavailableRow` view serves every kind: glyph, "Overlay N — *name* — window
  not found" / "… — app not running" / "… — camera not connected" / "… — display not connected"
  (the name is omitted when the catalog no longer lists the source, since it went with it), a
  warning pill from `availabilityNote(for:)` ("Not connected" / "Not found" / "Not running" when
  there is no listed source to ask), *Choose again…* for a picked source only (`rechooseSource`),
  *Remove* (`removeLayer(at:)`) for a layer row and *Remove source* (`removeScreenSource`) for a
  role-less picked source, each with a kind-specific tooltip.
- **Picker row.** Glyph `plus.rectangle.on.rectangle`, the row a plain-style button for
  `presentSourcePicker(role: nil)`, *Main…* / *Overlay…* `ChoiceChip`s for the roles; the whole
  control disabled and dimmed below macOS 15.2 with the footnote the spec words; when access is not
  granted, the footnote "Sharing a window needs Screen Recording access." with *Open Privacy
  Settings…* (the row itself still prompts through the model, so a first press raises the system
  dialog); `sourcePickerError` under it in the danger colour. The footnote is inset by
  `SourceCard.noteInset`, which became internal for that one reader.
- **Screen status on a `SourceCard`.** The "Screen Recording is off" / "Relaunch CamCycle to
  finish…" pill with its *Open Privacy Settings…* button, and failing that the
  `screenFeedDescription(for:)` pill ("Window closed", "Stopped from the menu bar", …), sit under
  the header at the note inset — always visible, like the disabled-layer note — for a screen that
  holds a drawing role (`feedSlot(for:)` non-nil). The 2.3 "Not delivering video" pill in the
  overlay controls is therefore kept for camera layers only; a screen layer's state is already on
  the header. `layerNotDelivering(at:)` still covers both for anything that reads it.
- **Expanded controls.** *Framing — saved for this source*, *Reset this source*; the Rotation row's
  detail is "Turn the picture in 90° steps." for a screen and the 2.3 mounting sentence for a
  camera; *Show cursor* (`SettingRow`, switch bound to `source.screen?.showsCursor` →
  `setShowsCursor(_:for:)`) follows *Mirror image* in both the main and the overlay controls, for a
  screen source only. The *In rotation* checkbox's help is the spec sentence on a screen row and
  empty on a camera row.
- **Accessibility label.** "Camera 2, Desk View, main source" keeps the `⌃⌘n` digit for a camera,
  as 2.3 did; a screen is "Display, Display 2 (Studio Display), overlay 1" — `kindDescription`
  alone, since a display's name already carries its number and "Display 3, Display 2 (…)" would
  read as two things. The unavailable row's label is kind, name (when listed), overlay N, problem.
- **Preview.** `.noSource` / "No source" / "no source connected"; the LIVE badge's help is
  `availabilityNote(for:) ?? screenFeedDescription(for: .main) ?? ""` while the main source is a
  screen — the permission sentence first, then the stream state — and empty otherwise; the paused
  card says "cameras and screens released". `PreviewInsets` needed only its comment: it already
  filtered on `resolved.source?.isAvailable == true` after Step 1.
- **Menus.** Every source item, in the status, Dock and Source menus and in *Sources in Rotation*,
  carries its `symbolName` as a 16 × 16 pt template image (`NSImage.isTemplate`, `size` set) so it
  takes the menu's text colour in both appearances; the Pause tooltip says "every camera and
  screen so the indicator lights go out", the BRB tooltip "the sources stay on".
- **Auto-Switch pane.** Rows carry the glyph; an unavailable picked source shows "not found ·
  skipped" beside its checkbox, since `advance(through:skipping:)` passes it over; the footnote is
  the 2.3 sentence plus the spec's screen sentence.
- **Wording beyond the list.** `EffectsPane` (header comment, Colour card subtitle "Applied to the
  main picture…"), `BeRightBackEditor` (comment; footnote "Your sources stay on…"),
  `PreferencesPane` (*Reset effects* detail names "the main source's framing"), `MainWindowView`
  (the Effects header's help) and `ShortcutsPane` (*Quit* "Releases the cameras and screens")
  said "camera" where they meant source. `AppSection.cameras` keeps its case name — the raw value
  is what `LastSection` stores — with a comment saying so.
- **§24.13's `selectCamera(` grep** cannot be empty: `ShortcutAction.selectCamera(Int)` keeps its
  case name and stored identifier by §24.10's own rule, so the check was run as
  `grep -rn "CameraCard\|CamerasPane\|expandedCameraID\|cameraMenuItems\|cycleCamera" CamCycle`,
  which is empty (the two `virtualCameraCard` matches are the 2.0 *Virtual camera* card).

**Review corrections (after Step 2).** A code review of the branch found the following, each fixed
in place and recorded where the paragraph above already describes the mechanism; this list is the
index. Gate green with zero Swift warnings after each; nothing under `CamCycleExtension/` or
`Shared/` touched; every existing key still decodes.

- **A stopped stream no longer keeps its last frame on the air** (§24.6). `CaptureEngine` clears
  `heldMain` / the overlay slot on any `.stopped` report; the model asks for a content re-match on
  `.running` → `.stopped(.contentGone)`. The earlier "its last frame keeps going out" was a privacy
  defect for the system's *Stop Sharing*.
- **Auto-Switch and ⌃⌘0 cannot land on a screen that cannot be captured** (§24.3, §24.4).
  `canCapture` gates `rotationSources` and `selectNext`; `setRotation(true, for: screen)` prompts.
- **The saved main selection is restored** (§24.3). The key is read before the first refresh; a
  picked source restores as pending until the first content fetch; the fallback rule runs on every
  rebuild.
- **`selectSource` refuses an unavailable source** (§24.8) before resuming or stopping the rotation;
  the never-called `SourceCatalog.select(index:)` is gone, so the rule lives in one place.
- **The permission UI does not say *Denied* while the prompt is open** (§24.4). A first request that
  returns false keeps `.notDetermined`; `availabilityNote` says *Waiting for Screen Recording* for
  it and *Screen Recording is off* for `.denied`; `.stopped(.needsPermission)`'s pill uses the
  refusal wording, since it is reachable only in the revocation race.
- **An available picked source can be removed** (§24.10): `SourceCard`'s context menu and the
  *Off* row's trash button.
- **The *No frames* badge carries the screen's reason** (§24.10), the same text as the row.
- **The unavailable row states the problem once** (§24.10): the name in the title, the problem in
  the pill.

### 24.15 Risks and their mitigations

- **Screen Recording after a grant may need a relaunch.** Surfaced as `.needsRelaunch` with a row that says so (§24.4); never retried in a loop.
- **`SCStream` behaviour on a fully occluded or minimised window** (`.blank` frames, or no frames) leaves the last real frame on the air, which is what a viewer would expect of a shared window; the row cannot tell "still" from "hidden" and does not pretend to.
- **A picker filter on macOS 14.0–15.1 cannot be named.** Window/app sources are gated to 15.2 and the row says so; displays are unaffected.
- **ID assumptions:** `CGDisplayCreateUUIDFromDisplayID` returns nil for a display that vanished between `NSScreen` enumeration and the call; such a display is skipped this refresh and picked up on the next. Two displays with the same UUID cannot happen; a mirrored set shares one `NSScreen`.
- **Privacy:** a screen never enters a rotation, a cycle or a fallback by default (§24.1); a screen main source is restored at launch only because the user selected it, and the system's purple indicator is on whenever a stream runs. The window/app picker is the system's own, so CamCycle never enumerates window titles into its UI.
- **Memory:** BGRA at 1280×720 is 3.7 MB per frame; with `queueDepth = 5` and one held frame that is ≈ 22 MB per running screen feed, IOSurface-backed and zero-copy into CoreImage. Three overlay screens at 640 wide add ≈ 4 MB each.
- **Fill framing of non-16:9 screens** crops; pan and fit mode cover it today, and a per-source letterbox switch (generalising `sidewaysFraming`) is the follow-up, kept out of 2.4 so no existing camera preset changes meaning.
- **Hand-edited pbxproj**: four additions and three renames; `plutil -lint` and the uniqueness grep after every edit, the build as the real check.
