/// Command line of the phone simulator.
const String simUsage =
    'Usage: dart run bin/sim.dart --link "<qr url>" --clip <file.h264> '
    '--report <hello.json> [--fps 60] [--protocol N] [--shared <pin>] '
    '[--loop] [--port N] [--drop-after <s> --drop-for <s>]';

/// Parsed command line of the phone simulator.
final class SimArgs {
  final String link;
  final String clipPath;
  final String reportPath;
  final int fps;
  final int? protocol;
  final String? sharedPin;
  final bool loop;
  final int? port;
  final Duration? dropAfter;
  final Duration? dropFor;

  const SimArgs({
    required this.link,
    required this.clipPath,
    required this.reportPath,
    required this.fps,
    this.protocol,
    this.sharedPin,
    required this.loop,
    this.port,
    this.dropAfter,
    this.dropFor,
  });
}

/// Parses the simulator's command line, or returns null when it does not match [simUsage].
SimArgs? parseSimArgs(List<String> args) {
  final values = <String, String>{};
  var loop = false;
  for (var i = 0; i < args.length; i++) {
    final flag = args[i];
    if (flag == '--loop') {
      loop = true;
      continue;
    }
    if (!_valueFlags.contains(flag) || i + 1 >= args.length) {
      return null;
    }
    values[flag] = args[++i];
  }
  final link = values['--link'];
  final clip = values['--clip'];
  final report = values['--report'];
  final fps = int.tryParse(values['--fps'] ?? '60');
  if (link == null || clip == null || report == null) {
    return null;
  }
  if (fps == null || fps <= 0) {
    return null;
  }
  final rawDropAfter = values['--drop-after'];
  final rawDropFor = values['--drop-for'];
  if ((rawDropAfter == null) != (rawDropFor == null)) {
    return null;
  }
  final dropAfter = rawDropAfter == null
      ? null
      : _positiveSeconds(rawDropAfter);
  final dropFor = rawDropFor == null ? null : _positiveSeconds(rawDropFor);
  if (rawDropAfter != null && (dropAfter == null || dropFor == null)) {
    return null;
  }
  return SimArgs(
    link: link,
    clipPath: clip,
    reportPath: report,
    fps: fps,
    protocol: _optionalInt(values['--protocol']),
    sharedPin: values['--shared'],
    loop: loop,
    port: _optionalInt(values['--port']),
    dropAfter: dropAfter,
    dropFor: dropFor,
  );
}

const Set<String> _valueFlags = <String>{
  '--link',
  '--clip',
  '--report',
  '--fps',
  '--protocol',
  '--shared',
  '--port',
  '--drop-after',
  '--drop-for',
};

int? _optionalInt(String? text) => text == null ? null : int.tryParse(text);

Duration? _positiveSeconds(String text) {
  final seconds = double.tryParse(text);
  if (seconds == null || !seconds.isFinite || seconds <= 0) {
    return null;
  }
  return Duration(microseconds: (seconds * 1e6).round());
}
