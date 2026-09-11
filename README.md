# CamCycle

A macOS menu bar app that gives you a global keyboard shortcut to switch which
camera your video apps are using.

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
| `⌘,` | Open the CamCycle settings window |

The `⌃⌘` shortcuts are global. `⌘,` is the settings item's shortcut in the
menu, and works from the keyboard whenever a CamCycle window is in front.

## Install

Requires macOS 14 or later, Apple silicon or Intel.

1. Download the `.dmg` from [Releases](https://github.com/arlintdev/camcycle/releases).
2. Drag **CamCycle** into `/Applications`. This is not optional — macOS refuses
   to activate a camera extension that lives anywhere else.
3. Launch it, allow camera access, then open the menu bar item and choose
   **Install Camera Extension…**.
4. Approve it in System Settings ▸ General ▸ Login Items & Extensions ▸ Camera
   Extensions. The toggle can look like it did nothing; reopen the CamCycle menu
   to see the real state.
5. Pick **CamCycle** as the camera in whatever app you use.

The menu's top line tells you where things stand, and it asks `sysextd` rather
than guessing from whether the virtual camera is visible — so it is right during
a reinstall and while approval is pending too: *not installed*, *approve
CamCycle in System Settings*, *installed but not receiving video*, *feeding
"CamCycle" from …*, *paused*, *turned off in System Settings*, or *removed when
you restart the Mac*. When the copy macOS is running is older than the one
inside the app — after updating the app, say — the install item becomes
**Update Camera Extension to 1.5…** and the settings window names both versions.

## Settings window

**CamCycle Settings…** (`⌘,`) in the menu opens a settings window with the same
controls as the menu, plus the detail the menu has no room for: the installed
and bundled extension versions with Install / Update / Reinstall / Remove
buttons and a shortcut to the Camera Extensions pane of System Settings, the
camera-permission state, the camera list with each one's shortcut and rotation
membership, the auto-switch interval, pause and mirror, the full shortcut
table, the *Shortcuts Work in Games* switch with a link to Accessibility
settings, and *Open at Login*. The menu and the window read the same model, so
they always agree; there is only ever one window, and reopening it brings the
existing one forward.

## Pausing

**Pause Sharing** (`⌃⌘P`) stops the capture session outright. Every physical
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
seconds, or 1, 2 or 5 minutes. Its submenu lists every camera with a checkmark,
so you can keep the rotation to the ones you actually use and leave out, say,
the Desk View cameras.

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
- **Turn on "Shortcuts Work in Games"** in the menu or the settings window.
  CamCycle then watches for the keystrokes directly with an event tap, which
  sees them before the game does.

The second option needs **Accessibility** access, and that grant is broad: an
app with it can see everything you type, in every app, including passwords.
CamCycle only inspects `⌃⌘`+digit and `⌃⌘A` and passes everything else through
untouched — see [`GameModeHotKeys.swift`](CamCycle/GameModeHotKeys.swift) — but
the grant itself does not know that. It is off by default and you should leave
it off unless you need it.

## Privacy

CamCycle has no network code. Video never leaves your Mac: frames go from the
camera, through the app, into the virtual camera, and nowhere else. Nothing is
recorded, and there is no analytics or telemetry of any kind.

## How it works

```
physical camera ──► CamCycle.app ──► sink stream ──► CamCycleExtension ──► source stream ──► Zoom / Meet / …
                    (AVFoundation)   (CoreMediaIO)   (virtual camera)
```

- **CamCycleExtension** is a CoreMediaIO camera extension. It publishes the
  `CamCycle` device with two streams: a *source* stream that other apps read,
  and a *sink* stream that acts as a private inbox. It relays sink to source,
  and draws a placeholder card whenever nothing is feeding it.
- **CamCycle.app** captures the selected camera, scales each frame to 1280×720
  NV12 (`420v`, BT.709 video range), and enqueues it on the sink stream.

Switching cameras is just swapping the `AVCaptureSession` input, so the
extension needs no control channel at all — it only ever sees video.

### Why NV12

The virtual camera advertises exactly one format, 1280×720 `420v` at 30 fps —
NV12, video range, tagged BT.709. It used to be BGRA, which is simpler to draw
into, but Chromium's macOS capture recognises only `420v`/`420f`, `yuvs`,
`2vuy` and MJPEG, and a device whose formats it does not recognise never
appears in its camera picker. That is Chrome, Slack, Discord and every other
Electron app. Real cameras expose `420v`, so it is also the format the app
asks the physical camera for, and CoreImage scales straight into it with no
BGRA step. The extension's placeholder card is drawn once with CoreGraphics
and converted to NV12 with vImage, then reused.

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

The switch from BGRA to NV12 is an example of a release that changes both: the
extension's advertised format moved, so it went from 1.6 to 1.7 and the app
from 1.7 to 1.8. A change to the menu alone would have moved only the app.

### Reconnecting after an extension update

Replacing the extension starts a new process with new streams, but the old
device object ID can be reused, so "is my device still listed" is not a valid
liveness check. The app reconnects on any of three signals: the CoreMediaIO
device list changing, the installed extension version changing, or the
extension not draining the sink queue for two seconds.

### Debugging

```bash
systemextensionsctl list
log stream --predicate 'subsystem BEGINSWITH "dev.arlint.CamCycle"' --level debug
log show --last 5m --info --debug --predicate 'process == "sysextd"'
```

`sysextd` states the real reason for an extension failure almost verbatim, while
the error surfaced to the app is generic. Go there first.

## Layout

| Path | What it is |
| --- | --- |
| `CamCycle/AppDelegate.swift` | Status item and menu, built from the model |
| `CamCycle/AppModel.swift` | The one source of truth: owns every component, publishes state, takes intents |
| `CamCycle/SettingsView.swift` | The settings window's SwiftUI form |
| `CamCycle/SettingsWindowController.swift` | Hosts the single settings window from AppKit |
| `CamCycle/Dialogs.swift` | Alerts the menu and window share |
| `CamCycle/SystemSettingsPane.swift` | Deep links into System Settings |
| `CamCycle/CameraCatalog.swift` | Device discovery, selection, rotation membership |
| `CamCycle/CaptureEngine.swift` | Capture, scale, mirror |
| `CamCycle/VirtualCameraSink.swift` | CoreMediaIO client for the sink stream |
| `CamCycle/HotKeyManager.swift` | Global shortcuts via Carbon |
| `CamCycle/GameModeHotKeys.swift` | Event tap fallback for full-screen games |
| `CamCycle/AutoSwitcher.swift` | Timed rotation between the enabled cameras |
| `CamCycle/SystemExtensionManager.swift` | Install / remove the extension |
| `CamCycle/ExtensionStatusMonitor.swift` | Asks `sysextd` what is installed, approved or pending, and whether it is out of date |
| `CamCycleExtension/` | The virtual camera itself |
| `Shared/` | Constants both targets compile |

## License

MIT. See [LICENSE](LICENSE).
