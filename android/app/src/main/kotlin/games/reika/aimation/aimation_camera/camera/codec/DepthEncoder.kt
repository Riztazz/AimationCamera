package games.reika.aimation.aimation_camera.camera.codec

import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.util.zip.Deflater
import kotlin.math.abs
import kotlin.math.roundToInt

/** Center-crop sub-rectangle computed for an input depth map. */
data class DepthCropWindow(
    val x: Int,
    val y: Int,
    val width: Int,
    val height: Int,
)

/** Encoded Protocol v3 AIMD depth payload with its cropped grid dimensions. */
data class EncodedDepth(
    val width: Int,
    val height: Int,
    val payload: ByteArray,
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is EncodedDepth) return false
        return width == other.width && height == other.height && payload.contentEquals(other.payload)
    }

    override fun hashCode(): Int {
        var result = width
        result = 31 * result + height
        result = 31 * result + payload.contentHashCode()
        return result
    }
}

/**
 * Unpacks Android ImageFormat.DEPTH16 buffers into 16:9 center-cropped
 * uint16_le millimeter grids and encodes Protocol v3 AIMD payloads
 * (16-byte little-endian header + RFC 1950 zlib level 1 compressed bytes).
 */
object DepthEncoder {
    const val HEADER_BYTES: Int = 16
    const val FORMAT_U16_MM: Int = 1
    const val COMPRESSION_ZLIB: Int = 1
    const val FLAGS_ALIGNED_UNFILTERED: Int = 0x02
    const val SOURCE_KIND_LIDAR: Int = 1
    const val SOURCE_KIND_TOF: Int = 2
    const val DEFAULT_TARGET_ASPECT: Double = 16.0 / 9.0
    const val MAX_UNCOMPRESSED_BYTES: Int = 8 * 1024 * 1024

    private const val ASPECT_TOLERANCE = 1e-4
    private const val DEFLATE_CHUNK_BYTES = 4096

    /**
     * Unpacks one Android ImageFormat.DEPTH16 sample into millimeters (0 = invalid).
     *
     * Confidence encoding in bits 15..13:
     * - 0 means 100% confidence (valid)
     * - 1 means 0% confidence (INVALID)
     * - 2..7 mean 1/7..6/7 confidence (valid; 7 is 85.7%)
     */
    fun unpackDepth16Mm(u16: Int): Int {
        val bits = u16 and 0xFFFF
        val mm = bits and 0x1FFF
        val conf = (bits ushr 13) and 0x7
        return if (mm == 0 || conf == 1) 0 else mm
    }

    /** Convenience overload for signed 16-bit Kotlin [Short] samples. */
    fun unpackDepth16Mm(sample: Short): Int = unpackDepth16Mm(sample.toInt())

    /**
     * Computes the center-crop window inside ([srcW] x [srcH]) matching
     * [targetAspect], or the full frame when [targetAspect] is null.
     */
    fun computeCropWindow(
        srcW: Int,
        srcH: Int,
        targetAspect: Double? = DEFAULT_TARGET_ASPECT,
    ): DepthCropWindow? {
        if (srcW <= 0 || srcH <= 0) return null
        if (targetAspect == null) return DepthCropWindow(0, 0, srcW, srcH)
        if (!targetAspect.isFinite() || targetAspect <= 0.0) return null

        val srcAspect = srcW.toDouble() / srcH.toDouble()
        if (abs(srcAspect - targetAspect) < ASPECT_TOLERANCE) {
            return DepthCropWindow(0, 0, srcW, srcH)
        }
        return if (srcAspect < targetAspect) {
            val cropH = (srcW.toDouble() / targetAspect).roundToInt().coerceIn(1, srcH)
            val cropY = (srcH - cropH) / 2
            DepthCropWindow(0, cropY, srcW, cropH)
        } else {
            val cropW = (srcH.toDouble() * targetAspect).roundToInt().coerceIn(1, srcW)
            val cropX = (srcW - cropW) / 2
            DepthCropWindow(cropX, 0, cropW, srcH)
        }
    }

    /**
     * Unpacks and encodes a DEPTH16 [ByteBuffer] plane (little-endian 16-bit
     * pixels) without modifying [buffer]'s position or limit.
     */
    fun encodeDepth16(
        buffer: ByteBuffer,
        srcW: Int,
        srcH: Int,
        rowStride: Int,
        pixelStride: Int = 2,
        targetAspect: Double? = DEFAULT_TARGET_ASPECT,
        sourceKind: Int = SOURCE_KIND_TOF,
    ): EncodedDepth? {
        val crop = computeCropWindow(srcW, srcH, targetAspect) ?: return null
        if (pixelStride < 2) return null
        val minRowStride = (srcW.toLong() - 1L) * pixelStride.toLong() + 2L
        if (rowStride.toLong() < minRowStride) return null

        val uncompressedBytesLong = crop.width.toLong() * crop.height.toLong() * 2L
        if (uncompressedBytesLong <= 0L || uncompressedBytesLong > MAX_UNCOMPRESSED_BYTES.toLong()) {
            return null
        }

        val basePos = buffer.position()
        val lastRowOffset = (crop.y.toLong() + crop.height.toLong() - 1L) * rowStride.toLong()
        val lastPixelOffset = (crop.x.toLong() + crop.width.toLong() - 1L) * pixelStride.toLong()
        val requiredEnd = basePos.toLong() + lastRowOffset + lastPixelOffset + 2L
        if (requiredEnd < 0L || requiredEnd > buffer.limit().toLong()) return null

        val rawMm = ByteArray(uncompressedBytesLong.toInt())
        var outIdx = 0
        for (row in 0 until crop.height) {
            val rowBase = basePos + (crop.y + row) * rowStride + crop.x * pixelStride
            for (col in 0 until crop.width) {
                val p = rowBase + col * pixelStride
                val lo = buffer.get(p).toInt() and 0xFF
                val hi = buffer.get(p + 1).toInt() and 0xFF
                val mm = unpackDepth16Mm(lo or (hi shl 8))
                rawMm[outIdx] = (mm and 0xFF).toByte()
                rawMm[outIdx + 1] = ((mm ushr 8) and 0xFF).toByte()
                outIdx += 2
            }
        }
        return encodeRawMm(rawMm, crop.width, crop.height, sourceKind = sourceKind)
    }

