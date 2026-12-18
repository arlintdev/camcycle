<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="CamCycle icon">
</p>

<h1 align="center">CamCycle</h1>

<p align="center">
  <b>One virtual camera for every video app. A keystroke decides what it shows.</b>
</p>

<p align="center">
  <a href="https://github.com/arlintdev/camcycle/releases/latest"><img src="https://img.shields.io/github/v/release/arlintdev/camcycle?label=download&color=4c6ef5" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-555" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Apple%20silicon%20%2B%20Intel-universal-555" alt="Universal">
  <img src="https://img.shields.io/badge/notarized-Developer%20ID-2f9e44" alt="Notarized">
</p>

<p align="center">
  <img src="docs/images/demo.gif" width="640" alt="An overlay camera moving between corners of the live preview, then background blur turning on and off">
</p>

macOS has no system-wide "current camera" setting. Zoom, Meet, FaceTime and
the rest each pick a device themselves, and changing it means digging through
that app's settings mid-call. CamCycle installs a virtual camera named
**CamCycle**. You select it once in each app. After that, a keystroke decides
which camera, display or window feeds it, and every app follows along with no
reconfiguration.

- **Switch sources from anywhere.** `⌃⌘1`–`⌃⌘9` pick a source and `⌃⌘0` cycles
  to the next. You can rebind them all, and they also work in games.
- **Build a shot.** Up to three cameras, displays or windows as
  picture-in-picture overlays. Drag them on the preview and frame each one.
- **Effects before the frame leaves your Mac.** Colour, on-device background
  blur, a name tag, and a safe area for apps that crop to 4:3 or square.
- **Share your screen as a camera.** Use a display or a single window as the
  main picture or as an overlay.
- **Be Right Back and Pause.** Send a card instead of video, or release every
  camera with one key.
- **Standing by.** When no app is watching, CamCycle releases every camera
  and the light goes off.
- **Auto-Switch.** Rotate through your sources on a timer.
- **No network code.** Video goes camera → CamCycle → virtual camera and
  nowhere else.

<p align="center">
  <a href="https://github.com/arlintdev/camcycle/releases/latest"><b>Download the latest release ↓</b></a>
</p>

## A look around

<table>
  <tr>
    <td width="50%"><img src="docs/images/preview.png" alt="Preview & Sources: the live preview with an overlay, and a row per source with Main / Overlay / Off"></td>
    <td width="50%"><img src="docs/images/effects.png" alt="Effects: safe area, colour sliders and background blur"></td>
  </tr>
  <tr>
    <td align="center"><b>Preview &amp; Sources</b>: build the shot from cameras, displays and windows</td>
    <td align="center"><b>Effects</b>: safe area, colour, blur, name tag, Be Right Back</td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/shortcuts.png" alt="Shortcuts: a table of global shortcuts, each one recordable"></td>
    <td width="50%"><img src="docs/images/auto-switch.png" alt="Auto-Switch: interval and which sources are in the rotation"></td>
  </tr>
  <tr>
    <td align="center"><b>Shortcuts</b>: click any one to record a new combination</td>
    <td align="center"><b>Auto-Switch</b>: a timer, and which sources it visits</td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/extension.png" alt="Extension & Status: install state, version and permissions"></td>
    <td width="50%" valign="top">
      <br>
      <b>Extension &amp; Status</b>: whether the camera extension is installed,
      approved and receiving video, which version is running, and camera and
      Screen Recording access, each with a button that fixes it.
    </td>
  </tr>
</table>

## Shortcuts

| Keys | Action |
| --- | --- |
| `⌃⌘1` … `⌃⌘9` | Switch to source 1–9, in the order shown in the menu |
| `⌃⌘0` | Cycle to the next source |
| `⌃⌘A` | Start or stop auto-switching |
| `⌃⌘P` | Pause sharing — release every camera and screen |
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

