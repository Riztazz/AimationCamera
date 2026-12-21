# Releases

`pubspec.yaml` `version:` is the single source of truth for every iOS build.
MINOR bumps for each batch installed on the phone, PATCH bumps for fixes to that
batch, and MAJOR stays `0` during the prototype. `ios.yml` passes the semver as
`--build-name` and `--dart-define=APP_VERSION`, and `$GITHUB_RUN_NUMBER` as
`--build-number`.

## 0.3.0

- Design: 460 (Protocol v2, offline capture, persistent TakeStore, and reliability hardening)
- Issues:
  - `#7975` Protocol v2 golden fixtures and `shared` pin (`20fe584d`): correlated `cmdId`/`replyTo` RPC, `sensorOrientation_deg`, 4K30 ceiling, `calibrate`/`gyro`, `takesList`/`uploadRequest`/`uploadStart`/`uploadMeta`/`uploadAbort`/`saved`
  - `#7979` `packages/phone_link` Protocol v2 client: 128-bit `session` IDs, serial `CommandFifo`, persistent segmented `TakeStore` (`<takeId>/manifest.json` + `.aimf`), windowed `stream=1` upload engine, 3 s media write stall timeout, 6 s RX silence watchdog
  - `#7982` iOS Swift v2 camera backend: 10-bit `x420` sensor format support, physical `sensorOrientation_deg` (`90` back / `270` front, unmirrored), 4K30 max ceiling, atomic AE/AF/AWB `autoLock` on Record and restore on Stop, 100 Hz calibration `gyro` stream, `CMSyncConvertTime` timestamps, exclusive upload `setStreamingPaused`
  - `#7983` Flutter `CaptureController`, standalone offline local recording (1080p60 / 24 Mbps default), unified `TakeStoreRepository`, `TakesView` 1-click LAN upload, 4 Hz UI telemetry coalescing, mid-take drop `"Stop & Save Locally"`, portrait upright `LiveAimBox`, active torch opt-out enforcement
  - `#7985` Post-Wave 2 seam fixes (linked `< 512 MB` low-storage auto-stop releasing `isRecording` + `autoLock`, cached static `CapabilityScan` + serialized `CaptureController` torch opt-out, portrait-locked `Info.plist`), Protocol v2 end-to-end integration tests, and v0.3.0 release prep
- What to test:
  - Sideloadly, iOS Settings, app Settings footer, and AImation `/state` all show `0.3.0` on protocol `2`.
  - Live connect pairs over `?key=&session=`, negotiates 1080p60 default (up to 4K30 max), engages atomic `autoLock` on Record, restores it on Stop, and deletes the take on PC `saved`.
  - Mid-take Wi-Fi drop reconnects without frame gaps or offers `"Stop & Save Locally"` into Saved Takes.
  - Offline local recording saves into `TakeStore`, survives app restart, appears in `TakesView` on connect, pauses live capture during 1-click LAN upload, and auto-deletes after PC `saved`.
  - Opening Settings from LiveView does not stall capture, disabling Allow Torch turns off an active torch immediately, and `LiveAimBox` stays upright on portrait back/front lenses without flipping upside-down when rotating the phone.

## 0.2.0

- Base commit: `3d734b6` (plus `#7946` versioning)
- Issues:
  - `#7855` Capture session resume after iOS interruptions, cached pre-Live record, log stream cleanup on disconnect
  - `#7856` Settled settings replies, drop stale post-disconnect replies, reset kept torch/zoom on refusal
  - `#7877` Swift camera controls: keep locked ISO on fixed shutter with auto ISO, sync refused controls on lens switch, refuse unsupported mode before switching lens and avoid 0 fps
  - `#7878` Link data layer: surface client errors, defer logs/status until welcome, skip unread free-storage check, update hello on reconnect
  - `#7879` UI state: re-enable QR scan after Disconnect, clear cue overlay after duration, reset Live counters/REC timer, guard notifyListeners after dispose
  - `#7880` Enforce Settings opt-outs for camera matrix, IMU, and torch
  - `#7881` Share one clock between PhoneLinkClient and SimSession in `bin/sim.dart`
- What to test:
  - Sideloadly, iOS Settings, app Settings footer, and AImation `/state` all show `0.2.0`.
  - Fixed shutter with auto ISO keeps working across a second shutter set, a lens switch, and stop/start.
  - Switching to a lens whose mode or kept ISO is refused reports true active modes and a non-zero fps.
  - Turning off Camera Matrix, IMU, or Torch in Settings stops sending those fields or refuses torch on.
  - Disconnecting from Live allows scanning a new QR code without restarting the app, and cue flashes clear.
