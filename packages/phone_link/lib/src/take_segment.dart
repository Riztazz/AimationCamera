import 'dart:io';
import 'dart:typed_data';

import 'aimd_frame.dart';
import 'frame_header.dart';
import 'protocol.dart';
import 'result.dart';

/// File extension used for persistent AIMF v2 take segments.
const String takeSegmentExtension = '.aimf';

/// Formats zero-based [segmentIndex] as `0000.aimf`, `0001.aimf`, etc.
String takeSegmentName(int segmentIndex) =>
    '${segmentIndex.toString().padLeft(4, '0')}$takeSegmentExtension';

/// Parses the zero-based index from a segment file name (`0000.aimf`), or null.
int? parseTakeSegmentIndex(String fileName) {
  if (!fileName.endsWith(takeSegmentExtension)) return null;
  final stem = fileName.substring(
    0,
    fileName.length - takeSegmentExtension.length,
  );
  if (stem.isEmpty) return null;
  return int.tryParse(stem);
}

/// Index record of one verbatim AIMF packet inside a `.aimf` segment file.
typedef SegmentPacketEntry = ({
  int seq,
  int offset,
  int length,
  int captureTimeNs,
  FrameKind kind,
  int widthPx,
  int heightPx,
  String? depthKind,
});

/// Result of scanning and repairing one `.aimf` segment file on startup.
final class SegmentScanResult {
  final List<SegmentPacketEntry> entries;
  final int validBytes;
  final bool truncated;

  const SegmentScanResult({
    required this.entries,
    required this.validBytes,
    required this.truncated,
  });
}

/// One append-only `.aimf` segment file holding verbatim `96-byte AIMF v2 + Annex B` packets.
final class TakeSegmentFile {
  /// Zero-based monotonically increasing segment index within its take.
  final int index;

  /// File name (`0000.aimf`, `0001.aimf`, ...).
  final String name;

  /// Backing file on disk.
  final File file;

  RandomAccessFile? _raf;
  bool _writeMode;
  int _writeOffset;

  /// First and last `seq` stored in this segment (`0` when empty).
  int firstSeq;
  int lastSeq;

  TakeSegmentFile._({
    required this.index,
    required this.name,
    required this.file,
    required this._raf,
    required this._writeMode,
    required this._writeOffset,
    this.firstSeq = 0,
    this.lastSeq = 0,
  });

  /// Valid byte length of this segment on disk.
  int get byteLength => _writeOffset;

  /// Whether this segment currently holds an open writable handle.
  bool get isWritable => _raf != null && _writeMode;

  /// Opens a new empty segment file for writing inside [takeDir].
  static TakeSegmentFile create(Directory takeDir, int index) {
    if (!takeDir.existsSync()) {
      takeDir.createSync(recursive: true);
    }
    final name = takeSegmentName(index);
    final file = File('${takeDir.path}${Platform.pathSeparator}$name');
    final raf = file.openSync(mode: FileMode.write);
    return TakeSegmentFile._(
      index: index,
      name: name,
      file: file,
      raf: raf,
      writeMode: true,
      writeOffset: 0,
    );
  }

  /// Creates a lazily-opened segment handle for an existing file recovered on disk.
  static TakeSegmentFile existing({
    required int index,
    required String name,
    required File file,
    required int validBytes,
    required int firstSeq,
    required int lastSeq,
  }) => TakeSegmentFile._(
    index: index,
    name: name,
    file: file,
    raf: null,
    writeMode: false,
    writeOffset: validBytes,
    firstSeq: firstSeq,
    lastSeq: lastSeq,
  );

  /// Appends verbatim [packet] (`96-byte AIMF v2 header + Annex B payload`) and returns its offset.
  int append(int seq, Uint8List packet) {
    final raf = _ensureWriteHandle();
    final offset = _writeOffset;
    raf.setPositionSync(offset);
    raf.writeFromSync(packet);
    _writeOffset = offset + packet.length;
    if (firstSeq == 0 || seq < firstSeq) firstSeq = seq;
    if (seq > lastSeq) lastSeq = seq;
    return offset;
  }

