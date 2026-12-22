import '../camera_controls.dart';
import '../capabilities.dart';
import '../capability_queries.dart';
import '../frame_header_types.dart';
import '../message_types.dart';
import '../messages.dart';
import 'sim_settings_rules.dart';

/// Holds the simulated phone's applied settings and validates `configure` and `set` against a hello report.
final class SimSettingsState {
  final HelloMessage _hello;
  final int? _clipWidthPx;
  final int? _clipHeightPx;
  final int? _clipFps;
  Lens _lens;
  int _widthPx;
  int _heightPx;
  int _fps;
  int _mbps;
  int _keyIntervalS;
  double _zoom;
  FocusControl _focus;
  ShutterControl _shutter;
  IsoControl _iso;
  WhiteBalanceMode _whiteBalance;
  String _stabilization;
  bool _torch;
  bool _depth;
  int _depthFps;
  bool _autoLocked = false;

  SimSettingsState._(
    this._hello,
    this._clipWidthPx,
    this._clipHeightPx,
    this._clipFps,
    this._lens,
    this._widthPx,
    this._heightPx,
    this._fps,
    this._mbps,
    this._keyIntervalS,
    this._zoom,
    this._focus,
    this._shutter,
    this._iso,
    this._whiteBalance,
    this._stabilization,
    this._torch,
    this._depth,
    this._depthFps,
  );

  /// Creates the initial simulator settings from [hello]'s first lens and mode.
  factory SimSettingsState.fromHello(
    HelloMessage hello, {
    int initialFps = 60,
    int? clipWidthPx,
    int? clipHeightPx,
    int? clipFps,
    bool initialDepth = false,
  }) {
    final lens = hello.lenses.first;
    final mode = lens.modes.first;
    final fps =
        clipFps ??
        (mode.fps.contains(initialFps) ? initialFps : mode.fps.first);
    final maxMbps = hello.encoders.isNotEmpty
        ? hello.encoders.first.max.mbps
        : 80;
    final depthOn =
        initialDepth && supportsLensFeature(lens, LensFeature.depth);
    final depthFps = depthOn
        ? (lens.depth!.modes.first.maxDepthFps > 0
              ? lens.depth!.modes.first.maxDepthFps
              : 30)
        : 0;
    return SimSettingsState._(
      hello,
      clipWidthPx,
      clipHeightPx,
      clipFps,
      lens,
      clipWidthPx ?? mode.widthPx,
      clipHeightPx ?? mode.heightPx,
      fps,
      maxMbps < 80 ? maxMbps : 80,
      1,
      1.0,
      FocusControl(
        mode: FocusMode.auto,
        position: supportsLensFeature(lens, LensFeature.focusPosition)
            ? 0.5
            : null,
      ),
      const ShutterControl(mode: ShutterMode.auto, nowS: 0.004),
      const IsoControl(mode: IsoMode.auto, now: 320),
      WhiteBalanceMode.auto,
      lens.stabilizationOff ? 'off' : 'auto',
      false,
      depthOn,
      depthFps,
    );
  }

  /// Active lens capability metadata.
  Lens get activeLens => _lens;

  /// Active lens sensor orientation (`90` back, `270` front, or lens value).
  int get sensorOrientationDeg => _lens.sensorOrientationDeg;

  /// Active lens facing (`back` or `front`).
  String get facing => _lens.position;

  /// Whether `record.autoLock` is currently active.
  bool get isAutoLocked => _autoLocked;

  /// Whether depth capture is enabled in the active configuration.
  bool get depthEnabled => _depth;

  /// Configured depth frame rate (`0` when depth is disabled).
  int get depthFps => _depthFps;

  /// Snapshot of current settings as an unsolicited [SettingsMessage] (`replyTo: null`).
  SettingsMessage snapshot({int? replyTo}) =>
      _buildMessage(const <RefusedSetting>[], replyTo: replyTo);

  /// Computes AIMF frame header lock + sensor validity flags reflecting current controls and `autoLock`.
  int frameFlags() {
    var flags = FrameFlag.intrinsicsValid | FrameFlag.imuValid;
    if (_autoLocked ||
        _shutter.mode == ShutterMode.fixed ||
        _iso.mode == IsoMode.fixed) {
      flags |= FrameFlag.exposureLocked;
    }
    if (_autoLocked || _focus.mode != FocusMode.auto) {
      flags |= FrameFlag.focusLocked;
    }
    if (_autoLocked || _whiteBalance == WhiteBalanceMode.locked) {
      flags |= FrameFlag.whiteBalanceLocked;
    }
    return flags;
  }

