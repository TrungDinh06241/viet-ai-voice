import AVFoundation
import Foundation

/// Lightweight real-time biquad filter (Butterworth 2nd order) for voice cleanup.
final class BiquadFilter {
    private var b0: Float = 1
    private var b1: Float = 0
    private var b2: Float = 0
    private var a1: Float = 0
    private var a2: Float = 0
    private var z1: Float = 0
    private var z2: Float = 0
    private var lastSampleRate: Double = 0
    private var lastCutoff: Double = 0

    func configureHighPass(sampleRate: Double, cutoffHz: Double, q: Double = 0.7071) {
        guard sampleRate > 0, (sampleRate != lastSampleRate || cutoffHz != lastCutoff) else { return }
        lastSampleRate = sampleRate
        lastCutoff = cutoffHz
        let w0 = 2.0 * Double.pi * min(cutoffHz, sampleRate * 0.45) / sampleRate
        let cosW0 = cos(w0)
        let alpha = sin(w0) / (2.0 * q)
        let a0 = 1.0 + alpha
        b0 = Float(((1.0 + cosW0) / 2.0) / a0)
        b1 = Float((-(1.0 + cosW0)) / a0)
        b2 = Float(((1.0 + cosW0) / 2.0) / a0)
        a1 = Float((-2.0 * cosW0) / a0)
        a2 = Float((1.0 - alpha) / a0)
    }

    func configureLowPass(sampleRate: Double, cutoffHz: Double, q: Double = 0.7071) {
        guard sampleRate > 0, (sampleRate != lastSampleRate || cutoffHz != lastCutoff) else { return }
        lastSampleRate = sampleRate
        lastCutoff = cutoffHz
        let w0 = 2.0 * Double.pi * min(cutoffHz, sampleRate * 0.45) / sampleRate
        let cosW0 = cos(w0)
        let alpha = sin(w0) / (2.0 * q)
        let a0 = 1.0 + alpha
        b0 = Float(((1.0 - cosW0) / 2.0) / a0)
        b1 = Float((1.0 - cosW0) / a0)
        b2 = Float(((1.0 - cosW0) / 2.0) / a0)
        a1 = Float((-2.0 * cosW0) / a0)
        a2 = Float((1.0 - alpha) / a0)
    }

    func reset() {
        z1 = 0
        z2 = 0
    }

    func processSample(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }
}

/// Real-time vocal denoiser:
/// 1. 95 Hz High-Pass removes fan/AC hum, handling rumble, and plosives.
/// 2. 6600 Hz Low-Pass prevents high-frequency mic hiss from turning shrill when pitch-shifting up.
/// 3. Smooth hysteresis downward expander / noise gate with 50ms hold so Vietnamese word endings stay intact.
/// 4. Soft tanh limiter prevents clipping.
final class RealtimeDenoiser {
    var thresholdDb: Float = -42.0
    var highCutEnabled: Bool = true

    private let hpFilter = BiquadFilter()
    private let lpFilter = BiquadFilter()
    private var envRms: Float = 0.0
    private var gateGain: Float = 0.0
    private var holdCounter: Int = 0
    private let lock = NSLock()

    func reset() {
        lock.lock()
        hpFilter.reset()
        lpFilter.reset()
        envRms = 0.0
        gateGain = 0.0
        holdCounter = 0
        lock.unlock()
    }

    func process(buffer: AVAudioPCMBuffer) {
        let sr = buffer.format.sampleRate
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        guard frames > 0, channels > 0, let channelData = buffer.floatChannelData else { return }

        lock.lock()
        hpFilter.configureHighPass(sampleRate: sr, cutoffHz: 95.0)
        lpFilter.configureLowPass(sampleRate: sr, cutoffHz: 6600.0)
        let threshDb = max(-65.0, min(-22.0, thresholdDb))
        let useHighCut = highCutEnabled
        lock.unlock()

        let openThresh = powf(10.0, threshDb / 20.0)
        let closeThresh = powf(10.0, (threshDb - 4.5) / 20.0) // Hysteresis band avoids chatter
        let holdSamples = max(1, Int(sr * 0.055)) // ~55ms hold preserves final consonants

        let ch0 = channelData[0]
        for i in 0..<frames {
            var s = hpFilter.processSample(ch0[i])
            if useHighCut {
                s = lpFilter.processSample(s)
            }

            let absS = abs(s)
            let envCoeff: Float = absS > envRms ? 0.14 : 0.004
            envRms += envCoeff * (absS - envRms)

            let targetGain: Float
            if envRms >= openThresh {
                holdCounter = holdSamples
                targetGain = 1.0
            } else if holdCounter > 0 {
                holdCounter -= 1
                targetGain = 1.0
            } else if envRms >= closeThresh {
                // Smooth downward expander in transition zone
                let ratio = (envRms - closeThresh) / max(1e-6, openThresh - closeThresh)
                targetGain = powf(max(0.0, min(1.0, ratio)), 2.2)
            } else {
                targetGain = 0.0
            }

            let gateCoeff: Float = targetGain > gateGain ? 0.12 : 0.004
            gateGain += gateCoeff * (targetGain - gateGain)

            let cleaned = tanhf(s * gateGain * 1.12)
            ch0[i] = cleaned
            if channels > 1 {
                for ch in 1..<channels {
                    channelData[ch][i] = cleaned
                }
            }
        }
    }

