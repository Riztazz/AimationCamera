import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:phone_link/phone_link.dart';

/// CLI phone simulator that streams an H.264 Annex B clip over the native phone link.
Future<void> main(List<String> args) async {
  final parsed = _parseArgs(args);
  if (parsed == null) {
    stderr.writeln(
      'Usage: dart run bin/sim.dart --link "<qr url>" --clip <file.h264> '
      '--report <hello.json> [--fps 60] [--protocol N] [--shared <pin>] [--loop] [--port N]',
    );
    exitCode = 2;
    return;
  }

  final targetRes = parseLinkAddress(
    parsed.link,
    wsPort: parsed.port ?? nativeLinkPort,
  );
  if (targetRes case Err(:final id, :final message, :final fix)) {
    stderr.writeln('$id: $message $fix');
    exitCode = 1;
    return;
  }
  final target = (targetRes as Ok<LinkTarget>).value;

  final reportText = await File(parsed.reportPath).readAsString();
  final reportRes = ControlMessage.parse(reportText);
  if (reportRes case Err(:final id, :final message, :final fix)) {
    stderr.writeln('report $id: $message $fix');
    exitCode = 1;
    return;
  }
  final parsedMsg = (reportRes as Ok<ControlMessage>).value;
  if (parsedMsg is! HelloMessage) {
    stderr.writeln('Report file must hold a hello message.');
    exitCode = 1;
    return;
  }

  final pinRes = parsed.sharedPin != null
      ? Ok<String>(parsed.sharedPin!)
      : _readSharedPin();
  if (pinRes case Err(:final id, :final message, :final fix)) {
    stderr.writeln('$id: $message $fix');
    exitCode = 1;
    return;
  }
  final pin = (pinRes as Ok<String>).value;
  stdout.writeln('shared pin: $pin');

  final hello = parsedMsg.copyWith(
    protocol: parsed.protocol ?? parsedMsg.protocol,
    shared: pin,
  );

  final clipBytes = await File(parsed.clipPath).readAsBytes();
  final unitsRes = splitAnnexB(clipBytes);
  if (unitsRes case Err(:final id, :final message, :final fix)) {
    stderr.writeln('$id: $message $fix');
    exitCode = 1;
    return;
  }
  final accessUnits = (unitsRes as Ok<List<AnnexBAccessUnit>>).value;
  final spsNal = accessUnits
      .firstWhere((u) => u.spsNal != null, orElse: () => accessUnits.first)
      .spsNal;
  if (spsNal == null) {
    stderr.writeln(
      'annexb.sps: Clip ${parsed.clipPath} contains no H.264 SPS NAL unit.',
    );
    exitCode = 1;
    return;
  }
  final dimsRes = parseSpsDimensions(spsNal);
  if (dimsRes case Err(:final id, :final message, :final fix)) {
    stderr.writeln('$id: $message $fix');
    exitCode = 1;
    return;
  }
  final (width, height) = (dimsRes as Ok<(int, int)>).value;
  final fx = 0.75 * width;
  final fy = fx;
  final cx = width / 2.0;
  final cy = height / 2.0;

  final clock = StopwatchClock();
  final connectRes = await PhoneLinkClient.connect(
    target: target,
    hello: hello,
    clock: clock,
  );
  if (connectRes case Err(:final id, :final message, :final fix)) {
    stderr.writeln('$id: $message $fix');
    exitCode = 1;
    return;
  }
  final client = (connectRes as Ok<PhoneLinkClient>).value;

  var activeTake = '';
  var seq = 0;
  var frameIndex = 0;
  final t0Ns = clock.nowNs();
  final periodNs = (1000000000 / parsed.fps).round();

  final sub = client.incoming.listen((msg) {
    switch (msg) {
      case RecordMessage(:final take):
        activeTake = take;
      case StopMessage(:final take):
        if (activeTake == take) {
          seq++;
          final endHeader = FrameHeader(
            version: hello.protocol,
            kind: FrameKind.endOfTake,
            flags: FrameFlag.recorded,
            seq: seq,
            frameIndex: frameIndex,
            captureTimeNs: t0Ns + frameIndex * periodNs,
            exposureNs: 0,
            iso: 0.0,
            lensPosition: 0.0,
            fx: 0.0,
            fy: 0.0,
            cx: 0.0,
            cy: 0.0,
            zoom: 0.0,
            widthPx: 0,
            heightPx: 0,
            gravity: (0.0, 0.0, 0.0),
            rotationRateRadPerS: (0.0, 0.0, 0.0),
            payloadBytes: 0,
          );
          client.sendMediaFrame(endHeader, Uint8List(0));
          client.sendControl(StoppedMessage(take: take, lastSeq: seq));
          activeTake = '';
        }
      case WelcomeMessage():
      case AckMessage():
      case SyncMessage():
      case ConfigureMessage():
      case SetMessage():
      case CueMessage():
      case CalibrateMessage():
      case SavedMessage():
      case ErrorMessage():
      case HelloMessage():
      case SettingsMessage():
      case StoppedMessage():
      case SyncedMessage():
      case StatusMessage():
      case GyroMessage():
      case LogMessage():
        break;
    }
  });

  client.startStatusTimer(
    () => StatusMessage(
      fps: parsed.fps.toDouble(),
      mbps: 1.0,
      spoolS: 0.0,
      dropped: 0,
      thermal: ThermalState.nominal,
      battery: 1.0,
      charging: true,
      freeStorageMb: 50000,
      expiresDays: hello.expiresDays,
    ),
  );

  final framePeriodUs = (1000000 / parsed.fps).round();
  final pacer = Stopwatch()..start();
  var stopStreaming = false;

  do {
    for (final unit in accessUnits) {
      if (client.isClosed) {
        stopStreaming = true;
        break;
      }
      final isRecording = activeTake.isNotEmpty;
      final baseFlags =
          FrameFlag.exposureLocked |
          FrameFlag.focusLocked |
          FrameFlag.whiteBalanceLocked |
          FrameFlag.intrinsicsValid |
          FrameFlag.imuValid |
          (isRecording ? FrameFlag.recorded : 0);
      final captureTimeNs = t0Ns + frameIndex * periodNs;

      if (unit.isKeyFrame && unit.parameterSetsBytes != null) {
        seq++;
        final paramHeader = FrameHeader(
          version: hello.protocol,
          kind: FrameKind.parameterSets,
          flags: baseFlags,
          seq: seq,
          frameIndex: frameIndex,
          captureTimeNs: captureTimeNs,
          exposureNs: 4000000,
          iso: 320.0,
          lensPosition: 0.5,
          fx: fx,
          fy: fy,
          cx: cx,
          cy: cy,
          zoom: 1.0,
          widthPx: width,
          heightPx: height,
          gravity: (0.0, -1.0, 0.0),
          rotationRateRadPerS: (0.0, 0.0, 0.0),
          payloadBytes: unit.parameterSetsBytes!.length,
        );
        if (client.sendMediaFrame(paramHeader, unit.parameterSetsBytes!)
            case Err()) {
          stopStreaming = true;
          break;
        }
      }

      seq++;
      final frameHeader = FrameHeader(
        version: hello.protocol,
        kind: unit.isKeyFrame ? FrameKind.key : FrameKind.delta,
        flags: baseFlags,
        seq: seq,
        frameIndex: frameIndex,
        captureTimeNs: captureTimeNs,
        exposureNs: 4000000,
        iso: 320.0,
        lensPosition: 0.5,
        fx: fx,
        fy: fy,
        cx: cx,
        cy: cy,
        zoom: 1.0,
        widthPx: width,
        heightPx: height,
        gravity: (0.0, -1.0, 0.0),
        rotationRateRadPerS: (0.0, 0.0, 0.0),
        payloadBytes: unit.bytes.length,
      );
      if (client.sendMediaFrame(frameHeader, unit.bytes) case Err()) {
        stopStreaming = true;
        break;
      }
      frameIndex++;

      final targetUs = frameIndex * framePeriodUs;
      final waitUs = targetUs - pacer.elapsedMicroseconds;
      await Future.any<void>(<Future<void>>[
        Future<void>.delayed(Duration(microseconds: waitUs > 0 ? waitUs : 0)),
        client.done,
      ]);
    }
  } while (parsed.loop && !stopStreaming && !client.isClosed);

  await sub.cancel();
  await client.close();
  await stdout.flush();
  exit(0);
}

