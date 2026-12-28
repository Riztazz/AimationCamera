import 'dart:async';
import 'dart:io';

import 'package:phone_link/phone_link.dart' as pl;

import 'camera_backend.dart';

/// Resolves the persistent root directory for [pl.TakeStore] without external plugins.
///
/// On iOS, uses `$HOME/Library/Application Support/takes` inside the app sandbox.
/// On Android, uses `<appDataDir>/no_backup/takes` derived from [Directory.systemTemp.parent]
/// rather than the evictable cache directory.
/// On desktop platforms, uses [override] when provided, else `$LOCALAPPDATA/AimationCamera/takes`,
/// falling back to a subfolder under [Directory.systemTemp].
Directory resolveTakesDirectory({
  Directory? override,
  bool? isIosOverride,
  bool? isAndroidOverride,
  Map<String, String>? envOverride,
}) {
  if (override != null) return override;
  final env = envOverride ?? Platform.environment;
  final isIos = isIosOverride ?? Platform.isIOS;
  final isAndroid = isAndroidOverride ?? Platform.isAndroid;
  final sep = Platform.pathSeparator;
  if (isIos) {
    final home = env['HOME'];
    if (home != null && home.isNotEmpty) {
      return Directory('$home/Library/Application Support/takes');
    }
  } else if (isAndroid) {
    return Directory(
      '${Directory.systemTemp.parent.path}${sep}no_backup${sep}takes',
    );
  } else {
    final localAppData = env['LOCALAPPDATA'];
    if (localAppData != null && localAppData.isNotEmpty) {
      return Directory('$localAppData${sep}AimationCamera${sep}takes');
    }
  }
  return Directory(
    '${Directory.systemTemp.path}${sep}AimationCamera${sep}takes',
  );
}

/// App-wide owner of the single persistent [pl.TakeStore] shared by
/// [LinkRepository], offline recording, `PairView`, and `TakesView`.
final class TakeStoreRepository {
  TakeStoreRepository._(
    this.store,
    this._changes,
    this._lowStorageStops,
    this._freeStorageBox,
  );

  /// Opens the persistent [pl.TakeStore] at [takesDir] (or the platform default),
  /// recovering interrupted takes and pruning takes marked `savedOnPc: true`.
  factory TakeStoreRepository.open({
    Directory? takesDir,
    pl.TakeStorePolicy policy = const pl.TakeStorePolicy(),
    DateTime Function()? nowUtc,
  }) {
    final dir = resolveTakesDirectory(override: takesDir);
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    final changes = StreamController<void>.broadcast();
    final lowStorageStops = StreamController<String>.broadcast();
    final freeStorageBox = _FreeStorageBox();
    final store = pl.TakeStore.open(
      dir,
      policy: policy,
      readFreeStorageBytes: () => freeStorageBox.bytes,
      nowUtc: nowUtc,
      onLowStorageStop: (take) {
        if (!lowStorageStops.isClosed) {
          lowStorageStops.add(take);
        }
      },
      onTakesChanged: () {
        if (!changes.isClosed) {
          changes.add(null);
        }
      },
    );
    return TakeStoreRepository._(
      store,
      changes,
      lowStorageStops,
      freeStorageBox,
    );
  }

  /// Underlying persistent [pl.TakeStore] instance.
  final pl.TakeStore store;

  final StreamController<void> _changes;
  final StreamController<String> _lowStorageStops;
  final _FreeStorageBox _freeStorageBox;
  bool _closed = false;

  /// Root directory holding `<takeId>/` folders.
  Directory get rootDir => store.rootDir;

  /// Broadcast stream fired whenever stored takes are finished, saved, or deleted.
  Stream<void> get changes => _changes.stream;

  /// Broadcast stream fired when free storage drops below the auto-stop threshold.
  Stream<String> get lowStorageStops => _lowStorageStops.stream;

  /// Most recently reported device free storage in bytes, or null if unknown.
  int? get freeStorageBytes => _freeStorageBox.bytes;

  /// Updates the free storage reading queried by [pl.TakeStore.checkStorage].
  void updateFreeStorageBytes(int? bytes) {
    _freeStorageBox.bytes = bytes;
  }

  /// Marks [rootDir] excluded from platform cloud backup (e.g. iOS iCloud).
  Future<pl.Result<void>> excludeFromBackup(CameraBackend camera) =>
      camera.excludeFromBackup(rootDir.path);

  /// Lists completed and recoverable takes eligible for viewing or upload.
  List<pl.TakeManifest> listTakes({bool includeActiveLive = false}) =>
      store.listTakes(includeActiveLive: includeActiveLive);

  /// Number of completed and recoverable takes currently stored on disk.
  int get takeCount => listTakes().length;

  /// Returns the manifest for [take], or null when absent.
  pl.TakeManifest? manifestFor(String take) => store.manifestFor(take);

  /// Permanently deletes [take] from local storage and notifies listeners.
  pl.Result<void> deleteTake(String take) => store.markSaved(take);

  /// Manually notifies listeners that take metadata changed.
  void notifyChanged() {
    if (!_closed && !_changes.isClosed) {
      _changes.add(null);
    }
  }

  /// Flushes manifests and closes handles without deleting stored takes.
  void close() {
    if (_closed) return;
    _closed = true;
    store.close();
    unawaited(_changes.close());
    unawaited(_lowStorageStops.close());
  }
}

final class _FreeStorageBox {
  int? bytes;
}
