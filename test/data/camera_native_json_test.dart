import 'dart:convert';
import 'dart:io';

import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/camera_native_json.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone_link/phone_link.dart' show Err, Ok, SettingsMessage;

String _golden(String name) {
  final file = File('shared/phone-link/$name');
  if (!file.existsSync()) {
    fail(
      'shared/phone-link/$name is missing. '
      'Run: git submodule update --init shared',
    );
  }
  return file.readAsStringSync();
}

/// Re-encodes [value] the way Swift's JSONSerialization may write it: keys of
/// each object in reverse order and every whole double as an integer.
Object? _asSwiftWrites(Object? value) => switch (value) {
  final Map<String, Object?> map => <String, Object?>{
    for (final key in map.keys.toList().reversed) key: _asSwiftWrites(map[key]),
  },
  final List<Object?> list => list.map(_asSwiftWrites).toList(),
  final double d when d == d.truncateToDouble() => d.toInt(),
  _ => value,
};

String _swiftText(String goldenText) =>
    jsonEncode(_asSwiftWrites(jsonDecode(goldenText)));

String _withField(String text, String path, Object? value) {
  final map = jsonDecode(text) as Map<String, Object?>;
  final keys = path.split('.');
  final parent = keys
      .take(keys.length - 1)
      .fold<Map<String, Object?>>(map, (m, k) => m[k]! as Map<String, Object?>);
  parent[keys.last] = value;
  return jsonEncode(map);
}

String _withoutField(String text, String path) {
  final map = jsonDecode(text) as Map<String, Object?>;
  final keys = path.split('.');
  final parent = keys
      .take(keys.length - 1)
      .fold<Map<String, Object?>>(map, (m, k) => m[k]! as Map<String, Object?>);
  parent.remove(keys.last);
  return jsonEncode(map);
}

void main() {
  group('hello from native', () {
    test('a native hello in the golden shape writes the golden text again', () {
      final golden = _golden('hello-iphone.json');
      final result = helloFromNative(_swiftText(golden));
      expect(
        result,
        isA<Ok<CapabilityReport>>(),
        reason: 'the golden hello parses through the native mapping',
      );
      final hello = (result as Ok<CapabilityReport>).value.rawHello;
      final shared = (jsonDecode(golden) as Map<String, Object?>)['shared'];
      expect(
        jsonEncode(<String, Object?>{...hello, 'shared': shared}),
        golden,
        reason:
            'key order and number spelling come back exactly as the golden '
            'hello-iphone.json, whatever order Swift wrote',
      );
    });

    test('a native hello carries the app version and the shared pin', () {
      final result = helloFromNative(_golden('hello-iphone.json'));
      final hello = (result as Ok<CapabilityReport>).value.rawHello;
      expect(hello['app'], appVersion, reason: 'Dart owns the app version');
      expect(hello['shared'], sharedPin, reason: 'Dart owns the shared pin');
      expect(
        hello['protocol'],
        protocolVersion,
        reason: 'Dart owns the protocol',
      );
    });

    test('a native hello without lenses refuses with camera.scan.shape', () {
      final text = _withoutField(_golden('hello-iphone.json'), 'lenses');
      final result = helloFromNative(text);
      expect(result, isA<Err<CapabilityReport>>());
      expect(
        (result as Err<CapabilityReport>).id,
        'camera.scan.shape',
        reason: 'a hello off the golden shape is refused, never sent',
      );
    });

    test('native text that is not JSON refuses with camera.scan.json', () {
      final result = helloFromNative('{not json');
      expect(
        (result as Err<CapabilityReport>).id,
        'camera.scan.json',
        reason: 'broken native JSON is refused at the channel',
      );
    });
  });

  group('settings from native', () {
    test('native settings in the golden shape write the golden text again', () {
      final golden = _golden('control-settings.json');
      final result = settingsFromNative(_swiftText(golden), 'camera.set');
      expect(
        result,
        isA<Ok<SettingsMessage>>(),
        reason: 'the golden settings parse through the native mapping',
      );
      expect(
        (result as Ok<SettingsMessage>).value.toJsonString(),
        golden,
        reason:
            'key order and number spelling come back exactly as the golden '
            'control-settings.json',
      );
    });

    final missing = <(String, String, String?)>[
      ('shutter cap without cap_s', 'shutter.cap_s', null),
      ('shutter fixed without fixed_s', 'shutter.mode', 'fixed'),
      ('focus position without position', 'focus.mode', 'position'),
      ('iso fixed without iso', 'iso.mode', 'fixed'),
    ];
    for (final (name, path, value) in missing) {
      test('native settings with $name refuse with camera.set.shape', () {
        final golden = _golden('control-settings.json');
        final text = value == null
            ? _withoutField(golden, path)
            : _withField(_withoutField(golden, 'focus.position'), path, value);
        final result = settingsFromNative(text, 'camera.set');
        expect(result, isA<Err<SettingsMessage>>(), reason: name);
        expect(
          (result as Err<SettingsMessage>).id,
          'camera.set.shape',
          reason: 'settings that hide the value of their mode are refused',
        );
      });
    }

    test('native settings without refused refuse with the call id', () {
      final text = _withoutField(_golden('control-settings.json'), 'refused');
      final result = settingsFromNative(text, 'camera.configure');
      expect(
        (result as Err<SettingsMessage>).id,
        'camera.configure.shape',
        reason: 'the error id names the call that returned the settings',
      );
    });
  });
}
