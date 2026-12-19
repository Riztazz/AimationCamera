import '../../data/camera_api.g.dart';
import 'live_state.dart';

/// Returns [state] updated with the metrics of [frame] and [droppedFrames].
LiveState applyFrameStats(
  LiveState state,
  EncodedFrame frame, {
  required int droppedFrames,
}) {
  final shutterDen = frame.exposureNs > 0
      ? (1e9 / frame.exposureNs).round()
      : 0;
  final mbps = (frame.bytes.length * 8.0 * state.fps) / 1e6;
  return state.copyWith(
    width: frame.width,
    height: frame.height,
    frameCount: state.frameCount + 1,
    droppedFrames: droppedFrames,
    frameRateHz: state.fps,
    mbps: (mbps * 10.0).roundToDouble() / 10.0,
    shutterLabel: shutterDen > 0 ? '1/$shutterDen' : 'auto',
    iso: frame.iso.round(),
    exposureLocked: (frame.flags & 0x02) != 0,
  );
}
