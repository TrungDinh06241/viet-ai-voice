/**
 * VietAI Voice Changer - Client-Side VAD & 16kHz Mono PCM WAV Encoder
 * Avoids any dependency on FFmpeg on the server and works cleanly on iOS Safari.
 */

export class WavVadEngine {
  constructor({
    targetSampleRate = 16000,
    rmsThreshold = 0.018,
    pauseMs = 650,
    maxSegmentMs = 8000,
    minSegmentMs = 320,
    preRollMs = 200,
    onSpeechSegment = null,
    onLevel = null,
    onSpeakingState = null,
  } = {}) {
    this.targetSampleRate = targetSampleRate;
    this.rmsThreshold = rmsThreshold;
    this.pauseMs = pauseMs;
    this.maxSegmentMs = maxSegmentMs;
    this.minSegmentMs = minSegmentMs;
    this.preRollMs = preRollMs;
    this.onSpeechSegment = onSpeechSegment;
    this.onLevel = onLevel;
    this.onSpeakingState = onSpeakingState;

    this.ctx = null;
    this.stream = null;
    this.source = null;
    this.processor = null;
    this.silentGain = null;

    this.running = false;
    this.muted = false;
    this.inputSampleRate = 48000;

    this.preRollChunks = [];
    this.preRollSamples = 0;
    this.speechChunks = [];
    this.speechSamples = 0;
    this.isSpeaking = false;
    this.silenceMs = 0;
    this.segmentMs = 0;
  }

  setPauseMs(ms) {
    this.pauseMs = Math.max(350, Math.min(2000, ms));
  }

  setMuted(muted) {
    this.muted = Boolean(muted);
    if (this.muted) {
      this._resetBuffers();
      if (this.isSpeaking) {
        this.isSpeaking = false;
        this.onSpeakingState?.(false);
      }
    }
  }

  async start() {
    if (this.running) return;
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
    this.ctx = new AudioCtx();
    if (this.ctx.state === "suspended") {
      await this.ctx.resume();
    }
    this.inputSampleRate = this.ctx.sampleRate;

    this.source = this.ctx.createMediaStreamSource(this.stream);
    const bufferSize = 2048;
    this.processor = this.ctx.createScriptProcessor(bufferSize, 1, 1);

    // Keep graph active without echoing raw mic audio to speakers
    this.silentGain = this.ctx.createGain();
    this.silentGain.gain.value = 0;

    this.processor.onaudioprocess = (event) => {
      if (!this.running) return;
      const inputData = event.inputBuffer.getChannelData(0);
      this._handleAudioFrame(inputData);
    };

    this.source.connect(this.processor);
    this.processor.connect(this.silentGain);
    this.silentGain.connect(this.ctx.destination);

    this.running = true;
  }

  async stop() {
    this.running = false;
    if (this.processor) {
      this.processor.onaudioprocess = null;
      this.processor.disconnect();
      this.processor = null;
    }
    if (this.source) {
      this.source.disconnect();
      this.source = null;
    }
    if (this.silentGain) {
      this.silentGain.disconnect();
      this.silentGain = null;
    }
    if (this.stream) {
      this.stream.getTracks().forEach((t) => t.stop());
      this.stream = null;
    }
    if (this.ctx) {
      await this.ctx.close().catch(() => {});
      this.ctx = null;
    }
    this._resetBuffers();
    this.isSpeaking = false;
  }

  _resetBuffers() {
    this.preRollChunks = [];
    this.preRollSamples = 0;
    this.speechChunks = [];
    this.speechSamples = 0;
    this.silenceMs = 0;
    this.segmentMs = 0;
  }

