import 'dart:async';

import 'package:aimation_camera/data/camera_api.g.dart';
import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/link_client_fake.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:aimation_camera/ui/live/live_view_model.dart';
import 'package:aimation_camera/ui/settings/settings_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone_link/phone_link.dart' as pl;
import 'package:phone_link/phone_link.dart' show Err;

void main() {
  test(
    'hands-free double-clap stays off by default on LiveViewModel',
    () async {
      final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
      final link = FakeLinkClient();
      final store = MemoryPairingStore();
      final vm = LiveViewModel(camera: camera, link: link, store: store);

      await vm.start();
      await Future<void>.delayed(Duration.zero);

      expect(vm.state.handsFreeClap, isFalse);
      expect(vm.state.clapListening, isFalse);
      expect(camera.startClapListenerCalls, 0);

      await vm.disconnect();
      vm.dispose();
      await camera.dispose();
      await link.dispose();
    },
  );

  test('linked double-clap sends trigger, stops on background, and resumes in foreground', () async {
    final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
    final link = FakeLinkClient();
    final store = MemoryPairingStore(
      prefs: const PhoneSendPrefs(handsFreeClap: true),
    );
    final vm = LiveViewModel(camera: camera, link: link, store: store);

    await vm.start();
    await Future<void>.delayed(Duration.zero);

    expect(vm.state.clapListening, isTrue);
    expect(camera.clapListenerActive, isTrue);

    camera.emitClapEvent(
      ClapDetectorEvent(
        triggered: false,
        awaitingSecondClap: true,
        level01: 0.42,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(vm.state.clapAwaitingSecond, isTrue);

    camera.emitClapEvent(
      ClapDetectorEvent(
        triggered: true,
        awaitingSecondClap: false,
        level01: 0.85,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(link.sentTriggers, hasLength(1));
    expect(link.sentTriggers.single.action, pl.TriggerAction.toggle);
    expect(link.sentTriggers.single.source, pl.TriggerSource.clap);

    await vm.setAppForeground(false);
    expect(vm.state.clapListening, isFalse);
    expect(camera.clapListenerActive, isFalse);
    expect(camera.stopClapListenerCalls, greaterThanOrEqualTo(1));

    await vm.setAppForeground(true);
    await Future<void>.delayed(Duration.zero);
    expect(vm.state.clapListening, isTrue);
    expect(camera.clapListenerActive, isTrue);

    await vm.disconnect();
    expect(camera.clapListenerActive, isFalse);
    vm.dispose();
    await camera.dispose();
    await link.dispose();
  });

  test(
    'mic permission denial surfaces calm clapError without breaking Live',
    () async {
      final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1))
        ..startClapListenerError = const Err<void>(
          id: 'camera.mic.permission',
          message: 'Microphone permission was denied.',
          fix: 'Allow microphone access in Settings.',
        );
      final link = FakeLinkClient();
      final store = MemoryPairingStore(
        prefs: const PhoneSendPrefs(handsFreeClap: true),
      );
      final vm = LiveViewModel(camera: camera, link: link, store: store);

      await vm.start();
      await Future<void>.delayed(Duration.zero);

      expect(vm.state.clapListening, isFalse);
      expect(vm.state.clapError?.message, contains('Microphone permission'));
      expect(vm.state.cameraError, isNull);

      await vm.disconnect();
      vm.dispose();
      await camera.dispose();
      await link.dispose();
    },
  );

  test('offline double-clap starts and cancels self-timer, then pulses torch on start', () async {
    final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
    final link = FakeLinkClient();
    final store = MemoryPairingStore(
      prefs: const PhoneSendPrefs(
        handsFreeClap: true,
        offlineCountdownSeconds: 3,
        offlineFlashTorch: true,
      ),
    );
    final vm = LiveViewModel(camera: camera, link: link, store: store);

    await vm.startOffline();
    await Future<void>.delayed(Duration.zero);

    expect(vm.state.clapListening, isTrue);
    expect(vm.state.offlineCountdownSeconds, 3);

    // First double-clap starts the 3 s countdown.
    camera.emitClapEvent(
      ClapDetectorEvent(
        triggered: true,
        awaitingSecondClap: false,
        level01: 0.9,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(vm.state.offlineCountdownRemaining, 3);
    expect(vm.state.isRecording, isFalse);

    // Second double-clap during countdown cancels cleanly without recording.
    camera.emitClapEvent(
      ClapDetectorEvent(
        triggered: true,
        awaitingSecondClap: false,
        level01: 0.9,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(vm.state.offlineCountdownRemaining, isNull);
    expect(vm.state.isRecording, isFalse);

    // Immediate start with countdown 0 pulses hardware torch then restores off.
    await vm.selectOfflineCountdown(0);
    await vm.toggleOfflineRecording();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(vm.state.isRecording, isTrue);
    expect(camera.torchOn, isTrue);

    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(camera.torchOn, isFalse);

    await vm.stopOfflineRecording();
    await vm.disconnect();
    vm.dispose();
    await camera.dispose();
    await link.dispose();
  });

  test(
    'SettingsViewModel persists handsFreeClap and offlineFlashTorch locally',
    () async {
      final camera = FakeCameraBackend();
      final link = FakeLinkClient();
      final store = MemoryPairingStore();
      final vm = SettingsViewModel(camera: camera, link: link, store: store);

      await vm.init();
      expect(vm.state.prefs.handsFreeClap, isFalse);
      expect(vm.state.prefs.offlineFlashTorch, isTrue);

      await vm.setHandsFreeClap(true);
      await vm.setOfflineFlashTorch(false);

      final saved = await store.loadPrefs();
      expect(saved.handsFreeClap, isTrue);
      expect(saved.offlineFlashTorch, isFalse);
      expect(link.lastHello, isNull);

      vm.dispose();
      await camera.dispose();
      await link.dispose();
    },
  );

  test('OS mic permission dialog inactive dip preserves denial error without looping and does not race allow', () async {
    // Case 1: denied while app is inactive during the system permission prompt.
    final gateDenied = Completer<void>();
    final cameraDenied =
        FakeCameraBackend(frameInterval: const Duration(hours: 1))
          ..startClapListenerGate = gateDenied
          ..startClapListenerError = const Err<void>(
            id: 'camera.mic.permission',
            message: 'Microphone permission was denied.',
            fix: 'Allow microphone access in Settings.',
          );
    final linkDenied = FakeLinkClient();
    final vmDenied = LiveViewModel(
      camera: cameraDenied,
      link: linkDenied,
      store: MemoryPairingStore(
        prefs: const PhoneSendPrefs(handsFreeClap: true),
      ),
    );
    await vmDenied.start();
    await Future<void>.delayed(Duration.zero);
    expect(cameraDenied.startClapListenerCalls, 1);

    await vmDenied.setAppForeground(false);
    expect(cameraDenied.stopClapListenerCalls, 0);
    gateDenied.complete();
    await Future<void>.delayed(Duration.zero);

    expect(
      vmDenied.state.clapError?.message,
      contains('Microphone permission'),
    );
    await vmDenied.setAppForeground(true);
    await Future<void>.delayed(Duration.zero);
    expect(cameraDenied.startClapListenerCalls, 1);

    await vmDenied.disconnect();
    vmDenied.dispose();
    await cameraDenied.dispose();
    await linkDenied.dispose();

    // Case 2: allowed while app dipped inactive and resumed before prompt completed.
    final gateAllowed = Completer<void>();
    final cameraAllowed = FakeCameraBackend(
      frameInterval: const Duration(hours: 1),
    )..startClapListenerGate = gateAllowed;
    final linkAllowed = FakeLinkClient();
    final vmAllowed = LiveViewModel(
      camera: cameraAllowed,
      link: linkAllowed,
      store: MemoryPairingStore(
        prefs: const PhoneSendPrefs(handsFreeClap: true),
      ),
    );
    await vmAllowed.start();
    await Future<void>.delayed(Duration.zero);

    await vmAllowed.setAppForeground(false);
    await vmAllowed.setAppForeground(true);
    gateAllowed.complete();
    await Future<void>.delayed(Duration.zero);

    expect(vmAllowed.state.clapListening, isTrue);
    expect(cameraAllowed.clapListenerActive, isTrue);
    expect(cameraAllowed.stopClapListenerCalls, 0);

    await vmAllowed.disconnect();
    vmAllowed.dispose();
    await cameraAllowed.dispose();
    await linkAllowed.dispose();
  });
}
