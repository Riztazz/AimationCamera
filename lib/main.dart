import 'dart:io' show Directory;

import 'package:material_ui/material_ui.dart';

import 'app/app.dart';

/// Parses native entrypoint flags passed to [main].
({Directory? takesDir, bool aimHandlesRotation}) parseAppEntryArgs(
  List<String> args,
) {
  Directory? takesDir;
  var aimHandlesRotation = false;
  for (final arg in args) {
    if (arg.startsWith('--takes-dir=')) {
      final path = arg.substring('--takes-dir='.length);
      if (path.isNotEmpty) {
        takesDir = Directory(path);
      }
    } else if (arg == '--aim-handles-rotation') {
      aimHandlesRotation = true;
    }
  }
  return (takesDir: takesDir, aimHandlesRotation: aimHandlesRotation);
}

/// Launches the AImation Camera app.
void main(List<String> args) {
  final parsed = parseAppEntryArgs(args);
  runApp(
    AimationCameraApp(
      takesDir: parsed.takesDir,
      aimHandlesRotation: parsed.aimHandlesRotation,
    ),
  );
}
