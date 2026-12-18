---
name: aimation-camera
description: Use when writing or reviewing any Dart, Flutter or Swift in AimationCamera, the phone capture app of AImation. The house rules for this repository, and they win over other code. Covers MVVM after Flutter's architecture guide, the Result type, Dart 3 features used, collection methods over raw loops, the Pigeon channel, the thin Swift backend, tests first, file size, comments, and the commands that prove a change.
---

# AimationCamera code

The same engineering rules as AImation's C++, in Dart and Swift: policy apart from mechanism, reuse before writing,
one failure shape, data over code, delete what a change replaced. **Keep it simple**: the plainest code that passes
the test wins, and a new abstraction needs two real callers.

## Architecture: MVVM, as Flutter's app architecture guide

| Layer | Folder | Holds | Never |
|---|---|---|---|
| View | `lib/ui/<screen>/<screen>_view.dart` | widgets that read one ViewModel through `ListenableBuilder` and call its commands | logic, I/O, a repository |
| ViewModel | `lib/ui/<screen>/<screen>_view_model.dart` | `ChangeNotifier`: the screen's state as `final` fields of an immutable value, and commands | a widget, `BuildContext` |
| Repository | `lib/data/` | the app's source of truth for one subject: the link, the camera, the pairing | UI state |
| Service | `packages/phone_link`, the Pigeon API, `shared_preferences` | one outside thing, wrapped | app rules |

- **No state-management package.** `ChangeNotifier`, `ListenableBuilder` and constructor injection from
  `lib/app/` are enough. No service locator, no global singleton.
- **A ViewModel is tested without Flutter's widget tree**: a fake repository in, state and calls out.
- **`packages/phone_link` imports no Flutter**, so `dart test` and the simulator run it on Windows.

## Failures

- **One shape**: `sealed class Result<T>` with `Ok<T>(value)` and `Err<T>(id, message, fix)`. The `id` reads like
  AImation's (`link.certificate`, `camera.format.missing`), the message and the fix in plain words.
- **No `throw` across a layer.** A `dart:io`, `PlatformException` or parse exception is caught at the call that
  raises it and returned as `Err`. Everything above it switches on the `Result`.
- **An error is logged once**, where it is made, through the app's log (it reaches AImation as `log` messages).

## Dart 3

- **Used**: `sealed` and `final` classes, `switch` expressions with patterns, records for small groups of values,
  `extension type` for ids and units (`Nanoseconds`), `late final` only with a reason, `const` constructors,
  `required` named parameters, `final` locals by default.
- **Collection methods over raw loops** where they read better: `map`, `where`, `fold`, `expand`, `firstWhereOrNull`
  (package `collection`), `List.generate`. A `for` loop stays where each step has a side effect, such as writing
  bytes into a `ByteData`.
- **Bytes**: `ByteData` with `Endian.little`, `Uint8List.sublistView`, never a copy where a view does.
- **Async**: `Stream` and `async`/`await`; a frame stream runs in a background isolate so the UI never waits on it.
  Every subscription and timer is cancelled in `dispose`.
- **Lints**: `flutter_lints` plus `prefer_final_locals`, `prefer_const_constructors`, `always_declare_return_types`,
  `avoid_dynamic_calls`, `unawaited_futures`, `prefer_single_quotes`. `flutter analyze` shows 0 issues.

## Native code and the channel

- **`pigeons/camera_api.dart` is the only channel.** No hand-written `MethodChannel`. The generated Dart and Swift
  are committed and never edited by hand.
- **Swift stays thin**: the camera, the encoder, the sensors, the capability scan, the aim texture. Each file under
  about 250 lines. Every rule that can live in Dart lives in Dart, since each Swift compile costs a CI run of about
  12 minutes.
- **Swift**: Apple frameworks only (AVFoundation, VideoToolbox, CoreMotion), no pods. One serial `DispatchQueue` owns
  the capture session. Errors go back through Pigeon as a typed error with `id`, `message` and `fix`.

## Tests first

- **Write the failing test, then the code.** A view model, a codec, a parser: a plain Dart test first.
- **A test's name is the claim**: `test('a header with magic XXXX refuses with link.header.magic', ...)`.
- **The golden bytes are the link's tests**: `packages/phone_link/test` reads `shared/phone-link/`. JSON compares
  parsed values, not text. A missing `shared/` fails the first test with the command that fills it.
- **One widget test per screen.** Golden images are optional.

## Layout and names

- **Files** `snake_case.dart`, types `PascalCase`, members `camelCase`, constants `camelCase` at the top level of a
  policy file (`const keyInterval = Duration(seconds: 1)`).
- **A file past about 250 lines is split by subject.** A folder past about eight files is grouped one level deep.
- **No `utils.dart`, no `helpers/` folder.** A helper lives in a file named for its operation.
- **Comments state the rule that holds now, in the present tense.** `///` on every public declaration. ASCII only.

## A change is done when

1. `dart format --set-exit-if-changed .` shows no change.
2. `flutter analyze` shows 0 issues.
3. `flutter test`, and `dart test` in `packages/phone_link`, pass, with the counts before and after.
4. A screen change has a screenshot from `flutter run -d windows`.
5. A Swift change has one green `ios.yml` run, named with its id.
