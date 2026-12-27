/**
 * VietAI Voice Changer - Tab 2 Direct 0ms Live Mic DSP Engine (v1.2)
 * Includes 95Hz High-Pass + 6600Hz Anti-Hiss Low-Pass pre-filtering,
 * smooth hysteresis Noise Gate worklet, room noise calibration,
 * Formant EQ shaping, and direct 16-bit PCM WAV recording.
 */

export const DIRECT_PRESETS = {
  male_to_female: {
    label: "Nam → Nữ",
    pitchSemitones: 5.5,
    formantShift: 26,
    warmthDb: -5,
    brightnessDb: 5,
    breathiness: 0.12,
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
    breathiness: 0.1,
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
    this.lowpass = null;
    this.worklet = null;
    this.chestEq = null;
    this.formant1 = null;
    this.formant2 = null;
    this.airEq = null;
    this.compressor = null;
    this.outputGain = null;
    this.analyser = null;
    this.recorderNode = null;
    this.recorderMute = null;
    this.isRunning = false;

    this.isRecording = false;
    this.recordedChunks = [];
    this.recordedSampleRate = 48000;

    this.params = {
      ...DIRECT_PRESETS.male_to_female,
      noiseGateDb: -44,
      volume: 0.9,
      highCutEnabled: true,
    };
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
    this.recordedSampleRate = this.ctx.sampleRate;

    await this.ctx.audioWorklet.addModule("/worklets/pitch-worklet.js");

    this.source = this.ctx.createMediaStreamSource(this.stream);

    // 1. 95Hz High-Pass removes fan/AC hum & desk rumble
    this.highpass = this.ctx.createBiquadFilter();
    this.highpass.type = "highpass";
    this.highpass.frequency.value = 95;
    this.highpass.Q.value = 0.707;

    // 2. 6600Hz Low-Pass Anti-Hiss prevents background static becoming shrill on pitch-up
    this.lowpass = this.ctx.createBiquadFilter();
    this.lowpass.type = "lowpass";
    this.lowpass.frequency.value = this.params.highCutEnabled ? 6600 : 18000;
    this.lowpass.Q.value = 0.707;

    // 3. Denoised Pitch Worklet
    this.worklet = new AudioWorkletNode(this.ctx, "pitch-worklet", {
      numberOfInputs: 1,
      numberOfOutputs: 1,
      outputChannelCount: [1],
    });

    // 4. Formant EQ Bank
    this.chestEq = this.ctx.createBiquadFilter();
    this.chestEq.type = "peaking";
    this.chestEq.frequency.value = 175;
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

    // Tap node for lossless PCM WAV recording
    this.recorderNode = this.ctx.createScriptProcessor(2048, 1, 1);
    this.recorderMute = this.ctx.createGain();
    this.recorderMute.gain.value = 0;
    this.recorderNode.onaudioprocess = (ev) => {
      if (!this.isRecording) return;
      const input = ev.inputBuffer.getChannelData(0);
      this.recordedChunks.push(new Float32Array(input));
    };

    this.source
      .connect(this.highpass)
      .connect(this.lowpass)
      .connect(this.worklet)
      .connect(this.chestEq)
      .connect(this.formant1)
      .connect(this.formant2)
      .connect(this.airEq)
      .connect(this.compressor)
      .connect(this.outputGain)
      .connect(this.analyser);

    this.analyser.connect(this.ctx.destination);
    this.analyser.connect(this.recorderNode);
    this.recorderNode.connect(this.recorderMute);
    this.recorderMute.connect(this.ctx.destination);

    this.isRunning = true;
    this.applyParams(this.params);
  }

  async stop() {
    this.isRecording = false;
    if (!this.isRunning) return;
    if (this.recorderNode) {
      this.recorderNode.onaudioprocess = null;
      this.recorderNode.disconnect();
      this.recorderNode = null;
    }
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

    this.lowpass.frequency.setTargetAtTime(this.params.highCutEnabled ? 6600 : 18000, now, 0.03);

    const fShift = this.params.formantShift / 100;
    this.chestEq.gain.setTargetAtTime(this.params.warmthDb, now, 0.03);
    this.formant1.frequency.setTargetAtTime(650 * (1 + fShift * 0.45), now, 0.03);
    this.formant1.gain.setTargetAtTime(fShift * -6, now, 0.03);
    this.formant2.frequency.setTargetAtTime(2300 * (1 + fShift * 0.35), now, 0.03);
    this.formant2.gain.setTargetAtTime(fShift * 10, now, 0.03);
    this.airEq.gain.setTargetAtTime(this.params.brightnessDb, now, 0.03);
    this.outputGain.gain.setTargetAtTime(this.params.volume, now, 0.02);
  }

  async setOutputSink(deviceId) {
    if (this.ctx && typeof this.ctx.setSinkId === "function") {
      await this.ctx.setSinkId(deviceId);
    }
  }

  startRecording() {
    if (!this.isRunning) return false;
    this.recordedChunks = [];
    this.isRecording = true;
    return true;
  }

  stopRecording() {
    if (!this.isRecording) return null;
    this.isRecording = false;
    if (!this.recordedChunks.length) return null;

    let totalLen = 0;
    for (const c of this.recordedChunks) totalLen += c.length;
    const merged = new Float32Array(totalLen);
    let offset = 0;
    for (const c of this.recordedChunks) {
      merged.set(c, offset);
      offset += c.length;
    }
    this.recordedChunks = [];
    return encodeWavPCM16(merged, this.recordedSampleRate);
  }

  async calibrateNoiseFloor(durationMs = 2000) {
    const stream = await navigator.mediaDevices.getUserMedia({
      audio: { echoCancellation: true, noiseSuppression: true, autoGainControl: false, channelCount: 1 },
      video: false,
    });
    const AudioCtx = window.AudioContext || window.webkitAudioContext;
    const tempCtx = new AudioCtx();
    const src = tempCtx.createMediaStreamSource(stream);
    const hp = tempCtx.createBiquadFilter();
    hp.type = "highpass";
    hp.frequency.value = 95;
    const proc = tempCtx.createScriptProcessor(2048, 1, 1);
    const mute = tempCtx.createGain();
    mute.gain.value = 0;

    let sumSq = 0;
    let count = 0;
    proc.onaudioprocess = (ev) => {
      const data = ev.inputBuffer.getChannelData(0);
      for (let i = 0; i < data.length; i++) {
        sumSq += data[i] * data[i];
      }
      count += data.length;
    };

    src.connect(hp).connect(proc).connect(mute).connect(tempCtx.destination);
    await new Promise((r) => setTimeout(r, durationMs));

    proc.onaudioprocess = null;
    stream.getTracks().forEach((t) => t.stop());
    await tempCtx.close().catch(() => {});

    const rms = count > 0 ? Math.sqrt(sumSq / count) : 0.002;
    const ambientDb = 20 * Math.log10(Math.max(rms, 1e-5));
    const suggested = Math.max(-65, Math.min(-24, Math.round(ambientDb + 7)));
    this.applyParams({ noiseGateDb: suggested });
    return suggested;
  }

  getWaveformData(arr) {
    if (!this.analyser || !this.isRunning) return false;
    this.analyser.getByteTimeDomainData(arr);
    return true;
  }
}

