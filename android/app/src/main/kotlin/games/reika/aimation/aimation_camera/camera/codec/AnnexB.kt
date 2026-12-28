package games.reika.aimation.aimation_camera.camera.codec

import java.io.ByteArrayOutputStream

/** One parsed H.264 video frame with 4-byte Annex B start codes and stripped SPS/PPS. */
data class ParsedFrame(
    val isKey: Boolean,
    val parameterSetsIfKey: ByteArray?,
    val payloadBytes: ByteArray,
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is ParsedFrame) return false
        if (isKey != other.isKey) return false
        if (parameterSetsIfKey == null) {
            if (other.parameterSetsIfKey != null) return false
        } else if (other.parameterSetsIfKey == null ||
            !parameterSetsIfKey.contentEquals(other.parameterSetsIfKey)
        ) {
            return false
        }
        return payloadBytes.contentEquals(other.payloadBytes)
    }

    override fun hashCode(): Int {
        var result = isKey.hashCode()
        result = 31 * result + (parameterSetsIfKey?.contentHashCode() ?: 0)
        result = 31 * result + payloadBytes.contentHashCode()
        return result
    }
}

/** Pure H.264 Annex B NAL scanner and 4-byte start code normalizer. */
object AnnexB {
    const val NAL_NON_IDR_SLICE = 1
    const val NAL_IDR_SLICE = 5
    const val NAL_SPS = 7
    const val NAL_PPS = 8

    val START_CODE_4: ByteArray = byteArrayOf(0x00, 0x00, 0x00, 0x01)

    /** Returns the 5-bit H.264 NAL unit type, or -1 for an empty array. */
    fun nalType(nalUnit: ByteArray): Int =
        if (nalUnit.isEmpty()) -1 else nalUnit[0].toInt() and 0x1F

    /**
     * Splits an Annex B byte stream containing 3-byte (00 00 01) and/or 4-byte
     * (00 00 00 01) start codes into raw NAL unit payloads without start codes.
     */
    fun splitNals(bytes: ByteArray): List<ByteArray> {
        val len = bytes.size
        if (len < 4) return emptyList()

        val starts = ArrayList<Int>(4)
        val payloadStarts = ArrayList<Int>(4)
        var i = 0
        while (i + 2 < len) {
            if (bytes[i] == 0.toByte() && bytes[i + 1] == 0.toByte() && bytes[i + 2] == 1.toByte()) {
                val scStart = if (i > 0 && bytes[i - 1] == 0.toByte() &&
                    (payloadStarts.isEmpty() || i - 1 >= payloadStarts.last())
                ) {
                    i - 1
                } else {
                    i
                }
                starts.add(scStart)
                payloadStarts.add(i + 3)
                i += 3
            } else {
                i += 1
            }
        }
        if (starts.isEmpty()) return emptyList()

        val out = ArrayList<ByteArray>(starts.size)
        for (idx in starts.indices) {
            val from = payloadStarts[idx]
            val to = if (idx + 1 < starts.size) starts[idx + 1] else len
            if (to > from) {
                out.add(bytes.copyOfRange(from, to))
            }
        }
        return out
    }

    /** Packs raw NAL unit payloads with 4-byte Annex B start codes. */
    fun packNals(nals: List<ByteArray>): ByteArray {
        var total = 0
        for (nal in nals) {
            if (nal.isNotEmpty()) total += START_CODE_4.size + nal.size
        }
        val out = ByteArrayOutputStream(total)
        for (nal in nals) {
            if (nal.isEmpty()) continue
            out.write(START_CODE_4)
            out.write(nal)
        }
        return out.toByteArray()
    }
}

/**
 * Caches H.264 SPS (NAL 7) and PPS (NAL 8) across csd-0/csd-1, codec-config
 * buffers, and inline parameter sets in MediaCodec output buffers.
 */
class AnnexBParameterCache {
    private var sps: ByteArray? = null
    private var pps: ByteArray? = null

    /** True once both SPS and PPS have been observed. */
    val hasParameterSets: Boolean
        @Synchronized get() = sps != null && pps != null

    /** Updates cached SPS/PPS from MediaFormat csd-0 and optional csd-1 byte arrays. */
    @Synchronized
    fun updateFromCsd(csd0: ByteArray?, csd1: ByteArray? = null) {
        if (csd0 != null) updateFromNals(AnnexB.splitNals(csd0))
        if (csd1 != null) updateFromNals(AnnexB.splitNals(csd1))
    }

    /** Returns 00 00 00 01 + SPS + 00 00 00 01 + PPS when both are cached, else null. */
    @Synchronized
    fun parameterSets(): ByteArray? {
        val curSps = sps ?: return null
        val curPps = pps ?: return null
        val out = ByteArray(8 + curSps.size + curPps.size)
        out[3] = 1
        curSps.copyInto(out, destinationOffset = 4)
        val ppsStart = 4 + curSps.size
        out[ppsStart + 3] = 1
        curPps.copyInto(out, destinationOffset = ppsStart + 4)
        return out
    }

    /**
     * Parses one MediaCodec output buffer.
     *
     * Updates cached SPS/PPS, strips inline SPS/PPS from the frame payload,
     * normalizes remaining NAL units to 4-byte start codes, and requires at
     * least one VCL slice NAL (type 1 or 5). Returns null for config-only or
     * non-VCL buffers so orphan kind=0 packets are never emitted.
     */
    @Synchronized
    fun processFrameBuffer(
        bytes: ByteArray,
        isCodecConfig: Boolean,
        isKeyFlag: Boolean,
    ): ParsedFrame? {
        val nals = AnnexB.splitNals(bytes)
        if (nals.isEmpty()) return null

        val payloadNals = ArrayList<ByteArray>(nals.size)
        var hasVcl = false
        var hasIdr = false
        for (nal in nals) {
            when (AnnexB.nalType(nal)) {
                AnnexB.NAL_SPS -> sps = nal.copyOf()
                AnnexB.NAL_PPS -> pps = nal.copyOf()
                AnnexB.NAL_IDR_SLICE -> {
                    hasVcl = true
                    hasIdr = true
                    payloadNals.add(nal)
                }
                AnnexB.NAL_NON_IDR_SLICE -> {
                    hasVcl = true
                    payloadNals.add(nal)
                }
                else -> payloadNals.add(nal)
            }
        }
        if (isCodecConfig || !hasVcl) return null

        val isKey = isKeyFlag || hasIdr
        val paramSets = if (isKey) parameterSets() else null
        return ParsedFrame(
            isKey = isKey,
            parameterSetsIfKey = paramSets,
            payloadBytes = AnnexB.packNals(payloadNals),
        )
    }

    /** Clears cached SPS and PPS (call on encoder reconfigure or lens switch). */
    @Synchronized
    fun reset() {
        sps = null
        pps = null
    }

    private fun updateFromNals(nals: List<ByteArray>) {
        for (nal in nals) {
            when (AnnexB.nalType(nal)) {
                AnnexB.NAL_SPS -> sps = nal.copyOf()
                AnnexB.NAL_PPS -> pps = nal.copyOf()
            }
        }
    }
}
