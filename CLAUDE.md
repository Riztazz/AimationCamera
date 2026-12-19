# AimationCamera

The native phone capture app of AImation: one Flutter app for iOS and Android. It encodes each camera frame once as
H.264 High and sends it with a 96-byte header of frame facts over a TLS WebSocket to AImation on the PC. AImation
controls it. The phone shows a few settings and what it sends.

## Where the work lives

- **Wire is the tracker**: repository `AImation`, design 451, milestone `PHONE-APP`. Issues titled `[Camera]` are
  this repository's. This repository holds no plan, task or decision file.
- **The iPhone comes first.** Android is parked (Wire #7772): leave `android/` as `flutter create` made it.
- **Three repositories**, checked out side by side in one `projs` folder on the lead's PC (the `phone-app` skill in
  AImation says how they work together):
  - this one, `https://github.com/Riztazz/AimationCamera.git`, at `projs/AimationCamera`
  - AimationShared, the golden link bytes, a submodule at `shared/`, checked out at `projs/AimationProtocol`
  - AImation, the studio, at `projs/AimationStudio`

## Layout

```
lib/
  main.dart              picks the camera backend: Pigeon on a phone, the fake on Windows
  app/                   the composition root: repositories into view models, by constructor
  data/                  CameraBackend and its Pigeon and fake implementations, LinkRepository, PairingStore
  ui/<screen>/           <Screen>View and <Screen>ViewModel: pair, live, settings
packages/phone_link/     pure Dart, no Flutter: frame header, messages, link, spool, clock, capabilities
  bin/sim.dart           the phone simulator AImation runs
  test/                  reads ../../shared/phone-link
pigeons/camera_api.dart  the one channel definition between Dart and native code
ios/Runner/Camera/       Swift: capture session, encoder, sensors, capability scan, aim texture
test/                    view model and widget tests
.github/workflows/       ios.yml, check.yml: workflow_dispatch only
```

## Commands

Flutter 3.50.3 is at `F:/flutter` (`F:/flutter/bin/flutter.bat`).

| Command | Does |
|---|---|
| `git submodule update --init shared` | fills `shared/` in a fresh clone or worktree |
| `flutter analyze` | the lints of `analysis_options.yaml`; 0 issues |
| `dart format --set-exit-if-changed .` | formatting; no change |
| `flutter test` | view model and widget tests |
| `dart test` in `packages/phone_link` | the codec, the link and the golden bytes |
| `dart run pigeon --input pigeons/camera_api.dart` | writes the generated Dart and Swift; both are committed |
| `flutter run -d windows --dart-define=SHARED_PIN=<pin>` | the app on the PC with the fake camera |
| `gh workflow run ios.yml --repo Riztazz/AimationCamera --ref <branch>` | the unsigned `.ipa`, about 12 min |

`<pin>` is `git -C shared rev-parse --short=7 HEAD`.

## Rules

- **Code follows `.claude/skills/aimation-camera/SKILL.md`.** MVVM, `Result<T>`, TDD, short files.
- **`main` is closed.** Work on `seat/<issue>` in a worktree at `projs/acwt/<issue>`. A seat
  pushes its branch without asking. A merge to `main` waits for the lead.
- **No workflow runs on a push**, and every run started is named in the report with its id and result.
- **No agent types an Apple ID, a password or a code.** The lead signs and installs the `.ipa` (see `docs/install-ios.md`).
- **Commits**: subject only, naming the Wire issue, such as `feat: the frame header codec (#7760)`. Authored by the
  lead alone: no `Co-Authored-By`, no footer, no assistant name. Stage by path, never `git add -A`.
- **Comments state the rule in the present tense.** Never what the code used to do. ASCII only.
