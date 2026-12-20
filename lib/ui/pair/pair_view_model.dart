import 'package:flutter/foundation.dart';
import 'package:phone_link/phone_link.dart' show Err, Ok;

import '../../data/camera_backend.dart';
import '../../data/camera_models.dart';
import '../../data/link_client.dart';
import '../../data/pairing_store.dart';

/// Immutable UI state of the Pair screen.
final class PairState {
  /// Creates a pair screen state.
  const PairState({
    this.savedPairing,
    this.expiresDays,
    this.isConnecting = false,
    this.isPaired = false,
    this.errorMessage,
  });

  /// Last saved pairing, or null when never paired.
  final PairingRecord? savedPairing;

  /// Days until free Apple ID signature expires, or null while unknown.
  final int? expiresDays;

  /// Whether a connection attempt is in flight.
  final bool isConnecting;

  /// True once `connect` succeeded and Live should open.
  final bool isPaired;

  /// Plain error text from the last failed pairing attempt.
  final String? errorMessage;

  /// Returns a copy with selected fields replaced.
  PairState copyWith({
    PairingRecord? savedPairing,
    int? expiresDays,
    bool? isConnecting,
    bool? isPaired,
    String? errorMessage,
    bool clearError = false,
  }) => PairState(
    savedPairing: savedPairing ?? this.savedPairing,
    expiresDays: expiresDays ?? this.expiresDays,
    isConnecting: isConnecting ?? this.isConnecting,
    isPaired: isPaired ?? this.isPaired,
    errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
  );
}

/// ViewModel for the Pair screen.
final class PairViewModel extends ChangeNotifier {
  /// Creates a pair ViewModel.
  PairViewModel({
    required this._camera,
    required this._link,
    required this._store,
  });

  final CameraBackend _camera;
  final LinkClient _link;
  final PairingStore _store;

  PairState _state = const PairState();
  bool _disposed = false;

  /// Current immutable screen state.
  PairState get state => _state;

  /// Loads saved pairing and scans device capabilities for expiry days.
  Future<void> init() async {
    final saved = await _store.loadPairing();
    if (_disposed) return;
    final scanResult = await _camera.scan();
    if (_disposed) return;
    final expires = switch (scanResult) {
      Ok(:final value) => value.expiresDays,
      Err() => null,
    };
    _setState(_state.copyWith(savedPairing: saved, expiresDays: expires));
  }

  /// Parses [qrUrl], saves the pairing, scans capabilities, and connects.
  Future<bool> pairWithUrl(String qrUrl) async {
    final parsed = PairingRecord.parseQrUrl(qrUrl);
    return switch (parsed) {
      Err(:final message) => _fail(message),
      Ok(:final value) => _connect(value),
    };
  }

  /// Reconnects to the last saved pairing.
  Future<bool> reconnect() async {
    final saved = _state.savedPairing;
    if (saved == null) {
      return _fail('No saved pairing.');
    }
    return _connect(saved);
  }

  /// Resets [PairState.isPaired] after returning from Live.
  void resetPaired() {
    _setState(_state.copyWith(isPaired: false, clearError: true));
  }

  Future<bool> _connect(PairingRecord record) async {
    if (_disposed || _state.isConnecting) return false;
    _setState(_state.copyWith(isConnecting: true, clearError: true));

    final prefs = await _store.loadPrefs();
    if (_disposed) return false;
    final scanResult = await _camera.scan();
    if (_disposed) return false;
    final hello = switch (scanResult) {
      Ok(:final value) => value.toFilteredHello(prefs),
      Err(:final message) => () {
        _fail(message);
        return null;
      }(),
    };
    if (hello == null) return false;

    final linkResult = await _link.connect(record, hello);
    if (_disposed) return false;
    return switch (linkResult) {
      Err(:final message) => _fail(message),
      Ok() => () async {
        await _store.savePairing(record);
        if (_disposed) return false;
        _setState(
          _state.copyWith(
            savedPairing: record,
            isConnecting: false,
            isPaired: true,
            clearError: true,
          ),
        );
        return true;
      }(),
    };
  }

  bool _fail(String message) {
    _setState(
      _state.copyWith(
        isConnecting: false,
        isPaired: false,
        errorMessage: message,
      ),
    );
    return false;
  }

  void _setState(PairState next) {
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
