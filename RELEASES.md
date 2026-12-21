# Releases

`pubspec.yaml` `version:` is the single source of truth for every iOS build.
MINOR bumps for each batch installed on the phone, PATCH bumps for fixes to that
batch, and MAJOR stays `0` during the prototype. `ios.yml` passes the semver as
`--build-name` and `--dart-define=APP_VERSION`, and `$GITHUB_RUN_NUMBER` as
`--build-number`.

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