    /** Unpacks and encodes a DEPTH16 [ShortArray] with row stride in shorts. */
    fun encodeDepth16(
        samples: ShortArray,
        srcW: Int,
        srcH: Int,
        rowStrideShorts: Int = srcW,
        targetAspect: Double? = DEFAULT_TARGET_ASPECT,
        sourceKind: Int = SOURCE_KIND_TOF,
    ): EncodedDepth? {
        val crop = computeCropWindow(srcW, srcH, targetAspect) ?: return null
        if (rowStrideShorts < srcW) return null

        val uncompressedBytesLong = crop.width.toLong() * crop.height.toLong() * 2L
        if (uncompressedBytesLong <= 0L || uncompressedBytesLong > MAX_UNCOMPRESSED_BYTES.toLong()) {
            return null
        }

        val requiredShorts = (crop.y.toLong() + crop.height.toLong() - 1L) * rowStrideShorts.toLong() +
            crop.x.toLong() + crop.width.toLong()
        if (requiredShorts <= 0L || requiredShorts > samples.size.toLong()) return null

        val rawMm = ByteArray(uncompressedBytesLong.toInt())
        var outIdx = 0
        for (row in 0 until crop.height) {
            val rowBase = (crop.y + row) * rowStrideShorts + crop.x
            for (col in 0 until crop.width) {
                val mm = unpackDepth16Mm(samples[rowBase + col])
                rawMm[outIdx] = (mm and 0xFF).toByte()
                rawMm[outIdx + 1] = ((mm ushr 8) and 0xFF).toByte()
                outIdx += 2
            }
        }
        return encodeRawMm(rawMm, crop.width, crop.height, sourceKind = sourceKind)
    }

    /**
     * Compresses row-major uint16_le millimeter bytes with RFC 1950 zlib
     * (Deflater.BEST_SPEED) and prepends the 16-byte AIMD header.
     */
    fun encodeRawMm(
        rawMmLe: ByteArray,
        width: Int,
        height: Int,
        sourceKind: Int = SOURCE_KIND_TOF,
        depthFlags: Int = FLAGS_ALIGNED_UNFILTERED,
    ): EncodedDepth? {
        if (width !in 1..0xFFFF || height !in 1..0xFFFF) return null
        val uncompressedBytesLong = width.toLong() * height.toLong() * 2L
        if (uncompressedBytesLong <= 0L || uncompressedBytesLong > MAX_UNCOMPRESSED_BYTES.toLong()) {
            return null
        }
        if (rawMmLe.size.toLong() != uncompressedBytesLong) return null
        val uncompressedBytes = uncompressedBytesLong.toInt()

        val compressed = deflateZlib(rawMmLe)
        val payload = ByteArray(HEADER_BYTES + compressed.size)
        payload[0] = 'A'.code.toByte()
        payload[1] = 'I'.code.toByte()
        payload[2] = 'M'.code.toByte()
        payload[3] = 'D'.code.toByte()
        payload[4] = FORMAT_U16_MM.toByte()
        payload[5] = COMPRESSION_ZLIB.toByte()
        payload[6] = (depthFlags and 0xFF).toByte()
        payload[7] = (sourceKind and 0xFF).toByte()
        payload[8] = (width and 0xFF).toByte()
        payload[9] = ((width ushr 8) and 0xFF).toByte()
        payload[10] = (height and 0xFF).toByte()
        payload[11] = ((height ushr 8) and 0xFF).toByte()
        payload[12] = (uncompressedBytes and 0xFF).toByte()
        payload[13] = ((uncompressedBytes ushr 8) and 0xFF).toByte()
        payload[14] = ((uncompressedBytes ushr 16) and 0xFF).toByte()
        payload[15] = ((uncompressedBytes ushr 24) and 0xFF).toByte()
        compressed.copyInto(payload, destinationOffset = HEADER_BYTES)
        return EncodedDepth(width = width, height = height, payload = payload)
    }

    private fun deflateZlib(input: ByteArray): ByteArray {
        val deflater = Deflater(Deflater.BEST_SPEED, false)
        try {
            deflater.setInput(input)
            deflater.finish()
            val out = ByteArrayOutputStream(input.size.coerceAtLeast(64))
            val buf = ByteArray(DEFLATE_CHUNK_BYTES)
            while (!deflater.finished()) {
                val n = deflater.deflate(buf)
                if (n > 0) out.write(buf, 0, n) else break
            }
            return out.toByteArray()
        } finally {
            deflater.end()
        }
    }
}
