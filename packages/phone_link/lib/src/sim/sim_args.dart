/// Command line of the phone simulator.
const String simUsage =
    'Usage: dart run bin/sim.dart --link "<qr url>" --clip <file.h264> '
    '--report <hello.json> [--fps 60] [--protocol N] [--shared <pin>] [--loop] [--port N]';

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

  const SimArgs({
    required this.link,
    required this.clipPath,
    required this.reportPath,
    required this.fps,
    this.protocol,
    this.sharedPin,
    required this.loop,
    this.port,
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
  return SimArgs(
    link: link,
    clipPath: clip,
    reportPath: report,
    fps: fps,
    protocol: _optionalInt(values['--protocol']),
    sharedPin: values['--shared'],
    loop: loop,
    port: _optionalInt(values['--port']),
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
};

int? _optionalInt(String? text) => text == null ? null : int.tryParse(text);