1. Download the `.dmg` from the [latest release](https://github.com/arlintdev/camcycle/releases/latest).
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

- **Preview & Sources** — where the shot is built. One row per source —
  every camera, every connected display, and the windows or apps you have
  chosen — with a **Main / Overlay / Off** role control, its shortcut and
  rotation membership; a row opens to that source's own controls (zoom, pan,
  rotation and mirror for the main picture; position, size, rotation, mirror,
  corner radius and border for an overlay; *Show cursor* for a screen).
  Overlays are dragged into place on the preview and nudged with the arrow
  keys; ↑/↓ on a row changes which overlay draws on top. The last row,
  **Choose a window or app…**, opens the system picker.
- **Effects** — the safe area for apps that crop; brightness, contrast,
  saturation, warmth and sharpness; background blur; a name tag; the **Be
  Right Back** card editor.
- **Auto-Switch** — the rotation timer and its members.
- **Shortcuts** — the global table with a recorder per shortcut, and
  *Shortcuts work in games*.
- **Extension & Status** — install / update / remove the camera extension, an
  install checklist, the virtual camera's state, camera access, Screen
  Recording access and diagnostics with a one-click summary for bug reports.
- **Preferences** — *Follow system appearance* (the dark look is the default),
  *Open at Login*, *Start hidden*, *Reset effects*.

The menu bar item, the Dock menu and the window read the same model, so they
always agree. The sidebar footer shows what is going out right now with
**Pause** and **Be Right Back** one click away.

## Live preview

The preview shows the frame that is actually going out — the same 1280×720
buffer the virtual camera receives, not a second capture and not a second
render — so what you see is what Zoom sees, effects and all. It carries a
`LIVE · 30 fps` badge (amber *No frames* if the source goes quiet), *PAUSED*
and *BRB* states, a chip that says *Not reaching other apps* until the
extension is fed, and quick buttons for Pause, Be Right Back, Mirror and Blur.
`⌥⌘P` collapses it to a one-line strip.

The preview is also where the shot is arranged by hand: drag an overlay inset
to move it (it snaps to the edges of the safe area and shows a thin accent
outline while it moves), and drag anywhere else to pan a zoomed-in main
picture. An overlay that is off because its source became the main source is
named by an *Overlay N off* chip next to the LIVE badge.

It costs nothing while the window is hidden, minimised, covered or collapsed:
the pipeline stops handing frames to it altogether.

## Effects

Everything here is applied inside CamCycle, before the frame reaches the
virtual camera, so it works in every app without that app knowing. The
per-source framing (zoom, pan, rotation, mirror) is not here: it lives on each
source's row on Preview & Sources, under *Building the shot* below.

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

**Reset effects** (Effects header, Preferences, or the Source menu) puts
colour, blur, the name tag and the main source's framing back to their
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

**Preview & Sources** is where the shot is put together. Every source — a
camera, a connected display, or a window or app you have chosen — has one row
and one role — **Main**, **Overlay** or **Off** — and a row opens (click it,
or press Return with it focused) to the controls for that role. One row is
open at a time, and the window remembers which. The rest of this section
speaks of cameras; a display or window behaves the same way in every role,
with the differences under *Share your screen as a source* below.

**The main picture.** Zoom 1×–4×, pan, rotation in 90° steps for a camera
mounted sideways or upside down (with *Fit* or *Fill* for the portrait
result), and mirror. These are remembered for each source and come back when
it is the main source again: the sideways-mounted camera wants its rotation
every time, the camera next to it does not. When zoomed in you can drag the
preview to pan. *Reset this source* forgets one source's framing; the others
keep theirs.

