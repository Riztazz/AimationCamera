import '../camera_controls.dart';
import '../capabilities.dart';
import '../capability_queries.dart';
import '../message_types.dart';
import '../messages.dart';
import 'sim_settings_rules.dart';

/// Holds the simulated phone's applied settings and validates `configure` and `set` against a hello report.
final class SimSettingsState {
  final HelloMessage _hello;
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

  SimSettingsState._(
    this._hello,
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
  );

  /// Creates the initial simulator settings from [hello]'s first lens and mode.
  factory SimSettingsState.fromHello(
    HelloMessage hello, {
    int initialFps = 60,
  }) {
    final lens = hello.lenses.first;
    final mode = lens.modes.first;
    final fps = mode.fps.contains(initialFps) ? initialFps : mode.fps.first;
    final maxMbps = hello.encoders.isNotEmpty
        ? hello.encoders.first.max.mbps
        : 80;
    return SimSettingsState._(
      hello,
      lens,
      mode.widthPx,
      mode.heightPx,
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
    );
  }

  /// Applies [message] against the hello report and returns the resulting settings.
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
      ]);
    }
    _lens = askedLens;
    _stabilization = askedLens.stabilizationOff ? 'off' : 'auto';
    final mode = askedLens.modes
        .where(
          (m) => m.widthPx == message.widthPx && m.heightPx == message.heightPx,
        )
        .firstOrNull;
    if (mode == null) {
      refused.add(
        refuseSetting(
          'w',
          message.widthPx,
          'This lens has no ${message.widthPx}x${message.heightPx} mode.',
        ),
      );
    } else {
      _widthPx = message.widthPx;
      _heightPx = message.heightPx;
      if (mode.fps.contains(message.fps)) {
        _fps = message.fps;
      } else {
        final other = askedLens.modes
            .where((m) => m.fps.contains(message.fps))
            .firstOrNull;
        final reason = other != null
            ? 'This lens gives ${message.fps} fps only at ${other.widthPx}x${other.heightPx}.'
            : 'This lens does not support ${message.fps} fps at ${message.widthPx}x${message.heightPx}.';
        refused.add(refuseSetting('fps', message.fps, reason));
      }
    }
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
    return _buildMessage(refused);
  }

  /// Applies [message] against the active lens and returns the resulting settings.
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
    return _buildMessage(refused);
  }

  SettingsMessage _buildMessage(List<RefusedSetting> refused) =>
      SettingsMessage(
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
        refused: refused,
      );
}
