import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'frame_header.dart';
import 'link.dart';
import 'link_config.dart';
import 'link_target.dart';
import 'messages.dart';
import 'result.dart';
import 'take_recorder.dart';

/// The phone app's link to AImation: a [PhoneLinkClient] that reconnects,
/// spools recorded frames, and runs one [TakeRecorder] over every frame.
///
/// A short drop keeps the one client, so the spool drains on reconnect and
/// the seq continues. The caller owns [takes] for as long as it pairs, so a
/// new link after a long drop continues its seq and its ended take.
final class TakeLink {
  /// The underlying link, for its events and control messages.
  final PhoneLinkClient client;

  final TakeRecorder _takes;
  late final StreamSubscription<ControlMessage> _sub;
  bool _welcomed = false;
  ErrorMessage? _refusal;

  TakeLink._(this.client, this._takes) {
    _sub = client.incoming.listen(_onMessage);
  }

  /// The error the PC sent before it welcomed this phone, which closes the
  /// link: the browser page holds the camera, another phone is linked, or the
  /// protocol differs. Null once the PC welcomed the phone.
  ErrorMessage? get refusal => _welcomed ? null : _refusal;

  void _onMessage(ControlMessage message) {
    switch (message) {
      case WelcomeMessage():
        _welcomed = true;
      case final ErrorMessage error when !_welcomed:
        _refusal = error;
      case _:
        break;
    }
    _takes.onMessage(
      message,
      sendMedia: client.sendMediaFrame,
      sendControl: client.sendControl,
    );
  }

  /// Connects to [target] with [hello], spooling recorded frames in [spoolDir]
  /// and reconnecting as [reconnect] says after a drop of a link the PC
  /// welcomed. A link that ends before its welcome closes.
  static Future<Result<TakeLink>> connect({
    required LinkTarget target,
    required HelloMessage hello,
    required TakeRecorder takes,
    required Directory spoolDir,
    ReconnectConfig reconnect = const ReconnectConfig(),
  }) async {
    final connected = await PhoneLinkClient.connect(
      target: target,
      hello: hello,
      spoolDir: spoolDir,
      reconnect: reconnect,
    );
    return switch (connected) {
      Ok(:final value) => Ok(TakeLink._(value, takes)),
      final Err<PhoneLinkClient> err => err.retype(),
    };
  }

  /// Sends one camera frame, numbered and flagged by the take rules.
  Result<void> sendFrame(FrameHeader header, Uint8List payload) =>
      client.sendMediaFrame(_takes.stamp(header), payload);

  /// Stops answering take messages and closes the link.
  Future<void> close() async {
    await _sub.cancel();
    await client.close();
  }
}
