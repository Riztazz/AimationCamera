import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:phone_link/phone_link.dart' as pl;
import 'package:phone_link/phone_link.dart' show Err;

import '../../data/camera_backend.dart';
import '../../data/camera_models.dart';
import '../../data/capture_controller.dart';
import '../../data/link_client.dart';
import '../../data/take_store_repository.dart';

/// Immutable UI state of the Saved Takes library screen.
final class TakesState {
  /// Creates a takes screen state.
  const TakesState({
    this.takes = const <pl.TakeManifest>[],
    this.isLinked = false,
    this.uploadingTake,
    this.uploadAckSeq = 0,
    this.uploadTotalSeq = 0,
    this.uploadRequested = false,
    this.statusMessage,
  });

  /// Completed and recoverable takes currently persisted in `TakeStore`.
  final List<pl.TakeManifest> takes;

  /// Whether a live link to AImation is currently connected.
  final bool isLinked;

  /// Take ID currently uploading or awaiting `uploadStart`, or null.
  final String? uploadingTake;

  /// Highest sequence number acknowledged on `stream=1`.
  final int uploadAckSeq;

  /// Total sequence count in the uploading take's manifest.
  final int uploadTotalSeq;

  /// True between sending `uploadRequest` and receiving `uploadStart`.
  final bool uploadRequested;

  /// Brief informational or error message shown at the top of the screen.
  final String? statusMessage;

  /// Whether an upload is currently in flight.
  bool get isUploading => uploadingTake != null;

  /// Upload progress fraction in `[0.0, 1.0]`, or null while indeterminate.
  double? get uploadFraction => uploadTotalSeq > 0
      ? (uploadAckSeq / uploadTotalSeq).clamp(0.0, 1.0)
      : null;

  /// Returns a copy with selected fields replaced.
  TakesState copyWith({
    List<pl.TakeManifest>? takes,
    bool? isLinked,
    String? uploadingTake,
    bool clearUploadingTake = false,
    int? uploadAckSeq,
    int? uploadTotalSeq,
    bool? uploadRequested,
    String? statusMessage,
    bool clearStatusMessage = false,
  }) => TakesState(
    takes: takes ?? this.takes,
    isLinked: isLinked ?? this.isLinked,
    uploadingTake: clearUploadingTake
        ? null
        : (uploadingTake ?? this.uploadingTake),
    uploadAckSeq: uploadAckSeq ?? this.uploadAckSeq,
    uploadTotalSeq: uploadTotalSeq ?? this.uploadTotalSeq,
    uploadRequested: uploadRequested ?? this.uploadRequested,
    statusMessage: clearStatusMessage
        ? null
        : (statusMessage ?? this.statusMessage),
  );
}

/// ViewModel for the Saved Takes library and 1-click LAN upload flow.
final class TakesViewModel extends ChangeNotifier {
  /// Creates a takes ViewModel backed by [_takeStore], [_link], and a shared
  /// [capture] controller (or builds one from [camera] in isolated tests).
  TakesViewModel({
    required this._takeStore,
    required this._link,
    CaptureController? capture,
    CameraBackend? camera,
  }) : assert(
         capture != null || camera != null,
         'Either capture or camera must be provided.',
       ),
       _ownsCapture = capture == null,
       _capture =
           capture ??
           CaptureController(
             camera: camera!,
             link: _link,
             takeStore: _takeStore,
           ) {
    _state = TakesState(
      takes: _takeStore.listTakes(),
      isLinked: _link.isConnected,
      uploadingTake: _link.activeUpload?.take,
      uploadAckSeq: _link.activeUpload?.ackSeq ?? 0,
      uploadTotalSeq: _link.activeUpload?.totalSeq ?? 0,
    );
    _storeSub = _takeStore.changes.listen((_) => refresh());
    _linkSub = _link.events.listen(_onLinkEvent);
  }

  final TakeStoreRepository _takeStore;
  final LinkClient _link;
  final bool _ownsCapture;
  final CaptureController _capture;

  late TakesState _state;
  StreamSubscription<void>? _storeSub;
  StreamSubscription<LinkEvent>? _linkSub;
  bool _disposed = false;

  /// Current immutable screen state.
  TakesState get state => _state;

  /// Reloads the takes list and connection flag from repositories.
  void refresh() {
    _setState(
      _state.copyWith(
        takes: _takeStore.listTakes(),
        isLinked: _link.isConnected,
      ),
    );
  }

