package games.reika.aimation.aimation_camera.camera.audio

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToLong
import kotlin.math.sqrt

/** Event emitted while processing an audio block through [ClapDetector]. */
enum class ClapEvent {
    NONE,
    FIRST_CLAP,
    DOUBLE_CLAP_TRIGGERED,
}

/** Result of processing one mono PCM block through [ClapDetector]. */
data class ClapBlockResult(
    val event: ClapEvent,
    val peakAbs: Double,
)

/**
 * Pure-Kotlin acoustic detector recognizing two crisp hand claps while rejecting
 * speech, thumps, and steady background noise.
 *
 * Mirrors `AimationStudio/app/camera/mechanism/voice/ClapDetector.cpp`.
 */
class ClapDetector(sampleRateHz: Int) {
    private val sampleRateHz: Double =
        if (sampleRateHz <= 0) DEFAULT_SAMPLE_RATE_HZ
        else sampleRateHz.toDouble().coerceIn(MIN_SAMPLE_RATE_HZ, MAX_SAMPLE_RATE_HZ)

    private val hpAlpha: Double
    private val fastAttackAlpha: Double
    private val fastReleaseAlpha: Double
    private val shortRmsAlpha: Double
    private val floorAlpha: Double

    private var sampleIndex: Long = 0L
    private var prevInput: Double = 0.0
    private var prevHp: Double = 0.0
    private var fastEnv: Double = 0.0
    private var shortHpSq: Double = 0.0
    private var noiseFloorSq: Double = INITIAL_NOISE_FLOOR_SQ

    private var inImpulse: Boolean = false
    private var impulseInvalidated: Boolean = false
    private var impulseStartSample: Long = 0L
    private var impulsePeakHp: Double = 0.0
    private var impulseMaxShortHpSq: Double = 0.0
    private var impulseHpEnergySum: Double = 0.0
    private var impulseTotalEnergySum: Double = 0.0

    private var hasFirstClap: Boolean = false
    private var firstClapSample: Long = 0L
    private var cooldownUntilSample: Long = 0L

    /** True while a validated first clap is waiting for a second clap within [MAX_GAP_MS]. */
    val awaitingSecondClap: Boolean
        get() = hasFirstClap

    init {
        val dt = 1.0 / this.sampleRateHz
        val rc = 1.0 / (2.0 * PI * HIGH_PASS_CUTOFF_HZ)
        hpAlpha = rc / (rc + dt)
        fastAttackAlpha = onePoleAlpha(dt, FAST_ATTACK_S)
        fastReleaseAlpha = onePoleAlpha(dt, FAST_RELEASE_S)
        shortRmsAlpha = onePoleAlpha(dt, SHORT_RMS_WINDOW_S)
        floorAlpha = onePoleAlpha(dt, NOISE_FLOOR_TAU_S)
    }

    /** Clears filter, envelope, and double-clap state back to initial values. */
    fun reset() {
        sampleIndex = 0L
        prevInput = 0.0
        prevHp = 0.0
        fastEnv = 0.0
        shortHpSq = 0.0
        noiseFloorSq = INITIAL_NOISE_FLOOR_SQ
        inImpulse = false
        impulseInvalidated = false
        impulseStartSample = 0L
        impulsePeakHp = 0.0
        impulseMaxShortHpSq = 0.0
        impulseHpEnergySum = 0.0
        impulseTotalEnergySum = 0.0
        hasFirstClap = false
        firstClapSample = 0L
        cooldownUntilSample = 0L
    }

    /** Processes [count] mono 16-bit PCM samples from [samples] and returns event + peak level. */
    fun processPcm16(samples: ShortArray, count: Int): ClapBlockResult {
        var best = ClapEvent.NONE
        var peak = 0.0
        val n = min(count, samples.size)
        for (i in 0 until n) {
            val x = (samples[i].toDouble() / 32768.0).coerceIn(-1.0, 1.0)
            val ax = abs(x)
            if (ax > peak) peak = ax
            best = mergeEvent(best, processSample(x))
        }
        return ClapBlockResult(event = best, peakAbs = peak)
    }

    private fun processSample(x: Double): ClapEvent {
        var hp = hpAlpha * (prevHp + x - prevInput)
        if (abs(hp) < DENORMAL_AMP_FLOOR) hp = 0.0
        prevInput = x
        prevHp = hp

        val hpAbs = abs(hp)
        val hpSq = hp * hp
        val totalSq = x * x

        val envAlpha = if (hpAbs > fastEnv) fastAttackAlpha else fastReleaseAlpha
        fastEnv += envAlpha * (hpAbs - fastEnv)
        if (fastEnv < DENORMAL_AMP_FLOOR) fastEnv = 0.0
        shortHpSq += shortRmsAlpha * (hpSq - shortHpSq)
        if (shortHpSq < DENORMAL_ENERGY_FLOOR) shortHpSq = 0.0

        if (!inImpulse || impulseInvalidated) {
            noiseFloorSq += floorAlpha * (hpSq - noiseFloorSq)
            if (noiseFloorSq < INITIAL_NOISE_FLOOR_SQ) noiseFloorSq = INITIAL_NOISE_FLOOR_SQ
        }

        val noiseFloorRms = max(sqrt(noiseFloorSq), MIN_NOISE_FLOOR_RMS)
        val spikeThreshold = max(MIN_PEAK_AMPLITUDE, SPIKE_OVER_FLOOR_RATIO * noiseFloorRms)
        var emitted = ClapEvent.NONE

        if (!inImpulse) {
            if (hpAbs >= spikeThreshold) {
                inImpulse = true
                impulseInvalidated = false
                impulseStartSample = sampleIndex
                impulsePeakHp = hpAbs
                impulseMaxShortHpSq = shortHpSq
                impulseHpEnergySum = hpSq
                impulseTotalEnergySum = totalSq
            }
        } else {
            impulseHpEnergySum += hpSq
            impulseTotalEnergySum += totalSq
            if (hpAbs > impulsePeakHp) impulsePeakHp = hpAbs
            if (shortHpSq > impulseMaxShortHpSq) impulseMaxShortHpSq = shortHpSq

            val durationMs = samplesToMs(sampleIndex - impulseStartSample)
            if (durationMs > MAX_IMPULSE_DURATION_MS) impulseInvalidated = true

            val floorReleaseTarget = max(MIN_PEAK_AMPLITUDE * 0.5, max(noiseFloorRms * 2.5, 1e-6))
            val invalidatedDecayTarget = min(spikeThreshold * 0.85, floorReleaseTarget)
            val decayTarget = if (impulseInvalidated) {
                invalidatedDecayTarget
            } else {
                impulsePeakHp * DECAY_THRESHOLD_FRACTION
            }

            if (durationMs >= MIN_IMPULSE_HOLD_MS && fastEnv < decayTarget) {
                if (!impulseInvalidated) emitted = evaluateCandidateImpulse()
                inImpulse = false
                impulseInvalidated = false
            }
        }

        if (hasFirstClap) {
            val activeInWindow = inImpulse && !impulseInvalidated &&
                impulseStartSample >= firstClapSample &&
                samplesToMs(impulseStartSample - firstClapSample) <= MAX_GAP_MS
            if (!activeInWindow && samplesToMs(sampleIndex - firstClapSample) > MAX_GAP_MS) {
                hasFirstClap = false
            }
        }

        sampleIndex += 1L
        return emitted
    }

