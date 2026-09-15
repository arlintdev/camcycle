# CamCycle

A macOS app that gives you a global keyboard shortcut to switch which camera
your video apps are using — with a live preview of what they receive, effects
applied before the frame leaves your Mac, up to three cameras as
picture-in-picture layers, and a menu bar item for when the window is closed.

macOS has no system-wide "current camera" setting — Zoom, Meet, FaceTime and the
rest each pick a device themselves, and changing it means digging through that
app's settings mid-call. CamCycle installs a virtual camera named **CamCycle**.
You select it once in each app; after that a keystroke decides which physical
camera is actually feeding it, and every app follows along with no
reconfiguration.

## Shortcuts

| Keys | Action |
| --- | --- |
| `⌃⌘1` … `⌃⌘9` | Switch to camera 1–9, in the order shown in the menu |
| `⌃⌘0` | Cycle to the next camera |
| `⌃⌘A` | Start or stop auto-switching |
| `⌃⌘P` | Pause sharing — release every camera |
| `⌃⌘B` | Be Right Back — send your card instead of video |
| `⌘,` | Open Preferences in the CamCycle window |
| `⌘1` … `⌘6` | Jump to a section of the window, in sidebar order |
| `⌥⌘P` | Collapse or expand the preview |

The `⌃⌘` shortcuts are global and those are only the defaults. In the
**Shortcuts** section, click any shortcut to record a new one: hold the
modifiers, press the key, and it takes effect everywhere at once — the menu
bar, the Dock menu, the window and the game-mode event tap all read the same
table. Escape cancels a recording and Delete restores that shortcut's default;
**Restore defaults** in the section header puts the whole table back.

A shortcut has to include Control, Option or Command — Shift alone is a typed
character — and no two actions can share one; the recorder says which action
already has it. `⌘Q`, `⌘W`, `⌘H`, `⌘Tab` and `⌘Space` are refused because macOS
or the app menu needs them. If another app registered a combination before
CamCycle, the row says *In use by another app* and the Shortcuts section gets
an amber dot; the menu item still works while CamCycle is in front, and
recording a different combination fixes it.

The `⌘` shortcuts work whenever the CamCycle window is in front.

## Install

Requires macOS 14 or later, Apple silicon or Intel.

1. Download the `.dmg` from [Releases](https://github.com/arlintdev/camcycle/releases).
2. Drag **CamCycle** into `/Applications`. This is not optional — macOS refuses
   to activate a camera extension that lives anywhere else.
3. Launch it, allow camera access, then press **Install…** on the banner in the
   window (or choose **Install Camera Extension…** from the menu bar item).
4. Approve it in System Settings ▸ General ▸ Login Items & Extensions ▸ Camera
   Extensions. The toggle can look like it did nothing; the window's
   **Extension & Status** section shows the real state.
5. Pick **CamCycle** as the camera in whatever app you use.

The status line — top of the menu bar menu, and the first card of *Extension &
Status* — asks `sysextd` rather than guessing from whether the virtual camera
is visible, so it is right during a reinstall and while approval is pending
too: *not installed*, *approve CamCycle in System Settings*, *installed but not
receiving video*, *feeding "CamCycle" from …*, *paused*, *Be Right Back*,
*turned off in System Settings*, or *removed when you restart the Mac*. When
the copy macOS is running is older than the one inside the app — after
updating the app, say — the install button becomes **Update Camera Extension
to …** and the card names both versions.

## The window

CamCycle lives in the Dock and in the menu bar. The window opens at launch
(unless *Start hidden* is on in Preferences), closing it leaves CamCycle
running, clicking the Dock icon or **Open CamCycle** in the menu bar brings it
back, and **Quit** (`⌘Q`) releases the cameras and exits.

The sidebar has six sections; every one keeps the **live preview** pinned at
the top.

- **Preview & Cameras** — where the shot is built. One row per camera with a
  **Main / Overlay / Off** role control, its shortcut and rotation membership;
  a row opens to that camera's own controls (zoom, pan, rotation and mirror
  for the main camera; position, size, rotation, mirror, corner radius and
  border for an overlay). Overlays are dragged into place on the preview and
  nudged with the arrow keys; ↑/↓ on a row changes which overlay draws on top.
