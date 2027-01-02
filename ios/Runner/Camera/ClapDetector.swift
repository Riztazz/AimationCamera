import Foundation

/// Event emitted while processing an audio block through `ClapDetector`.
enum ClapEvent: Equatable {
  case none
  case firstClap
  case doubleClapTriggered
}

/// Pure-Swift acoustic detector recognizing two crisp hand claps while
/// rejecting speech, thumps, and steady background noise.
///
/// Mirrors `AimationStudio/app/camera/mechanism/voice/ClapDetector.cpp`.
final class ClapDetector {
  private static let defaultSampleRateHz: Double = 48_000.0
  private static let minSampleRateHz: Double = 8_000.0
  private static let maxSampleRateHz: Double = 384_000.0

  private static let highPassCutoffHz: Double = 1_000.0
  private static let fastAttackS: Double = 0.0005
  private static let fastReleaseS: Double = 0.010
  private static let shortRmsWindowS: Double = 0.090
  private static let noiseFloorTauS: Double = 0.500

  private static let initialNoiseFloorSq: Double = 1e-8
  private static let minNoiseFloorRms: Double = 1e-4
  private static let denormalAmpFloor: Double = 1e-18
  private static let denormalEnergyFloor: Double = 1e-30
  private static let decayThresholdFraction: Double = 0.25
  private static let minImpulseHoldMs: Double = 3.0

  private static let minPeakAmplitude: Double = 0.08
  private static let spikeOverFloorRatio: Double = 6.0
  private static let crestFactorMin: Double = 3.2
  private static let highBandRatioMin: Double = 0.35
  private static let maxImpulseDurationMs: Double = 65.0
  private static let minGapMs: Double = 140.0
  private static let maxGapMs: Double = 600.0
  private static let singleClapRefractoryMs: Double = 90.0
  private static let triggerCooldownMs: Double = 2_200.0

  private let sampleRateHz: Double
  private let hpAlpha: Double
  private let fastAttackAlpha: Double
  private let fastReleaseAlpha: Double
  private let shortRmsAlpha: Double
  private let floorAlpha: Double

  private var sampleIndex: UInt64 = 0
  private var prevInput: Double = 0.0
  private var prevHp: Double = 0.0
  private var fastEnv: Double = 0.0
  private var shortHpSq: Double = 0.0
  private var noiseFloorSq: Double = initialNoiseFloorSq

  private var inImpulse = false
  private var impulseInvalidated = false
  private var impulseStartSample: UInt64 = 0
  private var impulsePeakHp: Double = 0.0
  private var impulseMaxShortHpSq: Double = 0.0
  private var impulseHpEnergySum: Double = 0.0
  private var impulseTotalEnergySum: Double = 0.0

  private var hasFirstClap = false
  private var firstClapSample: UInt64 = 0
  private var cooldownUntilSample: UInt64 = 0

  /// True while a validated first clap is waiting for a second clap within `maxGapMs`.
  var awaitingSecondClap: Bool { hasFirstClap }

  init(sampleRateHz: Double) {
    let clamped: Double
    if !sampleRateHz.isFinite || sampleRateHz <= 0.0 {
      clamped = Self.defaultSampleRateHz
    } else {
      clamped = min(max(sampleRateHz, Self.minSampleRateHz), Self.maxSampleRateHz)
    }
    self.sampleRateHz = clamped
    let dt = 1.0 / clamped
    let rc = 1.0 / (2.0 * Double.pi * Self.highPassCutoffHz)
    self.hpAlpha = rc / (rc + dt)
    self.fastAttackAlpha = Self.onePoleAlpha(dt: dt, tau: Self.fastAttackS)
    self.fastReleaseAlpha = Self.onePoleAlpha(dt: dt, tau: Self.fastReleaseS)
    self.shortRmsAlpha = Self.onePoleAlpha(dt: dt, tau: Self.shortRmsWindowS)
    self.floorAlpha = Self.onePoleAlpha(dt: dt, tau: Self.noiseFloorTauS)
  }

  /// Clears filter, envelope, and double-clap state back to initial values.
  func reset() {
    sampleIndex = 0
    prevInput = 0.0
    prevHp = 0.0
    fastEnv = 0.0
    shortHpSq = 0.0
    noiseFloorSq = Self.initialNoiseFloorSq
    inImpulse = false
    impulseInvalidated = false
    impulseStartSample = 0
    impulsePeakHp = 0.0
    impulseMaxShortHpSq = 0.0
    impulseHpEnergySum = 0.0
    impulseTotalEnergySum = 0.0
    hasFirstClap = false
    firstClapSample = 0
    cooldownUntilSample = 0
  }

  /// Processes a mono float PCM buffer and returns `(event, peakAbs)`.
  func processMono(_ samples: UnsafeBufferPointer<Float>) -> (event: ClapEvent, peak: Double) {
    var best = ClapEvent.none
    var peak = 0.0
    for sample in samples {
      let x = sample.isFinite ? min(max(Double(sample), -1.0), 1.0) : 0.0
      let ax = abs(x)
      if ax > peak { peak = ax }
      best = Self.merge(best, processSample(x))
    }
    return (best, peak)
  }

