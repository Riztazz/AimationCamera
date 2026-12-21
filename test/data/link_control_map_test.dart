import 'package:aimation_camera/data/camera_api.g.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/link_control_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone_link/phone_link.dart' as pl;

void main() {
  group('mapControlMessage', () {
    test('an error message maps to LinkError with id, message, and fix', () {
      const msg = pl.ErrorMessage(
        id: 'camera.app.busy',
        message: 'Another phone is linked.',
        fix: 'Disconnect the other phone in AImation.',
      );
      final event = mapControlMessage(msg, pcName: 'STUDIO');
      expect(
        event,
        isA<LinkError>(),
        reason: 'error refusal must reach the Live screen',
      );
      final err = event! as LinkError;
      expect(err.id, 'camera.app.busy');
      expect(err.message, 'Another phone is linked.');
      expect(err.fix, 'Disconnect the other phone in AImation.');
    });

    test('a welcome message maps to LinkWelcome with active take', () {
      const msg = pl.WelcomeMessage(
        protocol: 1,
        shared: 'abc1234',
        ackSeq: 4,
        take: 'take-7',
      );
      final event = mapControlMessage(msg, pcName: 'STUDIO')! as LinkWelcome;
      expect(event.pcName, 'STUDIO');
      expect(event.activeTake, 'take-7');
      expect(event.configure, isNull);
    });

    test(
      'a welcome message with configure maps ConfigureParams to CameraConfig',
      () {
        const msg = pl.WelcomeMessage(
          protocol: 2,
          shared: 'abc1234',
          session: '0123456789abcdef0123456789abcdef',
          ackSeq: 12,
          take: 'take-resume',
          configure: pl.ConfigureParams(
            lens: 'back-wide',
            widthPx: 1920,
            heightPx: 1080,
            fps: 60,
            mbps: 24,
            keyIntervalS: 1,
          ),
        );
        final event = mapControlMessage(msg, pcName: 'STUDIO')! as LinkWelcome;
        expect(event.activeTake, 'take-resume');
        expect(event.configure, isA<CameraConfig>());
        expect(event.configure!.lens, 'back-wide');
        expect(event.configure!.width, 1920);
        expect(event.configure!.height, 1080);
        expect(event.configure!.fps, 60);
        expect(event.configure!.mbps, 24);
        expect(event.configure!.keyIntervalS, 1);
      },
    );

    test('a configure message maps to LinkConfigure with camera config', () {
      const msg = pl.ConfigureMessage(
        lens: 'back-wide',
        widthPx: 3840,
        heightPx: 2160,
        fps: 60,
        mbps: 80,
        keyIntervalS: 1,
      );
      final event = mapControlMessage(msg, pcName: 'STUDIO')! as LinkConfigure;
      expect(event.config.lens, 'back-wide');
      expect(event.config.width, 3840);
      expect(event.config.height, 2160);
      expect(event.config.fps, 60);
      expect(event.config.mbps, 80);
      expect(event.config.keyIntervalS, 1);
    });

    test('a set message maps all camera control variants', () {
      const msg = pl.SetMessage(
        zoom: 1.5,
        focus: pl.FocusPosition(0.42),
        shutter: pl.ShutterCap(0.004),
        iso: pl.IsoFixed(400),
        whiteBalance: pl.WhiteBalanceMode.locked,
        torch: true,
      );
      final event = mapControlMessage(msg, pcName: 'STUDIO')! as LinkSet;
      expect(event.controls.zoom, 1.5);
      expect(event.controls.focusMode, 'position');
      expect(event.controls.focusPosition, 0.42);
      expect(event.controls.shutterMode, 'cap');
      expect(event.controls.shutterCapS, 0.004);
      expect(event.controls.isoMode, 'fixed');
      expect(event.controls.isoValue, 400);
      expect(event.controls.whiteBalanceMode, 'locked');
      expect(event.controls.torch, isTrue);
    });

    test('record, stop, and cue messages map to their LinkEvent types', () {
      expect(
        (mapControlMessage(const pl.RecordMessage(take: 't1'), pcName: 'PC')!
                as LinkRecord)
            .take,
        't1',
      );
      expect(
        (mapControlMessage(const pl.StopMessage(take: 't1'), pcName: 'PC')!
                as LinkStop)
            .take,
        't1',
      );
      final cue =
          mapControlMessage(
                const pl.CueMessage(
                  kind: pl.CueKind.countdown,
                  count: 2,
                  durationMs: 600,
                ),
                pcName: 'PC',
              )!
              as LinkCue;
      expect((cue.cue as CueCountdown).seconds, 2);
      expect(
        cue.cue.durationMs,
        600,
        reason: 'countdown cue carries durationMs',
      );
      final startCue =
          mapControlMessage(
                const pl.CueMessage(kind: pl.CueKind.start, durationMs: 400),
                pcName: 'PC',
              )!
              as LinkCue;
      expect(startCue.cue, isA<CueStart>());
      expect(
        startCue.cue.durationMs,
        400,
        reason: 'start cue carries durationMs',
      );
      final stopCue =
          mapControlMessage(
                const pl.CueMessage(kind: pl.CueKind.stop, durationMs: 500),
                pcName: 'PC',
              )!
              as LinkCue;
      expect(stopCue.cue, isA<CueStop>());
      expect(
        stopCue.cue.durationMs,
        500,
        reason: 'stop cue carries durationMs',
      );
    });

    test('an ack message produces no LinkEvent', () {
      expect(
        mapControlMessage(const pl.AckMessage(seq: 12), pcName: 'PC'),
        isNull,
        reason: 'acks are handled outside the Live screen events',
      );
    });
  });

  group('LinkEventCache', () {
    test('keeps welcome, configure, error, and disconnect until cleared', () {
      final cache = LinkEventCache();
      cache.record(const LinkWelcome(pcName: 'PC', activeTake: 't1'));
      final configure =
          mapControlMessage(
                const pl.ConfigureMessage(
                  lens: 'back-wide',
                  widthPx: 1920,
                  heightPx: 1080,
                  fps: 30,
                  mbps: 40,
                  keyIntervalS: 1,
                ),
                pcName: 'PC',
              )!
              as LinkConfigure;
      cache.record(configure);
      cache.record(
        const LinkError(
          id: 'camera.app.busy',
          message: 'Busy',
          fix: 'Close other phone',
        ),
      );
      cache.record(const LinkDisconnected('Link closed by AImation.'));

      expect(cache.lastWelcome?.activeTake, 't1');
      expect(cache.lastConfigure?.config.width, 1920);
      expect(
        cache.lastError?.id,
        'camera.app.busy',
        reason: 'disconnect keeps the error that caused it',
      );
      expect(cache.lastDisconnected?.reason, 'Link closed by AImation.');

      cache.clear();
      expect(cache.lastWelcome, isNull);
      expect(cache.lastConfigure, isNull);
      expect(cache.lastError, isNull);
      expect(cache.lastDisconnected, isNull);
    });

    test('keeps the last set until cleared', () {
      final cache = LinkEventCache();
      cache.record(LinkSet(CameraControls(shutterMode: 'auto')));
      cache.record(
        LinkSet(CameraControls(shutterMode: 'cap', shutterCapS: 0.004)),
      );
      expect(
        cache.lastSet?.controls.shutterCapS,
        0.004,
        reason: 'the newest set wins',
      );
      cache.clear();
      expect(cache.lastSet, isNull, reason: 'a new connect forgets the set');
    });

    test('keeps a pending record and clears it on stop or welcome', () {
      final cache = LinkEventCache();
      cache.record(const LinkRecord('take-early'));
      expect(
        cache.lastRecord?.take,
        'take-early',
        reason: 'record arriving before Live subscribes is cached',
      );
      cache.record(const LinkStop('take-early'));
      expect(
        cache.lastRecord,
        isNull,
        reason: 'stop clears the pending record',
      );

      cache.record(const LinkRecord('take-early-2'));
      cache.record(const LinkWelcome(pcName: 'PC', activeTake: 'take-early-2'));
      expect(
        cache.lastRecord,
        isNull,
        reason: 'welcome replaces any pending record',
      );

      cache.record(const LinkRecord('take-early-3'));
      cache.clear();
      expect(cache.lastRecord, isNull, reason: 'clear drops pending record');
    });
  });
}
