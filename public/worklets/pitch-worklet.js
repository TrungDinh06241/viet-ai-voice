/**
 * VietAI Voice Changer - Studio Denoised Low-Latency Pitch Shifter Worklet
 * Adds hysteresis downward expander / noise gate with 55ms hold so Vietnamese
 * word endings stay intact while room hum/fan noise is smoothly attenuated.
 */

class PitchWorkletProcessor extends AudioWorkletProcessor {
  static get parameterDescriptors() {
    return [
      {
        name: "pitchFactor",
        defaultValue: 1.0,
        minValue: 0.45,
        maxValue: 2.2,
        automationRate: "k-rate",
      },
      {
        name: "noiseGateDb",
        defaultValue: -44,
        minValue: -75,
        maxValue: -15,
        automationRate: "k-rate",
      },
      {
        name: "breathiness",
        defaultValue: 0.0,
        minValue: 0.0,
        maxValue: 0.35,
        automationRate: "k-rate",
      },
    ];
  }

  constructor() {
    super();
    this.bufferSize = 4096;
    this.bufferMask = this.bufferSize - 1;
    this.ring = new Float32Array(this.bufferSize);
    this.writeIndex = 0;

    this.grainSize = 2048;
    this.phaseA = 0.0;
    this.envRms = 0.0;
    this.gateGain = 0.0;
    this.holdCounter = 0;
    this.holdSamples = Math.max(1, Math.floor(sampleRate * 0.055));
    this.lastNoise = 0.0;
  }

  readLinear(pos) {
    const idx0 = Math.floor(pos) & this.bufferMask;
    const idx1 = (idx0 + 1) & this.bufferMask;
    const frac = pos - Math.floor(pos);
    return this.ring[idx0] * (1.0 - frac) + this.ring[idx1] * frac;
  }

  hann(p) {
    return 0.5 * (1.0 - Math.cos(2.0 * Math.PI * p));
  }

  process(inputs, outputs, parameters) {
    const input = inputs[0];
    const output = outputs[0];
    if (!input || !input.length || !output || !output.length) {
      return true;
    }

    const inCh = input[0];
    const pitchFactor = parameters.pitchFactor[0];
    const noiseGateDb = parameters.noiseGateDb[0];
    const openThreshold = Math.pow(10, noiseGateDb / 20);
    const closeThreshold = Math.pow(10, (noiseGateDb - 4.5) / 20);
    const breathiness = parameters.breathiness[0];
    const phaseStep = (1.0 - pitchFactor) / this.grainSize;
    const bypass = Math.abs(pitchFactor - 1.0) < 0.005;

    for (let i = 0; i < inCh.length; i++) {
      const s = inCh[i];
      const absS = Math.abs(s);
      const envCoeff = absS > this.envRms ? 0.14 : 0.004;
      this.envRms += envCoeff * (absS - this.envRms);

      let targetGate = 0.0;
      if (this.envRms >= openThreshold) {
        this.holdCounter = this.holdSamples;
        targetGate = 1.0;
      } else if (this.holdCounter > 0) {
        this.holdCounter--;
        targetGate = 1.0;
      } else if (this.envRms >= closeThreshold) {
        const ratio = (this.envRms - closeThreshold) / Math.max(1e-6, openThreshold - closeThreshold);
        targetGate = Math.pow(Math.max(0.0, Math.min(1.0, ratio)), 2.2);
      }

      const gCoeff = targetGate > this.gateGain ? 0.12 : 0.004;
      this.gateGain += gCoeff * (targetGate - this.gateGain);

      const gated = s * this.gateGain;
      this.ring[this.writeIndex] = gated;

      let out = gated;
      if (!bypass) {
        this.phaseA += phaseStep;
        if (this.phaseA >= 1.0) this.phaseA -= 1.0;
        if (this.phaseA < 0.0) this.phaseA += 1.0;

        let phaseB = this.phaseA + 0.5;
        if (phaseB >= 1.0) phaseB -= 1.0;

        const a = this.readLinear(this.writeIndex - this.phaseA * this.grainSize) * this.hann(this.phaseA);
        const b = this.readLinear(this.writeIndex - phaseB * this.grainSize) * this.hann(phaseB);
        out = a + b;
      }

      if (breathiness > 0.001 && this.gateGain > 0.15) {
        const white = Math.random() * 2.0 - 1.0;
        const hp = white - this.lastNoise;
        this.lastNoise = white * 0.72;
        out += hp * breathiness * 0.055 * Math.min(1.0, this.envRms * 8.0);
      }

      // Soft clip protection
      out = Math.tanh(out * 1.1);

      for (let ch = 0; ch < output.length; ch++) {
        output[ch][i] = out;
      }
      this.writeIndex = (this.writeIndex + 1) & this.bufferMask;
    }

    return true;
  }
}

registerProcessor("pitch-worklet", PitchWorkletProcessor);
