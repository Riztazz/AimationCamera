import 'package:flutter/foundation.dart';
import 'package:phone_link/phone_link.dart' show Err;

import '../../data/probe_repository.dart';

/// Immutable UI state of the C1 probe screen.
sealed class ProbeState {
  /// Creates a probe state.
  const ProbeState();
}

/// Waiting for the user to start the probe.
final class ProbeIdle extends ProbeState {
  /// Creates the idle state.
  const ProbeIdle();
}

/// Probe is executing [stage].
final class ProbeRunning extends ProbeState {
  /// Creates the running state.
  const ProbeRunning({required this.stage});

  /// Human-readable description of the active probe step.
  final String stage;
}

/// Probe finished and produced [json] saved at [savedPath].
final class ProbeDone extends ProbeState {
  /// Creates the completed state.
  const ProbeDone({
    required this.json,
    required this.savedPath,
    this.shareError,
  });

  /// Pretty-printed probe report JSON.
  final String json;

  /// File path inside the app's Documents folder, or empty if save failed.
  final String savedPath;

  /// Optional error from the last share sheet attempt.
  final String? shareError;
}

/// ViewModel for the C1 hardware probe screen.
final class ProbeViewModel extends ChangeNotifier {
  /// Creates a ViewModel backed by [repository].
  ProbeViewModel({required this._repository});

  final ProbeRepository _repository;
  ProbeState _state = const ProbeIdle();
  bool _disposed = false;

  /// Current immutable screen state.
  ProbeState get state => _state;

  /// Starts the full probe sequence if not already running.
  Future<void> runProbe() async {
    if (_state is ProbeRunning) {
      return;
    }
    _setState(const ProbeRunning(stage: 'Starting probe...'));
    final output = await _repository.runAll(
      onStage: (stage) => _setState(ProbeRunning(stage: stage)),
    );
    _setState(ProbeDone(json: output.json, savedPath: output.savedPath));
  }

  /// Opens the native share sheet for the saved report file.
  Future<void> shareReport() async {
    final current = _state;
    if (current is! ProbeDone || current.savedPath.isEmpty) {
      return;
    }
    final result = await _repository.share(current.savedPath);
    if (result case Err(:final message)) {
      _setState(
        ProbeDone(
          json: current.json,
          savedPath: current.savedPath,
          shareError: message,
        ),
      );
    }
  }

  void _setState(ProbeState next) {
    if (_disposed) return;
    _state = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
