import '../camera_controls.dart';
import '../capabilities.dart';
import '../capability_queries.dart';
import '../message_types.dart';

/// Builds a [RefusedSetting] entry for a rejected field update.
RefusedSetting refuseSetting(String field, Object asked, String reason) =>
    RefusedSetting(field: field, asked: asked, reason: reason);

/// Validates [focus] against [lens], returning the next state or appending a refusal.
FocusControl applyFocusRule(
  Lens lens,
  FocusControl current,
  SetFocus focus,
  List<RefusedSetting> refused,
) => switch (focus) {
  FocusAuto() =>
    lens.focusModes.contains('auto')
        ? const FocusControl(mode: FocusMode.auto)
        : _keepFocus(
            current,
            refused,
            'auto',
            'This lens does not support auto focus.',
          ),
  FocusLocked() =>
    supportsLensFeature(lens, LensFeature.focusLock)
        ? FocusControl(mode: FocusMode.locked, position: current.position)
        : _keepFocus(
            current,
            refused,
            'locked',
            'This lens does not support locked focus.',
          ),
  FocusPosition(:final position) => _applyFocusPosition(
    lens,
    current,
    position,
    refused,
  ),
};

FocusControl _applyFocusPosition(
  Lens lens,
  FocusControl current,
  double position,
  List<RefusedSetting> refused,
) {
  if (!supportsLensFeature(lens, LensFeature.focusPosition)) {
    return _keepFocus(
      current,
      refused,
      'position',
      'This lens does not support manual focus position.',
    );
  }
  if (!position.isFinite || position < 0.0 || position > 1.0) {
    return _keepFocus(
      current,
      refused,
      position,
      'Focus position must be between 0.0 and 1.0.',
    );
  }
  return FocusControl(mode: FocusMode.position, position: position);
}

FocusControl _keepFocus(
  FocusControl current,
  List<RefusedSetting> refused,
  Object asked,
  String reason,
) {
  refused.add(refuseSetting('focus', asked, reason));
  return current;
}

/// Validates [shutter] against [lens], returning the next state or appending a refusal.
ShutterControl applyShutterRule(
  Lens lens,
  ShutterControl current,
  SetShutter shutter,
  List<RefusedSetting> refused,
) => switch (shutter) {
  ShutterAuto() => ShutterControl(mode: ShutterMode.auto, nowS: current.nowS),
  ShutterCap(:final capS) =>
    _checkShutterRange(lens, capS, refused)
        ? ShutterControl(mode: ShutterMode.cap, capS: capS, nowS: capS)
        : current,
  ShutterFixed(:final fixedS) =>
    _checkShutterRange(lens, fixedS, refused)
        ? ShutterControl(mode: ShutterMode.fixed, fixedS: fixedS, nowS: fixedS)
        : current,
};

bool _checkShutterRange(
  Lens lens,
  double seconds,
  List<RefusedSetting> refused,
) {
  final range = lens.shutterNs;
  if (range == null) {
    refused.add(
      refuseSetting(
        'shutter',
        seconds,
        'This lens does not report a manual shutter range.',
      ),
    );
    return false;
  }
  if (!seconds.isFinite) {
    refused.add(
      refuseSetting(
        'shutter',
        seconds,
        'Shutter must be a finite duration in seconds.',
      ),
    );
    return false;
  }
  final (minNs, maxNs) = range;
  final askedNs = (seconds * 1e9).round();
  if (askedNs < minNs || askedNs > maxNs) {
    refused.add(
      refuseSetting(
        'shutter',
        seconds,
        'Shutter ${seconds}s is outside lens range (${minNs / 1e9}s to ${maxNs / 1e9}s).',
      ),
    );
    return false;
  }
  return true;
}

/// Returns the value in [supported] closest to [asked], or [asked] if empty.
int nearestFps(List<int> supported, int asked) => supported.isEmpty
    ? asked
    : supported.reduce(
        (best, value) =>
            (value - asked).abs() < (best - asked).abs() ? value : best,
      );

/// Fits [current] focus to what [lens] supports.
FocusControl fitFocusToLens(Lens lens, FocusControl current) =>
    switch (current.mode) {
      FocusMode.auto =>
        lens.focusModes.contains('auto')
            ? current
            : const FocusControl(mode: FocusMode.auto),
      FocusMode.locked =>
        supportsLensFeature(lens, LensFeature.focusLock)
            ? FocusControl(
                mode: FocusMode.locked,
                position: supportsLensFeature(lens, LensFeature.focusPosition)
                    ? current.position
                    : null,
              )
            : const FocusControl(mode: FocusMode.auto),
      FocusMode.position =>
        supportsLensFeature(lens, LensFeature.focusPosition)
            ? current
            : const FocusControl(mode: FocusMode.auto),
    };

/// Fits [current] shutter to [lens]'s supported manual shutter range.
ShutterControl fitShutterToLens(Lens lens, ShutterControl current) {
  if (current.mode == ShutterMode.auto) return current;
  final range = lens.shutterNs;
  if (range == null) {
    return ShutterControl(mode: ShutterMode.auto, nowS: current.nowS);
  }
  final (minNs, maxNs) = range;
  final minS = minNs / 1e9;
  final maxS = maxNs / 1e9;
  return switch (current.mode) {
    ShutterMode.cap => () {
      final fitted = (current.capS ?? minS).clamp(minS, maxS);
      return ShutterControl(mode: ShutterMode.cap, capS: fitted, nowS: fitted);
    }(),
    ShutterMode.fixed => () {
      final fitted = (current.fixedS ?? minS).clamp(minS, maxS);
      return ShutterControl(
        mode: ShutterMode.fixed,
        fixedS: fitted,
        nowS: fitted,
      );
    }(),
    ShutterMode.auto => current,
  };
}

/// Fits [current] ISO to [lens]'s supported manual ISO range.
IsoControl fitIsoToLens(Lens lens, IsoControl current) {
  if (current.mode == IsoMode.auto) return current;
  final range = lens.iso;
  if (range == null) {
    return IsoControl(mode: IsoMode.auto, now: current.now);
  }
  final (minIso, maxIso) = range;
  final fitted = (current.iso ?? minIso).clamp(minIso, maxIso);
  return IsoControl(mode: IsoMode.fixed, iso: fitted, now: fitted);
}

/// Validates [iso] against [lens], returning the next state or appending a refusal.
IsoControl applyIsoRule(
  Lens lens,
  IsoControl current,
  SetIso iso,
  List<RefusedSetting> refused,
) {
  switch (iso) {
    case IsoAuto():
      return IsoControl(mode: IsoMode.auto, now: current.now);
    case IsoFixed(iso: final askedIso):
      final range = lens.iso;
      if (range == null) {
        refused.add(
          refuseSetting(
            'iso',
            askedIso,
            'This lens does not report a manual ISO range.',
          ),
        );
        return current;
      }
      final (minIso, maxIso) = range;
      if (askedIso < minIso || askedIso > maxIso) {
        refused.add(
          refuseSetting(
            'iso',
            askedIso,
            'ISO $askedIso is outside lens range ($minIso to $maxIso).',
          ),
        );
        return current;
      }
      return IsoControl(mode: IsoMode.fixed, iso: askedIso, now: askedIso);
  }
}
