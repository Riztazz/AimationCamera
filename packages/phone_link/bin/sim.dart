import 'dart:io';

import 'package:phone_link/phone_link.dart';
import 'package:phone_link/src/sim/shared_pin.dart';
import 'package:phone_link/src/sim/sim_args.dart';
import 'package:phone_link/src/sim/sim_frames.dart';
import 'package:phone_link/src/sim/sim_session.dart';
import 'package:phone_link/src/sim/sim_settings.dart';

/// CLI Protocol v2 phone simulator streaming an H.264 Annex B clip over `/control` and `/media`.
///
/// Supports persistent [TakeStore], `--gravity`, `--panning`, `--seed-offline-take`,
/// 100 Hz `gyro` during `calibrate`, `autoLock`, `takesList`, and `stream=1` uploads.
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
  final report = _normalizeLensOrientations((hello as Ok<HelloMessage>).value);
  final sent = report.copyWith(
    protocol: args.protocol ?? report.protocol,
    shared: pinText,
  );

  final units = splitAnnexB(await File(args.clipPath).readAsBytes());
  if (units case final Err<List<AnnexBAccessUnit>> err) return err.retype();
  final clip = (units as Ok<List<AnnexBAccessUnit>>).value;
  final videoRes = _videoOf(clip, args.clipPath);
  if (videoRes case final Err<SimVideo> err) return err.retype();
  final video = (videoRes as Ok<SimVideo>).value;

  final ownedTempStore = args.storeDir == null;
  final storeDir = ownedTempStore
      ? Directory.systemTemp.createTempSync('phone_link_sim_store_')
      : Directory(args.storeDir!);

  final clock = StopwatchClock();
  final imu = SimImuConfig(
    gravity: args.gravity,
    panningRadPerS: args.panningRadPerS,
  );
  final settings = SimSettingsState.fromHello(
    sent,
    initialFps: args.fps,
    clipWidthPx: video.widthPx,
    clipHeightPx: video.heightPx,
    clipFps: args.fps,
    initialDepth: args.depth,
  );

  PhoneLinkClient? clientRef;
  SimSession? sessionRef;
  final store = TakeStore.open(
    storeDir,
    readFreeStorageBytes: () => args.freeStorageMb * 1024 * 1024,
    onLowStorageStop: (take) => sessionRef?.handleLowStorageStop(take),
    onTakesChanged: () => clientRef?.sendTakesList(),
  );

  try {
    if (args.seedOfflineTake case final String takeId) {
      final seeded = seedOfflineTake(
        store: store,
        takeId: takeId,
        hello: sent,
        settings: settings,
        video: video,
        fps: args.fps,
        startTimeNs: clock.nowNs(),
        units: clip,
        imu: imu,
        enableDepth: args.depth,
      );
      if (seeded case final Err<void> err) return err;
    }

    final connected = await PhoneLinkClient.connect(
      target: (target as Ok<LinkTarget>).value,
      hello: sent,
      clock: clock,
      takeStore: store,
      reconnect: args.dropAfter != null ? const ReconnectConfig() : null,
      onCommand: (cmd) => sessionRef?.handleCommand(cmd),
      fallbackUploadSettings: () => settings.snapshot(),
      onUploadStateChanged: (uploading) => sessionRef?.setUploading(uploading),
      onLowStorageStop: (take) => sessionRef?.handleLowStorageStop(take),
    );
    if (connected case final Err<PhoneLinkClient> err) return err.retype();
    final client = (connected as Ok<PhoneLinkClient>).value;
    clientRef = client;
    final session = SimSession(
      client: client,
      hello: sent,
      video: video,
      fps: args.fps,
      clock: clock,
      settings: settings,
      dropAfter: args.dropAfter,
      dropFor: args.dropFor,
      imu: imu,
      freeStorageMb: args.freeStorageMb,
      enableDepth: args.depth,
    );
    sessionRef = session;
    await session.run(clip, loop: args.loop);
    return const Ok(null);
  } finally {
    store.close();
    if (ownedTempStore && storeDir.existsSync()) {
      storeDir.deleteSync(recursive: true);
    }
  }
}

HelloMessage _normalizeLensOrientations(HelloMessage hello) {
  final fixed = hello.lenses
      .map(
        (l) => Lens(
          id: l.id,
          label: l.label,
          position: l.position,
          sensorOrientationDeg:
              l.sensorOrientationDeg == 0 ||
                  l.sensorOrientationDeg == 90 ||
                  l.sensorOrientationDeg == 180 ||
                  l.sensorOrientationDeg == 270
              ? l.sensorOrientationDeg
              : (l.position == 'front' ? 270 : 90),
          focal35Mm: l.focal35Mm,
          modes: l.modes,
          shutterNs: l.shutterNs,
          iso: l.iso,
          focusModes: l.focusModes,
          whiteBalanceModes: l.whiteBalanceModes,
          stabilizationOff: l.stabilizationOff,
          intrinsics: l.intrinsics,
          distortion: l.distortion,
          torch: l.torch,
          depth: l.depth,
        ),
      )
      .toList(growable: false);
  return HelloMessage(
    app: hello.app,
    protocol: hello.protocol,
    shared: hello.shared,
    phoneId: hello.phoneId,
    device: hello.device,
    clock: hello.clock,
    expiresDays: hello.expiresDays,
    lenses: fixed,
    encoders: hello.encoders,
    notUsedYet: hello.notUsedYet,
    imu: hello.imu,
    status: hello.status,
  );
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