- **Effects** — the safe area for apps that crop; brightness, contrast,
  saturation, warmth and sharpness; background blur; a name tag; the **Be
  Right Back** card editor.
- **Auto-Switch** — the rotation timer and its members.
- **Shortcuts** — the global table with a recorder per shortcut, and
  *Shortcuts work in games*.
- **Extension & Status** — install / update / remove the camera extension, an
  install checklist, the virtual camera's state, camera access and diagnostics
  with a one-click summary for bug reports.
- **Preferences** — *Follow system appearance* (the dark look is the default),
  *Open at Login*, *Start hidden*, *Reset effects*.

The menu bar item, the Dock menu and the window read the same model, so they
always agree. The sidebar footer shows what is going out right now with
**Pause** and **Be Right Back** one click away.

## Live preview

The preview shows the frame that is actually going out — the same 1280×720
buffer the virtual camera receives, not a second capture and not a second
render — so what you see is what Zoom sees, effects and all. It carries a
`LIVE · 30 fps` badge (amber *No frames* if the camera goes quiet), *PAUSED*
and *BRB* states, a chip that says *Not reaching other apps* until the
extension is fed, and quick buttons for Pause, Be Right Back, Mirror and Blur.
`⌥⌘P` collapses it to a one-line strip.

The preview is also where the shot is arranged by hand: drag an overlay inset
to move it (it snaps to the edges of the safe area and shows a thin accent
outline while it moves), and drag anywhere else to pan a zoomed-in main
picture. An overlay that is off because its camera became the main camera is
named by an *Overlay N off* chip next to the LIVE badge.

It costs nothing while the window is hidden, minimised, covered or collapsed:
the pipeline stops handing frames to it altogether.

## Effects

Everything here is applied inside CamCycle, before the frame reaches the
virtual camera, so it works in every app without that app knowing. The
per-camera framing (zoom, pan, rotation, mirror) is not here: it lives on each
camera's row on Preview & Cameras, under *Building the shot* below.

**Colour.** Brightness, contrast, saturation, warmth and sharpness, global.
At their defaults the colour stage is skipped entirely, so an untouched
CamCycle sends the camera's picture unchanged.

**Background blur.** Person segmentation from Apple's Vision framework, on
device, with a strength slider and three quality levels — *Fast*, *Balanced*
(the default) and *Accurate*. Segmentation runs on its own queue with at most
one request in flight; a frame that arrives while the previous mask is still
being computed is drawn with that previous mask rather than waiting, which is
what keeps the frame rate up. If rendering cannot hold 30 fps at the chosen
quality for three seconds running, CamCycle steps the quality down one level
and says so in the Effects section; it never switches blur off on its own.
Blur is opt-in per session — it starts off at every launch — while its
strength and quality are remembered.

**Name tag.** A lower-third with a title and optional subtitle, as a pill or a
bar with an accent stripe, in any corner or bottom-centre, drawn into the
outgoing video.

**Reset effects** (Effects header, Preferences, or the Camera menu) puts
colour, blur, the name tag and the current camera's framing back to their
defaults. The safe area below has its own Reset.

## Framing for Slack and other apps that crop

CamCycle always sends a 16:9 frame, but not every app shows all of it. Slack
shows a centred square — the middle 720×720 of the 1280×720 — and Meet and
Zoom gallery tiles often crop to 4:3. An overlay inset or a name tag anchored
to the corner of the full frame is cut off or half visible there.

The **Safe area** card at the top of the Effects section sets it:
*Widescreen* (the whole frame, the default), *4:3* (the centred 960×720) or
*Square* (the centred 720×720). It is global, remembered, and does three
things:

- **Anchoring.** Overlay insets and the name tag are placed relative to the
  safe area rather than the frame — its corners, its bottom-centre, its width
  for an inset's size percentage, and a dragged inset can go anywhere inside
  it but not outside — with the margins scaled to match, so what Slack shows
  is the layout you designed, only cropped. At *Widescreen* nothing moves: the
  output is identical to 2.0.