  _handleAudioFrame(frame) {
    const len = frame.length;
    let sumSq = 0;
    for (let i = 0; i < len; i++) {
      sumSq += frame[i] * frame[i];
    }
    const rms = Math.sqrt(sumSq / len);
    this.onLevel?.(this.muted ? 0 : rms);

    if (this.muted) {
      return;
    }

    const frameMs = (len / this.inputSampleRate) * 1000;
    const copy = new Float32Array(frame);

    if (!this.isSpeaking) {
      this.preRollChunks.push(copy);
      this.preRollSamples += len;
      const maxPreSamples = Math.floor((this.preRollMs / 1000) * this.inputSampleRate);
      while (this.preRollSamples > maxPreSamples && this.preRollChunks.length > 1) {
        const removed = this.preRollChunks.shift();
        this.preRollSamples -= removed.length;
      }

      if (rms >= this.rmsThreshold) {
        this.isSpeaking = true;
        this.silenceMs = 0;
        this.segmentMs = (this.preRollSamples / this.inputSampleRate) * 1000;
        this.speechChunks = [...this.preRollChunks, copy];
        this.speechSamples = this.preRollSamples + len;
        this.preRollChunks = [];
        this.preRollSamples = 0;
        this.onSpeakingState?.(true);
      }
      return;
    }

    this.speechChunks.push(copy);
    this.speechSamples += len;
    this.segmentMs += frameMs;

    if (rms >= this.rmsThreshold * 0.72) {
      this.silenceMs = 0;
    } else {
      this.silenceMs += frameMs;
    }

    if (this.silenceMs >= this.pauseMs || this.segmentMs >= this.maxSegmentMs) {
      this._flushSegment();
    }
  }

  _flushSegment() {
    const durationMs = (this.speechSamples / this.inputSampleRate) * 1000;
    const chunks = this.speechChunks;
    const totalSamples = this.speechSamples;

    this._resetBuffers();
    this.isSpeaking = false;
    this.onSpeakingState?.(false);

    if (durationMs < this.minSegmentMs || totalSamples === 0) {
      return;
    }

    const merged = new Float32Array(totalSamples);
    let offset = 0;
    for (const c of chunks) {
      merged.set(c, offset);
      offset += c.length;
    }

    const resampled = downsampleBuffer(merged, this.inputSampleRate, this.targetSampleRate);
    const wavBlob = encodeWavPCM16(resampled, this.targetSampleRate);
    this.onSpeechSegment?.(wavBlob);
  }
}

function downsampleBuffer(buffer, inputRate, outputRate) {
  if (outputRate >= inputRate) {
    return buffer;
  }
  const ratio = inputRate / outputRate;
  const newLength = Math.round(buffer.length / ratio);
  const result = new Float32Array(newLength);
  let offsetResult = 0;
  let offsetBuffer = 0;

  while (offsetResult < result.length) {
    const nextOffsetBuffer = Math.round((offsetResult + 1) * ratio);
    let accum = 0;
    let count = 0;
    for (let i = offsetBuffer; i < nextOffsetBuffer && i < buffer.length; i++) {
      accum += buffer[i];
      count++;
    }
    result[offsetResult] = count > 0 ? accum / count : 0;
    offsetResult++;
    offsetBuffer = nextOffsetBuffer;
  }
  return result;
}

function encodeWavPCM16(samples, sampleRate) {
  const numChannels = 1;
  const bytesPerSample = 2;
  const dataLength = samples.length * bytesPerSample;
  const buffer = new ArrayBuffer(44 + dataLength);
  const view = new DataView(buffer);

  writeString(view, 0, "RIFF");
  view.setUint32(4, 36 + dataLength, true);
  writeString(view, 8, "WAVE");
  writeString(view, 12, "fmt ");
  view.setUint32(16, 16, true); // PCM chunk size
  view.setUint16(20, 1, true); // PCM format
  view.setUint16(22, numChannels, true);
  view.setUint32(24, sampleRate, true);
  view.setUint32(28, sampleRate * numChannels * bytesPerSample, true);
  view.setUint16(32, numChannels * bytesPerSample, true);
  view.setUint16(34, 16, true); // bits per sample
  writeString(view, 36, "data");
  view.setUint32(40, dataLength, true);

  let offset = 44;
  for (let i = 0; i < samples.length; i++, offset += 2) {
    const s = Math.max(-1, Math.min(1, samples[i]));
    view.setInt16(offset, s < 0 ? s * 0x8000 : s * 0x7fff, true);
  }

  return new Blob([view], { type: "audio/wav" });
}

function writeString(view, offset, str) {
  for (let i = 0; i < str.length; i++) {
    view.setUint8(offset + i, str.charCodeAt(i));
  }
}