**Overlays.** Choosing *Overlay* on a row composites that source as an inset
over the main picture — an iPhone's Desk View in the corner of your face
camera, say, or the slides on your second display. Up to three; a fourth
*Overlay* option is greyed out with a tooltip saying so. Each overlay has:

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
- *Reset layer* puts all of that back; the source and the slot stay.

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
camera had at 720p. A source holds one role at
a time. Auto-Switch and `⌃⌘0` skip overlay sources; if you select an overlay's
source as the main one anyway — `⌃⌘n`, the menu, a click on *Main* — that
overlay is turned **off**, not moved: its badge dims, its row and an *Overlay N
off* chip on the preview say why, and choosing *Overlay* on that row again
once another source is main brings it back exactly where it was. Turning an
overlay off, reordering, pausing, or unplugging the camera releases it, so its
indicator light goes out; an unplugged overlay's row says *not connected* and
offers *Remove* to free the slot, and it re-attaches on its own if the camera
comes back.

## Share your screen as a source

A display or a window is one of the sources: it can be the main picture, or
any of the three overlays, and it is framed, placed and dragged exactly like a
camera.

- **Displays are listed automatically** — *Display 1* for the built-in panel,
  *Display 2 (Studio Display)* for an external one — after the cameras on
  Preview & Sources, in the menus and in the Auto-Switch list, before any
  permission is granted. Nothing is captured until you give one a role.
- **Choose a window or app…**, the last row on Preview & Sources, opens the
  system's own picker (macOS 15.2 or later; earlier releases say so on the row
  and still share displays). The row adds the choice with no role; its
  **Main…** and **Overlay…** chips give it one straight away. CamCycle never
  lists other apps' window titles itself. A chosen window is remembered across
  launches by its app and title and re-attached when it is found again; if
  the window closes or the app quits, its row says *window not found* or *app
  not running* and offers **Choose again…** and **Remove**, and its layer
  keeps its slot, placement and framing in the meantime. A window or app you
  no longer want can be forgotten any time from its row's context menu
  (**Remove source**), or with the trash button on a row that has no role.
- **Framing** is the same preset a camera gets: zoom into the part of the
  screen that matters, pan where the aspect leaves room (a 16:10 display in a
  16:9 frame pans up and down), rotate, mirror. A window is scaled into its
  stream whole, with black where it does not fill the frame.
- **Show cursor**, in a screen row's expanded controls, draws the pointer
  into the picture. It is on by default and applied to a running stream
  without restarting it.
- **Screens stay out of Auto-Switch and `⌃⌘0` until you tick them**, in the
  row's *In rotation* box or the Auto-Switch list, and a lost main camera
  never falls back to a display. A timer should never put your desktop on the
  air unasked. Ticking a screen asks for Screen Recording if it has not been
  granted, and the rotation skips the screen until it is, rather than going
  dark for an interval.
- **A still screen keeps going out.** A shared display delivers a frame only
  when something on it changes, so CamCycle holds the last frame and keeps
  sending it at 30 fps: a slide that has not moved for a minute is still on
  the call, and the LIVE badge stays honest.
- A screen main source shows the display's or window's name in the preview
  bar, the sidebar footer and the menu bar headline like any source. While a
  screen stream is not running — the permission is missing, the window is
  gone, or you stopped it from the menu bar's purple indicator — the row says
  why and the preview badge's tooltip repeats it; choosing the role again
  restarts a stream you stopped. A stream that stops takes its last frame
  with it: a main screen shows *No frames* and an overlay disappears, so
  nothing you have stopped sharing keeps going out.

**Permission.** Sharing a screen needs **Screen Recording** access, which
CamCycle asks for the first time a display or window is given a role (and
before opening the window picker, which the system would otherwise show
empty). Until it is granted the role is kept; the row says *Waiting for
Screen Recording* while the prompt is open and *Screen Recording is off* after
a refusal, with an *Open Privacy Settings…* button; the *Extension &
Status* section has a **Screen Recording** card with the same link, to
System Settings ▸ Privacy & Security ▸ Screen Recording. macOS sometimes
applies a fresh grant to a running app only after a relaunch — System
Settings offers *Quit & Reopen* for the same reason — and when that happens
the row says *Relaunch CamCycle to finish turning on Screen Recording*
rather than spinning. Nothing is recorded: the captured screen goes into the
virtual camera and nowhere else, and while a stream runs macOS shows its
purple indicator in the menu bar. **Pause** stops every screen stream along
with every camera session, so the indicator goes out with the camera lights;
**Be Right Back** keeps both running.

