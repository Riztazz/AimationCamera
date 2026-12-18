import 'dart:typed_data';

import 'result.dart';

/// Parses frame `(widthPx, heightPx)` from an H.264 Annex B SPS NAL unit (with or without start code).
Result<(int, int)> parseSpsDimensions(Uint8List spsNal) {
  var offset = 0;
  if (spsNal.length >= 4 &&
      spsNal[0] == 0 &&
      spsNal[1] == 0 &&
      spsNal[2] == 0 &&
      spsNal[3] == 1) {
    offset = 4;
  } else if (spsNal.length >= 3 &&
      spsNal[0] == 0 &&
      spsNal[1] == 0 &&
      spsNal[2] == 1) {
    offset = 3;
  }
  if (offset >= spsNal.length || (spsNal[offset] & 0x1F) != 7) {
    return const Err(
      id: 'annexb.sps',
      message: 'Buffer does not start with an H.264 SPS NAL unit (type 7).',
      fix: 'Pass an Annex B stream containing a valid H.264 SPS.',
    );
  }

  final rbsp = _unescapeRbsp(spsNal, offset + 1);
  final bits = _BitReader(rbsp);
  final profileIdc = bits.readBits(8);
  bits.readBits(8); // constraint flags
  bits.readBits(8); // level_idc
  bits.readUe(); // seq_parameter_set_id

  var chromaFormatIdc = 1;
  if (const <int>{
    100,
    110,
    122,
    244,
    44,
    83,
    86,
    118,
    128,
    138,
    139,
    134,
    135,
  }.contains(profileIdc)) {
    chromaFormatIdc = bits.readUe();
    if (chromaFormatIdc == 3) {
      bits.readBits(1); // separate_colour_plane_flag
    }
    bits.readUe(); // bit_depth_luma_minus8
    bits.readUe(); // bit_depth_chroma_minus8
    bits.readBits(1); // qpprime_y_zero_transform_bypass_flag
    final scalingMatrixPresent = bits.readBits(1);
    if (scalingMatrixPresent == 1) {
      final count = chromaFormatIdc != 3 ? 8 : 12;
      for (var i = 0; i < count; i++) {
        if (bits.readBits(1) == 1) {
          _skipScalingList(bits, i < 6 ? 16 : 64);
        }
      }
    }
  }

  bits.readUe(); // log2_max_frame_num_minus4
  final pocType = bits.readUe();
  if (pocType == 0) {
    bits.readUe(); // log2_max_pic_order_cnt_lsb_minus4
  } else if (pocType == 1) {
    bits.readBits(1); // delta_pic_order_always_zero_flag
    bits.readSe(); // offset_for_non_ref_pic
    bits.readSe(); // offset_for_top_to_bottom_field
    final numRef = bits.readUe();
    for (var i = 0; i < numRef; i++) {
      bits.readSe();
    }
  }

  bits.readUe(); // max_num_ref_frames
  bits.readBits(1); // gaps_in_frame_num_value_allowed_flag
  final picWidthInMbsMinus1 = bits.readUe();
  final picHeightInMapUnitsMinus1 = bits.readUe();
  final frameMbsOnly = bits.readBits(1);
  if (frameMbsOnly == 0) {
    bits.readBits(1); // mb_adaptive_frame_field_flag
  }
  bits.readBits(1); // direct_8x8_inference_flag

  var cropLeft = 0;
  var cropRight = 0;
  var cropTop = 0;
  var cropBottom = 0;
  if (bits.readBits(1) == 1) {
    cropLeft = bits.readUe();
    cropRight = bits.readUe();
    cropTop = bits.readUe();
    cropBottom = bits.readUe();
  }

  if (bits.exhausted) {
    return const Err(
      id: 'annexb.sps',
      message: 'H.264 SPS NAL unit is truncated.',
      fix: 'Provide a complete H.264 SPS NAL unit.',
    );
  }

  final subWidthC = (chromaFormatIdc == 1 || chromaFormatIdc == 2) ? 2 : 1;
  final subHeightC = chromaFormatIdc == 1 ? 2 : 1;
  final cropUnitX = chromaFormatIdc == 0 ? 1 : subWidthC;
  final cropUnitY =
      (chromaFormatIdc == 0 ? 1 : subHeightC) * (2 - frameMbsOnly);

  final width =
      (picWidthInMbsMinus1 + 1) * 16 - (cropLeft + cropRight) * cropUnitX;
  final height =
      (2 - frameMbsOnly) * (picHeightInMapUnitsMinus1 + 1) * 16 -
      (cropTop + cropBottom) * cropUnitY;
  if (width <= 0 || height <= 0) {
    return const Err(
      id: 'annexb.sps',
      message: 'H.264 SPS decoded to non-positive dimensions.',
      fix: 'Check the H.264 clip.',
    );
  }
  return Ok((width, height));
}

Uint8List _unescapeRbsp(Uint8List data, int start) {
  final out = <int>[];
  var zeros = 0;
  for (var i = start; i < data.length; i++) {
    final b = data[i];
    if (zeros == 2 && b == 3) {
      zeros = 0;
      continue;
    }
    out.add(b);
    zeros = b == 0 ? zeros + 1 : 0;
  }
  return Uint8List.fromList(out);
}

void _skipScalingList(_BitReader bits, int size) {
  var lastScale = 8;
  var nextScale = 8;
  for (var i = 0; i < size; i++) {
    if (nextScale != 0) {
      final delta = bits.readSe();
      nextScale = (lastScale + delta + 256) % 256;
    }
    lastScale = nextScale == 0 ? lastScale : nextScale;
  }
}

final class _BitReader {
  final Uint8List _bytes;
  int _bitPos = 0;
  bool exhausted = false;

  _BitReader(this._bytes);

  int readBits(int count) {
    var value = 0;
    for (var i = 0; i < count; i++) {
      final byteIdx = _bitPos >> 3;
      if (byteIdx >= _bytes.length) {
        exhausted = true;
        return 0;
      }
      final shift = 7 - (_bitPos & 7);
      value = (value << 1) | ((_bytes[byteIdx] >> shift) & 1);
      _bitPos++;
    }
    return value;
  }

  int readUe() {
    var zeros = 0;
    while (!exhausted && readBits(1) == 0) {
      zeros++;
      if (zeros > 31) {
        exhausted = true;
        return 0;
      }
    }
    return ((1 << zeros) - 1) + readBits(zeros);
  }

  int readSe() {
    final code = readUe();
    return (code & 1) == 1 ? (code + 1) >> 1 : -(code >> 1);
  }
}
