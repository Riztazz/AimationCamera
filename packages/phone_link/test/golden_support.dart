import 'dart:io';

import 'package:test/test.dart';

/// Returns a file inside `../../shared/phone-link`, failing loudly when the submodule is empty.
File goldenFile(String name) {
  final dir = Directory('../../shared/phone-link');
  final protocol = File('${dir.path}/PROTOCOL');
  if (!protocol.existsSync()) {
    fail('shared is empty. Run git submodule update --init shared');
  }
  return File('${dir.path}/$name');
}