## Be Right Back

**Be Right Back** (`⌃⌘B`) replaces the outgoing video with a card — a solid
colour with your title and subtitle, or a picture you choose, scaled to fit —
while the sources keep running, so coming back is instant. The picture is
remembered across launches; if the file has moved or gone, the card falls back
to the solid colour and the editor asks you to choose again.

It is different from **Pause**, which releases the cameras and screens and
turns the indicator lights off. The two combine: paused *and* Be Right Back
sends the card with no source in use.

## Pausing

**Pause Sharing** (`⌃⌘P`) stops every capture session and every screen stream
outright — the main source's and each overlay's. Every physical camera is
released, so the indicator light goes out and other apps can claim the camera
exclusively, and every screen stream stops, so the purple screen-recording
indicator goes out too. The virtual camera stays published — apps that have
selected it keep working — and shows a placeholder card instead of video.

Resuming puts everything back, including a rotation that was running when you
paused. Choosing a source while paused resumes automatically, since picking a
source you cannot see would otherwise do nothing.

### Standing by

CamCycle also lets go of its sources on its own when nothing is watching. The
extension tells the app how many apps are reading the virtual camera; when that
is none and the preview is not on screen (window closed, hidden, minimised,
covered, or the preview collapsed) for three seconds, every camera and screen
stream is released exactly as Pause would, and the status line says *Standing
by*. The moment an app opens “CamCycle” or the preview comes back, the sources
are taken back — the app shows the placeholder card for the second or so the
camera takes to start. The three-second grace keeps the light from flickering
when an app restarts its stream, as Zoom does when its settings open.

Standby is not Pause: it never shows in the Pause button, and an app opening
the camera never undoes a Pause. With an extension older than 1.8, which does
not report its readers, CamCycle assumes someone is watching and keeps its
sources open, as before.

The extension also falls back to the placeholder on its own if frames stop
arriving for more than about a second and a half, without the sink being
closed. Without that a paused — or crashed — app would leave the last frame on
screen, which looks live and is worse than an obvious placeholder.

## Auto-switch

**Auto-Switch** rotates through your sources on a timer — 5, 10, 15 or 30
seconds, or 1, 2 or 5 minutes — with a countdown to the next switch in the
window and the sidebar footer. Its section and its submenu list every source
with a checkmark, so you can keep the rotation to the ones you actually use
and leave out, say, the Desk View cameras.

Camera membership is stored as exclusions, so a camera you plug in later joins
the rotation on its own; screens are the other way round and stay out until
you tick them. Excluding every camera falls back to rotating through all of
the cameras — never a screen — rather than stranding the rotation with nothing
to show.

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
  the preview was collapsed and which source row was open. Reduce Motion in
  System Settings turns off its animations.

## Privacy

CamCycle has no network code. Video never leaves your Mac: frames go from the
camera or the screen, through the app, into the virtual camera, and nowhere
else. A display or window is captured only while you have given it a role,
never joins a rotation or a fallback unless you tick it, and is never listed
by title — the window picker is the system's own. Background blur runs
on-device with Apple's Vision framework, in the app's own process. Nothing is
recorded, and there is no analytics or telemetry of any kind. The one file
CamCycle reads is the picture you choose for the Be Right Back card, once,
when you choose it and at launch.

## How it works

```
main source ─┬─ camera ───► CameraFeed ───────┐
             └─ display / window ► ScreenSourceFeed ─┤
                                                     ├─► FrameProcessor ──► sink stream ──► CamCycleExtension ──► source stream ──► Zoom / Meet / …
overlays (up to 3) ┬─ cameras ► CameraFeed ──────────┤   (framing, colour,  (CoreMediaIO)   (virtual camera)
                   └─ displays / windows ► ScreenSourceFeed ─┘   blur, insets, tag)       │
  Vision person segmentation ─────────────────────────────────────┘                        └──► preview (the same buffer, zero-copy)
```

