import 'dart:io';

import 'package:phone_link/phone_link.dart';
import 'package:phone_link/src/sim/shared_pin.dart';
import 'package:phone_link/src/sim/sim_args.dart';
import 'package:phone_link/src/sim/sim_frames.dart';
import 'package:phone_link/src/sim/sim_session.dart';

/// CLI phone simulator that streams an H.264 Annex B clip over the native phone link.
///
/// It ends by itself once the link is closed, by the last frame or by the PC.
Future<void> main(List<String> args) async {
  final parsed = parseSimArgs(args);
  if (parsed == null) {
    stderr.writeln(simUsage);
    exitCode = 2;
    return;
  }
  if (await _run(parsed) case Err(:final id, :final message, :final fix)) {
    stderr.writeln('$id: $message $fix');
    exitCode = 1;
  }
}

Future<Result<void>> _run(SimArgs args) async {
  final target = parseLinkAddress(
    args.link,
    wsPort: args.port ?? nativeLinkPort,
  );
  if (target case final Err<LinkTarget> err) return err.retype();

  final hello = await _readHello(args.reportPath);
  if (hello case final Err<HelloMessage> err) return err.retype();

  final pin = args.sharedPin != null
      ? Ok<String>(args.sharedPin!)
      : readSharedPin(_sharedDir());
  if (pin case final Err<String> err) return err.retype();
  final pinText = (pin as Ok<String>).value;
  stdout.writeln('shared pin: $pinText');
  final report = (hello as Ok<HelloMessage>).value;
  final sent = report.copyWith(
    protocol: args.protocol ?? report.protocol,
    shared: pinText,
  );

  final units = splitAnnexB(await File(args.clipPath).readAsBytes());
  if (units case final Err<List<AnnexBAccessUnit>> err) return err.retype();
  final clip = (units as Ok<List<AnnexBAccessUnit>>).value;
  final video = _videoOf(clip, args.clipPath);
  if (video case final Err<SimVideo> err) return err.retype();

  final spoolDir = Directory.systemTemp.createTempSync('phone_link_sim_spool_');
  try {
    final clock = StopwatchClock();
    final connected = await PhoneLinkClient.connect(
      target: (target as Ok<LinkTarget>).value,
      hello: sent,
      clock: clock,
      spoolDir: spoolDir,
      reconnect: args.dropAfter != null ? const ReconnectConfig() : null,
    );
    if (connected case final Err<PhoneLinkClient> err) return err.retype();
    await SimSession(
      client: (connected as Ok<PhoneLinkClient>).value,
      hello: sent,
      video: (video as Ok<SimVideo>).value,
      fps: args.fps,
      clock: clock,
      dropAfter: args.dropAfter,
      dropFor: args.dropFor,
    ).run(clip, loop: args.loop);
    return const Ok(null);
  } finally {
    if (spoolDir.existsSync()) {
      spoolDir.deleteSync(recursive: true);
    }
  }
}

Future<Result<HelloMessage>> _readHello(String path) async {
  final parsed = ControlMessage.parse(await File(path).readAsString());
  return switch (parsed) {
    Ok(value: final HelloMessage hello) => Ok(hello),
    Ok() => Err(
      id: 'sim.report',
      message: 'Report file $path holds no hello message.',
      fix: 'Pass a hello JSON such as shared/phone-link/hello-iphone.json.',
    ),
    final Err<ControlMessage> err => err.retype(),
  };
}

Result<SimVideo> _videoOf(List<AnnexBAccessUnit> clip, String path) {
  final sps = clip.map((u) => u.spsNal).nonNulls.firstOrNull;
  if (sps == null) {
    return Err(
      id: 'annexb.sps',
      message: 'Clip $path contains no H.264 SPS NAL unit.',
      fix: 'Encode the clip with H.264 parameter sets in band.',
    );
  }
  final dims = parseSpsDimensions(sps);
  if (dims case final Err<(int, int)> err) return err.retype();
  final (width, height) = (dims as Ok<(int, int)>).value;
  return Ok(SimVideo(widthPx: width, heightPx: height));
}

/// The `shared` submodule of the AimationCamera checkout this script runs from.
Directory _sharedDir() {
  final repoRoot = File.fromUri(Platform.script).parent.parent.parent.parent;
  return Directory('${repoRoot.path}${Platform.pathSeparator}shared');
}
