/// Command line of the Protocol v3 phone simulator.
const String simUsage =
    'Usage: dart run bin/sim.dart --link "<qr url>" --clip <file.h264> '
    '--report <hello.json> [--fps 60] [--protocol N] [--shared <pin>] '
    '[--loop] [--depth] [--port N] [--drop-after <s> --drop-for <s>] '
    '[--gravity x,y,z] [--panning <rad_per_s>] '
    '[--seed-offline-take <takeId>] [--store-dir <path>] [--free-mb N]';

/// Parsed command line of the phone simulator.
final class SimArgs {
  final String link;
  final String clipPath;
  final String reportPath;
  final int fps;
  final int? protocol;
  final String? sharedPin;
  final bool loop;
  final bool depth;
  final int? port;
  final Duration? dropAfter;
  final Duration? dropFor;
  final (double, double, double) gravity;
  final double panningRadPerS;
  final String? seedOfflineTake;
  final String? storeDir;
  final int freeStorageMb;

  const SimArgs({
    required this.link,
    required this.clipPath,
    required this.reportPath,
    required this.fps,
    this.protocol,
    this.sharedPin,
    required this.loop,
    this.depth = false,
    this.port,
    this.dropAfter,
    this.dropFor,
    this.gravity = (0.0, -1.0, 0.0),
    this.panningRadPerS = 0.0,
    this.seedOfflineTake,
    this.storeDir,
    this.freeStorageMb = 50000,
  });
}

/// Parses the simulator's command line, or returns null when it does not match [simUsage].
SimArgs? parseSimArgs(List<String> args) {
  final values = <String, String>{};
  var loop = false;
  var depth = false;
  for (var i = 0; i < args.length; i++) {
    final flag = args[i];
    if (flag == '--loop') {
      loop = true;
      continue;
    }
    if (flag == '--depth') {
      depth = true;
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
  final gravity = values['--gravity'] == null
      ? (0.0, -1.0, 0.0)
      : _parseVec3(values['--gravity']!);
  if (gravity == null) return null;

  final panning = values['--panning'] == null
      ? 0.0
      : double.tryParse(values['--panning']!);
  if (panning == null || !panning.isFinite) return null;

  final freeMb = values['--free-mb'] == null
      ? 50000
      : int.tryParse(values['--free-mb']!);
  if (freeMb == null || freeMb < 0) return null;

  final seedTake = values['--seed-offline-take'];
  if (seedTake != null && seedTake.isEmpty) return null;

  final storeDir = values['--store-dir'];
  if (storeDir != null && storeDir.isEmpty) return null;

  return SimArgs(
    link: link,
    clipPath: clip,
    reportPath: report,
    fps: fps,
    protocol: _optionalInt(values['--protocol']),
    sharedPin: values['--shared'],
    loop: loop,
    depth: depth,
    port: _optionalInt(values['--port']),
    dropAfter: dropAfter,
    dropFor: dropFor,
    gravity: gravity,
    panningRadPerS: panning,
    seedOfflineTake: seedTake,
    storeDir: storeDir,
    freeStorageMb: freeMb,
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
  '--gravity',
  '--panning',
  '--seed-offline-take',
  '--store-dir',
  '--free-mb',
};

int? _optionalInt(String? text) => text == null ? null : int.tryParse(text);

Duration? _positiveSeconds(String text) {
  final seconds = double.tryParse(text);
  if (seconds == null || !seconds.isFinite || seconds <= 0) {
    return null;
  }
  return Duration(microseconds: (seconds * 1e6).round());
}

(double, double, double)? _parseVec3(String text) {
  final parts = text.split(',');
  if (parts.length != 3) return null;
  final x = double.tryParse(parts[0].trim());
  final y = double.tryParse(parts[1].trim());
  final z = double.tryParse(parts[2].trim());
  if (x == null || y == null || z == null) return null;
  if (!x.isFinite || !y.isFinite || !z.isFinite) return null;
  return (x, y, z);
}