- **CamCycleExtension** is a CoreMediaIO camera extension. It publishes the
  `CamCycle` device with two streams: a *source* stream that other apps read,
  and a *sink* stream that acts as a private inbox. It relays sink to source,
  and draws a placeholder card whenever nothing is feeding it. It is unchanged
  in 2.0.
- **CamCycle.app** captures the selected source (and each overlay source in a
  session or stream of its own — an `AVCaptureSession` for a camera, a
  ScreenCaptureKit `SCStream` for a display or window), runs each frame
  through the effects chain on one processing queue, renders the result as
  1280×720 NV12 (`420v`, BT.709 video range), and enqueues it on the sink
  stream. The very same buffer is handed to the preview's display layer, so
  the preview is the output rather than a rendition of it.

Switching sources is just swapping what feeds the slot, so the extension needs
no control channel at all — it only ever sees video. There is still exactly
one hop between a camera frame and the sink: every stage runs synchronously on
the processing queue or hands its result over through a latest-wins slot, and
a slow render makes AVFoundation drop the next camera frame rather than
letting a backlog build. A screen stream delivers a frame only when the screen
changes, so its newest frame is held and a screen main source is clocked at
30 fps by the same ticker the Be Right Back card uses. Segmentation is the
exception by design: it runs on its own queue, one request at a time, and the
processor uses whatever mask is newest.

With every effect at its default the chain is the single scale-and-render that
1.8 shipped; each stage is skipped outright when its settings are identity.

### What is stored

Everything lives in the app's UserDefaults; nothing is written elsewhere.

| Key | What |
| --- | --- |
| `SelectedCameraUniqueID`, `ExcludedFromRotation`, `AutoSwitchInterval`, `AutoSwitchEnabled`, `ShortcutsWorkInGames` | As in 1.x. The selection holds a source ID: a camera's bare unique ID as before, or `screen:…` for a display or window |
| `MirrorOutgoingImage` | The 1.x mirror switch, read once as the starting point for cameras that have no framing of their own |
| `GlobalEffectSettings` | Safe area and fit mode, colour, blur strength and quality, name tag, overlay layers, Be Right Back card (JSON). A 2.2 file's single overlay is read once as the first layer and written back in the new shape; a layer's `cameraUniqueID` key now holds a source ID of either kind |
| `CameraPresets` | Zoom, pan, rotation and mirror per source ID (JSON) — a camera's unique ID, as before, or a screen's |
| `ScreenSources` | The windows and apps you have chosen, and any display whose cursor you have hidden (JSON) |
| `ScreenSourcesInRotation` | The screens you have ticked into Auto-Switch — an inclusion list, the opposite of the cameras' exclusions |
| `ScreenRecordingRequested` | Whether Screen Recording has been asked for, so a refusal reads as *Denied* rather than *Not yet requested* |
| `BeRightBackImageBookmark` | A bookmark to the chosen picture |
| `ShortcutBindings` | The shortcut table, only while it differs from the defaults (JSON) |
| `StartHidden`, `AppearanceFollowsSystem`, `PreviewCollapsed`, `LastSection`, `ExpandedCameraID` | Window and startup preferences; the last holds the open row's source ID |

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
new approval. 2.1 (the safe area), 2.3 (layers) and 2.4 (screen sources) are
others: the app moved to 2.1, 2.3 and then 2.4 while the extension stayed at
1.7 — three overlay sessions, their compositing and the ScreenCaptureKit
streams all live entirely on the app side of the sink. The switch
from BGRA to NV12 before them was the other kind — the
extension's advertised format moved, so it went from 1.6 to 1.7 and the app
from 1.7 to 1.8. 2.5 (standing by) is that kind too: the extension publishes
its reader count, so it went to 1.8 and asks for an update.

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
versions, extension state, permissions, sources, effects, the shortcut table
and the per-stage timing split on the pasteboard. The processor and the segmenter emit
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
13. Screen sources, with two displays connected: *Display 1* and *Display 2
    (…)* appear after the cameras before any permission is granted. Choose
    *Overlay* on Display 2 — the Screen Recording prompt appears, the row
    says it is waiting; allow it (relaunch if the row says so) and the
    desktop appears in the inset with the cursor visible. Turn *Show cursor*
    off. Leave the desktop still for ten seconds and confirm the inset stays.
    Choose *Main* on Display 1 — the preview shows the display at 30 fps with
    nothing moving, the purple indicator is in the menu bar, and the 16:10
    picture pans up and down. *Choose a window or app…* → *Overlay…* → pick a
    Safari window: it appears in the next free corner; resize the window and
    watch the inset keep its aspect; close the window: the row says *window
    not found*, the inset goes, the layer stays; reopen Safari to the same
    page: the inset comes back by itself within a few seconds. Quit and
    relaunch CamCycle: the window layer re-attaches. Pause: camera lights and
    the purple indicator go out together, Resume brings both back; Be Right
    Back keeps them. Auto-Switch never lands on a display until it is ticked,
    `⌃⌘0` likewise, `⌃⌘n` for a display's position selects it. Unplug Display
    2: its layer row says *not connected*; plug it back: the inset returns.
    *Extension & Status* shows the *Screen Recording* card. VoiceOver reads
    "Display, Display 2 (Studio Display), overlay 1". Reduce Motion unchanged.