  private func processSample(_ x: Double) -> ClapEvent {
    var hp = hpAlpha * (prevHp + x - prevInput)
    if abs(hp) < Self.denormalAmpFloor { hp = 0.0 }
    prevInput = x
    prevHp = hp

    let hpAbs = abs(hp)
    let hpSq = hp * hp
    let totalSq = x * x

    let envAlpha = hpAbs > fastEnv ? fastAttackAlpha : fastReleaseAlpha
    fastEnv += envAlpha * (hpAbs - fastEnv)
    if fastEnv < Self.denormalAmpFloor { fastEnv = 0.0 }
    shortHpSq += shortRmsAlpha * (hpSq - shortHpSq)
    if shortHpSq < Self.denormalEnergyFloor { shortHpSq = 0.0 }

    if !inImpulse || impulseInvalidated {
      noiseFloorSq += floorAlpha * (hpSq - noiseFloorSq)
      if noiseFloorSq < Self.initialNoiseFloorSq { noiseFloorSq = Self.initialNoiseFloorSq }
    }

    let noiseFloorRms = max(sqrt(noiseFloorSq), Self.minNoiseFloorRms)
    let spikeThreshold = max(Self.minPeakAmplitude, Self.spikeOverFloorRatio * noiseFloorRms)
    var emitted = ClapEvent.none

    if !inImpulse {
      if hpAbs >= spikeThreshold {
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
      if hpAbs > impulsePeakHp { impulsePeakHp = hpAbs }
      if shortHpSq > impulseMaxShortHpSq { impulseMaxShortHpSq = shortHpSq }

      let durationMs = samplesToMs(sampleIndex - impulseStartSample)
      if durationMs > Self.maxImpulseDurationMs { impulseInvalidated = true }

      let floorReleaseTarget = max(Self.minPeakAmplitude * 0.5, max(noiseFloorRms * 2.5, 1e-6))
      let invalidatedDecayTarget = min(spikeThreshold * 0.85, floorReleaseTarget)
      let decayTarget = impulseInvalidated
        ? invalidatedDecayTarget
        : (impulsePeakHp * Self.decayThresholdFraction)

      if durationMs >= Self.minImpulseHoldMs && fastEnv < decayTarget {
        if !impulseInvalidated { emitted = evaluateCandidateImpulse() }
        inImpulse = false
        impulseInvalidated = false
      }
    }

    if hasFirstClap {
      let activeInWindow = inImpulse && !impulseInvalidated
        && impulseStartSample >= firstClapSample
        && samplesToMs(impulseStartSample - firstClapSample) <= Self.maxGapMs
      if !activeInWindow && samplesToMs(sampleIndex - firstClapSample) > Self.maxGapMs {
        hasFirstClap = false
      }
    }

    sampleIndex += 1
    return emitted
  }

  private func evaluateCandidateImpulse() -> ClapEvent {
    guard impulseStartSample >= cooldownUntilSample else { return .none }
    guard impulsePeakHp >= Self.minPeakAmplitude else { return .none }
    guard impulseTotalEnergySum > 0.0 else { return .none }

    let highBandRatio = impulseHpEnergySum / impulseTotalEnergySum
    guard highBandRatio >= Self.highBandRatioMin else { return .none }

    let shortRms = sqrt(max(impulseMaxShortHpSq, 1e-12))
    let crestFactor = impulsePeakHp / shortRms
    guard crestFactor >= Self.crestFactorMin else { return .none }

    if !hasFirstClap {
      hasFirstClap = true
      firstClapSample = impulseStartSample
      return .firstClap
    }

    let gapMs = samplesToMs(impulseStartSample - firstClapSample)
    if gapMs < Self.singleClapRefractoryMs { return .none }
    if gapMs < Self.minGapMs { return .none }
    if gapMs <= Self.maxGapMs {
      hasFirstClap = false
      cooldownUntilSample = sampleIndex + msToSamples(Self.triggerCooldownMs)
      return .doubleClapTriggered
    }

    firstClapSample = impulseStartSample
    return .firstClap
  }

  private func samplesToMs(_ count: UInt64) -> Double {
    (Double(count) * 1000.0) / sampleRateHz
  }

  private func msToSamples(_ durationMs: Double) -> UInt64 {
    guard durationMs > 0.0 else { return 0 }
    return UInt64((durationMs * 0.001 * sampleRateHz).rounded())
  }

  private static func onePoleAlpha(dt: Double, tau: Double) -> Double {
    guard tau > 0.0 else { return 1.0 }
    return 1.0 - exp(-dt / tau)
  }

  private static func merge(_ current: ClapEvent, _ incoming: ClapEvent) -> ClapEvent {
    if current == .doubleClapTriggered || incoming == .doubleClapTriggered {
      return .doubleClapTriggered
    }
    if current == .firstClap || incoming == .firstClap {
      return .firstClap
    }
    return .none
  }
}
