import 'package:flutter/foundation.dart';
import 'package:phone_link/phone_link.dart' show Ok;

import '../../data/camera_backend.dart';
import '../../data/camera_models.dart';
import '../../data/link_client.dart';
import '../../data/pairing_store.dart';

/// Immutable UI state of the Settings screen.
final class SettingsState {
  /// Creates a settings screen state.
  const SettingsState({
    this.prefs = const PhoneSendPrefs(),
    this.hasCameraMatrix = true,
    this.hasImu = true,
    this.hasTorch = true,
    this.notUsedYetLabels = const <String>[],
    this.expiresDays,
  });

  /// Active user switches.
  final PhoneSendPrefs prefs;

  /// Whether this phone supports camera intrinsics.
  final bool hasCameraMatrix;

  /// Whether this phone supports gravity and gyroscope.
  final bool hasImu;

  /// Whether this phone has a torch.
  final bool hasTorch;

  /// Grey-line labels for "FOUND, NOT USED YET".
  final List<String> notUsedYetLabels;

  /// Days until the iOS signing profile expires, or null when absent.
  final int? expiresDays;

  /// Returns a copy with selected fields replaced.
  SettingsState copyWith({
    PhoneSendPrefs? prefs,
    bool? hasCameraMatrix,
    bool? hasImu,
    bool? hasTorch,
    List<String>? notUsedYetLabels,
    int? expiresDays,
  }) => SettingsState(
    prefs: prefs ?? this.prefs,
    hasCameraMatrix: hasCameraMatrix ?? this.hasCameraMatrix,
    hasImu: hasImu ?? this.hasImu,
    hasTorch: hasTorch ?? this.hasTorch,
    notUsedYetLabels: notUsedYetLabels ?? this.notUsedYetLabels,
    expiresDays: expiresDays ?? this.expiresDays,
  );
}

/// ViewModel for the Settings screen.
final class SettingsViewModel extends ChangeNotifier {
  /// Creates a settings ViewModel.
  SettingsViewModel({
    required this._camera,
    required this._link,
    required this._store,
  });

  final CameraBackend _camera;
  final LinkClient _link;
  final PairingStore _store;

  SettingsState _state = const SettingsState();
  CapabilityReport? _report;
  bool _disposed = false;

  /// Current immutable screen state.
  SettingsState get state => _state;

  /// Loads saved switches and scans device capabilities.
  Future<void> init() async {
    final prefs = await _store.loadPrefs();
    if (_disposed) return;
    final scanResult = await _camera.scan();
    if (_disposed) return;
    if (scanResult case Ok(:final value)) {
      _report = value;
      _setState(
        SettingsState(
          prefs: prefs,
          hasCameraMatrix: value.hasCameraMatrix,
          hasImu: value.hasImu,
          hasTorch: value.hasTorch,
          notUsedYetLabels: value.notUsedYetLabels,
          expiresDays: value.expiresDays,
        ),
      );
      return;
    }
    _setState(_state.copyWith(prefs: prefs));
  }

  /// Toggles "Camera matrix" and sends updated `hello` if connected.
  Future<void> setSendCameraMatrix(bool value) =>
      _updatePrefs(_state.prefs.copyWith(sendCameraMatrix: value), true);

  /// Toggles "Gravity and gyroscope" and sends updated `hello` if connected.
  Future<void> setSendImu(bool value) =>
      _updatePrefs(_state.prefs.copyWith(sendImu: value), true);

  /// Toggles "Torch allowed" and sends updated `hello` if connected.
  Future<void> setAllowTorch(bool value) =>
      _updatePrefs(_state.prefs.copyWith(allowTorch: value), true);

  /// Toggles "Dim screen while recording".
  Future<void> setDimWhileRecording(bool value) =>
      _updatePrefs(_state.prefs.copyWith(dimWhileRecording: value), false);

  /// Toggles "Flash the screen on cues".
  Future<void> setFlashOnCues(bool value) =>
      _updatePrefs(_state.prefs.copyWith(flashOnCues: value), false);

  Future<void> _updatePrefs(PhoneSendPrefs next, bool affectsHello) async {
    if (_disposed) return;
    _setState(_state.copyWith(prefs: next));
    await _store.savePrefs(next);
    if (_disposed) return;
    if (affectsHello && _link.isConnected && _report != null) {
      await _link.sendHello(_report!.toFilteredHello(next));
    }
  }

  void _setState(SettingsState next) {
    if (_disposed) return;
    _state = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