  /// Engages or releases `record.autoLock` AE/AF/AWB lock state.
  void setAutoLock(bool locked) {
    _autoLocked = locked;
  }

  /// Applies [message] against the hello report and clip facts, returning settings with `replyTo: message.cmdId`.
  SettingsMessage applyConfigure(ConfigureMessage message) {
    final refused = <RefusedSetting>[];
    final askedLens = _hello.lenses
        .where((l) => l.id == message.lens)
        .firstOrNull;
    if (askedLens == null) {
      return _buildMessage([
        refuseSetting(
          'lens',
          message.lens,
          'No lens with id ${message.lens} in this device report.',
        ),
      ], replyTo: message.cmdId);
    }
    final lensChanged = askedLens.id != _lens.id;
    _lens = askedLens;
    _stabilization = askedLens.stabilizationOff ? 'off' : 'auto';
    if (lensChanged) {
      _fitControlsToLens(askedLens);
    }
    _applyModeAndFps(askedLens, message, lensChanged, refused);
    final maxMbps = _hello.encoders.isNotEmpty
        ? _hello.encoders.first.max.mbps
        : null;
    if (message.mbps <= 0 || (maxMbps != null && message.mbps > maxMbps)) {
      refused.add(
        refuseSetting(
          'mbps',
          message.mbps,
          maxMbps != null
              ? 'Encoder supports up to $maxMbps Mbps.'
              : 'Bitrate must be at least 1 Mbps.',
        ),
      );
    } else {
      _mbps = message.mbps;
    }
    if (message.keyIntervalS <= 0) {
      refused.add(
        refuseSetting(
          'keyInterval_s',
          message.keyIntervalS,
          'Key-frame interval must be at least 1 s.',
        ),
      );
    } else {
      _keyIntervalS = message.keyIntervalS;
    }
    _applyDepth(askedLens, message, refused);
    return _buildMessage(refused, replyTo: message.cmdId);
  }

  void _applyDepth(
    Lens lens,
    ConfigureMessage message,
    List<RefusedSetting> refused,
  ) {
    if (!message.depth) {
      _depth = false;
      _depthFps = 0;
      return;
    }
    final cap = lens.depth;
    if (cap == null || cap.modes.isEmpty) {
      _depth = false;
      _depthFps = 0;
      refused.add(
        refuseSetting(
          'depth',
          true,
          'Lens ${lens.id} does not support depth capture.',
        ),
      );
      return;
    }
    final maxFps = cap.modes.first.maxDepthFps;
    final askedFps = message.depthFps ?? maxFps;
    if (askedFps <= 0 || askedFps > maxFps) {
      _depth = true;
      _depthFps = maxFps;
      refused.add(
        refuseSetting(
          'depthFps',
          askedFps,
          'Depth frame rate must be between 1 and $maxFps fps.',
        ),
      );
    } else {
      _depth = true;
      _depthFps = askedFps;
    }
  }

  void _fitControlsToLens(Lens lens) {
    _focus = fitFocusToLens(lens, _focus);
    _shutter = fitShutterToLens(lens, _shutter);
    _iso = fitIsoToLens(lens, _iso);
    if (!lens.whiteBalanceModes.contains(_whiteBalance.wire)) {
      _whiteBalance = WhiteBalanceMode.auto;
    }
    if (_torch && !supportsLensFeature(lens, LensFeature.torch)) {
      _torch = false;
    }
  }