- **Guide.** With a safe area set, the live preview outlines it in the accent
  colour, dims everything outside it and labels it *Square (Slack)* or *4:3*, so
  you see exactly what the cropping app will show. *Show guide in preview*
  turns it off. The guide is window chrome only; it is never drawn into the
  outgoing video.
- **Fit mode.** *Keep the whole picture inside the safe area* aspect-fits the
  camera picture into the safe area instead of letting the app crop it, and
  fills the sides with either a blurred, darkened copy of the picture (the
  default) or black. It is off by default; when it is off only the anchoring
  and the guide change. Zoom and pan still work inside the fitted picture, and
  drag-to-pan follows.

The safe area can also be switched from the menu bar item (**Safe Area**), for
the moment a Slack call starts.

## Building the shot

**Preview & Cameras** is where the shot is put together. Every camera has one
row and one role — **Main**, **Overlay** or **Off** — and a row opens (click
it, or press Return with it focused) to the controls for that role. One row is
open at a time, and the window remembers which.

**The main camera.** Zoom 1×–4×, pan, rotation in 90° steps for a camera
mounted sideways or upside down (with *Fit* or *Fill* for the portrait
result), and mirror. These are remembered for each physical camera and come
back when it is the main camera again: the sideways-mounted camera wants its
rotation every time, the camera next to it does not. When zoomed in you can
drag the preview to pan. *Reset this camera* forgets one camera's framing;
other cameras keep theirs.

**Overlays.** Choosing *Overlay* on a row composites that camera as an inset
over the main picture — an iPhone's Desk View in the corner of your face
camera, say. Up to three; a fourth *Overlay* option is greyed out with a
tooltip saying so. Each overlay has:

- **Placement** — one of the four corners, or anywhere inside the safe area:
  drag the inset on the preview and it follows the pointer, snapping to the
  safe area's edges when it gets within a few points; the position picker
  then says *Custom*, and dropping it back in a corner names the corner
  again. With the row focused, the arrow keys nudge it by 1 % (5 % with
  Shift). Positions are relative to the safe area, so a shot arranged for
  Slack stays whole in Slack.