export function encodeWavPCM16(samples, sampleRate) {
  const numChannels = 1;
  const bytesPerSample = 2;
  const dataLength = samples.length * bytesPerSample;
  const buffer = new ArrayBuffer(44 + dataLength);
  const view = new DataView(buffer);

  const writeStr = (off, s) => {
    for (let i = 0; i < s.length; i++) view.setUint8(off + i, s.charCodeAt(i));
  };

  writeStr(0, "RIFF");
  view.setUint32(4, 36 + dataLength, true);
  writeStr(8, "WAVE");
  writeStr(12, "fmt ");
  view.setUint32(16, 16, true);
  view.setUint16(20, 1, true);
  view.setUint16(22, numChannels, true);
  view.setUint32(24, sampleRate, true);
  view.setUint32(28, sampleRate * numChannels * bytesPerSample, true);
  view.setUint16(32, numChannels * bytesPerSample, true);
  view.setUint16(34, 16, true);
  writeStr(36, "data");
  view.setUint32(40, dataLength, true);

  let offset = 44;
  for (let i = 0; i < samples.length; i++, offset += 2) {
    const s = Math.max(-1, Math.min(1, samples[i]));
    view.setInt16(offset, s < 0 ? s * 0x8000 : s * 0x7fff, true);
  }
  return new Blob([view], { type: "audio/wav" });
}
