/**
 * VietAI Voice Changer - Tab 2 Direct 0ms Live Mic DSP Engine
 * Uses AudioWorklet (pitch-worklet.js) + Biquad Formant EQ bank.
 */

export const DIRECT_PRESETS = {
  male_to_female: {
    label: "Nam → Nữ",
    pitchSemitones: 5.5,
    formantShift: 26,
    warmthDb: -5,
    brightnessDb: 5,
    breathiness: 0.14,
  },
  female_to_male: {
    label: "Nữ → Nam",
    pitchSemitones: -5.5,
    formantShift: -26,
    warmthDb: 6,
    brightnessDb: -3,
    breathiness: 0.0,
  },
  anime: {
    label: "Anime / Trẻ Em",
    pitchSemitones: 8.0,
    formantShift: 34,
    warmthDb: -7,
    brightnessDb: 7,
    breathiness: 0.12,
  },
  deep_radio: {
    label: "Trầm Ấm (Radio)",
    pitchSemitones: -3.5,
    formantShift: -16,
    warmthDb: 8,
    brightnessDb: 2,
    breathiness: 0.0,
  },
  original: {
    label: "Giọng Gốc",
    pitchSemitones: 0,
    formantShift: 0,
    warmthDb: 0,
    brightnessDb: 0,
    breathiness: 0.0,
  },
};

export class DirectDspEngine {
  constructor() {
    this.ctx = null;
    this.stream = null;
    this.source = null;
    this.highpass = null;
    this.worklet = null;
    this.chestEq = null;
    this.formant1 = null;
    this.formant2 = null;
    this.airEq = null;
    this.compressor = null;
    this.outputGain = null;
    this.analyser = null;
    this.isRunning = false;

    this.params = { ...DIRECT_PRESETS.male_to_female, noiseGateDb: -52, volume: 0.9 };
  }

  async start() {
    if (this.isRunning) return;
    if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
      throw new Error("Trình duyệt không hỗ trợ Micro hoặc trang chưa chạy qua HTTPS.");
    }

    this.stream = await navigator.mediaDevices.getUserMedia({
      audio: {
        echoCancellation: true,
        noiseSuppression: true,
        autoGainControl: true,
        channelCount: 1,
      },
      video: false,
    });

    const AudioCtx = window.AudioContext || window.webkitAudioContext;
    this.ctx = new AudioCtx({ latencyHint: "interactive" });
    if (this.ctx.state === "suspended") {
      await this.ctx.resume();
    }

    await this.ctx.audioWorklet.addModule("/worklets/pitch-worklet.js");

    this.source = this.ctx.createMediaStreamSource(this.stream);
    this.highpass = this.ctx.createBiquadFilter();
    this.highpass.type = "highpass";
    this.highpass.frequency.value = 75;

    this.worklet = new AudioWorkletNode(this.ctx, "pitch-worklet", {
      numberOfInputs: 1,
      numberOfOutputs: 1,
      outputChannelCount: [1],
    });

    this.chestEq = this.ctx.createBiquadFilter();
    this.chestEq.type = "peaking";
    this.chestEq.frequency.value = 165;
    this.chestEq.Q.value = 1.0;

    this.formant1 = this.ctx.createBiquadFilter();
    this.formant1.type = "peaking";
    this.formant1.frequency.value = 650;
    this.formant1.Q.value = 1.2;

    this.formant2 = this.ctx.createBiquadFilter();
    this.formant2.type = "peaking";
    this.formant2.frequency.value = 2300;
    this.formant2.Q.value = 1.1;

    this.airEq = this.ctx.createBiquadFilter();
    this.airEq.type = "highshelf";
    this.airEq.frequency.value = 3800;

    this.compressor = this.ctx.createDynamicsCompressor();
    this.compressor.threshold.value = -16;
    this.compressor.knee.value = 12;
    this.compressor.ratio.value = 4;

    this.outputGain = this.ctx.createGain();
    this.analyser = this.ctx.createAnalyser();
    this.analyser.fftSize = 512;

    this.source
      .connect(this.highpass)
      .connect(this.worklet)
      .connect(this.chestEq)
      .connect(this.formant1)
      .connect(this.formant2)
      .connect(this.airEq)
      .connect(this.compressor)
      .connect(this.outputGain)
      .connect(this.analyser)
      .connect(this.ctx.destination);

    this.isRunning = true;
    this.applyParams(this.params);
  }

  async stop() {
    if (!this.isRunning) return;
    if (this.stream) {
      this.stream.getTracks().forEach((t) => t.stop());
      this.stream = null;
    }
    if (this.ctx) {
      await this.ctx.close().catch(() => {});
      this.ctx = null;
    }
    this.isRunning = false;
  }

  applyParams(partial) {
    this.params = { ...this.params, ...partial };
    if (!this.isRunning || !this.ctx) return;

    const now = this.ctx.currentTime;
    const pitchFactor = Math.pow(2, this.params.pitchSemitones / 12);
    this.worklet.parameters.get("pitchFactor").setTargetAtTime(pitchFactor, now, 0.02);
    this.worklet.parameters.get("noiseGateDb").setTargetAtTime(this.params.noiseGateDb, now, 0.02);
    this.worklet.parameters.get("breathiness").setTargetAtTime(this.params.breathiness || 0, now, 0.02);

    const fShift = this.params.formantShift / 100;
    this.chestEq.gain.setTargetAtTime(this.params.warmthDb, now, 0.03);
    this.formant1.frequency.setTargetAtTime(650 * (1 + fShift * 0.45), now, 0.03);
    this.formant1.gain.setTargetAtTime(fShift * -6, now, 0.03);
    this.formant2.frequency.setTargetAtTime(2300 * (1 + fShift * 0.35), now, 0.03);
    this.formant2.gain.setTargetAtTime(fShift * 10, now, 0.03);
    this.airEq.gain.setTargetAtTime(this.params.brightnessDb, now, 0.03);
    this.outputGain.gain.setTargetAtTime(this.params.volume, now, 0.02);
  }

  getWaveformData(arr) {
    if (!this.analyser || !this.isRunning) return false;
    this.analyser.getByteTimeDomainData(arr);
    return true;
  }
}
