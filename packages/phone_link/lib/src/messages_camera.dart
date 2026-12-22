part of 'messages.dart';

/// PC command selecting lens, resolution, frame rate, bitrate, and key interval.
final class ConfigureMessage extends ControlMessage {
  final int cmdId;
  final String lens;
  final int widthPx;
  final int heightPx;
  final int fps;
  final int mbps;
  final int keyIntervalS;
  final bool depth;
  final int? depthFps;

  const ConfigureMessage({
    this.cmdId = 1,
    required this.lens,
    required this.widthPx,
    required this.heightPx,
    required this.fps,
    required this.mbps,
    required this.keyIntervalS,
    this.depth = false,
    this.depthFps,
  });

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'configure',
    'cmdId': cmdId,
    'lens': lens,
    'w': widthPx,
    'h': heightPx,
    'fps': fps,
    'mbps': mbps,
    'keyInterval_s': keyIntervalS,
    'depth': depth,
    if (depth && depthFps != null) 'depthFps': depthFps,
  };
}

/// PC command updating live camera controls.
final class SetMessage extends ControlMessage {
  final int cmdId;
  final double? zoom;
  final SetFocus? focus;
  final SetShutter? shutter;
  final SetIso? iso;
  final WhiteBalanceMode? whiteBalance;
  final bool? torch;

  const SetMessage({
    this.cmdId = 1,
    this.zoom,
    this.focus,
    this.shutter,
    this.iso,
    this.whiteBalance,
    this.torch,
  });

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'set',
    'cmdId': cmdId,
    if (zoom != null) 'zoom': zoom,
    if (focus != null) 'focus': focus!.toJson(),
    if (shutter != null) 'shutter': shutter!.toJson(),
    if (iso != null) 'iso': iso!.toJson(),
    if (whiteBalance != null)
      'whiteBalance': <String, Object?>{'mode': whiteBalance!.wire},
    if (torch != null) 'torch': torch,
  };
}

/// Phone report of applied settings and any refused fields.
final class SettingsMessage extends ControlMessage {
  final int? replyTo;
  final String lens;
  final int widthPx;
  final int heightPx;
  final int fps;
  final int mbps;
  final int keyIntervalS;
  final double zoom;
  final FocusControl focus;
  final ShutterControl shutter;
  final IsoControl iso;
  final WhiteBalanceMode whiteBalance;
  final String stabilization;
  final bool torch;
  final bool depth;
  final int depthFps;
  final List<RefusedSetting> refused;

  const SettingsMessage({
    this.replyTo,
    required this.lens,
    required this.widthPx,
    required this.heightPx,
    required this.fps,
    required this.mbps,
    required this.keyIntervalS,
    required this.zoom,
    required this.focus,
    required this.shutter,
    required this.iso,
    required this.whiteBalance,
    required this.stabilization,
    required this.torch,
    this.depth = false,
    this.depthFps = 0,
    required this.refused,
  });

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'settings',
    'replyTo': replyTo,
    'lens': lens,
    'w': widthPx,
    'h': heightPx,
    'fps': fps,
    'mbps': mbps,
    'keyInterval_s': keyIntervalS,
    'zoom': zoom,
    'focus': focus.toJson(),
    'shutter': shutter.toJson(),
    'iso': iso.toJson(),
    'whiteBalance': <String, Object?>{'mode': whiteBalance.wire},
    'stabilization': stabilization,
    'torch': torch,
    'depth': depth,
    'depthFps': depth ? depthFps : 0,
    'refused': refused.map((r) => r.toJson()).toList(),
  };
}
