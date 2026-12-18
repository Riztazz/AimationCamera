import 'dart:io';

import '../result.dart';

/// Reads the 7-character commit pin of the AimationShared checkout at [sharedDir].
///
/// Refuses with `sim.shared-pin` when the folder is missing, git fails, or git
/// prints nothing; the fix names `--shared` as the way around it.
Result<String> readSharedPin(Directory sharedDir) {
  if (!sharedDir.existsSync()) {
    return Err(
      id: 'sim.shared-pin',
      message: 'Shared submodule folder not found at ${sharedDir.path}.',
      fix: 'Run git submodule update --init shared, or pass --shared <7-char pin>.',
    );
  }
  final ProcessResult result;
  try {
    result = Process.runSync('git', <String>[
      '-C',
      sharedDir.path,
      'rev-parse',
      '--short=7',
      'HEAD',
    ]);
  } on Object catch (error) {
    return Err(
      id: 'sim.shared-pin',
      message: 'Could not run git to read the shared pin: $error',
      fix: 'Install git on PATH or pass --shared <7-char pin>.',
    );
  }
  if (result.exitCode != 0) {
    return Err(
      id: 'sim.shared-pin',
      message: 'git rev-parse failed in ${sharedDir.path}: ${result.stderr}',
      fix: 'Pass --shared <7-char pin> or fix the shared submodule checkout.',
    );
  }
  final pin = (result.stdout as String).trim();
  if (pin.isEmpty) {
    return const Err(
      id: 'sim.shared-pin',
      message: 'git rev-parse returned an empty pin.',
      fix: 'Pass --shared <7-char pin>.',
    );
  }
  return Ok(pin);
}
