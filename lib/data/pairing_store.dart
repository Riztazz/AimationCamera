import 'package:shared_preferences/shared_preferences.dart';

import 'camera_models.dart';

/// Persistence boundary for the last paired PC and Settings switches.
abstract interface class PairingStore {
  /// Loads the last saved pairing record, or null if none.
  Future<PairingRecord?> loadPairing();

  /// Persists [record] as the last pairing.
  Future<void> savePairing(PairingRecord record);

  /// Loads saved Settings switches.
  Future<PhoneSendPrefs> loadPrefs();

  /// Persists [prefs].
  Future<void> savePrefs(PhoneSendPrefs prefs);
}

/// `shared_preferences`-backed implementation of [PairingStore].
final class SharedPrefsPairingStore implements PairingStore {
  static const _kAddress = 'pair.address';
  static const _kPcName = 'pair.pcName';
  static const _kHost = 'pair.host';
  static const _kKey = 'pair.key';
  static const _kFp = 'pair.fp';
  static const _kMatrix = 'prefs.sendCameraMatrix';
  static const _kImu = 'prefs.sendImu';
  static const _kTorch = 'prefs.allowTorch';
  static const _kDim = 'prefs.dimWhileRecording';
  static const _kFlash = 'prefs.flashOnCues';
  static const _kOfflineDepth = 'prefs.offlineDepth';
  static const _kHandsFreeClap = 'prefs.handsFreeClap';
  static const _kOfflineCountdown = 'prefs.offlineCountdownSeconds';
  static const _kOfflineFlashTorch = 'prefs.offlineFlashTorch';

  @override
  Future<PairingRecord?> loadPairing() async {
    final prefs = await SharedPreferences.getInstance();
    final address = prefs.getString(_kAddress);
    final host = prefs.getString(_kHost);
    final key = prefs.getString(_kKey);
    final fp = prefs.getString(_kFp);
    if (address == null || host == null || key == null || fp == null) {
      return null;
    }
    return PairingRecord(
      address: address,
      pcName: prefs.getString(_kPcName) ?? host,
      host: host,
      key: key,
      fingerprint: fp,
    );
  }

  @override
  Future<void> savePairing(PairingRecord record) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kAddress, record.address);
    await prefs.setString(_kPcName, record.pcName);
    await prefs.setString(_kHost, record.host);
    await prefs.setString(_kKey, record.key);
    await prefs.setString(_kFp, record.fingerprint);
  }

  @override
  Future<PhoneSendPrefs> loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    return PhoneSendPrefs(
      sendCameraMatrix: prefs.getBool(_kMatrix) ?? true,
      sendImu: prefs.getBool(_kImu) ?? true,
      allowTorch: prefs.getBool(_kTorch) ?? true,
      dimWhileRecording: prefs.getBool(_kDim) ?? false,
      flashOnCues: prefs.getBool(_kFlash) ?? true,
      offlineDepth: prefs.getBool(_kOfflineDepth) ?? false,
      handsFreeClap: prefs.getBool(_kHandsFreeClap) ?? false,
      offlineCountdownSeconds: sanitizeOfflineCountdownSeconds(
        prefs.getInt(_kOfflineCountdown) ?? 0,
      ),
      offlineFlashTorch: prefs.getBool(_kOfflineFlashTorch) ?? true,
    );
  }

  @override
  Future<void> savePrefs(PhoneSendPrefs value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kMatrix, value.sendCameraMatrix);
    await prefs.setBool(_kImu, value.sendImu);
    await prefs.setBool(_kTorch, value.allowTorch);
    await prefs.setBool(_kDim, value.dimWhileRecording);
    await prefs.setBool(_kFlash, value.flashOnCues);
    await prefs.setBool(_kOfflineDepth, value.offlineDepth);
    await prefs.setBool(_kHandsFreeClap, value.handsFreeClap);
    await prefs.setInt(
      _kOfflineCountdown,
      sanitizeOfflineCountdownSeconds(value.offlineCountdownSeconds),
    );
    await prefs.setBool(_kOfflineFlashTorch, value.offlineFlashTorch);
  }
}

/// In-memory [PairingStore] for unit tests.
final class MemoryPairingStore implements PairingStore {
  /// Creates an in-memory store with optional initial [pairing] and [prefs].
  MemoryPairingStore({this._pairing, this._prefs = const PhoneSendPrefs()});

  PairingRecord? _pairing;
  PhoneSendPrefs _prefs;

  @override
  Future<PairingRecord?> loadPairing() async => _pairing;

  @override
  Future<void> savePairing(PairingRecord record) async {
    _pairing = record;
  }

  @override
  Future<PhoneSendPrefs> loadPrefs() async => _prefs;

  @override
  Future<void> savePrefs(PhoneSendPrefs prefs) async {
    _prefs = prefs;
  }
}
