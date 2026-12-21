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
import 'take_store.dart';

/// The phone app's link to AImation: a [PhoneLinkClient] that reconnects,
/// stores recorded frames in [TakeStore], and runs one [TakeRecorder] over every frame.
final class TakeLink {
  /// The underlying link, for its events and control messages.
  final PhoneLinkClient client;

  final TakeRecorder _takes;
  final HelloMessage _hello;
  final SettingsMessage? Function()? _activeSettings;
  final bool _deferRecord;
  RecordMessage? _deferredRecord;
  late final StreamSubscription<ControlMessage> _sub;

  TakeLink._(
    this.client,
    this._takes,
    this._hello,
    this._activeSettings,
    this._deferRecord,
  ) {
    _sub = client.incoming.listen(_onMessage);
  }

  /// The error that refused the link's last connection attempt, which closed it, or null.
  ErrorMessage? get refusal => client.refusal;

  /// Arms a deferred `record` for [take] once any pending camera configure has finished,
  /// starting the take in [TakeStore] with active camera [settings].
  void beginTake(String take, {SettingsMessage? settings}) {
    final pending = _deferredRecord;
    if (pending == null || pending.take != take) return;
    _deferredRecord = null;
    if (_startStoreTake(take, settings: settings) case final Err<void> err) {
      client.sendControl(
        CmdAckMessage(
          replyTo: pending.cmdId,
          ok: false,
          id: err.id,
          message: err.message,
          fix: err.fix,
        ),
      );
      return;
    }
    _takes.onMessage(
      pending,
      sendMedia: client.sendMediaFrame,
      sendControl: client.sendControl,
    );
    client.sendControl(CmdAckMessage(replyTo: pending.cmdId, ok: true));
  }

  /// Cleanly stops any active recording locally (e.g. on `< 512 MB` storage low)
  /// and sends unsolicited `stopped(replyTo: null)` when linked.
  void stopLocalAndSave() {
    final active = _takes.take;
    if (active == null) return;
    _takes.stopLocal(
      sendMedia: client.sendMediaFrame,
      sendControl: client.sendControl,
    );
    client.takeStore?.finishTake(active, complete: true);
    client.sendTakesList();
  }

  /// Aborts any active `stream=1` upload locally, returning the aborted take ID or null.
  String? abortLocalUpload() => client.abortLocalUpload();

  Result<void> _startStoreTake(String take, {SettingsMessage? settings}) {
    final store = client.takeStore;
    if (store == null) return const Ok<void>(null);
    final resolvedSettings = settings ?? _activeSettings?.call();
    return store.startTake(
      take,
      hello: _hello,
      settings: resolvedSettings,
      isLive: true,
    );
  }

  void _onMessage(ControlMessage message) {
    if (_deferRecord) {
      switch (message) {
        case final RecordMessage rec:
          _deferredRecord = rec;
          return;
        case final StopMessage stop when _deferredRecord?.take == stop.take:
          final rec = _deferredRecord!;
          _deferredRecord = null;
          if (_startStoreTake(rec.take) case final Err<void> err) {
            client.sendControl(
              CmdAckMessage(
                replyTo: rec.cmdId,
                ok: false,
                id: err.id,
                message: err.message,
                fix: err.fix,
              ),
            );
            client.sendControl(
              CmdAckMessage(
                replyTo: stop.cmdId,
                ok: false,
                id: 'camera.stop.idle',
                message: 'No active recording named ${stop.take}.',
                fix: 'Start a recording before stopping it.',
              ),
            );
            return;
          }
          _takes.onMessage(
            rec,
            sendMedia: client.sendMediaFrame,
            sendControl: client.sendControl,
          );
          client.sendControl(CmdAckMessage(replyTo: rec.cmdId, ok: true));
          _takes.onMessage(
            stop,
            sendMedia: client.sendMediaFrame,
            sendControl: client.sendControl,
          );
          client.takeStore?.finishTake(stop.take, complete: true);
          return;
        case WelcomeMessage():
          _deferredRecord = null;
        case _:
          break;
      }
    } else if (message is RecordMessage) {
      if (_startStoreTake(message.take) case final Err<void> err) {
        client.sendControl(
          CmdAckMessage(
            replyTo: message.cmdId,
            ok: false,
            id: err.id,
            message: err.message,
            fix: err.fix,
          ),
        );
        return;
      }
      _takes.onMessage(
        message,
        sendMedia: client.sendMediaFrame,
        sendControl: client.sendControl,
      );
      client.sendControl(CmdAckMessage(replyTo: message.cmdId, ok: true));
      return;
    }

    if (message is StopMessage) {
      if (_takes.take != message.take) {
        client.sendControl(
          CmdAckMessage(
            replyTo: message.cmdId,
            ok: false,
            id: 'camera.stop.idle',
            message: 'No active recording named ${message.take}.',
            fix: 'Start a recording before stopping it.',
          ),
        );
        return;
      }
      _takes.onMessage(
        message,
        sendMedia: client.sendMediaFrame,
        sendControl: client.sendControl,
      );
      client.takeStore?.finishTake(message.take, complete: true);
      return;
    }

    if (message is WelcomeMessage) {
      final take = message.take;
      final completedLocally =
          take != null &&
          (client.takeStore?.manifestFor(take)?.complete ?? false);
      final forwarded = completedLocally && _takes.endedTake != take
          ? WelcomeMessage(
              protocol: message.protocol,
              shared: message.shared,
              session: message.session,
              ackSeq: message.ackSeq,
              take: null,
              configure: message.configure,
              savedTakes: message.savedTakes,
            )
          : message;
      _takes.onMessage(
        forwarded,
        sendMedia: client.sendMediaFrame,
        sendControl: client.sendControl,
      );
      return;
    }

    _takes.onMessage(
      message,
      sendMedia: client.sendMediaFrame,
      sendControl: client.sendControl,
    );
  }

  /// Connects to [target] with [hello], persisting recorded takes in [storeDir] (or [takeStore]).
  static Future<Result<TakeLink>> connect({
    required LinkTarget target,
    required HelloMessage hello,
    required TakeRecorder takes,
    TakeStore? takeStore,
    Directory? storeDir,
    TakeStorePolicy storePolicy = const TakeStorePolicy(),
    bool deferRecord = false,
    ReconnectConfig reconnect = const ReconnectConfig(),
    LivenessConfig liveness = const LivenessConfig(),
    Clock? clock,
    int? Function()? readFreeStorageBytes,
    PhoneLog? log,
    StatusInputs Function()? statusInputs,
    Duration statusInterval = statusEvery,
    void Function(bool uploading)? onUploadStateChanged,
    SettingsMessage? Function()? fallbackUploadSettings,
  }) async {
    TakeLink? linkRef;
    final connected = await PhoneLinkClient.connect(
      target: target,
      hello: hello,
      clock: clock,
      takeStore: takeStore,
      storeDir: storeDir,
      storePolicy: storePolicy,
      readFreeStorageBytes: readFreeStorageBytes,
      reconnect: reconnect,
      liveness: liveness,
      log: log,
      statusInputs: statusInputs,
      statusInterval: statusInterval,
      autoStartStoreOnRecord: false,
      onUploadStateChanged: onUploadStateChanged,
      fallbackUploadSettings: fallbackUploadSettings,
      onLowStorageStop: (_) => linkRef?.stopLocalAndSave(),
    );
    return switch (connected) {
      Ok(:final value) => () {
        final link = TakeLink._(
          value,
          takes,
          hello,
          fallbackUploadSettings,
          deferRecord,
        );
        linkRef = link;
        return Ok(link);
      }(),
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
