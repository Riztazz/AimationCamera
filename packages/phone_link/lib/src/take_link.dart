import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'clock.dart';
import 'frame_header.dart';
import 'link.dart';
import 'link_config.dart';
import 'link_target.dart';
import 'messages.dart';
import 'phone_log.dart';
import 'protocol.dart';
import 'result.dart';
import 'status_meter.dart';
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
  final bool _deferRecord;
  String? _deferredTake;
  late final StreamSubscription<ControlMessage> _sub;

  TakeLink._(this.client, this._takes, this._deferRecord) {
    _sub = client.incoming.listen(_onMessage);
  }

  /// The error that refused the link's last connection attempt, which closed
  /// it, or null.
  ErrorMessage? get refusal => client.refusal;

  /// Arms a deferred `record` for [take] once any pending camera configure has
  /// finished, so the take keeps one mode from its first frame.
  void beginTake(String take) {
    if (_deferredTake != take) return;
    _deferredTake = null;
    _takes.onMessage(
      RecordMessage(take: take),
      sendMedia: client.sendMediaFrame,
      sendControl: client.sendControl,
    );
  }

  void _onMessage(ControlMessage message) {
    if (_deferRecord) {
      switch (message) {
        case RecordMessage(:final take):
          _deferredTake = take;
          return;
        case StopMessage(:final take) when _deferredTake == take:
          _deferredTake = null;
          _takes.onMessage(
            RecordMessage(take: take),
            sendMedia: client.sendMediaFrame,
            sendControl: client.sendControl,
          );
        case WelcomeMessage():
          _deferredTake = null;
        case _:
          break;
      }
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
  ///
  /// When [deferRecord] is true, `record` waits for [beginTake] so the caller
  /// can finish an in-flight camera configure before the first recorded frame.
  static Future<Result<TakeLink>> connect({
    required LinkTarget target,
    required HelloMessage hello,
    required TakeRecorder takes,
    required Directory spoolDir,
    bool deferRecord = false,
    ReconnectConfig reconnect = const ReconnectConfig(),
    Clock? clock,
    int? Function()? readFreeStorageBytes,
    PhoneLog? log,
    StatusInputs Function()? statusInputs,
    Duration statusInterval = statusEvery,
  }) async {
    final connected = await PhoneLinkClient.connect(
      target: target,
      hello: hello,
      clock: clock,
      spoolDir: spoolDir,
      readFreeStorageBytes: readFreeStorageBytes,
      reconnect: reconnect,
      log: log,
      statusInputs: statusInputs,
      statusInterval: statusInterval,
    );
    return switch (connected) {
      Ok(:final value) => Ok(TakeLink._(value, takes, deferRecord)),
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
