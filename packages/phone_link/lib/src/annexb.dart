import 'dart:typed_data';

/// One H.264 Annex B access unit extracted from a raw `.h264` stream.
final class AnnexBAccessUnit {
  /// Raw Annex B bytes of this access unit (starting at its AUD or first NAL).
  final Uint8List bytes;

  /// Whether this access unit contains an IDR slice (NAL unit type 5).
  final bool isKeyFrame;

  /// Whether this access unit contains an SPS NAL unit (type 7).
  final bool hasSps;

  /// Whether this access unit contains a PPS NAL unit (type 8).
  final bool hasPps;

  /// Concatenated SPS + PPS Annex B bytes applicable to this access unit, if found.
  final Uint8List? parameterSetsBytes;

  /// Creates an access unit record.
  const AnnexBAccessUnit({
    required this.bytes,
    required this.isKeyFrame,
    required this.hasSps,
    required this.hasPps,
    required this.parameterSetsBytes,
  });
}

/// One NAL unit span `(startOffset, startCodeLength, nalType)` inside an Annex B buffer.
typedef _NalSpan = ({int start, int codeLen, int nalType});

List<_NalSpan> _findNals(Uint8List data) {
  final nals = <_NalSpan>[];
  final len = data.length;
  var i = 0;
  while (i + 3 < len) {
    if (data[i] == 0 && data[i + 1] == 0) {
      if (data[i + 2] == 1) {
        final nalByte = i + 3 < len ? data[i + 3] : 0;
        nals.add((start: i, codeLen: 3, nalType: nalByte & 0x1F));
        i += 3;
        continue;
      }
      if (i + 4 < len && data[i + 2] == 0 && data[i + 3] == 1) {
        final nalByte = data[i + 4];
        nals.add((start: i, codeLen: 4, nalType: nalByte & 0x1F));
        i += 4;
        continue;
      }
    }
    i++;
  }
  return nals;
}

/// Splits an H.264 Annex B byte buffer into access units on AUD (NAL type 9).
///
/// Tracks SPS (7), PPS (8), and IDR (5) NAL units so callers can emit
/// `FrameKind.parameterSets` before each key frame.
List<AnnexBAccessUnit> splitAnnexB(Uint8List data) {
  final nals = _findNals(data);
  if (nals.isEmpty) {
    return const <AnnexBAccessUnit>[];
  }

  final auStarts = <int>[];
  for (var i = 0; i < nals.length; i++) {
    if (nals[i].nalType == 9) {
      auStarts.add(i);
    }
  }
  if (auStarts.isEmpty) {
    auStarts.add(0);
  }

  Uint8List? lastSps;
  Uint8List? lastPps;
  final units = <AnnexBAccessUnit>[];

  for (var a = 0; a < auStarts.length; a++) {
    final firstNalIdx = auStarts[a];
    final nextNalIdx = a + 1 < auStarts.length ? auStarts[a + 1] : nals.length;
    final byteStart = nals[firstNalIdx].start;
    final byteEnd = nextNalIdx < nals.length
        ? nals[nextNalIdx].start
        : data.length;

    var isKey = false;
    var hasSps = false;
    var hasPps = false;
    for (var n = firstNalIdx; n < nextNalIdx; n++) {
      final nal = nals[n];
      final nalEnd = n + 1 < nals.length ? nals[n + 1].start : data.length;
      if (nal.nalType == 5) {
        isKey = true;
      } else if (nal.nalType == 7) {
        hasSps = true;
        lastSps = Uint8List.sublistView(data, nal.start, nalEnd);
      } else if (nal.nalType == 8) {
        hasPps = true;
        lastPps = Uint8List.sublistView(data, nal.start, nalEnd);
      }
    }

    Uint8List? paramSets;
    if (lastSps != null && lastPps != null) {
      final combined = Uint8List(lastSps.length + lastPps.length);
      combined.setRange(0, lastSps.length, lastSps);
      combined.setRange(lastSps.length, combined.length, lastPps);
      paramSets = combined;
    }

    units.add(
      AnnexBAccessUnit(
        bytes: Uint8List.sublistView(data, byteStart, byteEnd),
        isKeyFrame: isKey,
        hasSps: hasSps,
        hasPps: hasPps,
        parameterSetsBytes: paramSets,
      ),
    );
  }
  return units;
}