- **Size** — 15–40 % of the safe area's width, always 16:9.
- **Rotation and mirror** — per overlay, at zoom 1, so a sideways-mounted
  desk camera is upright in its inset. (An overlay migrated from 2.2 keeps
  the rotation and mirror its camera had, so the inset looks as it did; from
  then on the camera's main-role framing is no longer read for insets.)
- **Corner radius**, and an optional **border** with its width and colour.
- *Reset layer* puts all of that back; the camera and the slot stay.

Overlays draw in the order of their badge numbers — a higher number is on
top where two overlap — and ↑/↓ on a row (*Send backward* / *Bring forward*)
change that order.

macOS has no multi-camera session, so each overlay camera gets a capture
session of its own; the feeds meet on the way out, with the newest frame from
each overlay drawn over each main frame, in order. An overlay camera runs the
smallest 16:9 format that still has a pixel for every pixel of its inset —
640×360 for a quarter-width inset on most webcams rather than 720p — at 30
frames per second, which is what keeps three overlays from costing the frame
rate; the field of view and features like Center Stage are the ones the
camera had at 720p. A camera holds one role at
a time. Auto-Switch and `⌃⌘0` skip overlay cameras; if you select an overlay's
camera as the main one anyway — `⌃⌘n`, the menu, a click on *Main* — that
overlay is turned **off**, not moved: its badge dims, its row and an *Overlay N
off* chip on the preview say why, and choosing *Overlay* on that row again
once another camera is main brings it back exactly where it was. Turning an
overlay off, reordering, pausing, or unplugging the camera releases it, so its
indicator light goes out; an unplugged overlay's row says *not connected* and
offers *Remove* to free the slot, and it re-attaches on its own if the camera
comes back.

## Be Right Back

**Be Right Back** (`⌃⌘B`) replaces the outgoing video with a card — a solid
colour with your title and subtitle, or a picture you choose, scaled to fit —
while the camera keeps running, so coming back is instant. The picture is
remembered across launches; if the file has moved or gone, the card falls back
to the solid colour and the editor asks you to choose again.

It is different from **Pause**, which releases the cameras and turns the
indicator light off. The two combine: paused *and* Be Right Back sends the card
with no camera in use.

## Pausing

**Pause Sharing** (`⌃⌘P`) stops every capture session outright — the main
camera's and each overlay's. Every physical
camera is released, so the indicator light goes out and other apps can claim
the camera exclusively. The virtual camera stays published — apps that have
selected it keep working — and shows a placeholder card instead of video.

Resuming puts everything back, including a rotation that was running when you
paused. Choosing a camera while paused resumes automatically, since picking a
camera you cannot see would otherwise do nothing.

The extension also falls back to the placeholder on its own if frames stop
arriving for more than about a second and a half, without the sink being
closed. Without that a paused — or crashed — app would leave the last frame on
screen, which looks live and is worse than an obvious placeholder.

## Auto-switch

**Auto-Switch** rotates through your cameras on a timer — 5, 10, 15 or 30
seconds, or 1, 2 or 5 minutes — with a countdown to the next switch in the
window and the sidebar footer. Its section and its submenu list every camera
with a checkmark, so you can keep the rotation to the ones you actually use
and leave out, say, the Desk View cameras.

Membership is stored as exclusions, so a camera you plug in later joins the
rotation on its own. Excluding every camera falls back to rotating through all
of them rather than stranding the rotation with nothing to show.

Pressing `⌃⌘1`–`⌃⌘9` stops the rotation: an explicit choice should stick rather
than be overwritten a few seconds later.

## Shortcuts in full-screen games

Full-screen exclusive games capture the keyboard, so macOS never delivers the
shortcut to CamCycle. Two ways around it:

- **Set the game to borderless window mode.** The shortcuts start working with
  no extra permission. Try this first.
- **Turn on "Shortcuts Work in Games"** in the menu or the Shortcuts section.
  CamCycle then watches for the keystrokes directly with an event tap, which
  sees them before the game does.

The second option needs **Accessibility** access, and that grant is broad: an
app with it can see everything you type, in every app, including passwords.
CamCycle acts only on exact matches for the combinations in its shortcut
table — the same table the Shortcuts section shows — and passes everything
else through untouched, including held-key repeats of its own shortcuts; see
[`GameModeHotKeys.swift`](CamCycle/GameModeHotKeys.swift). The grant itself
does not know that. It is off by default and you should leave it off unless
you need it.

## Preferences

- **Follow system appearance** — off by default; CamCycle keeps its dark look
  whatever the system is set to. On, it follows light and dark with the
  system. Either way the window alone changes; the menus and dialogs keep the
  system look.
- **Open at Login** and **Start hidden** — with both on, CamCycle comes up in
  the Dock and menu bar with no window; the Dock icon opens it.
- The window remembers its size, position, the section you were in, whether
  the preview was collapsed and which camera row was open. Reduce Motion in
  System Settings turns off its animations.

## Privacy

CamCycle has no network code. Video never leaves your Mac: frames go from the
camera, through the app, into the virtual camera, and nowhere else. Background
blur runs on-device with Apple's Vision framework, in the app's own process.
Nothing is recorded, and there is no analytics or telemetry of any kind. The
one file CamCycle reads is the picture you choose for the Be Right Back card,
once, when you choose it and at launch.

## How it works

```
main camera ──────────────► CameraFeed ─┐
                                        ├─► FrameProcessor ──► sink stream ──► CamCycleExtension ──► source stream ──► Zoom / Meet / …
overlay cameras (up to 3) ► CameraFeed ─┘   (framing, colour,  (CoreMediaIO)   (virtual camera)
                            (one each)       blur, insets, tag)       │
  Vision person segmentation ────────────────────┘                    └──► preview (the same buffer, zero-copy)
```

- **CamCycleExtension** is a CoreMediaIO camera extension. It publishes the
  `CamCycle` device with two streams: a *source* stream that other apps read,
  and a *sink* stream that acts as a private inbox. It relays sink to source,
  and draws a placeholder card whenever nothing is feeding it. It is unchanged
  in 2.0.
- **CamCycle.app** captures the selected camera (and each overlay camera in a
  session of its own), runs each frame through the effects chain
  on one processing queue, renders the result as 1280×720 NV12 (`420v`,
  BT.709 video range), and enqueues it on the sink stream. The very same
  buffer is handed to the preview's display layer, so the preview is the
  output rather than a rendition of it.

Switching cameras is just swapping the `AVCaptureSession` input, so the
extension needs no control channel at all — it only ever sees video. There is
still exactly one hop between a camera frame and the sink: every stage runs
synchronously on the processing queue or hands its result over through a
latest-wins slot, and a slow render makes AVFoundation drop the next camera
frame rather than letting a backlog build. Segmentation is the exception by
design: it runs on its own queue, one request at a time, and the processor
uses whatever mask is newest.

With every effect at its default the chain is the single scale-and-render that
1.8 shipped; each stage is skipped outright when its settings are identity.

### What is stored

Everything lives in the app's UserDefaults; nothing is written elsewhere.

| Key | What |
| --- | --- |
| `SelectedCameraUniqueID`, `ExcludedFromRotation`, `AutoSwitchInterval`, `AutoSwitchEnabled`, `ShortcutsWorkInGames` | As in 1.x |
| `MirrorOutgoingImage` | The 1.x mirror switch, read once as the starting point for cameras that have no framing of their own |
| `GlobalEffectSettings` | Safe area and fit mode, colour, blur strength and quality, name tag, overlay layers, Be Right Back card (JSON). A 2.2 file's single overlay is read once as the first layer and written back in the new shape |
| `CameraPresets` | Zoom, pan, rotation and mirror per camera unique ID (JSON) |
| `BeRightBackImageBookmark` | A bookmark to the chosen picture |
| `ShortcutBindings` | The shortcut table, only while it differs from the defaults (JSON) |
| `StartHidden`, `AppearanceFollowsSystem`, `PreviewCollapsed`, `LastSection`, `ExpandedCameraID` | Window and startup preferences |

Whether blur is on and whether Be Right Back is showing are deliberately not
stored: both start off at every launch.

### Why NV12

The virtual camera advertises exactly one format, 1280×720 `420v` at 30 fps —
NV12, video range, tagged BT.709. It used to be BGRA, which is simpler to draw
into, but Chromium's macOS capture recognises only `420v`/`420f`, `yuvs`,
`2vuy` and MJPEG, and a device whose formats it does not recognise never
appears in its camera picker. That is Chrome, Slack, Discord and every other
Electron app. Real cameras expose `420v`, so it is also the format the app
asks the physical camera for, and CoreImage renders the finished frame
straight into it with no BGRA step. The extension's placeholder card is drawn
once with CoreGraphics and converted to NV12 with vImage, then reused.

### Guarding the sink

Only CamCycle.app may write to the sink; otherwise any process on the machine
could push frames into your outgoing video. Verifying that is more awkward than
it should be:

- `CMIOExtensionClient.signingID` is documented but comes back `nil` in practice.
- The proper check, `SecCodeCopyGuestWithAttributes` against a designated
  requirement, is denied to a sandboxed extension — it returns `100001`, which
  is macOS reporting `EPERM`.

So the extension falls back to the client's executable path, which must be
`/Applications/CamCycle.app/Contents/MacOS/CamCycle`. macOS already refuses to
activate the extension unless the app lives there, and writing to
`/Applications` needs admin rights, so spoofing it means already having more
access than this check protects. The signature check is still attempted first
and takes over automatically if a future macOS permits it.

## Building it yourself

Requires Xcode 26 and a paid Apple Developer account — system extensions must be
signed and notarized, so an unsigned local build will not load.

To build under your own account, change all of these together:

| Where | What |
| --- | --- |
| `project.pbxproj` | `DEVELOPMENT_TEAM` |
| `project.pbxproj` | `PRODUCT_BUNDLE_IDENTIFIER` for both targets |
| `CamCycleExtension.entitlements` | the app group, `$(TeamIdentifierPrefix)<your app bundle id>` |
| `Shared/CamCycleConstants.swift` | `teamIdentifier`, `appBundleIdentifier`, `appExecutablePath` |

The extension's `PRODUCT_NAME` must stay `$(PRODUCT_BUNDLE_IDENTIFIER)` — macOS
finds a system extension by file name, not by the identifier inside its
`Info.plist`.

**Build once from the Xcode GUI first.** Automatic signing needs a Mac
Development profile, that needs the machine registered in your team, and
`xcodebuild` will not register a device even with
`-allowProvisioningDeviceRegistration`. Only Xcode itself does that. After that,
command line builds work:

```bash
xcodebuild -project CamCycle.xcodeproj -scheme CamCycle -configuration Release \
  -destination 'generic/platform=macOS' -archivePath build/CamCycle.xcarchive \
  -allowProvisioningUpdates archive
```

Then export with the `developer-id` method and notarize.

The app icon is generated, not drawn by hand: `swift Scripts/make-icon.swift`
writes the ten PNGs and `Contents.json` into the asset catalog from
CoreGraphics paths, each size at its own pixel size.

### Versioning

The app and the extension are versioned separately on purpose. The project-level
`MARKETING_VERSION` is the app's; the `CamCycleExtension` target pins its own
`MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`. Bump the extension's only when
something under `CamCycleExtension/` or `Shared/` changes:

- `sysextd` compares marketing versions, not build numbers, and silently
  no-ops an activation request for a version it already has — so an extension
  change that is not accompanied by a bump never loads.
- Conversely, the app offers **Update** whenever the bundled extension is newer
  than the installed one. If the extension inherited the app's version, every
  app-only release would demand a pointless extension reinstall.

2.0 is an example of a release that changes only the app: the window, the
effects, the overlay and the shortcuts all live on the app side of the sink, so
the app moved from 1.8 to 2.0 while the extension stayed at 1.7 and needed no
new approval. 2.1 (the safe area) and 2.3 (layers) are others: the app moved
to 2.1 and then 2.3 while the extension stayed at 1.7 — three overlay sessions
and their compositing live entirely on the app side of the sink. The switch
from BGRA to NV12 before them was the other kind — the
extension's advertised format moved, so it went from 1.6 to 1.7 and the app
from 1.7 to 1.8.

### Reconnecting after an extension update

Replacing the extension starts a new process with new streams, but the old
device object ID can be reused, so "is my device still listed" is not a valid
liveness check. The app reconnects on any of three signals: the CoreMediaIO
device list changing, the installed extension version changing, or the
extension not draining the sink queue for two seconds. **Reconnect** in the
*Extension & Status* section forces it by hand.

### Debugging

```bash
systemextensionsctl list
log stream --predicate 'subsystem BEGINSWITH "dev.arlint.CamCycle"' --level debug
log show --last 5m --info --debug --predicate 'process == "sysextd"'
```

`sysextd` states the real reason for an extension failure almost verbatim, while
the error surfaced to the app is generic. Go there first.

The *Diagnostics* card shows frames per second, render time, segmentation time
and frames dropped for want of a buffer, and **Copy diagnostic summary** puts
versions, extension state, cameras, effects, the shortcut table and the
per-stage timing split on the pasteboard. The processor and the segmenter emit
`render` and `segment` signpost intervals under the `dev.arlint.CamCycle`
subsystem for Instruments, and once a second the pipeline logs where the last
second went — capture wait, graph, draw, emit, segmentation, overlay ages, pool
drops — at debug level:

```bash
log stream --predicate 'subsystem == "dev.arlint.CamCycle" AND category == "pipeline"' --level debug
```

Each overlay feed logs the camera format it chose at info level (`overlay 2:
… at 640×360 for a 320×180 inset`), so a frame-rate question starts with
whether the small formats were actually picked.

### Testing 2.0

The video path cannot be exercised by a build machine — the extension has to be
approved by a person — so this is the manual acceptance pass for a release:

1. Launch: the window opens, the Dock icon and `⌘Tab` entry are there.
2. Close the window: CamCycle keeps running; a Dock click reopens it at the
   same section and frame.
3. Turn on *Start hidden*, relaunch: no window; the Dock click opens it.
4. The preview shows `LIVE · 30 fps` and matches Zoom or Meet frame for frame
   (turn on the name tag as a reference).
5. Try each effect, then *Reset effects*; a per-camera zoom comes back after
   switching away and back.
6. Blur at *Balanced* holds at least 25 fps on Apple silicon (fps badge); try
   *Fast* and *Accurate*, and look for the *Reduced to …* hint if it steps down.
7. Layers: choose *Overlay* on a second camera — it appears bottom-right; on
   a third — bottom-left. Drag one anywhere and watch it snap to the safe
   rectangle's edges with the picker saying *Custom*; drop it in a corner and
   the picker names the corner. Set the safe area to *Square*: the guide
   appears, every inset and the name tag stay inside it and Slack's preview
   shows them whole; fit mode with blurred and black sides; back at
   *Widescreen* the picture is as before. Reorder with ↑/↓ and watch which
   overlay draws on top where they overlap; rotate and mirror a layer. Press
   `⌃⌘n` for an overlay's camera: that overlay turns off, its row and the
   preview chip say why, and Auto-Switch keeps skipping the other overlay;
   choose *Overlay* on it again once another camera is main. Unplug an
   overlay camera: its row says *not connected* and *Remove* frees the slot.
   Pause turns every camera light off and Resume brings every inset back. A
   fourth *Overlay* option is greyed with its tooltip. Arrow keys nudge a
   focused overlay row. Under Reduce Motion the row expansion and the drag
   outline switch without animating.
8. Be Right Back: the camera light stays on, resume is instant, the image card
   works, Pause plus Be Right Back still shows the card.
9. Rebind `⌃⌘P` to `⌥⌘P`: chips update everywhere, the old combination does
   nothing, game mode honours the new one, duplicate and modifier-less
   combinations are rejected, *Restore defaults* undoes it.
10. With an older extension installed the app still offers *Update* and
    reconnects afterwards; *Reconnect* works.
11. Reduce Motion, VoiceOver over the sidebar, preview, sliders and recorders,
    and *Follow system appearance*.
12. `⌘Q` releases the cameras.

## Layout

| Path | What it is |
| --- | --- |
| `CamCycle/CamCycleApp.swift` | AppKit entry point |
| `CamCycle/AppDelegate.swift` | Lifecycle, status item, Dock menu, the main window |
| `CamCycle/AppModel.swift`, `AppModel+Effects.swift`, `AppModel+Layers.swift`, `AppModel+Shortcuts.swift` | The one source of truth: owns every component, publishes state, takes intents |
| `CamCycle/Window/` | Theme tokens, components, window controller, menus, sidebar, preview panel with its inset handles, the camera row and the six panes |
| `CamCycle/Pipeline/` | Effect settings and persistence, the effects chain, segmentation, preview relay, camera feeds |
| `CamCycle/Shortcuts/` | Key combos, the persisted shortcut table, symbol formatting, the recorder |
| `CamCycle/Dialogs.swift` | Alerts the menus and window share |
| `CamCycle/SystemSettingsPane.swift` | Deep links into System Settings |
| `CamCycle/CameraCatalog.swift` | Device discovery, selection, rotation membership |
| `CamCycle/CaptureEngine.swift` | Pipeline coordinator: feeds → effects → sink and preview |
| `CamCycle/VirtualCameraSink.swift` | CoreMediaIO client for the sink stream |
| `CamCycle/HotKeyManager.swift` | Global shortcuts via Carbon; owns the shortcut table |
| `CamCycle/GameModeHotKeys.swift` | Event tap fallback for full-screen games |
| `CamCycle/AutoSwitcher.swift` | Timed rotation between the enabled cameras |
| `CamCycle/SystemExtensionManager.swift` | Install / remove the extension |
| `CamCycle/ExtensionStatusMonitor.swift` | Asks `sysextd` what is installed, approved or pending, and whether it is out of date |
| `Scripts/make-icon.swift` | Draws the app icon set (`swift Scripts/make-icon.swift`) |
| `CamCycleExtension/` | The virtual camera itself |
| `Shared/` | Constants both targets compile |

## License

Proprietary. Source is available to read; the official release binaries may be
used personally or internally. Copying, modifying, or redistributing the code
requires written permission. See [LICENSE](LICENSE).
