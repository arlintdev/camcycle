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
| Auto-switch vs overlay camera | Rotation and ⌃⌘0 cycling **skip** the overlay camera. Only an explicit selection (⌃⌘1–9, menu, click) of the overlay camera **swaps** main and overlay. | Swapping every N seconds would flip the inset back and forth; skipping is deterministic and visible. |
| Overlay session preset | `.hd1280x720` when supported, else the session default. | A 40 % inset is ≤ 512 px wide but must stay 16:9; `.vga640x480` would crop the field of view. |
| Segmentation input | The **raw camera buffer** is submitted to Vision (orientation `.up`), one in flight, retained by the segmenter only until the request completes. | Avoids a per-frame 512×288 pre-render and a second pool. Vision downsamples internally. The mask is aligned by applying the same framing transform as the video. |
| Mask temporal smoothing | The segmenter keeps the previous mask buffer; the processor blends `CIMix(previous, current, 0.5)` **inside the composite graph** when both masks have the same size. | Removes `.fast` flicker at zero extra renders and without a second `CIContext` on another queue. |
| Shortcut table ownership | `HotKeyManager.bindings` **remains the single source of truth**, now `static let bindings = ShortcutBindingsStore()` (main-thread `ObservableObject`, persisted). Both mechanisms read `bindings.current`. | The brief asks for exactly this. A store gives the UI a `@Published` value and the mechanisms a change signal. |
| Legacy mirror key | `MirrorOutgoingImage` is **read-only**: it seeds `isMirrored` for any camera that has no preset. It is never written again. | Writing it on every toggle would silently flip other cameras that have no preset yet. |
| BRB image bookmark | Stored under its own key `BeRightBackImageBookmark`, not inside the JSON blob. | Slider edits must not re-encode a bookmark; a missing image degrades to the solid card without touching the rest. |
| Sidebar rows | Custom `Button`s with a `ButtonStyle`, `.focusable()`, `onMoveCommand` for arrows, `.isSelected` trait, grouped under OUTPUT / AUTOMATION / SYSTEM headers. | Full control of the Discord look (List's selection chrome on macOS fights custom row backgrounds); ⌘1–⌘7 remain the primary keyboard path. |
| Preview placement | Pinned under the pane header on **every** pane, collapsible to a 36 pt strip (state persisted). | Editing an effect without seeing the output is the failure mode of every camera tool. |
| Dialogs | Sheets on the main window when it is visible, `runModal` otherwise; `NSApp.activate()` (macOS 14) instead of `activate(ignoringOtherApps:)`. | Sheets inherit the window's dark appearance; the modern activation call is the one Apple recommends at this deployment target. |
| File layout | New files go in three physical subfolders/groups: `CamCycle/Pipeline`, `CamCycle/Window`, `CamCycle/Shortcuts`. `AppModel+*.swift` extensions stay in the root group. | 37 new files in one flat group is unnavigable; three groups cost three `PBXGroup` entries. |
| Icon | Draw each of the ten PNGs directly at its pixel size; simplified glyph ≤ 32 px; menu bar keeps the SF Symbol template. | Downsampled arcs turn to mush at 16 px; the SF Symbol adapts to menu bar contrast for free. |

---

## 2. What exists today and what changes

| Component | Today (1.8) | 2.0 |
| --- | --- | --- |
| `AppModel` | Main-thread source of truth; UI reads it, intents go through it | Same role. Gains effects/presets/overlay/BRB/preview/appearance/shortcut state. Intents split into `AppModel+Effects.swift` (Step 1) and `AppModel+Shortcuts.swift` (Step 3). |
| `CaptureEngine` | One `AVCaptureSession`; renders 720p 420v on the delegate queue; `sink.send` | Pipeline coordinator: two `CameraFeed`s (main, overlay), `FrameProcessor`, `PersonSegmenter`, `PreviewRelay`, `FrameTicker`, `PipelineHealth`. Rewritten in place. |
| `VirtualCameraSink` | Lock-guarded enqueue, drop-on-full, stall detection | **Untouched.** |
| `HotKeyManager` | Static tuple `bindings`, Carbon registration | Step 1: adds `.toggleBeRightBack` (⌃⌘B). Step 3: `static let bindings = ShortcutBindingsStore()`, re-registration on change, `unavailable` + `onUnavailableChange`, `suspend()/resume()`; `unregisterAll()` is gone — releasing the instance unregisters (deinit). |
| `GameModeHotKeys` | Reads `HotKeyManager.bindings`; ⌃⌘-only match | Step 3: exact-modifier match against `bindings.current`; `isSuspended` pass-through while recording; held-key autorepeats are swallowed but not performed. Still opt-in, off by default. |
| `CameraCatalog` | Selection, rotation membership | Gains `skipping:` parameters so cycling/rotation avoid the overlay camera. |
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
| `CameraFeed.swift` | One `AVCaptureSession` + `AVCaptureVideoDataOutput`; input swapping; pause. |
| `CamCycle/AppModel+Effects.swift` | Effects/preset/overlay/BRB/preview intents. |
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
| `CamerasPane.swift` | Preview & Cameras: banners, camera list, and the `BeRightBackEditor` card. |
| `BeRightBackEditor.swift` | BRB card editor (toggle, solid/image, colour, title, subtitle, image chooser). Delivered in Step 2 because every model seam it needs already existed. |
| `EffectsPane.swift` | Framing, colour, blur, name tag cards; *Reset effects* header action. Delivered in Step 2 for the same reason. |
| `OverlayPane.swift` | Overlay camera, corner, size, radius, border. Delivered in Step 2. |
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
| CamerasPane.swift | A0000032000000000000001 | B000002E000000000000001 | Window |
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

Removed in Step 2: `A0000016000000000000001`/`B0000012000000000000001` (SettingsView.swift) and `A0000017000000000000001`/`B0000013000000000000001` (SettingsWindowController.swift) — delete the file reference, the build file, the group child and the Sources entry for each.

A `PBXFileReference` for a file inside a subgroup uses `path = <FileName>.swift; sourceTree = "<group>";` — the group supplies the folder. Every new `PBXBuildFile` is appended to `E0000001000000000000001 /* Sources */` only; nothing new goes into the extension's phase `E0000005000000000000001`.

---

## 4. Threading model

| Queue | Label | QoS | Confined state |
| --- | --- | --- | --- |
| Main thread | — | — | `AppModel`, `WindowState`, `ShortcutBindingsStore`, all SwiftUI/AppKit, `EffectSettingsStore` writes, `PipelineStats` publication, event-tap callback (its run-loop source is on the main run loop) |
| Main session queue | `dev.arlint.CamCycle.session` | default | main `AVCaptureSession` configure/start/stop (as today) |
| **Processing queue** | `dev.arlint.CamCycle.frames` | `.userInitiated` | main feed delegate; `FrameProcessor` (CIContext, pools, filters, caches); `PreviewRelay.enqueue/flush`; `FrameTicker` handler; `PipelineHealth` writes; the `FrameProcessor.beRightBackImage` slot |
| Overlay session queue | `dev.arlint.CamCycle.session.overlay` | default | overlay `AVCaptureSession` |
| Overlay frame queue | `dev.arlint.CamCycle.frames.overlay` | `.userInitiated` | overlay delegate; does nothing but `overlaySlot.store(...)` |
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
Slots in `CaptureEngine`: `settingsSlot: LatestValue<EffectSettings>`, `overlaySlot: LatestValue<OverlayFrame?>`; in `PersonSegmenter`: `maskSlot: LatestValue<MaskSample?>`; in `PreviewRelay`: `activeSlot: LatestValue<Bool>`.

---

## 5. The frame pipeline

### 5.1 Topology

```
main camera ─AVCaptureVideoDataOutput─► processing queue (dev.arlint.CamCycle.frames)
                                          │ settings = settingsSlot.peek()
                                          │ BRB active?  → return (ticker owns output)
                                          │ gate: sink.state == .connected || relay.isActive, else health.recordIdle(); return
                                          │ blur on?     → segmenter.submit(source, at: now)   (non-blocking; false if busy)
                                          │ processor.render(FrameInput(source, overlaySlot.peek(), segmenter.latestMask(), now), settings)
                                          │      → 1280×720 420v pooled buffer (709-tagged)
                                          │ emit(buffer, now)
                                          │    ├─ CMSampleBufferCreateReadyWithImageBuffer → sink.send      (unchanged path)
                                          │    ├─ relay.enqueue(buffer, hostTime, formatDescription)        (skipped when inactive)
                                          │    └─ health.recordFrame(renderNanoseconds)
overlay camera ─► overlay frame queue ─► overlaySlot.store(OverlayFrame(buffer, hostTime))   (latest wins)
segmentation queue ─► Vision → maskSlot.store(MaskSample(current, previous, capturedAt, size))
BRB on: FrameTicker (30 fps, processing queue) ─► emit(processor.beRightBackFrame(settings.beRightBack), now)
```

One hop between camera and sink, as today. Frames are never queued between stages; every stage is synchronous on the processing queue or a latest-wins slot.

### 5.2 Delegate algorithm (normative)

```swift
// CaptureEngine, on the processing queue
private func handleMainFrame(_ source: CVPixelBuffer, _ captureTime: CMTime) {
    let settings = settingsSlot.peek()
    guard !settings.beRightBack.active else { return }
    guard sink.state == .connected || relay.isActive else { health.recordIdle(); return }
    let now = CMClockGetTime(CMClockGetHostTimeClock())
    if settings.blur.enabled { segmenter.submit(source, at: now) }
    let started = DispatchTime.now().uptimeNanoseconds
    let input = FrameInput(source: source, overlay: overlaySlot.peek(),
                           mask: segmenter.latestMask(), now: now)
    guard let output = processor.render(input, settings: settings) else {
        health.recordPoolExhausted(); return
    }
    emit(output, at: now)
    health.recordFrame(renderNanoseconds: DispatchTime.now().uptimeNanoseconds - started,
                       overlayAge: input.overlay.map { now - $0.hostTime },
                       maskAge: input.mask.map { now - $0.capturedAt })
}

private func emit(_ buffer: CVPixelBuffer, at hostTime: CMTime) {
    // identical to 1.8: duration = frameDuration, PTS = hostTime, formatDescription from CamCycleConstants
    sink.send(sampleBuffer)
    relay.enqueue(buffer, hostTime: hostTime, formatDescription: description)
}
```

The ticker handler: `guard settingsSlot.peek().beRightBack.active, sink.state == .connected || relay.isActive`, then `emit(processor.beRightBackFrame(settings.beRightBack), at: now)` and `health.recordFrame(renderNanoseconds: 0, …)`.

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
| Overlay camera frame | AVFoundation | `overlaySlot` (one) + the processor during one render | replaced by the next overlay frame, or `overlaySlot.store(nil)` on disable/pause/device change |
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
- **Overlay stale**: the processor does not draw the inset when `now − overlay.hostTime > 1 s`; `pipelineStats.overlayFrameAge` drives "Overlay camera is not delivering video".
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
    var overlay = OverlayLayout()          // global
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
| `SelectedCameraUniqueID`, `ExcludedFromRotation`, `AutoSwitchInterval`, `AutoSwitchEnabled`, `ShortcutsWorkInGames` | as today | unchanged |
| `MirrorOutgoingImage` | Bool | **read-only** seed for cameras without a preset |
| `GlobalEffectSettings` | JSON `EffectSettings` (without `camera` and transients) | new |
| `CameraPresets` | JSON `[String: CameraPreset]` keyed by `AVCaptureDevice.uniqueID` | new |
| `BeRightBackImageBookmark` | `Data` | new |
| `ShortcutBindings` | JSON `ShortcutBindings` | new (Step 3) |
| `StartHidden` | Bool, default false | new |
| `AppearanceFollowsSystem` | Bool, default false (dark) | new |
| `PreviewCollapsed` | Bool, default false | new |
| `LastSection` | Int (`AppSection.rawValue`) | new |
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

`resetEffects()` resets `color`, `blur` (strength, quality, enabled, reducedTo), `nameTag`, and removes the **current** camera's preset. Overlay layout and the BRB card are configuration, not effects; the Overlay pane and the BRB editor each have their own small Reset.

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
    static func insetRect(layout: OverlayLayout, safeArea: CGRect, output: CGRect, margin: CGFloat = 24) -> CGRect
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

The same `framing` transform, with the same `output`, is applied to the segmentation mask (after scaling the mask from Vision's size to `sourceExtent`), so mask and image can never desynchronise. The overlay inset uses `framing(sourceExtent: overlayExtent, preset: overlayCameraPreset, output: insetRect)` — the overlay camera's own rotation/mirror/zoom apply inside the inset.

---

## 8. `FrameProcessor` — the effects chain

```swift
struct OverlayFrame { let buffer: CVPixelBuffer; let hostTime: CMTime }
struct MaskSample { let current: CVPixelBuffer; let previous: CVPixelBuffer?; let capturedAt: CMTime; let size: CGSize }
struct FrameInput { let source: CVPixelBuffer; let overlay: OverlayFrame?; let mask: MaskSample?; let now: CMTime }

final class FrameProcessor {                      // processing-queue confined
    init()
    var overlayCameraPreset = CameraPreset()      // set by CaptureEngine.apply, used for the inset
    var beRightBackImage: CGImage?                // set by CaptureEngine.setBeRightBackImage; invalidates the card cache
    func render(_ input: FrameInput, settings: EffectSettings) -> CVPixelBuffer?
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
5. **Overlay inset** (when `overlay.enabled`, an overlay frame exists, and `now − hostTime < 1 s`): `CIImage(cvPixelBuffer:)` → framing into `insetRect(layout:safeArea:output:)` with `overlayCameraPreset` → `cropped(to: insetRect)` → masked by the cached rounded-rect mask (`CIBlendWithMask` over the base) → cached border ring `sourceOver`.
6. **Name tag**: cached `CIImage` from `CardRenderer.nameTag(_:)` composited at `FrameGeometry.tagOrigin(position:tagSize:safeArea:output:)`.
7. **Render**: `ciContext.render(image, to: destination, bounds: output, colorSpace: itur_709)` into a pool buffer tagged with `CamCycleConstants.attachColorMetadata` **before** rendering — exactly today's colour path, in fit mode too.

The preview guide is **not** a stage: it is SwiftUI chrome in `PreviewPanel` (§12.2) and never reaches the processor or the sink.

`CIContext(options: [.cacheIntermediates: false, .name: "CamCycle.pipeline"])` — created once; the preview does not render through CoreImage, and the segmenter renders nothing.

Caches (keyed by value equality, checked on the processing queue): safe rect ↔ `SafeArea`; name-tag image ↔ `NameTag`; inset mask and ring ↔ `(insetRect, cornerRadius, border)`; BRB buffer ↔ `(BeRightBackCard, ObjectIdentifier(beRightBackImage))`.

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
    var renderMilliseconds: Double      // EMA of processor.render wall time
    var segmentationMilliseconds: Double?
    var droppedByPool: Int
    var idleFrames: Int                 // camera frames that arrived while neither the sink nor the preview was consuming
    var overlayFrameAge: TimeInterval?  // nil when no overlay frame was consulted
    var maskAge: TimeInterval?          // nil when blur is off
    var lastFrameAge: TimeInterval      // since the last emit; > 2 s while live means "No frames"
}

final class PipelineHealth {
    func recordFrame(renderNanoseconds: UInt64, overlayAge: CMTime?, maskAge: CMTime?)
    func recordIdle()
    func recordPoolExhausted()
    func recordSegmentation(nanoseconds: UInt64)
    func snapshot() -> PipelineStats    // main thread, 1 Hz; resets the per-second counters
}
```

---

## 11. `CameraFeed` and `CaptureEngine`

```swift
final class CameraFeed: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    init(name: String, sessionQueueLabel: String, deliveryQueue: DispatchQueue,
         preferredPreset: AVCaptureSession.Preset?)
    var onFrame: ((CVPixelBuffer, CMTime) -> Void)?     // on deliveryQueue; set once before use(_:)
    func use(_ device: AVCaptureDevice?)                 // any thread → session queue; nil removes the input and stops
    func setPaused(_ paused: Bool)                       // stopped session = camera released
    func stop()
}
```
Behaviour is today's `CaptureEngine.use/setPaused/updateRunState` verbatim (420v requested, `alwaysDiscardsLateVideoFrames`, `beginConfiguration/commit`, `shouldRun = input != nil && !paused`). The overlay feed additionally sets `sessionPreset = .hd1280x720` when `canSetSessionPreset` says so.

```swift
final class CaptureEngine {                                   // main-thread API
    init(sink: VirtualCameraSink)
    var previewLayer: AVSampleBufferDisplayLayer { relay.layer }
    func requestAccess(_ completion: @escaping (Bool) -> Void) // unchanged
    func use(_ device: AVCaptureDevice?)                      // main feed
    func useOverlay(_ device: AVCaptureDevice?)               // overlay feed; nil releases the camera and clears overlaySlot
    func setPaused(_ paused: Bool)                            // both feeds
    func apply(_ settings: EffectSettings, overlayCameraPreset: CameraPreset)
    func setBeRightBackImage(_ image: CGImage?)
    func setPreviewActive(_ active: Bool)
    func snapshotStats() -> PipelineStats
    func stop()
}
```

`apply` stores into `settingsSlot` immediately, then on the processing queue: sets `processor.overlayCameraPreset`; compares old/new `beRightBack.active` to start/stop the `FrameTicker` (and `relay.flush()` on either transition so the last live frame is not left looking live; BRB start also calls `segmenter.clear()`); compares `blur.enabled`/`activeQuality` to call `segmenter.clear()`/`setQuality`. `setPaused(_:)` sets a processing-queue `isPaused` flag that `handleMainFrame` checks first, and on pause also dispatches `relay.flush()` and `overlaySlot.store(nil)` there, so a frame already in flight when the session stops can neither race the flush nor land in the preview after it. `use(_:)` on the main feed dispatches `segmenter.clear()`. `useOverlay(_:)` clears `overlaySlot` synchronously (the slot is a lock, not queue-confined) before switching the feed.

Overlay run state: the overlay feed runs only when `overlay.enabled && overlay device resolved && !paused`. BRB does **not** stop either feed (instant resume). Disabling the overlay, pausing, or the device disappearing releases the overlay camera (indicator off).

Selection rules (in `AppModel`, because they are about selection, not capture):

- The overlay picker never offers the main camera; `setOverlayCamera(device)` ignores `device == selectedCamera`.
- On `catalog.onSelectionChange(new)`: if `new.uniqueID == effects.overlay.cameraUniqueID`, set `overlay.cameraUniqueID = previousMainCameraID` (swap) and call `capture.useOverlay(previousDevice)`; then compose the preset and `capture.apply`, then `capture.use(new)`.
- `CameraCatalog.selectNext(skipping: Set<String>)` and `selectNextInRotation(skipping:)` receive `[overlayID]` when the overlay is enabled, so ⌃⌘0 and Auto-Switch never land on it.
- If the overlay device disconnects, `overlayCamera` becomes nil, the inset disappears and the Overlay pane says "not connected"; `cameraUniqueID` is kept and re-attached when the device returns.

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
- Accessibility: `accessibilityLabel("Live preview of the outgoing video")`, `accessibilityValue("\(fps) frames per second, \(stateDescription)")`; badges are text.

Activity: `MainWindowController` observes `NSWindow.didChangeOcclusionStateNotification`, `willMiniaturizeNotification`/`didDeminiaturizeNotification`, `willCloseNotification`, and `NSApplication.didHideNotification`/`didUnhideNotification`; `isActive = window.isVisible && occlusionState.contains(.visible) && !isMiniaturized && !NSApp.isHidden && !windowState.previewCollapsed` → `model.setPreviewActive(_:)`.

---

## 13. `AppModel` in 2.0

New published state. The ones written by the intents in `AppModel+Effects.swift` have internal setters — a `private(set)` cannot be written from an extension in another file — and are marked as such in `AppModel.swift`; everything else stays `private(set)`:

```swift
@Published var effects: EffectSettings                    // composed: presets[selected] + global + session flags
@Published var isMirrored: Bool                           // = effects.camera.isMirrored (kept for the menu)
@Published var isBeRightBack: Bool                        // = effects.beRightBack.active
@Published var overlayCamera: AVCaptureDevice?            // resolved device or nil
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
func setOverlayCamera(_ device: AVCaptureDevice?)
func resetOverlayLayout()
func setBeRightBack(_ active: Bool) / toggleBeRightBack()
func chooseBeRightBackImage(url: URL) / removeBeRightBackImage()
func setPreviewActive(_ active: Bool)
func reconnectVirtualCamera()                                   // sink.forceReconnect(reason: "user requested")
func setStartHidden(_:) / setFollowsSystemAppearance(_:)
func perform(_ action:)                                         // gains .toggleBeRightBack
```

`updateEffects` algorithm: copy → apply change → `clamped()` → if `blur.enabled` or `blur.quality` changed, clear `blur.reducedTo` → if unchanged return → publish → if the camera preset changed, `presets[selectedID] = next.camera` (or remove the entry when it equals the initial preset, so the legacy mirror seed keeps applying) and `store.savePresets(presets)` → `store.saveGlobal(next)` → `capture.apply(next, overlayCameraPreset: presets[overlayID] ?? initial)` → if `overlay.enabled` or `overlay.cameraUniqueID` changed, `syncOverlayFeed()`.

Internal helpers in the same file: `mainCameraChanged(to:)` (compose preset, swap with the overlay camera, `apply` → `use` → `syncOverlayFeed`), `syncOverlayFeed()` (resolves `overlayCamera` from the catalog and gives the overlay feed a device only while `overlay.enabled` and that camera is connected — also run when the camera list changes), `preset(for:)`, `initialPreset`, `overlayCameraPreset`, `overlaySkipSet`, `restoreBeRightBackImage()` (launch), `updateStatsSampling()` and the 1 Hz `sampleStats()` with the blur step-down policy.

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
| Camera | Pause/Resume Sharing, Be Right Back, Cycle to Next Camera, Auto-Switch, Mirror Image, Reset Effects, separator, cameras 1–9 (checkmark) — key equivalents from the shortcut table |
| View | the seven sections ⌘1–⌘7, Toggle Preview |
| Window | Minimize ⌘M, Zoom, Open CamCycle, Bring All to Front |

Global hot keys and menu key equivalents share combos on purpose: Carbon (or the tap) consumes the keystroke first, so there is no double fire; if a global registration fails the menu item still works while CamCycle is frontmost.

`MainMenu` itself needed no Step 3 change: the Camera menu's items are produced by `StatusMenuBuilder.cameraMenuItems()` on open, and every other key equivalent in the main menu is a fixed in-app key. `StatusMenuBuilder.action(_:_:shortcut:)` takes a `ShortcutAction` and asks `model.menuKeyEquivalent(for:)`; the fixed `⌘,` and `⌘Q` use the `key:modifiers:` overload.

### 14.5 Status item and Dock menu (`StatusMenuBuilder`)

```swift
struct StatusMenuBuilder {
    init(model: AppModel, target: AppDelegate)
    func statusMenu() -> NSMenu
    func dockMenu() -> NSMenu
    func cameraMenuItems() -> [NSMenuItem]
}
```
The status menu reproduces today's items and order, plus **Open CamCycle** directly under the headline, **Be Right Back** (checkmark, ⌃⌘B) directly under Pause, and (2.1) a **Safe Area: …** submenu under Mirror Image with Widescreen / 4:3 / Square (checkmark on the current one; `AppDelegate.setSafeArea(_:)` reads the `SafeArea` raw value from `representedObject`). The Auto-Switch "shortcut beside whichever item the toggle would perform" logic is preserved. Key equivalents come from the static labels in Step 2 and from `KeyComboFormatter` in Step 3.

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

| Group | Section | Symbol | ⌘ | Raw value |
| --- | --- | --- | --- | --- |
| OUTPUT | Preview & Cameras (default) | `video.fill` | ⌘1 | 1 |
| | Effects | `wand.and.stars` | ⌘2 | 2 |
| | Overlay | `pip` | ⌘3 | 3 |
| AUTOMATION | Auto-Switch | `arrow.triangle.2.circlepath` | ⌘4 | 4 |
| | Shortcuts | `keyboard` | ⌘5 | 5 |
| SYSTEM | Extension & Status | `puzzlepiece.extension` | ⌘6 | 6 |
| | Preferences | `gearshape` | ⌘7 | 7 |

Step 2 ships the enum with all seven sections and a pane for each. Raw values are fixed so `LastSection` never moves.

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
| Overlay not delivering | Overlay pane hint | — |
| Shortcut conflict / not registrable | inline text under the recorder; amber sidebar dot | "In use by another app" |
| Auto-Switch running | footer "Next switch in 12 s"; pane countdown | — |

No modal alerts for state; alerts remain only for the Remove-extension confirmation and the Accessibility explanation, as sheets.

### 15.6 Panes

**Preview & Cameras** (default) — Card *Cameras*: one row per camera: accent selection dot, type glyph (built-in / external / Continuity / Desk View), name, tags `main` / `overlay`, a "sliders" glyph when `!preset.isDefault` (tooltip "Custom zoom, rotation or mirror"), "In rotation" checkbox, `KbdChip` with the shortcut. Click or Return selects; selecting while paused resumes (existing semantics). Empty states: *No cameras found* with a Continuity Camera hint; access-denied banner. Card *Be Right Back* (`BeRightBackEditor`, Step 3): toggle "Show the Be Right Back card" (⌃⌘B); segmented Solid colour / Image; `ColorPicker`, Title, Subtitle; image: 96 pt thumbnail, **Choose Image…**, **Remove**; footnote "Your camera stays on so coming back is instant. To turn the camera light off, use Pause." In Step 2 the card holds only the toggle and footnote.

**Effects** (header action *Reset effects*) — Card *Framing* (2.1, first): Safe area segmented Widescreen / 4:3 / Square with a per-choice note naming Slack (square) and Meet/Zoom tiles (4:3); *Show guide in preview* toggle; *Keep the whole picture inside the safe area* toggle; *Sides* Blurred / Black shown only while fit is active; the two toggles are disabled at Widescreen; own *Reset* (the safe area is configuration, like the overlay layout, and is not touched by *Reset effects*). The Name tag card's Position row and the Overlay pane's Inset card each carry a one-line note that positions are relative to the safe area when one is set. Card *Framing — saved for {camera}*: Zoom 1.0–4.0× with value, Pan H / Pan V (enabled per axis by `panTravel`, hint "Zoom in to pan" otherwise), Rotation segmented 0/90/180/270, Fit/Fill segmented when sideways, Mirror, *Reset this camera*. Card *Colour*: Brightness, Contrast, Saturation, Warmth, Sharpness `ValueSlider`s with numeric values and a per-row reset glyph on hover. Card *Background blur*: toggle, Strength, Quality segmented Fast/Balanced/Accurate with a one-line cost note, segmentation ms readout, reduced/stalled hints, privacy line "Runs on-device with Vision. Nothing leaves your Mac." Card *Name tag*: toggle, Title, Subtitle, Position 3×2 grid picker, Style Pill/Bar.

**Overlay** — Card *Overlay camera*: toggle "Show a second camera", camera popup (main camera listed disabled with "(main)"), Corner 2×2 grid, Size 15–40 %, Corner radius 0–24, Border toggle + width 2–6 + colour, info line "If you switch the main camera to this one, the two swap. Auto-Switch skips it.", not-connected hint, *Reset*. Fewer than two cameras → empty state.

**Auto-Switch** — Card *Rotation*: toggle (⌃⌘A) with "Next switch in N s" (from `nextAutoSwitchDate`, ticked by a 1 Hz timer only while running), interval chips (5 s · 10 s · 15 s · 30 s · 1 m · 2 m · 5 m). Card *Cameras in rotation*: checklist; footnote on the all-excluded fallback.

**Shortcuts** (header action *Restore defaults*) — Card *Global shortcuts*: rows for Camera 1…9, Cycle, Auto-Switch, Pause, Be Right Back — action, description, `ShortcutRecorder` (Step 3; `KbdChip` read-only in Step 2), reset glyph when non-default, inline validation text, "In use by another app" state. Card *Games*: "Shortcuts work in games" toggle, Accessibility status and button, the existing explanation text from `Dialogs`. Card *In the app*: ⌘, Preferences · ⌘1–⌘7 sections · ⌘W close.

**Extension & Status** — Card *Camera extension*: coloured status bar, `statusHeadline`, `extensionDescription`, failure line, primary button (Install / Update to 1.7 / Reinstall), *Remove…*, *Open Camera Extensions Settings…*, three-step checklist (1 Install · 2 Approve in System Settings · 3 Pick "CamCycle" in your app — step 3 checked when `sinkState == .connected`). Card *Virtual camera*: `feedDescription`, installed vs bundled versions, **Reconnect**. Card *Camera access*: state + *Open Privacy Settings…*. Card *Diagnostics*: fps, render ms, segmentation ms, dropped; **Copy diagnostic summary** (versions, extension status, sink state, selected/overlay cameras, effects on/off → pasteboard).

**Preferences** — *Appearance*: Follow system appearance. *Startup*: Open at Login; Start hidden ("CamCycle stays in the Dock and menu bar; the window opens when you click the Dock icon."). *Effects*: Reset effects. *About*: app 2.1 (build), bundled extension 1.7, licence.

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
    var title: String; var detail: String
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

- `MARKETING_VERSION = 2.1` (2.0 in the original 2.0 release) and `CURRENT_PROJECT_VERSION = 3` in `F1000001000000000000001` and `F1000002000000000000001` (project level). The extension's `F1000005…`/`F1000006…` keep `MARKETING_VERSION = 1.7`, `CURRENT_PROJECT_VERSION = 2` — the safe area lives entirely on the app side of the sink.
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
- `grep -n MARKETING_VERSION CamCycle.xcodeproj/project.pbxproj` → `2.1` twice (project), `1.7` twice (extension).
- `plutil -extract LSUIElement raw CamCycle/Info.plist` fails (key absent).
- PBX IDs unique: `grep -oE '^\s+[A-G][0-9A-F]{22}' CamCycle.xcodeproj/project.pbxproj | sort | uniq -d` → empty. Every new `.swift` appears exactly once in `PBXFileReference`, once in `PBXBuildFile`, once in a group, once in `E0000001000000000000001`.
- Legacy UserDefaults keys still present by name (grep each of the six).
- Icon: all ten PNGs exist with the right pixel sizes (`sips -g pixelWidth -g pixelHeight`); after the build, `plutil -p <built app>/Contents/Info.plist | grep -i icon` shows `CFBundleIconName`/`CFBundleIconFile`.

### 19.5 Manual acceptance plan for the user (goes in the README)

1. Launch → window opens, Dock icon, ⌘Tab presence. 2. Close the window → app stays; Dock click reopens at the same section and frame. 3. Start hidden on → relaunch → no window; Dock click opens it. 4. Preview shows LIVE 30 fps and matches Zoom/Meet frame-for-frame (turn on the name tag as a reference). 5. Each effect, then Reset effects; per-camera zoom restored after switching cameras. 6. Blur Balanced ≥ 25 fps on Apple silicon (fps badge); Fast/Accurate; the "reduced" hint if it steps down. 7. Overlay corners/sizes; swap via ⌃⌘n and via a click; Auto-Switch and ⌃⌘0 skip the overlay camera. 8. BRB: camera light stays on, resume is instant, image card, Pause + BRB shows the card. 9. Rebind ⌃⌘P to ⌥⌘P → chips update everywhere, old combo does nothing, game mode honours the new one, duplicate and modifier-less combos are rejected. 10. Extension update path (older installed) still offers Update and reconnects; Reconnect button. 11. Reduce Motion, VoiceOver over sidebar/preview/sliders/recorders, Follow system appearance. 12. ⌘Q releases the cameras.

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
- **Overlay session on USB-bandwidth-limited hubs or Intel Macs** may fail to add its input; the feed logs, the inset is not drawn, and the pane shows the overlay as unavailable. Hot-unplug paths cannot be exercised here.
- **Hand-edited pbxproj** (37 additions, 2 removals, 3 groups): `plutil -lint` catches syntax, not orphans; the per-step build is the real check, together with the uniqueness grep.
- **Carbon registration of a combo another app owns** fails silently at the OS level; it is now surfaced as `unavailable` and the menu item still works while CamCycle is frontmost.
- **Per-camera mirror migration**: a user who had mirror on keeps it on every camera (seeded), but toggling mirror now affects only the selected camera; the Framing card subtitle makes the scope explicit.
- **`DisplayImmediately` preview**: if a renderer enters `.failed` on some GPUs the relay flushes and continues; the manual plan covers it.
