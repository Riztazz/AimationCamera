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
      final goldenMap = jsonDecode(golden) as Map<String, Object?>;
      expect(
        jsonEncode(<String, Object?>{
          ...hello,
          'app': goldenMap['app'],
          'shared': goldenMap['shared'],
        }),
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

    test(
      'appVersion falls back to 0.0.0-dev when APP_VERSION is not defined',
      () {
        expect(
          appVersion,
          '0.0.0-dev',
          reason:
              'local and test builds report a non-release fallback version '
              'when APP_VERSION is omitted',
        );
      },
    );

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

    test(
      'fixed shutter with auto ISO refusal carries the locked ISO value',
      () {
        final map = jsonDecode(
          _golden('control-settings.json'),
        ) as Map<String, Object?>;
        map['shutter'] = <String, Object?>{
          'mode': 'fixed',
          'fixed_s': 0.004,
          'now_s': 0.004,
        };
        map['iso'] = <String, Object?>{'mode': 'fixed', 'iso': 100, 'now': 100};
        map['refused'] = <Object?>[
          <String, Object?>{
            'field': 'iso',
            'asked': 'auto',
            'reason': 'iOS holds the ISO while the shutter is fixed.',
          },
        ];
        final result = settingsFromNative(jsonEncode(map), 'camera.set');
        expect(
          result,
          isA<Ok<SettingsMessage>>(),
          reason: 'fixed exposure with locked ISO parses cleanly',
        );
        final settings = (result as Ok<SettingsMessage>).value;
        expect(settings.iso.iso, 100, reason: 'locked ISO value is kept');
        expect(settings.refused.single.field, 'iso');
      },
    );

    test(
      'lens switch with refused kept exposure reports synced auto modes',
      () {
        final map = jsonDecode(
          _golden('control-settings.json'),
        ) as Map<String, Object?>;
        map['lens'] = 'back-ultrawide';
        map['shutter'] = <String, Object?>{'mode': 'auto', 'now_s': 0.008};
        map['iso'] = <String, Object?>{'mode': 'auto', 'now': 64};
        map['refused'] = <Object?>[
          <String, Object?>{
            'field': 'iso',
            'asked': 32,
            'reason': 'This mode takes an ISO from 40 to 2000.',
          },
        ];
        final result = settingsFromNative(jsonEncode(map), 'camera.configure');
        expect(
          result,
          isA<Ok<SettingsMessage>>(),
          reason: 'synced auto exposure after refusal parses cleanly',
        );
        final settings = (result as Ok<SettingsMessage>).value;
        expect(settings.lens, 'back-ultrawide');
        expect(settings.shutter.mode.wire, 'auto');
        expect(settings.iso.mode.wire, 'auto');
        expect(settings.refused.single.field, 'iso');
      },
    );

    test('refused mode keeps the active lens and a non-zero fps', () {
      final map =
          jsonDecode(_golden('control-settings.json')) as Map<String, Object?>;
      map['lens'] = 'back-wide';
      map['fps'] = 60;
      map['refused'] = <Object?>[
        <String, Object?>{
          'field': 'fps',
          'asked': 60,
          'reason': 'This lens gives no 60 fps at 3840x2160.',
        },
      ];
      final result = settingsFromNative(jsonEncode(map), 'camera.configure');
      expect(
        result,
        isA<Ok<SettingsMessage>>(),
        reason: 'refused mode with kept lens and non-zero fps parses cleanly',
      );
      final settings = (result as Ok<SettingsMessage>).value;
      expect(settings.lens, 'back-wide');
      expect(settings.fps, 60);
      expect(settings.refused.single.field, 'fps');
    });

    test('native settings with replyTo null parse cleanly', () {
      final map =
          jsonDecode(_golden('control-settings.json')) as Map<String, Object?>;
      map['replyTo'] = null;
      final result = settingsFromNative(jsonEncode(map), 'camera.configure');
      expect(result, isA<Ok<SettingsMessage>>());
      expect((result as Ok<SettingsMessage>).value.replyTo, isNull);
    });

    test('native settings omitting replyTo default replyTo to null and parse cleanly', () {
      final text = _withoutField(_golden('control-settings.json'), 'replyTo');
      final cfgRes = settingsFromNative(text, 'camera.configure');
      expect(
        cfgRes,
        isA<Ok<SettingsMessage>>(),
        reason: 'missing replyTo from native Swift defaults to null',
      );
      expect((cfgRes as Ok<SettingsMessage>).value.replyTo, isNull);

      final setRes = settingsFromNative(text, 'camera.set');
      expect(setRes, isA<Ok<SettingsMessage>>());
      expect((setRes as Ok<SettingsMessage>).value.replyTo, isNull);
    });
  });
}
