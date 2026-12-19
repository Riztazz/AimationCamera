import 'dart:convert';

import 'package:phone_link/phone_link.dart';
import 'package:phone_link/src/sim/sim_settings.dart';
import 'package:phone_link/src/sim/sim_settings_rules.dart';
import 'package:test/test.dart';

import 'golden_support.dart';

HelloMessage _loadHello(String name) =>
    (ControlMessage.parse(
          goldenFile(name).readAsStringSync(),
        ) as Ok<ControlMessage>).value
        as HelloMessage;

void main() {
  test(
    'configure from control-configure.json is taken on hello-iphone.json',
    () {
      final hello = _loadHello('hello-iphone.json');
      final configure =
          (ControlMessage.parse(
                goldenFile('control-configure.json').readAsStringSync(),
              ) as Ok<ControlMessage>).value
              as ConfigureMessage;
      final state = SimSettingsState.fromHello(hello);

      final settings = state.applyConfigure(configure);

      expect(settings.lens, 'back-wide', reason: 'requested lens is taken');
      expect(settings.widthPx, 3840, reason: 'requested width is taken');
      expect(settings.heightPx, 2160, reason: 'requested height is taken');
      expect(settings.fps, 60, reason: 'requested fps is taken');
      expect(settings.mbps, 80, reason: 'requested bitrate is taken');
      expect(
        settings.keyIntervalS,
        1,
        reason: 'requested key interval is taken',
      );
      expect(
        settings.stabilization,
        'off',
        reason: 'iphone lens turns stabilization off',
      );
      expect(
        settings.refused,
        isEmpty,
        reason: 'valid configure produces no refusals',
      );
    },
  );

  test('set from control-set.json is taken on hello-iphone.json', () {
    final hello = _loadHello('hello-iphone.json');
    final setMsg =
        (ControlMessage.parse(
              goldenFile('control-set.json').readAsStringSync(),
            ) as Ok<ControlMessage>).value
            as SetMessage;
    final state = SimSettingsState.fromHello(hello);

    final settings = state.applySet(setMsg);

    expect(settings.zoom, 1.0, reason: 'requested zoom is taken');
    expect(
      settings.focus.mode,
      FocusMode.locked,
      reason: 'requested focus lock is taken',
    );
    expect(
      settings.shutter.mode,
      ShutterMode.cap,
      reason: 'requested shutter cap is taken',
    );
    expect(
      settings.shutter.capS,
      0.004,
      reason: 'requested shutter cap_s is taken',
    );
    expect(
      settings.shutter.nowS,
      0.004,
      reason: 'reported shutter now_s follows cap_s',
    );
    expect(
      settings.iso.mode,
      IsoMode.auto,
      reason: 'requested auto iso is taken',
    );
    expect(
      settings.whiteBalance,
      WhiteBalanceMode.locked,
      reason: 'requested whiteBalance lock is taken',
    );
    expect(settings.torch, isFalse, reason: 'requested torch state is taken');
    expect(settings.refused, isEmpty, reason: 'valid set produces no refusals');
  });

  test(
    'shutter outside lens shutter_ns range is refused and keeps earlier value',
    () {
      final hello = _loadHello('hello-iphone.json');
      final state = SimSettingsState.fromHello(hello);
      state.applySet(const SetMessage(shutter: ShutterCap(0.004)));

      final tooFast = state.applySet(
        const SetMessage(shutter: ShutterFixed(0.00001)),
      );
      expect(
        tooFast.shutter.mode,
        ShutterMode.cap,
        reason: 'shutter keeps earlier mode',
      );
      expect(
        tooFast.shutter.capS,
        0.004,
        reason: 'shutter keeps earlier cap_s',
      );
      expect(tooFast.refused.length, 1, reason: 'too-fast shutter is refused');
      expect(
        tooFast.refused.first.field,
        'shutter',
        reason: 'refused field is shutter',
      );
      expect(
        tooFast.refused.first.asked,
        0.00001,
        reason: 'refused asked echoes requested shutter',
      );
      expect(
        tooFast.refused.first.reason,
        contains('outside'),
        reason: 'refusal names range failure',
      );

      final tooSlow = state.applySet(
        const SetMessage(shutter: ShutterCap(1.0)),
      );
      expect(
        tooSlow.shutter.mode,
        ShutterMode.cap,
        reason: 'shutter still keeps earlier mode',
      );
      expect(
        tooSlow.shutter.capS,
        0.004,
        reason: 'shutter still keeps earlier cap_s',
      );
      expect(tooSlow.refused.length, 1, reason: 'too-slow shutter is refused');
      expect(
        tooSlow.refused.first.field,
        'shutter',
        reason: 'refused field is shutter',
      );
      expect(
        tooSlow.refused.first.asked,
        1.0,
        reason: 'refused asked echoes requested shutter',
      );
    },
  );

  test('fixed iso asked on hello-android.json is refused because lens lacks iso range', () {
    final hello = _loadHello('hello-android.json');
    final state = SimSettingsState.fromHello(hello);

    final settings = state.applySet(const SetMessage(iso: IsoFixed(400)));

    expect(
      settings.iso.mode,
      IsoMode.auto,
      reason: 'iso keeps earlier auto mode',
    );
    expect(
      settings.iso.iso,
      isNull,
      reason: 'fixed iso is not stored when refused',
    );
    expect(
      settings.refused.length,
      1,
      reason: 'missing iso range produces one refusal',
    );
    expect(settings.refused.first.field, 'iso', reason: 'refused field is iso');
    expect(
      settings.refused.first.asked,
      400,
      reason: 'refused asked echoes requested iso',
    );
    expect(
      settings.refused.first.reason,
      contains('ISO'),
      reason: 'refusal explains missing ISO range',
    );
  });

  test('unsupported fps at 4K reports the mode that allows it and keeps earlier fps', () {
    final hello = _loadHello('hello-iphone.json');
    final state = SimSettingsState.fromHello(hello);

    final settings = state.applyConfigure(
      const ConfigureMessage(
        lens: 'back-wide',
        widthPx: 3840,
        heightPx: 2160,
        fps: 120,
        mbps: 80,
        keyIntervalS: 1,
      ),
    );

    expect(settings.widthPx, 3840, reason: 'valid 4K width is taken');
    expect(settings.heightPx, 2160, reason: 'valid 4K height is taken');
    expect(
      settings.fps,
      isNot(120),
      reason: 'unsupported 120 fps is not taken at 4K',
    );
    expect(
      settings.refused.length,
      1,
      reason: 'unsupported fps produces one refusal',
    );
    expect(settings.refused.first.field, 'fps', reason: 'refused field is fps');
    expect(
      settings.refused.first.asked,
      120,
      reason: 'refused asked echoes requested fps',
    );
    expect(
      settings.refused.first.reason,
      'This lens gives 120 fps only at 1920x1080.',
      reason: 'reason names the mode supporting 120 fps',
    );
  });

  test(
    'encoded settings message matches golden control-settings.json key shape',
    () {
      final goldenJson = jsonDecode(
        goldenFile('control-settings.json').readAsStringSync(),
      ) as Map<String, Object?>;
      final hello = _loadHello('hello-iphone.json');
      final state = SimSettingsState.fromHello(hello);

      final settings = state.applyConfigure(
        const ConfigureMessage(
          lens: 'back-wide',
          widthPx: 3840,
          heightPx: 2160,
          fps: 120,
          mbps: 80,
          keyIntervalS: 1,
        ),
      );
      final encoded = settings.toJsonString();
      final decoded = jsonDecode(encoded) as Map<String, Object?>;

      expect(
        decoded.keys.toList(),
        goldenJson.keys.toList(),
        reason: 'settings key order matches control-settings.json exactly',
      );
      final parsed = ControlMessage.parse(encoded);
      expect(
        parsed,
        isA<Ok<ControlMessage>>(),
        reason: 'encoded settings parses back cleanly',
      );
      expect(
        (parsed as Ok<ControlMessage>).value,
        isA<SettingsMessage>(),
        reason: 'decoded control message is a SettingsMessage',
      );
      final refusedList = decoded['refused']! as List<Object?>;
      final goldenRefused =
          (goldenJson['refused']! as List<Object?>).first
              as Map<String, Object?>;
      expect(
        (refusedList.first as Map<String, Object?>).keys.toList(),
        goldenRefused.keys.toList(),
        reason: 'refused entry key order matches control-settings.json exactly',
      );
    },
  );

  test('switching to back-ultrawide at 2160p60 refuses fps and fits settings to 2160p30 and new ISO range', () {
    final hello = _loadHello('hello-iphone.json');
    final state = SimSettingsState.fromHello(hello);
    state.applyConfigure(
      const ConfigureMessage(
        lens: 'back-wide',
        widthPx: 3840,
        heightPx: 2160,
        fps: 60,
        mbps: 80,
        keyIntervalS: 1,
      ),
    );
    state.applySet(const SetMessage(iso: IsoFixed(32)));

    final switched = state.applyConfigure(
      const ConfigureMessage(
        lens: 'back-ultrawide',
        widthPx: 3840,
        heightPx: 2160,
        fps: 60,
        mbps: 80,
        keyIntervalS: 1,
      ),
    );

    expect(
      switched.lens,
      'back-ultrawide',
      reason: 'lens switched to ultrawide',
    );
    expect(switched.widthPx, 3840, reason: 'ultrawide supports 3840 width');
    expect(switched.heightPx, 2160, reason: 'ultrawide supports 2160 height');
    expect(
      switched.fps,
      30,
      reason: 'fps fits down to 30 supported by ultrawide 2160p',
    );
    expect(
      switched.iso.mode,
      IsoMode.fixed,
      reason: 'fixed iso mode stays supported',
    );
    expect(
      switched.iso.iso,
      40,
      reason: 'iso clips from 32 to ultrawide minimum 40',
    );
    expect(switched.refused.length, 1, reason: 'unsupported 60 fps is refused');
    expect(switched.refused.first.field, 'fps', reason: 'refused field is fps');
    expect(switched.refused.first.asked, 60, reason: 'refused asked echoes 60');
  });

  test(
    'configure refuses size and fps that differ from the simulator clip',
    () {
      final hello = _loadHello('hello-iphone.json');
      final state = SimSettingsState.fromHello(
        hello,
        clipWidthPx: 1920,
        clipHeightPx: 1080,
        clipFps: 60,
      );

      final settings = state.applyConfigure(
        const ConfigureMessage(
          lens: 'back-wide',
          widthPx: 3840,
          heightPx: 2160,
          fps: 30,
          mbps: 80,
          keyIntervalS: 1,
        ),
      );

      expect(settings.widthPx, 1920, reason: 'width stays at clip width');
      expect(settings.heightPx, 1080, reason: 'height stays at clip height');
      expect(settings.fps, 60, reason: 'fps stays at clip fps');
      expect(
        settings.refused.length,
        3,
        reason: 'w, h, and fps are all refused',
      );
      expect(settings.refused.map((r) => r.field).toList(), <String>[
        'w',
        'h',
        'fps',
      ], reason: 'each mismatched clip field is listed under refused');
      for (final entry in settings.refused) {
        expect(
          entry.reason,
          contains('1920x1080 at 60 fps'),
          reason: 'refusal reason names the simulator clip',
        );
      }
    },
  );

  test(
    'clip branch refuses lens that lacks clip fps while keeping clip values',
    () {
      final hello = _loadHello('hello-iphone.json');
      final state = SimSettingsState.fromHello(
        hello,
        clipWidthPx: 3840,
        clipHeightPx: 2160,
        clipFps: 60,
      );

      final settings = state.applyConfigure(
        const ConfigureMessage(
          lens: 'back-ultrawide',
          widthPx: 3840,
          heightPx: 2160,
          fps: 60,
          mbps: 80,
          keyIntervalS: 1,
        ),
      );

      expect(settings.widthPx, 3840, reason: 'clip width is kept');
      expect(settings.heightPx, 2160, reason: 'clip height is kept');
      expect(settings.fps, 60, reason: 'clip fps is kept');
      expect(
        settings.refused.length,
        1,
        reason: 'lens lacking clip fps is refused',
      );
      expect(
        settings.refused.first.field,
        'fps',
        reason: 'refused field is fps',
      );
      expect(
        settings.refused.first.reason,
        allOf(contains('back-ultrawide'), contains('3840x2160 at 60 fps')),
        reason: 'refusal names both the lens and the clip',
      );
    },
  );

  test('nearestFps returns asked value when supported list is empty', () {
    expect(
      nearestFps(const <int>[], 60),
      60,
      reason: 'empty supported list returns asked fps instead of throwing',
    );
  });
}
