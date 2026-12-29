import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:phone_link/phone_link.dart' show Err, Ok, Result;

/// Error returned when Android 17+ `ACCESS_LOCAL_NETWORK` permission is denied.
const localNetworkPermissionDeniedErr = Err<void>(
  id: 'link.local_network_permission',
  message: 'Local network permission was denied.',
  fix: 'Allow Nearby devices / Local network access for AImation Camera in Android Settings and retry.',
);

/// Ensures local network access is permitted before opening a LAN link.
abstract interface class LocalNetworkPermission {
  /// Returns [Ok] when local network access is permitted, or an [Err] with
  /// `link.local_network_permission` when denied.
  Future<Result<void>> ensureGranted();
}

/// Always-granted [LocalNetworkPermission] used on non-Android targets and tests.
final class AllowLocalNetworkPermission implements LocalNetworkPermission {
  /// Creates an always-granted permission gate.
  const AllowLocalNetworkPermission();

  @override
  Future<Result<void>> ensureGranted() async => const Ok<void>(null);
}

/// Android [MethodChannel] gate for the Android 17+ `ACCESS_LOCAL_NETWORK`
/// runtime permission. Returns [Ok] without invoking a channel on iOS/desktop.
final class MethodChannelLocalNetworkPermission
    implements LocalNetworkPermission {
  /// Creates a permission gate backed by [channel].
  MethodChannelLocalNetworkPermission({MethodChannel? channel, bool? isAndroid})
    : _channel = channel ?? _defaultChannel,
      _isAndroid = isAndroid ?? (!kIsWeb && Platform.isAndroid);

  /// Channel name shared with Android `MainActivity`.
  static const String channelName =
      'games.reika.aimation/local_network_permission';

  static const MethodChannel _defaultChannel = MethodChannel(channelName);

  final MethodChannel _channel;
  final bool _isAndroid;

  @override
  Future<Result<void>> ensureGranted() async {
    if (!_isAndroid) {
      return const Ok<void>(null);
    }
    try {
      final granted =
          await _channel.invokeMethod<bool>('ensureGranted') ?? false;
      return granted ? const Ok<void>(null) : localNetworkPermissionDeniedErr;
    } on MissingPluginException {
      return const Ok<void>(null);
    } on PlatformException catch (e) {
      return Err<void>(
        id: localNetworkPermissionDeniedErr.id,
        message: e.message ?? localNetworkPermissionDeniedErr.message,
        fix: localNetworkPermissionDeniedErr.fix,
      );
    }
  }
}