## Layout

| Path | What it is |
| --- | --- |
| `CamCycle/CamCycleApp.swift` | AppKit entry point |
| `CamCycle/AppDelegate.swift` | Lifecycle, status item, Dock menu, the main window |
| `CamCycle/AppModel.swift`, `AppModel+Effects.swift`, `AppModel+Layers.swift`, `AppModel+Screens.swift`, `AppModel+Shortcuts.swift` | The one source of truth: owns every component, publishes state, takes intents |
| `CamCycle/Window/` | Theme tokens, components, window controller, menus, sidebar, preview panel with its inset handles, the source row (`SourceCard.swift`), the shot page (`SourcesPane.swift`) and the other five panes |
| `CamCycle/Pipeline/` | Effect settings and persistence, the effects chain, segmentation, preview relay, camera feeds, and — `ScreenSource.swift`, `ScreenSourceFeed.swift` — source identity and the ScreenCaptureKit feed |
| `CamCycle/Shortcuts/` | Key combos, the persisted shortcut table, symbol formatting, the recorder |
| `CamCycle/Dialogs.swift` | Alerts the menus and window share |
| `CamCycle/SystemSettingsPane.swift` | Deep links into System Settings |
| `CamCycle/SourceCatalog.swift` | Cameras, displays and picked windows in one list; selection, rotation membership, Screen Recording state, the filters a screen feed needs |
| `CamCycle/ScreenSourcePicker.swift` | The system window and app picker, wrapped |
| `CamCycle/CaptureEngine.swift` | Pipeline coordinator: feeds → effects → sink and preview |
| `CamCycle/VirtualCameraSink.swift` | CoreMediaIO client for the sink stream |
| `CamCycle/HotKeyManager.swift` | Global shortcuts via Carbon; owns the shortcut table |
| `CamCycle/GameModeHotKeys.swift` | Event tap fallback for full-screen games |
| `CamCycle/AutoSwitcher.swift` | Timed rotation between the sources in the rotation |
| `CamCycle/SystemExtensionManager.swift` | Install / remove the extension |
| `CamCycle/ExtensionStatusMonitor.swift` | Asks `sysextd` what is installed, approved or pending, and whether it is out of date |
| `Scripts/make-icon.swift` | Draws the app icon set (`swift Scripts/make-icon.swift`) |
| `CamCycleExtension/` | The virtual camera itself |
| `Shared/` | Constants both targets compile |

## License

Proprietary. Source is available to read; the official release binaries may be
used personally or internally. Copying, modifying, or redistributing the code
requires written permission. See [LICENSE](LICENSE).
