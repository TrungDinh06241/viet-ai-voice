/**
 * VietAI Voice Changer - Browser Voice Data Collector & Profiler
 * Extracts median fundamental frequency (F0) and spectral timbre balance
 * from microphone captures or uploaded audio files (.wav, .mp3, .m4a).
 */

export const VoiceProfiler = {
  async captureMicPCM(durationMs = 4000) {
    if (!navigator.mediaDevices?.getUserMedia) {
      throw new Error("Trình duyệt không hỗ trợ thu âm Micro.");
    }
    const stream = await navigator.mediaDevices.getUserMedia({
      audio: { echoCancellation: true, noiseSuppression: true, autoGainControl: true, channelCount: 1 },
      video: false,
    });
    const AudioCtx = window.AudioContext || window.webkitAudioContext;
    const ctx = new AudioCtx();
    const src = ctx.createMediaStreamSource(stream);
    const proc = ctx.createScriptProcessor(2048, 1, 1);
    const mute = ctx.createGain();
    mute.gain.value = 0;

    const chunks = [];
    proc.onaudioprocess = (ev) => {
      chunks.push(new Float32Array(ev.inputBuffer.getChannelData(0)));
    };

    src.connect(proc).connect(mute).connect(ctx.destination);
    await new Promise((r) => setTimeout(r, durationMs));

    proc.onaudioprocess = null;
    stream.getTracks().forEach((t) => t.stop());
    const sampleRate = ctx.sampleRate;
    await ctx.close().catch(() => {});

    let totalLen = 0;
    for (const c of chunks) totalLen += c.length;
    const samples = new Float32Array(totalLen);
    let offset = 0;
    for (const c of chunks) {
      samples.set(c, offset);
      offset += c.length;
    }
    return { samples, sampleRate };
  },

  async decodeFilePCM(file) {
    const arrayBuf = await file.arrayBuffer();
    const AudioCtx = window.AudioContext || window.webkitAudioContext;
    const ctx = new AudioCtx();
    const audioBuf = await ctx.decodeAudioData(arrayBuf);
    const samples = new Float32Array(audioBuf.getChannelData(0));
    const sampleRate = audioBuf.sampleRate;
    await ctx.close().catch(() => {});
    return { samples, sampleRate };
  },

  estimatePitchHz(samples, sampleRate) {
    if (!samples || samples.length < sampleRate * 0.25) return null;
    const frameSize = Math.floor(sampleRate * 0.04);
    const hopSize = Math.floor(sampleRate * 0.02);
    const minLag = Math.max(2, Math.floor(sampleRate / 420));
    const maxLag = Math.min(frameSize - 2, Math.floor(sampleRate / 75));

    const pitches = [];
    for (let start = 0; start + frameSize <= samples.length; start += hopSize) {
      let energy = 0;
      for (let i = 0; i < frameSize; i++) {
        const v = samples[start + i];
        energy += v * v;
      }
      if (Math.sqrt(energy / frameSize) < 0.018) continue;

      let bestLag = 0;
      let bestCorr = 0;
      for (let lag = minLag; lag <= maxLag; lag++) {
        let num = 0;
        let denA = 0;
        let denB = 0;
        for (let k = 0; k < frameSize - lag; k += 2) {
          const a = samples[start + k];
          const b = samples[start + k + lag];
          num += a * b;
          denA += a * a;
          denB += b * b;
        }
        const denom = Math.sqrt(denA * denB);
        if (denom > 1e-8) {
          const corr = num / denom;
          if (corr > bestCorr) {
            bestCorr = corr;
            bestLag = lag;
          }
        }
      }
      if (bestLag > 0 && bestCorr > 0.44) {
        const f0 = sampleRate / bestLag;
        if (f0 >= 75 && f0 <= 420) pitches.push(f0);
      }
    }

    if (pitches.length === 0) return null;
    pitches.sort((a, b) => a - b);
    return Math.round(pitches[Math.floor(pitches.length / 2)]);
  },

  analyzeTimbre(samples, sampleRate) {
    // Simple 1-pole cascade approximation for low (<320Hz), mid (320-2800Hz), high (>2800Hz)
    const alphaLow = 1 - Math.exp((-2 * Math.PI * 320) / sampleRate);
    const alphaMid = 1 - Math.exp((-2 * Math.PI * 2800) / sampleRate);
    let lp1 = 0;
    let lp2 = 0;
    let lowE = 0;
    let midE = 0;
    let highE = 0;
    let totalE = 1e-9;

    for (let i = 0; i < samples.length; i++) {
      const x = samples[i];
      lp1 += alphaLow * (x - lp1);
      lp2 += alphaMid * (x - lp2);
      const m = lp2 - lp1;
      const h = x - lp2;
      lowE += lp1 * lp1;
      midE += m * m;
      highE += h * h;
      totalE += x * x;
    }

    const lowRatio = lowE / totalE;
    const highRatio = highE / totalE;
    const warmthDb = Math.max(-8, Math.min(8, Math.round((lowRatio - 0.30) * 24)));
    const brightnessDb = Math.max(-6, Math.min(7, Math.round((highRatio - 0.14) * 32)));
    const formantShift = Math.max(-40, Math.min(40, Math.round((highRatio - lowRatio * 0.5) * 90)));
    return { warmthDb, brightnessDb, formantShift };
  },

  computePitchSemitones(targetF0, userBaseF0) {
    const raw = 12 * Math.log2(Math.max(55, targetF0) / Math.max(55, userBaseF0));
    return Math.max(-12, Math.min(12, Math.round(raw * 2) / 2));
  },
};