Result<String> _readSharedPin() {
  final scriptFile = File.fromUri(Platform.script);
  final repoRoot = scriptFile.parent.parent.parent.parent;
  final sharedDir = Directory(
    '${repoRoot.path}${Platform.pathSeparator}shared',
  );
  if (!sharedDir.existsSync()) {
    return Err(
      id: 'sim.shared-pin',
      message: 'Shared submodule folder not found at ${sharedDir.path}.',
      fix: 'Run git submodule update --init shared, or pass --shared <7-char pin>.',
    );
  }
  try {
    final result = Process.runSync('git', <String>[
      '-C',
      sharedDir.path,
      'rev-parse',
      '--short=7',
      'HEAD',
    ]);
    if (result.exitCode != 0) {
      return Err(
        id: 'sim.shared-pin',
        message: 'git rev-parse failed in ${sharedDir.path}: ${result.stderr}',
        fix: 'Pass --shared <7-char pin> or fix the shared submodule checkout.',
      );
    }
    final out = (result.stdout as String).trim();
    if (out.isEmpty) {
      return const Err(
        id: 'sim.shared-pin',
        message: 'git rev-parse returned an empty pin.',
        fix: 'Pass --shared <7-char pin>.',
      );
    }
    return Ok(out);
  } on Object catch (error) {
    return Err(
      id: 'sim.shared-pin',
      message: 'Could not run git to read the shared pin: $error',
      fix: 'Install git on PATH or pass --shared <7-char pin>.',
    );
  }
}

final class _SimArgs {
  final String link;
  final String clipPath;
  final String reportPath;
  final int fps;
  final int? protocol;
  final String? sharedPin;
  final bool loop;
  final int? port;

  const _SimArgs({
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

_SimArgs? _parseArgs(List<String> args) {
  String? link;
  String? clip;
  String? report;
  var fps = 60;
  int? protocol;
  String? shared;
  var loop = false;
  int? port;

  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--link':
        if (i + 1 >= args.length) return null;
        link = args[++i];
      case '--clip':
        if (i + 1 >= args.length) return null;
        clip = args[++i];
      case '--report':
        if (i + 1 >= args.length) return null;
        report = args[++i];
      case '--fps':
        if (i + 1 >= args.length) return null;
        fps = int.tryParse(args[++i]) ?? 60;
      case '--protocol':
        if (i + 1 >= args.length) return null;
        protocol = int.tryParse(args[++i]);
      case '--shared':
        if (i + 1 >= args.length) return null;
        shared = args[++i];
      case '--port':
        if (i + 1 >= args.length) return null;
        port = int.tryParse(args[++i]);
      case '--loop':
        loop = true;
      default:
        return null;
    }
  }
  if (link == null || clip == null || report == null) {
    return null;
  }
  return _SimArgs(
    link: link,
    clipPath: clip,
    reportPath: report,
    fps: fps,
    protocol: protocol,
    sharedPin: shared,
    loop: loop,
    port: port,
  );
}