  void _applyModeAndFps(
    Lens lens,
    ConfigureMessage message,
    bool lensChanged,
    List<RefusedSetting> refused,
  ) {
    if (_clipWidthPx != null || _clipHeightPx != null || _clipFps != null) {
      final clipW = _clipWidthPx ?? _widthPx;
      final clipH = _clipHeightPx ?? _heightPx;
      final clipFps = _clipFps ?? _fps;
      final clipLabel = '${clipW}x$clipH at $clipFps fps';
      var refusedW = false;
      var refusedFps = false;
      if (_clipWidthPx != null && message.widthPx != _clipWidthPx) {
        refusedW = true;
        refused.add(
          refuseSetting('w', message.widthPx, 'Simulator clip is $clipLabel.'),
        );
      } else {
        _widthPx = message.widthPx;
      }
      if (_clipHeightPx != null && message.heightPx != _clipHeightPx) {
        refused.add(
          refuseSetting('h', message.heightPx, 'Simulator clip is $clipLabel.'),
        );
      } else {
        _heightPx = message.heightPx;
      }
      if (_clipFps != null && message.fps != _clipFps) {
        refusedFps = true;
        refused.add(
          refuseSetting('fps', message.fps, 'Simulator clip is $clipLabel.'),
        );
      } else {
        _fps = message.fps;
      }
      final lensMode = lens.modes
          .where((m) => m.widthPx == clipW && m.heightPx == clipH)
          .firstOrNull;
      if (lensMode == null && !refusedW) {
        refused.add(
          refuseSetting(
            'w',
            clipW,
            'Lens ${lens.id} has no ${clipW}x$clipH mode for clip $clipLabel.',
          ),
        );
      } else if (lensMode != null &&
          !lensMode.fps.contains(clipFps) &&
          !refusedFps) {
        refused.add(
          refuseSetting(
            'fps',
            clipFps,
            'Lens ${lens.id} does not support $clipFps fps at ${clipW}x$clipH for clip $clipLabel.',
          ),
        );
      }
      return;
    }

    final askedMode = lens.modes
        .where(
          (m) => m.widthPx == message.widthPx && m.heightPx == message.heightPx,
        )
        .firstOrNull;
    if (askedMode == null) {
      refused.add(
        refuseSetting(
          'w',
          message.widthPx,
          'This lens has no ${message.widthPx}x${message.heightPx} mode.',
        ),
      );
      if (lensChanged) {
        final fallback =
            lens.modes
                .where((m) => m.widthPx == _widthPx && m.heightPx == _heightPx)
                .firstOrNull ??
            lens.modes.first;
        _widthPx = fallback.widthPx;
        _heightPx = fallback.heightPx;
        if (!fallback.fps.contains(_fps)) {
          _fps = nearestFps(fallback.fps, _fps);
        }
      }
      return;
    }
    _widthPx = message.widthPx;
    _heightPx = message.heightPx;
    if (askedMode.fps.contains(message.fps)) {
      _fps = message.fps;
    } else {
      final other = lens.modes
          .where((m) => m.fps.contains(message.fps))
          .firstOrNull;
      final reason = other != null
          ? 'This lens gives ${message.fps} fps only at ${other.widthPx}x${other.heightPx}.'
          : 'This lens does not support ${message.fps} fps at ${message.widthPx}x${message.heightPx}.';
      refused.add(refuseSetting('fps', message.fps, reason));
      if (lensChanged || !askedMode.fps.contains(_fps)) {
        _fps = nearestFps(askedMode.fps, message.fps);
      }
    }
  }

  /// Applies [message] against the active lens and returns settings with `replyTo: message.cmdId`.
  SettingsMessage applySet(SetMessage message) {
    final refused = <RefusedSetting>[];
    if (message.zoom case final double zoom) {
      if (!zoom.isFinite || zoom <= 0) {
        refused.add(
          refuseSetting('zoom', zoom, 'Zoom must be a positive finite number.'),
        );
      } else {
        _zoom = zoom;
      }
    }
    if (message.focus case final SetFocus focus) {
      _focus = applyFocusRule(_lens, _focus, focus, refused);
    }
    if (message.shutter case final SetShutter shutter) {
      _shutter = applyShutterRule(_lens, _shutter, shutter, refused);
    }
    if (message.iso case final SetIso iso) {
      _iso = applyIsoRule(_lens, _iso, iso, refused);
    }
    if (message.whiteBalance case final WhiteBalanceMode wb) {
      if (!_lens.whiteBalanceModes.contains(wb.wire)) {
        refused.add(
          refuseSetting(
            'whiteBalance',
            wb.wire,
            'This lens does not support ${wb.wire} white balance.',
          ),
        );
      } else {
        _whiteBalance = wb;
      }
    }
    if (message.torch case final bool torch) {
      if (torch && !supportsLensFeature(_lens, LensFeature.torch)) {
        refused.add(refuseSetting('torch', true, 'This lens has no torch.'));
      } else {
        _torch = torch;
      }
    }
    return _buildMessage(refused, replyTo: message.cmdId);
  }

  SettingsMessage _buildMessage(List<RefusedSetting> refused, {int? replyTo}) =>
      SettingsMessage(
        replyTo: replyTo,
        lens: _lens.id,
        widthPx: _widthPx,
        heightPx: _heightPx,
        fps: _fps,
        mbps: _mbps,
        keyIntervalS: _keyIntervalS,
        zoom: _zoom,
        focus: _focus,
        shutter: _shutter,
        iso: _iso,
        whiteBalance: _whiteBalance,
        stabilization: _stabilization,
        torch: _torch,
        depth: _depth,
        depthFps: _depth ? _depthFps : 0,
        refused: refused,
      );
}