  /// Reads [length] bytes starting at [offset], failing with `link.spool.read` on error.
  Result<Uint8List> readAt(int seq, int offset, int length) {
    try {
      final raf = _ensureReadHandle();
      raf.setPositionSync(offset);
      final bytes = raf.readSync(length);
      if (bytes.length != length) {
        return Err(
          id: 'link.spool.read',
          message:
              'Short read from take segment $name for seq $seq: got ${bytes.length} of $length bytes.',
          fix: 'Check available storage space on the phone.',
        );
      }
      return Ok(bytes);
    } on Object catch (error) {
      return Err(
        id: 'link.spool.read',
        message: 'Failed to read seq $seq from segment $name: $error',
        fix: 'Check storage permissions and health.',
      );
    }
  }

  /// Flushes buffered writes to disk when open for writing.
  void flush() {
    if (_raf != null && _writeMode) {
      try {
        _raf!.flushSync();
      } on Object {
        // Best-effort flush.
      }
    }
  }

  /// Closes any open file handle without deleting the file.
  void close() {
    final raf = _raf;
    _raf = null;
    _writeMode = false;
    if (raf != null) {
      try {
        raf.closeSync();
      } on Object {
        // Best-effort close.
      }
    }
  }

  /// Closes any handle and deletes this segment file from disk.
  void closeAndDelete() {
    close();
    try {
      if (file.existsSync()) {
        file.deleteSync();
      }
    } on Object {
      // Best-effort delete.
    }
  }

  RandomAccessFile _ensureWriteHandle() {
    if (_raf != null && _writeMode) return _raf!;
    close();
    final raf = file.openSync(mode: FileMode.append);
    _raf = raf;
    _writeMode = true;
    return raf;
  }

  RandomAccessFile _ensureReadHandle() {
    if (_raf != null) return _raf!;
    final raf = file.openSync(mode: FileMode.read);
    _raf = raf;
    _writeMode = false;
    return raf;
  }
}

/// Scans [file] from byte 0 using the 96-byte AIMF v2 header `payloadBytes` framing.
///
/// When [truncateTornTail] is true, any incomplete trailing header, corrupt tail,
/// or truncated payload is truncated off the end of [file] in place.
Result<SegmentScanResult> scanTakeSegment(
  File file, {
  bool truncateTornTail = true,
}) {
  if (!file.existsSync()) {
    return const Ok(
      SegmentScanResult(
        entries: <SegmentPacketEntry>[],
        validBytes: 0,
        truncated: false,
      ),
    );
  }
  RandomAccessFile? raf;
  try {
    final totalLength = file.lengthSync();
    raf = file.openSync(mode: FileMode.read);
    final entries = <SegmentPacketEntry>[];
    var offset = 0;
    var torn = false;
    while (offset < totalLength) {
      final remaining = totalLength - offset;
      if (remaining < frameHeaderBytes) {
        torn = true;
        break;
      }
      raf.setPositionSync(offset);
      final headerBytes = raf.readSync(frameHeaderBytes);
      if (headerBytes.length < frameHeaderBytes) {
        torn = true;
        break;
      }
      final decoded = FrameHeader.decode(headerBytes);
      if (decoded case Err<FrameHeader>()) {
        torn = true;
        break;
      }
      final header = (decoded as Ok<FrameHeader>).value;
      final packetLen = frameHeaderBytes + header.payloadBytes;
      if (offset + packetLen > totalLength) {
        torn = true;
        break;
      }
      String? depthKind;
      if (header.kind == FrameKind.depth &&
          header.payloadBytes >= aimdHeaderBytes) {
        final aimdBytes = raf.readSync(aimdHeaderBytes);
        if (AimdHeader.decode(aimdBytes) case Ok(:final value)) {
          depthKind = value.sourceKind.nameWire;
        }
      }
      entries.add((
        seq: header.seq,
        offset: offset,
        length: packetLen,
        captureTimeNs: header.captureTimeNs,
        kind: header.kind,
        widthPx: header.widthPx,
        heightPx: header.heightPx,
        depthKind: depthKind,
      ));
      offset += packetLen;
    }
    raf.closeSync();
    raf = null;

    if (torn && truncateTornTail) {
      final trunc = file.openSync(mode: FileMode.append);
      try {
        trunc.truncateSync(offset);
        trunc.flushSync();
      } finally {
        trunc.closeSync();
      }
    }
    return Ok(
      SegmentScanResult(
        entries: entries,
        validBytes: offset,
        truncated: torn && truncateTornTail,
      ),
    );
  } on Object catch (error) {
    raf?.closeSync();
    return Err(
      id: 'link.spool.read',
      message: 'Failed to scan segment ${file.path}: $error',
      fix: 'Check storage permissions and disk health.',
    );
  }
}