    static func computeSuggestedThresholdDb(samples: [Float]) -> Float {
        guard !samples.isEmpty else { return -42.0 }
        var sumSq: Float = 0.0
        for s in samples {
            sumSq += s * s
        }
        let rms = sqrtf(sumSq / Float(samples.count))
        let ambientDb = 20.0 * log10f(max(rms, 1e-5))
        return max(-60.0, min(-26.0, ambientDb + 7.0))
    }
}

/// Offline pitch (F0) & spectral timbre analyzer for collected voice data.
enum VoiceAnalyzerDSP {
    static func estimatePitchHz(samples: [Float], sampleRate: Double) -> Double? {
        guard sampleRate >= 8000, samples.count > Int(sampleRate * 0.25) else { return nil }

        let frameSize = Int(sampleRate * 0.04) // 40ms
        let hopSize = Int(sampleRate * 0.02)   // 20ms
        let minLag = max(2, Int(sampleRate / 420.0))
        let maxLag = min(frameSize - 2, Int(sampleRate / 75.0))
        guard maxLag > minLag + 4 else { return nil }

        var framePitches: [Double] = []
        var start = 0
        while start + frameSize <= samples.count {
            var energy: Double = 0.0
            for i in 0..<frameSize {
                let v = Double(samples[start + i])
                energy += v * v
            }
            let rms = sqrt(energy / Double(frameSize))
            if rms > 0.02 {
                var bestLag = 0
                var bestCorr: Double = 0.0
                for lag in minLag...maxLag {
                    var num: Double = 0.0
                    var denA: Double = 0.0
                    var denB: Double = 0.0
                    let upper = frameSize - lag
                    var k = 0
                    while k < upper {
                        let a = Double(samples[start + k])
                        let b = Double(samples[start + k + lag])
                        num += a * b
                        denA += a * a
                        denB += b * b
                        k += 2 // stride 2 keeps analysis very fast on iPhone
                    }
                    let denom = sqrt(denA * denB)
                    if denom > 1e-8 {
                        let corr = num / denom
                        if corr > bestCorr {
                            bestCorr = corr
                            bestLag = lag
                        }
                    }
                }
                if bestLag > 0 && bestCorr > 0.45 {
                    let f0 = sampleRate / Double(bestLag)
                    if f0 >= 75.0 && f0 <= 420.0 {
                        framePitches.append(f0)
                    }
                }
            }
            start += hopSize
        }

        guard !framePitches.isEmpty else { return nil }
        framePitches.sort()
        return framePitches[framePitches.count / 2]
    }

    static func analyzeTimbre(samples: [Float], sampleRate: Double) -> (lowGainDb: Float, midFreqHz: Float, midGainDb: Float, highGainDb: Float) {
        guard sampleRate >= 8000, samples.count > 256 else {
            return (0, 1800, 0, 0)
        }

        let lp320 = BiquadFilter()
        let lp2800 = BiquadFilter()
        lp320.configureLowPass(sampleRate: sampleRate, cutoffHz: 320.0)
        lp2800.configureLowPass(sampleRate: sampleRate, cutoffHz: 2800.0)

        var lowE: Double = 0
        var midE: Double = 0
        var highE: Double = 0
        var totalE: Double = 1e-9

        for x in samples {
            let l = lp320.processSample(x)
            let uptoMid = lp2800.processSample(x)
            let m = uptoMid - l
            let h = x - uptoMid
            lowE += Double(l * l)
            midE += Double(m * m)
            highE += Double(h * h)
            totalE += Double(x * x)
        }

        let lowRatio = Float(lowE / totalE)
        let midRatio = Float(midE / totalE)
        let highRatio = Float(highE / totalE)

        // Map spectral balance relative to neutral speech into EQ gain offsets
        let lowGain = max(-8.0, min(8.0, (lowRatio - 0.30) * 24.0))
        let midGain = max(-6.0, min(7.0, (midRatio - 0.55) * 20.0))
        let highGain = max(-5.0, min(7.0, (highRatio - 0.14) * 32.0))
        let midFreq: Float = highRatio > lowRatio * 0.55 ? 2350.0 : 1250.0
        return (lowGain, midFreq, midGain, highGain)
    }
}