    private fun evaluateCandidateImpulse(): ClapEvent {
        if (impulseStartSample < cooldownUntilSample) return ClapEvent.NONE
        if (impulsePeakHp < MIN_PEAK_AMPLITUDE) return ClapEvent.NONE
        if (impulseTotalEnergySum <= 0.0) return ClapEvent.NONE

        val highBandRatio = impulseHpEnergySum / impulseTotalEnergySum
        if (highBandRatio < HIGH_BAND_RATIO_MIN) return ClapEvent.NONE

        val shortRms = sqrt(max(impulseMaxShortHpSq, 1e-12))
        val crestFactor = impulsePeakHp / shortRms
        if (crestFactor < CREST_FACTOR_MIN) return ClapEvent.NONE

        if (!hasFirstClap) {
            hasFirstClap = true
            firstClapSample = impulseStartSample
            return ClapEvent.FIRST_CLAP
        }

        val gapMs = samplesToMs(impulseStartSample - firstClapSample)
        if (gapMs < SINGLE_CLAP_REFRACTORY_MS) return ClapEvent.NONE
        if (gapMs < MIN_GAP_MS) return ClapEvent.NONE
        if (gapMs <= MAX_GAP_MS) {
            hasFirstClap = false
            cooldownUntilSample = sampleIndex + msToSamples(TRIGGER_COOLDOWN_MS)
            return ClapEvent.DOUBLE_CLAP_TRIGGERED
        }

        firstClapSample = impulseStartSample
        return ClapEvent.FIRST_CLAP
    }

    private fun samplesToMs(count: Long): Double = (count.toDouble() * 1000.0) / sampleRateHz

    private fun msToSamples(durationMs: Double): Long =
        if (durationMs <= 0.0) 0L else (durationMs * 0.001 * sampleRateHz).roundToLong()

    companion object {
        private const val DEFAULT_SAMPLE_RATE_HZ = 48_000.0
        private const val MIN_SAMPLE_RATE_HZ = 8_000.0
        private const val MAX_SAMPLE_RATE_HZ = 384_000.0
        private const val HIGH_PASS_CUTOFF_HZ = 1_000.0
        private const val FAST_ATTACK_S = 0.0005
        private const val FAST_RELEASE_S = 0.010
        private const val SHORT_RMS_WINDOW_S = 0.090
        private const val NOISE_FLOOR_TAU_S = 0.500
        private const val INITIAL_NOISE_FLOOR_SQ = 1e-8
        private const val MIN_NOISE_FLOOR_RMS = 1e-4
        private const val DENORMAL_AMP_FLOOR = 1e-18
        private const val DENORMAL_ENERGY_FLOOR = 1e-30
        private const val DECAY_THRESHOLD_FRACTION = 0.25
        private const val MIN_IMPULSE_HOLD_MS = 3.0

        private const val MIN_PEAK_AMPLITUDE = 0.08
        private const val SPIKE_OVER_FLOOR_RATIO = 6.0
        private const val CREST_FACTOR_MIN = 3.2
        private const val HIGH_BAND_RATIO_MIN = 0.35
        private const val MAX_IMPULSE_DURATION_MS = 65.0
        private const val MIN_GAP_MS = 140.0
        private const val MAX_GAP_MS = 600.0
        private const val SINGLE_CLAP_REFRACTORY_MS = 90.0
        private const val TRIGGER_COOLDOWN_MS = 2_200.0

        private fun onePoleAlpha(dt: Double, tau: Double): Double =
            if (tau <= 0.0) 1.0 else 1.0 - exp(-dt / tau)

        private fun mergeEvent(current: ClapEvent, incoming: ClapEvent): ClapEvent = when {
            current == ClapEvent.DOUBLE_CLAP_TRIGGERED || incoming == ClapEvent.DOUBLE_CLAP_TRIGGERED ->
                ClapEvent.DOUBLE_CLAP_TRIGGERED
            current == ClapEvent.FIRST_CLAP || incoming == ClapEvent.FIRST_CLAP ->
                ClapEvent.FIRST_CLAP
            else -> ClapEvent.NONE
        }
    }
}