  /// Requests 1-click LAN upload of [take], entering exclusive `Uploading` state
  /// and pausing live camera streaming for full LAN bandwidth.
  Future<void> uploadTake(String take) async {
    if (_disposed || !_link.isConnected || _state.isUploading) return;
    final manifest = _takeStore.manifestFor(take);
    _setState(
      _state.copyWith(
        uploadingTake: take,
        uploadAckSeq: 0,
        uploadTotalSeq: manifest?.lastSeq ?? 0,
        uploadRequested: true,
        clearStatusMessage: true,
      ),
    );
    await _pauseCamera();
    if (_disposed) return;
    final res = await _link.sendUploadRequest(take);
    if (_disposed) return;
    if (res case Err(:final message)) {
      await _resumeCamera();
      _setState(
        _state.copyWith(
          clearUploadingTake: true,
          uploadAckSeq: 0,
          uploadTotalSeq: 0,
          uploadRequested: false,
          statusMessage: message,
        ),
      );
    }
  }

  /// Cancels the active upload and resumes live camera streaming.
  Future<void> cancelUpload() async {
    final take = _state.uploadingTake;
    if (_disposed || take == null) return;
    await _link.sendUploadAbort(take);
    await _resumeCamera();
    _setState(
      _state.copyWith(
        clearUploadingTake: true,
        uploadAckSeq: 0,
        uploadTotalSeq: 0,
        uploadRequested: false,
        statusMessage: 'Cancelled upload of $take.',
      ),
    );
  }

  /// Deletes [take] permanently from local `TakeStore`.
  void deleteTake(String take) {
    if (_disposed || _state.uploadingTake == take) return;
    final res = _takeStore.deleteTake(take);
    if (res case Err(:final message)) {
      _setState(_state.copyWith(statusMessage: message));
      return;
    }
    _setState(
      _state.copyWith(
        takes: _takeStore.listTakes(),
        statusMessage: 'Deleted $take.',
      ),
    );
  }

  void _onLinkEvent(LinkEvent event) {
    if (_disposed) return;
    switch (event) {
      case LinkWelcome():
        _setState(
          _state.copyWith(isLinked: true, takes: _takeStore.listTakes()),
        );
      case LinkUploadStarted(:final take, :final ackSeq, :final totalSeq):
        unawaited(_pauseCamera());
        _setState(
          _state.copyWith(
            uploadingTake: take,
            uploadAckSeq: ackSeq,
            uploadTotalSeq: totalSeq,
            uploadRequested: false,
            clearStatusMessage: true,
          ),
        );
      case LinkUploadProgress(:final take, :final ackSeq, :final totalSeq):
        if (_state.uploadingTake == null || _state.uploadingTake == take) {
          _setState(
            _state.copyWith(
              uploadingTake: take,
              uploadAckSeq: ackSeq,
              uploadTotalSeq: totalSeq,
            ),
          );
        }
      case LinkUploadEnded(:final take, :final aborted):
        unawaited(_resumeCamera());
        _setState(
          _state.copyWith(
            takes: _takeStore.listTakes(),
            clearUploadingTake: true,
            uploadAckSeq: 0,
            uploadTotalSeq: 0,
            uploadRequested: false,
            statusMessage: aborted ? 'Upload of $take cancelled.' : null,
          ),
        );
      case LinkSaved(:final take):
        final wasUploading = _state.uploadingTake == take;
        if (wasUploading) {
          unawaited(_resumeCamera());
        }
        // Delete locally in case FakeLinkClient emitted LinkSaved without PhoneLinkClient.
        if (_takeStore.manifestFor(take) != null) {
          _takeStore.deleteTake(take);
        }
        _setState(
          _state.copyWith(
            takes: _takeStore.listTakes(),
            clearUploadingTake: wasUploading,
            uploadAckSeq: wasUploading ? 0 : _state.uploadAckSeq,
            uploadTotalSeq: wasUploading ? 0 : _state.uploadTotalSeq,
            uploadRequested: wasUploading ? false : _state.uploadRequested,
            statusMessage: 'Uploaded and saved $take on PC.',
          ),
        );
      case LinkDisconnected():
        unawaited(_resumeCamera());
        _setState(
          _state.copyWith(
            isLinked: false,
            clearUploadingTake: true,
            uploadAckSeq: 0,
            uploadTotalSeq: 0,
            uploadRequested: false,
          ),
        );
      case LinkError(:final message):
        if (_state.isUploading) {
          _setState(_state.copyWith(statusMessage: message));
        }
      case _:
        break;
    }
  }

  Future<void> _pauseCamera() async {
    await _capture.setStreamingPausedQueued(true);
  }

  Future<void> _resumeCamera() async {
    await _capture.setStreamingPausedQueued(false);
  }

  void _setState(TakesState next) {
    if (_disposed) return;
    _state = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_storeSub?.cancel());
    unawaited(_linkSub?.cancel());
    if (_ownsCapture) {
      if (_capture.isStreamingPaused) {
        unawaited(_capture.setStreamingPausedQueued(false));
      }
      _capture.dispose();
    }
    super.dispose();
  }
}
