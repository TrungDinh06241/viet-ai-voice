import { WavVadEngine } from "/js/wav-vad.js";
import { DirectDspEngine, DIRECT_PRESETS } from "/js/direct-dsp.js";
import { VoiceProfiler } from "/js/voice-profiler.js";

const DEFAULT_PROFILES = [
  { id: "female_natural", gender: "female", name: "Nữ Tự Nhiên (Hoài Mỹ)", short_name: "Tự Nhiên", description: "Giọng nữ chuẩn, tự nhiên" },
  { id: "female_young", gender: "female", name: "Nữ Trẻ Ngọt Ngào", short_name: "Trẻ Ngọt Ngào", description: "Tươi trẻ, sáng giọng" },
  { id: "female_gentle", gender: "female", name: "Nữ Dịu Dàng Trầm Ấm", short_name: "Dịu Dàng", description: "Nhẹ nhàng, ấm áp" },
  { id: "female_energetic", gender: "female", name: "Nữ Năng Động / Livestream", short_name: "Năng Động", description: "Nhịp nói nhanh, cuốn hút" },
  { id: "male_natural", gender: "male", name: "Nam Tự Nhiên (Nam Minh)", short_name: "Tự Nhiên", description: "Giọng nam chuẩn, chân thực" },
  { id: "male_deep", gender: "male", name: "Nam Trầm Lịch Lãm", short_name: "Trầm Lịch Lãm", description: "Trầm ấm, điềm tĩnh" },
  { id: "male_young", gender: "male", name: "Nam Trẻ Trung", short_name: "Trẻ Trung", description: "Sáng rõ, năng lượng" },
  { id: "male_mc", gender: "male", name: "Nam Phát Thanh Viên (MC)", short_name: "MC / Tin Tức", description: "Dứt khoát, rành mạch" },
];

// DOM refs
const statusBadge = document.getElementById("statusBadge");
const statusText = document.getElementById("statusText");

const genderFemaleBtn = document.getElementById("genderFemaleBtn");
const genderMaleBtn = document.getElementById("genderMaleBtn");
const profileGrid = document.getElementById("profileGrid");
const previewVoiceBtn = document.getElementById("previewVoiceBtn");

const aiMicBtn = document.getElementById("aiMicBtn");
const micRingWrap = document.getElementById("micRingWrap");
const aiMicLabel = document.getElementById("aiMicLabel");
const aiSubStatus = document.getElementById("aiSubStatus");
const transcriptText = document.getElementById("transcriptText");
const aiWaveCanvas = document.getElementById("aiWaveCanvas");
const aiWaveCtx = aiWaveCanvas.getContext("2d");

const outputModeGroup = document.getElementById("outputModeGroup");
const sttModeGroup = document.getElementById("sttModeGroup");

const rateSlider = document.getElementById("rateSlider");
const pitchSlider = document.getElementById("pitchSlider");
const pauseSlider = document.getElementById("pauseSlider");
const volSlider = document.getElementById("volSlider");
const rateVal = document.getElementById("rateVal");
const pitchVal = document.getElementById("pitchVal");
const pauseVal = document.getElementById("pauseVal");
const volVal = document.getElementById("volVal");
const resetAiSlidersBtn = document.getElementById("resetAiSlidersBtn");
const sinkSelectRow = document.getElementById("sinkSelectRow");
const sinkSelect = document.getElementById("sinkSelect");

const quickTextInput = document.getElementById("quickTextInput");
const quickSpeakBtn = document.getElementById("quickSpeakBtn");
const historyList = document.getElementById("historyList");
const clearHistoryBtn = document.getElementById("clearHistoryBtn");

// Tab 2 DOM
const directMicBtn = document.getElementById("directMicBtn");
const directRingWrap = document.getElementById("directRingWrap");
const directMicLabel = document.getElementById("directMicLabel");
const directWaveCanvas = document.getElementById("directWaveCanvas");
const directWaveCtx = directWaveCanvas.getContext("2d");
const directPresetGrid = document.getElementById("directPresetGrid");
const dPitchSlider = document.getElementById("dPitchSlider");
const dFormantSlider = document.getElementById("dFormantSlider");
const dGateSlider = document.getElementById("dGateSlider");
const dVolSlider = document.getElementById("dVolSlider");
const dPitchVal = document.getElementById("dPitchVal");
const dFormantVal = document.getElementById("dFormantVal");
const dGateVal = document.getElementById("dGateVal");
const dVolVal = document.getElementById("dVolVal");
const calibrateNoiseBtn = document.getElementById("calibrateNoiseBtn");
const directRecordBtn = document.getElementById("directRecordBtn");
const directRecordingBox = document.getElementById("directRecordingBox");
const directRecordedAudio = document.getElementById("directRecordedAudio");
const directDownloadWav = document.getElementById("directDownloadWav");
const directShareWavBtn = document.getElementById("directShareWavBtn");
const directCustomProfilesBar = document.getElementById("directCustomProfilesBar");

// Tab Lab DOM
const baseVoiceBadge = document.getElementById("baseVoiceBadge");
const measureBaseVoiceBtn = document.getElementById("measureBaseVoiceBtn");
const customVoiceCount = document.getElementById("customVoiceCount");
const customVoiceNameInput = document.getElementById("customVoiceNameInput");
const recordVoiceDataBtn = document.getElementById("recordVoiceDataBtn");
const uploadVoiceSampleInput = document.getElementById("uploadVoiceSampleInput");
const voiceLabStatusBox = document.getElementById("voiceLabStatusBox");
const customVoiceList = document.getElementById("customVoiceList");

// Tab 3 DOM
const iphoneHttpsUrl = document.getElementById("iphoneHttpsUrl");
const iphoneHttpApiUrl = document.getElementById("iphoneHttpApiUrl");
const copyHttpsUrlBtn = document.getElementById("copyHttpsUrlBtn");
const copyHttpApiBtn = document.getElementById("copyHttpApiBtn");
const qrImage = document.getElementById("qrImage");
const ipaQrImage = document.getElementById("ipaQrImage");
const ipaStatusBadge = document.getElementById("ipaStatusBadge");
const directIpaUrlDisplay = document.getElementById("directIpaUrlDisplay");
const copyIpaUrlBtn = document.getElementById("copyIpaUrlBtn");
const downloadLocalIpaBtn = document.getElementById("downloadLocalIpaBtn");
const ipaRepoInput = document.getElementById("ipaRepoInput");
const syncIpaBtn = document.getElementById("syncIpaBtn");
const ipaSyncMsg = document.getElementById("ipaSyncMsg");

// State
let profiles = [...DEFAULT_PROFILES];
let selectedGender = "female";
let selectedProfileId = "female_natural";
let outputMode = "speaker"; // "speaker" | "headphone"
let sttMode = "browser"; // "browser" | "server"
let aiRunning = false;

let playbackCtx = null;
let playbackGain = null;
let playbackAnalyser = null;
let audioUnlocked = false;
let currentSource = null;
let isSpeakerPlaying = false;
let echoCooldownTimer = null;
let echoCooldownActive = false;

// Speech queue (FIFO)
const speechQueue = [];
let queueRunning = false;

// Browser SpeechRecognition state
const SpeechRecClass = window.SpeechRecognition || window.webkitSpeechRecognition;
let recognition = null;
let spokenLengths = new Map();
let interimFlushTimer = null;
let lastInterimInfo = null;
let micRestartTimer = null;
let micLevelRms = 0;

// Server WAV VAD fallback/mode
let wavVad = null;
let wavRequestsInFlight = 0;

// History
let historyItems = [];

// Direct DSP & Voice Lab state
const directEngine = new DirectDspEngine();
let directWaveAnim = null;
let aiWaveAnim = null;
let lastDirectWavBlob = null;
let lastDirectWavUrl = null;
const STORAGE_CUSTOM_KEY = "vietai_custom_voices_v1";
const STORAGE_BASE_F0_KEY = "vietai_user_base_f0_v1";
let userBaseF0 = Number(localStorage.getItem(STORAGE_BASE_F0_KEY)) || 135;
let customVoices = (() => {
  try {
    return JSON.parse(localStorage.getItem(STORAGE_CUSTOM_KEY) || "[]");
  } catch {
    return [];
  }
})();
let activeCustomVoiceId = null;

// --- Service Worker ---
if ("serviceWorker" in navigator) {
  window.addEventListener("load", () => {
    navigator.serviceWorker.register("/sw.js").catch(() => {});
  });
}

// --- Tabs ---
document.querySelectorAll(".tab-btn").forEach((btn) => {
  btn.addEventListener("click", () => {
    const target = btn.dataset.tab;
    document.querySelectorAll(".tab-btn").forEach((b) => b.classList.remove("active"));
    document.querySelectorAll(".tab-panel").forEach((p) => p.classList.remove("active"));
    btn.classList.add("active");
    document.getElementById(`tab-${target}`).classList.add("active");

    if (target !== "direct" && directEngine.isRunning) {
      stopDirectDsp();
    }
    if (target === "direct" && aiRunning) {
      stopAiMode();
    }
  });
});

// --- Status Helper ---
function setStatus(mode, text) {
  statusBadge.className = "status-badge";
  if (mode) statusBadge.classList.add(mode);
  statusText.textContent = text;
}

// --- Unlock iOS Safari AudioContext strictly inside user gesture ---
function unlockAudioPlayback() {
  if (!playbackCtx) {
    const AudioCtx = window.AudioContext || window.webkitAudioContext;
    playbackCtx = new AudioCtx();
    playbackGain = playbackCtx.createGain();
    playbackGain.gain.value = Number(volSlider.value) / 100;
    playbackAnalyser = playbackCtx.createAnalyser();
    playbackAnalyser.fftSize = 512;
    playbackGain.connect(playbackAnalyser);
    playbackAnalyser.connect(playbackCtx.destination);
  }

  if (playbackCtx.state === "suspended") {
    playbackCtx.resume().catch(() => {});
  }

  if (!audioUnlocked) {
    try {
      const silent = playbackCtx.createBuffer(1, 1, playbackCtx.sampleRate);
      const src = playbackCtx.createBufferSource();
      src.buffer = silent;
      src.connect(playbackCtx.destination);
      src.start(0);
      audioUnlocked = true;
    } catch {
      // Ignore unlock error
    }
  }
}

async function enumerateOutputDevices() {
  if (!navigator.mediaDevices?.enumerateDevices) return;
  const protoAudio = HTMLMediaElement.prototype;
  if (typeof protoAudio.setSinkId !== "function" && typeof AudioContext.prototype.setSinkId !== "function") {
    return;
  }
  try {
    const devices = await navigator.mediaDevices.enumerateDevices();
    const outputs = devices.filter((d) => d.kind === "audiooutput");
    if (outputs.length > 0 && typeof playbackCtx?.setSinkId === "function") {
      sinkSelect.innerHTML = "";
      for (const dev of outputs) {
        const opt = document.createElement("option");
        opt.value = dev.deviceId;
        opt.textContent = dev.label || `Thiết bị phát (${dev.deviceId.slice(0, 6)})`;
        sinkSelect.appendChild(opt);
      }
      sinkSelectRow.style.display = "flex";
    }
  } catch {
    // Ignore on Safari / iOS
  }
}

sinkSelect.addEventListener("change", async () => {
  if (playbackCtx && typeof playbackCtx.setSinkId === "function") {
    try {
      await playbackCtx.setSinkId(sinkSelect.value);
    } catch (err) {
      aiSubStatus.textContent = "Không đổi được thiết bị phát: " + err.message;
    }
  }
});

// --- Server Info & Profiles ---
async function loadServerInfo() {
  try {
    const res = await fetch("/api/info");
    if (!res.ok) throw new Error("API info error");
    const data = await res.json();
    if (Array.isArray(data.profiles) && data.profiles.length > 0) {
      profiles = data.profiles;
    }
    iphoneHttpsUrl.textContent = data.https_url;
    iphoneHttpApiUrl.textContent = data.http_url;
    qrImage.src = `/api/qr?url=${encodeURIComponent(data.https_url)}&t=${Date.now()}`;
  } catch {
    iphoneHttpsUrl.textContent = window.location.origin;
    iphoneHttpApiUrl.textContent = window.location.origin;
  }
  renderProfiles();
  loadIpaStatus();
}

function applyIpaStatusUI(data) {
  if (!data) return;
  if (data.repo_url && !ipaRepoInput.value) {
    ipaRepoInput.value = data.repo_url;
  }
  const preferredUrl = data.has_local_ipa
    ? data.lan_ipa_url
    : data.github_ipa_url || data.lan_ipa_url;

  directIpaUrlDisplay.textContent = preferredUrl || "Chưa có link .IPA";
  if (preferredUrl) {
    ipaQrImage.src = `/api/qr?url=${encodeURIComponent(preferredUrl)}&t=${Date.now()}`;
  }

  if (data.has_local_ipa) {
    ipaStatusBadge.style.color = "#34d399";
    ipaStatusBadge.textContent = `✅ Đã sẵn sàng VietAIVoice.ipa (${data.ipa_size_mb} MB) — Tải qua Wi-Fi!`;
    downloadLocalIpaBtn.style.display = "inline-flex";
  } else if (data.github_ipa_url) {
    ipaStatusBadge.style.color = "#93c5fd";
    ipaStatusBadge.textContent = "☁️ Đã cấu hình GitHub Release — Bấm kiểm tra để tải .IPA";
    downloadLocalIpaBtn.style.display = "none";
  } else {
    ipaStatusBadge.style.color = "#fde68a";
    ipaStatusBadge.textContent = "⏳ Chưa có file VietAIVoice.ipa trên máy";
    downloadLocalIpaBtn.style.display = "none";
  }
}

async function loadIpaStatus() {
  try {
    const res = await fetch("/api/ipa-status");
    if (!res.ok) return;
    const data = await res.json();
    applyIpaStatusUI(data);
  } catch {
    // Ignore
  }
}

syncIpaBtn?.addEventListener("click", async () => {
  syncIpaBtn.disabled = true;
  ipaSyncMsg.textContent = "Đang kiểm tra và tải VietAIVoice.ipa từ GitHub Releases...";
  try {
    const res = await fetch("/api/ipa-sync", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ repo_url: ipaRepoInput.value.trim() || null }),
    });
    const data = await res.json();
    if (!res.ok) {
      throw new Error(data.detail || "Không đồng bộ được.");
    }
    applyIpaStatusUI(data);
    ipaSyncMsg.textContent = data.message || "Đã kiểm tra xong.";
  } catch (err) {
    ipaSyncMsg.textContent = "Lỗi: " + (err.message || err);
  } finally {
    syncIpaBtn.disabled = false;
  }
});

copyIpaUrlBtn?.addEventListener("click", () =>
  copyTextWithFeedback(directIpaUrlDisplay.textContent, copyIpaUrlBtn)
);

function getSelectedProfile() {
  return profiles.find((p) => p.id === selectedProfileId) || profiles[0];
}

function renderProfiles() {
  genderFemaleBtn.classList.toggle("active", selectedGender === "female");
  genderMaleBtn.classList.toggle("active", selectedGender === "male");

  const filtered = profiles.filter((p) => p.gender === selectedGender);
  profileGrid.innerHTML = "";
  for (const p of filtered) {
    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = `profile-btn ${selectedGender === "female" ? "female-theme" : ""} ${
      p.id === selectedProfileId ? "active" : ""
    }`;
    btn.innerHTML = `<strong>${escapeHtml(p.short_name || p.name)}</strong><small>${escapeHtml(
      p.description || ""
    )}</small>`;
    btn.addEventListener("click", () => {
      selectedProfileId = p.id;
      renderProfiles();
    });
    profileGrid.appendChild(btn);
  }
}

genderFemaleBtn.addEventListener("click", () => {
  selectedGender = "female";
  const firstFemale = profiles.find((p) => p.gender === "female");
  if (firstFemale) selectedProfileId = firstFemale.id;
  renderProfiles();
});

genderMaleBtn.addEventListener("click", () => {
  selectedGender = "male";
  const firstMale = profiles.find((p) => p.gender === "male");
  if (firstMale) selectedProfileId = firstMale.id;
  renderProfiles();
});

// --- Sliders ---
function updateSliderLabels() {
  const r = Number(rateSlider.value);
  const p = Number(pitchSlider.value);
  const pause = Number(pauseSlider.value);
  const vol = Number(volSlider.value);

  rateVal.textContent = `${r >= 0 ? "+" : ""}${r}%`;
  pitchVal.textContent = `${p >= 0 ? "+" : ""}${p}Hz`;
  pauseVal.textContent = `${pause.toFixed(2)}s`;
  volVal.textContent = `${vol}%`;

  if (playbackGain && playbackCtx) {
    playbackGain.gain.setTargetAtTime(vol / 100, playbackCtx.currentTime, 0.02);
  }
  if (wavVad) {
    wavVad.setPauseMs(pause * 1000);
  }
}

[rateSlider, pitchSlider, pauseSlider, volSlider].forEach((el) =>
  el.addEventListener("input", updateSliderLabels)
);

resetAiSlidersBtn.addEventListener("click", () => {
  rateSlider.value = "0";
  pitchSlider.value = "0";
  pauseSlider.value = "0.65";
  volSlider.value = "100";
  updateSliderLabels();
});

// --- Mode Toggle Groups ---
outputModeGroup.addEventListener("click", (e) => {
  const btn = e.target.closest(".seg-btn");
  if (!btn) return;
  outputMode = btn.dataset.output;
  outputModeGroup.querySelectorAll(".seg-btn").forEach((b) => b.classList.toggle("active", b === btn));
  if (outputMode === "headphone") {
    echoCooldownActive = false;
    wavVad?.setMuted(false);
    aiSubStatus.textContent = "Chế độ Tai nghe: Nói liên tục, câu nối tiếp tự động";
  } else {
    aiSubStatus.textContent = "Chế độ Loa ngoài: Tự tạm khóa thu âm khi loa đang phát";
  }
});

sttModeGroup.addEventListener("click", async (e) => {
  const btn = e.target.closest(".seg-btn");
  if (!btn) return;
  const nextMode = btn.dataset.stt;
  if (nextMode === sttMode) return;

  sttMode = nextMode;
  sttModeGroup.querySelectorAll(".seg-btn").forEach((b) => b.classList.toggle("active", b === btn));

  if (aiRunning) {
    await stopAiMode();
    await startAiMode();
  }
});

// --- Transcript Helper ---
function showTranscript(text, isPlaceholder = false) {
  transcriptText.textContent = text;
  transcriptText.classList.toggle("placeholder", isPlaceholder);
}

// --- Queue & TTS Playback ---
function enqueueAISpeech(text, sourceLabel = "Trực tiếp") {
  const clean = (text || "").replace(/\s+/g, " ").trim();
  if (!clean || !/[0-9a-zA-ZÀ-ỹ]/.test(clean)) return;

  speechQueue.push({
    type: "tts",
    text: clean,
    profileId: selectedProfileId,
    rateOffset: Number(rateSlider.value),
    pitchOffset: Number(pitchSlider.value),
    sourceLabel,
  });
  processQueue();
}

function enqueuePreRenderedMp3(mp3Blob, transcript, voiceUsed, profileName) {
  speechQueue.push({
    type: "blob",
    blob: mp3Blob,
    transcript,
    voiceUsed,
    profileName,
  });
  processQueue();
}

async function processQueue() {
  if (queueRunning || speechQueue.length === 0) return;
  queueRunning = true;

  while (speechQueue.length > 0) {
    const job = speechQueue.shift();
    try {
      if (job.type === "tts") {
        setStatus("processing", "Đang tạo giọng AI...");
        aiSubStatus.textContent = `Đang chuyển đổi: "${job.text.slice(0, 40)}${job.text.length > 40 ? "..." : ""}"`;

        const profile = profiles.find((p) => p.id === job.profileId) || getSelectedProfile();
        const t0 = performance.now();
        const res = await fetch("/api/tts", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            text: job.text,
            profile_id: job.profileId,
            rate_offset: job.rateOffset,
            pitch_offset: job.pitchOffset,
          }),
        });

        if (!res.ok) {
          throw new Error(await res.text());
        }

        const mp3Blob = await res.blob();
        const ms = Math.round(performance.now() - t0);
        const cacheHit = res.headers.get("X-Cache") === "HIT";

        addHistoryItem(job.text, profile.name, mp3Blob, `${ms}ms${cacheHit ? " • Cache" : ""}`);
        await playMp3Blob(mp3Blob, profile.name);
      } else if (job.type === "blob") {
        addHistoryItem(job.transcript, job.profileName, job.blob, "WAV Server");
        await playMp3Blob(job.blob, job.profileName);
      }
    } catch (err) {
      aiSubStatus.textContent = "Lỗi tạo/phát giọng AI: " + (err.message || err);
    }
  }

  queueRunning = false;
  if (aiRunning) {
    setStatus("listening", "Đang nghe...");
    aiSubStatus.textContent =
      outputMode === "speaker" ? "Sẵn sàng nghe câu tiếp theo..." : "Đang nghe song song (Tai nghe)...";
  } else {
    setStatus("", "Sẵn sàng");
  }
}

async function playMp3Blob(blob, label = "Giọng AI") {
  unlockAudioPlayback();
  const arrayBuf = await blob.arrayBuffer();
  const audioBuffer = await playbackCtx.decodeAudioData(arrayBuf.slice(0));

  if (outputMode === "speaker") {
    isSpeakerPlaying = true;
    echoCooldownActive = true;
    if (echoCooldownTimer) clearTimeout(echoCooldownTimer);
    wavVad?.setMuted(true);
  }

  setStatus("speaking", `Đang phát: ${label}`);

  await new Promise((resolve) => {
    const src = playbackCtx.createBufferSource();
    src.buffer = audioBuffer;
    src.connect(playbackGain);
    currentSource = src;

    src.onended = () => {
      if (currentSource === src) currentSource = null;
      resolve();
    };
    src.start(0);
  });

  if (outputMode === "speaker") {
    isSpeakerPlaying = false;
    // 320ms room echo decay guard so speaker tail is never re-captured
    echoCooldownTimer = setTimeout(() => {
      echoCooldownActive = false;
      wavVad?.setMuted(false);
    }, 320);
  }
}

// --- History List ---
function addHistoryItem(text, profileName, blob, metaNote) {
  const url = URL.createObjectURL(blob);
  const timeStr = new Date().toLocaleTimeString("vi-VN", { hour12: false });
  historyItems.unshift({ id: Date.now() + Math.random(), text, profileName, blob, url, timeStr, metaNote });
  if (historyItems.length > 25) {
    const removed = historyItems.pop();
    URL.revokeObjectURL(removed.url);
  }
  renderHistory();
}

function renderHistory() {
  if (historyItems.length === 0) {
    historyList.innerHTML =
      '<div class="history-empty">Các câu bạn nói sẽ hiện ở đây để nghe lại, tải MP3 hoặc chia sẻ sang Zalo/Messenger.</div>';
    return;
  }

  historyList.innerHTML = "";
  for (const item of historyItems) {
    const div = document.createElement("div");
    div.className = "history-item";
    div.innerHTML = `
      <div class="history-meta">
        <span>${escapeHtml(item.profileName)}</span>
        <span>${item.timeStr} • ${escapeHtml(item.metaNote || "")}</span>
      </div>
      <div class="history-text">${escapeHtml(item.text)}</div>
    `;

    const actions = document.createElement("div");
    actions.className = "history-actions";

    const replayBtn = document.createElement("button");
    replayBtn.className = "chip-btn";
    replayBtn.type = "button";
    replayBtn.textContent = "▶️ Phát lại";
    replayBtn.addEventListener("click", () => {
      unlockAudioPlayback();
      playMp3Blob(item.blob, item.profileName).then(() => {
        setStatus(aiRunning ? "listening" : "", aiRunning ? "Đang nghe..." : "Sẵn sàng");
      });
    });

    const dlLink = document.createElement("a");
    dlLink.className = "chip-btn";
    dlLink.href = item.url;
    dlLink.download = `vietai-${item.id.toString().slice(-5)}.mp3`;
    dlLink.textContent = "⬇️ Tải MP3";

    actions.appendChild(replayBtn);
    actions.appendChild(dlLink);

    if (navigator.canShare) {
      const shareBtn = document.createElement("button");
      shareBtn.className = "chip-btn";
      shareBtn.type = "button";
      shareBtn.textContent = "📤 Chia sẻ";
      shareBtn.addEventListener("click", async () => {
        try {
          const file = new File([item.blob], `vietai-${Date.now()}.mp3`, { type: "audio/mpeg" });
          if (navigator.canShare({ files: [file] })) {
            await navigator.share({ files: [file], title: "Giọng AI Tiếng Việt" });
          } else {
            await navigator.share({ text: item.text });
          }
        } catch {
          // User canceled share
        }
      });
      actions.appendChild(shareBtn);
    }

    div.appendChild(actions);
    historyList.appendChild(div);
  }
}

clearHistoryBtn.addEventListener("click", () => {
  for (const item of historyItems) URL.revokeObjectURL(item.url);
  historyItems = [];
  renderHistory();
});

// --- Preview & Quick Text ---
previewVoiceBtn.addEventListener("click", () => {
  unlockAudioPlayback();
  const profile = getSelectedProfile();
  const sample =
    profile.gender === "female"
      ? "Xin chào bạn, đây là giọng nữ AI tiếng Việt tự nhiên."
      : "Xin chào bạn, đây là giọng nam AI tiếng Việt trầm ấm.";
  showTranscript(sample, false);
  enqueueAISpeech(sample, "Nghe thử");
});

function handleQuickSpeak() {
  const txt = quickTextInput.value.trim();
  if (!txt) return;
  unlockAudioPlayback();
  showTranscript(txt, false);
  enqueueAISpeech(txt, "Gõ chữ");
  quickTextInput.value = "";
}

quickSpeakBtn.addEventListener("click", handleQuickSpeak);
quickTextInput.addEventListener("keydown", (e) => {
  if (e.key === "Enter") handleQuickSpeak();
});

// --- AI Mic Control ---
aiMicBtn.addEventListener("click", async () => {
  unlockAudioPlayback();
  if (aiRunning) {
    await stopAiMode();
  } else {
    await startAiMode();
  }
});

async function startAiMode() {
  aiRunning = true;
  aiMicBtn.classList.add("active");
  micRingWrap.classList.add("active");
  aiMicBtn.textContent = "⏹️";
  aiMicLabel.textContent = "Micro ĐANG BẬT — Hãy nói tiếng Việt";
  setStatus("listening", "Đang nghe...");
  startAiWaveLoop();

  // Enumerate outputs lazily after gesture
  enumerateOutputDevices();

  if (sttMode === "browser" && SpeechRecClass) {
    startBrowserRecognition();
  } else {
    if (sttMode === "browser" && !SpeechRecClass) {
      sttMode = "server";
      sttModeGroup.querySelectorAll(".seg-btn").forEach((b) => {
        b.classList.toggle("active", b.dataset.stt === "server");
      });
      aiSubStatus.textContent = "Trình duyệt này dùng chế độ Chuẩn Server (WAV 16kHz)";
    }
    try {
      await startServerWavMode();
    } catch (err) {
      aiSubStatus.textContent = "Không bật được Micro: " + (err.message || err);
      await stopAiMode();
    }
  }
}

async function stopAiMode() {
  aiRunning = false;
  if (interimFlushTimer) {
    clearTimeout(interimFlushTimer);
    interimFlushTimer = null;
  }
  if (micRestartTimer) {
    clearTimeout(micRestartTimer);
    micRestartTimer = null;
  }
  if (recognition) {
    const r = recognition;
    recognition = null;
    r.onend = null;
    r.onerror = null;
    r.onresult = null;
    try {
      r.stop();
    } catch {
      // Ignore
    }
  }
  if (wavVad) {
    await wavVad.stop();
    wavVad = null;
  }

  spokenLengths.clear();
  aiMicBtn.classList.remove("active");
  micRingWrap.classList.remove("active");
  aiMicBtn.textContent = "🎙️";
  aiMicLabel.textContent = "Chạm để BẬT Micro đổi giọng AI";
  aiSubStatus.textContent = "Nói tiếng Việt bình thường → tự phát giọng AI ra loa/tai nghe";
  setStatus("", "Sẵn sàng");
  stopAiWaveLoop();
}

// --- Browser SpeechRecognition (Streaming, Anti-Duplicate, Anti-Feedback) ---
function startBrowserRecognition() {
  if (!aiRunning || !SpeechRecClass) return;

  const rec = new SpeechRecClass();
  rec.lang = "vi-VN";
  rec.continuous = true;
  rec.interimResults = true;
  rec.maxAlternatives = 1;
  spokenLengths.clear();

  rec.onresult = (event) => {
    const guardEcho = outputMode === "speaker" && (isSpeakerPlaying || echoCooldownActive);

    for (let i = event.resultIndex; i < event.results.length; i++) {
      const result = event.results[i];
      const fullText = (result[0]?.transcript || "").trim();
      if (!fullText) continue;

      if (guardEcho) {
        // Consume and ignore speaker echo strictly
        spokenLengths.set(i, fullText.length);
        continue;
      }

      const alreadyLen = spokenLengths.get(i) || 0;
      const delta = fullText.slice(alreadyLen).trim();

      if (delta) {
        showTranscript(delta, false);
        micLevelRms = 0.25;
      }

      if (result.isFinal) {
        if (interimFlushTimer) {
          clearTimeout(interimFlushTimer);
          interimFlushTimer = null;
        }
        spokenLengths.set(i, fullText.length);
        if (delta) {
          enqueueAISpeech(delta, "Browser STT");
        }
      } else {
        // Early phrase commit when user pauses briefly
        lastInterimInfo = { index: i, fullText };
        if (interimFlushTimer) clearTimeout(interimFlushTimer);
        const pauseMs = Math.round(Number(pauseSlider.value) * 1000);
        interimFlushTimer = setTimeout(() => {
          if (!lastInterimInfo) return;
          if (outputMode === "speaker" && (isSpeakerPlaying || echoCooldownActive)) return;
          const prevLen = spokenLengths.get(lastInterimInfo.index) || 0;
          const phrase = lastInterimInfo.fullText.slice(prevLen).trim();
          if (phrase.length >= 2) {
            spokenLengths.set(lastInterimInfo.index, lastInterimInfo.fullText.length);
            enqueueAISpeech(phrase, "Browser STT");
          }
        }, pauseMs);
      }
    }
  };

  rec.onerror = async (event) => {
    const code = event.error;
    if (code === "not-allowed" || code === "service-not-allowed") {
      aiSubStatus.textContent = "Đang tự chuyển sang chế độ Chuẩn Server (WAV 16kHz)...";
      sttMode = "server";
      sttModeGroup.querySelectorAll(".seg-btn").forEach((b) => {
        b.classList.toggle("active", b.dataset.stt === "server");
      });
      if (recognition) {
        recognition.onend = null;
        try {
          recognition.stop();
        } catch {}
        recognition = null;
      }
      try {
        await startServerWavMode();
      } catch (err) {
        aiSubStatus.textContent = "Không truy cập được Micro: " + err.message;
        await stopAiMode();
      }
    }
  };

  rec.onend = () => {
    if (!aiRunning || sttMode !== "browser") return;
    // Slight backoff prevents rapid start/stop ding loops on iOS
    micRestartTimer = setTimeout(() => {
      if (aiRunning && sttMode === "browser") {
        startBrowserRecognition();
      }
    }, 260);
  };

  recognition = rec;
  try {
    rec.start();
    aiSubStatus.textContent = "Chế độ Siêu tốc đang lắng nghe tiếng Việt...";
  } catch {
    // Ignore double-start race
  }
}

// --- Server WAV VAD Mode ---
async function startServerWavMode() {
  wavVad = new WavVadEngine({
    targetSampleRate: 16000,
    rmsThreshold: 0.017,
    pauseMs: Math.round(Number(pauseSlider.value) * 1000),
    onLevel: (rms) => {
      micLevelRms = rms;
    },
    onSpeakingState: (speaking) => {
      if (!aiRunning) return;
      if (speaking) {
        aiSubStatus.textContent = "Đang thu câu nói của bạn...";
      } else if (wavRequestsInFlight === 0 && !isSpeakerPlaying) {
        aiSubStatus.textContent = "Đang chờ bạn nói...";
      }
    },
    onSpeechSegment: async (wavBlob) => {
      if (!aiRunning) return;
      await sendWavSegmentToServer(wavBlob);
    },
  });

  await wavVad.start();
  wavVad.setMuted(outputMode === "speaker" && (isSpeakerPlaying || echoCooldownActive));
  aiSubStatus.textContent = "Chế độ Chuẩn Server (WAV 16kHz) đang lắng nghe...";
}

async function sendWavSegmentToServer(wavBlob) {
  wavRequestsInFlight++;
  setStatus("processing", "Đang nhận diện & đổi giọng...");
  const profile = getSelectedProfile();

  const formData = new FormData();
  formData.append("audio", wavBlob, "speech.wav");
  formData.append("profile_id", profile.id);
  formData.append("rate_offset", String(rateSlider.value));
  formData.append("pitch_offset", String(pitchSlider.value));

  try {
    const res = await fetch("/api/stt-tts", { method: "POST", body: formData });
    if (res.status === 204) {
      if (!queueRunning && aiRunning) setStatus("listening", "Đang nghe...");
      return;
    }
    if (!res.ok) {
      throw new Error(await res.text());
    }

    const rawHeader = res.headers.get("X-Transcript") || "";
    const transcript = decodeURIComponent(rawHeader);
    const voiceUsed = res.headers.get("X-Voice-Used") || profile.voice;
    const mp3Blob = await res.blob();

    if (transcript) {
      showTranscript(transcript, false);
      enqueuePreRenderedMp3(mp3Blob, transcript, voiceUsed, profile.name);
    }
  } catch (err) {
    aiSubStatus.textContent = "Lỗi nhận diện WAV: " + (err.message || err);
    if (!queueRunning && aiRunning) setStatus("listening", "Đang nghe...");
  } finally {
    wavRequestsInFlight = Math.max(0, wavRequestsInFlight - 1);
  }
}

// --- Waveform Drawing ---
function startAiWaveLoop() {
  const data = new Uint8Array(256);
  const draw = () => {
    if (!aiRunning) return;
    const w = aiWaveCanvas.width;
    const h = aiWaveCanvas.height;
    aiWaveCtx.clearRect(0, 0, w, h);

    if (playbackAnalyser && isSpeakerPlaying) {
      playbackAnalyser.getByteTimeDomainData(data);
      const grad = aiWaveCtx.createLinearGradient(0, 0, w, 0);
      grad.addColorStop(0, "#ec4899");
      grad.addColorStop(0.5, "#6366f1");
      grad.addColorStop(1, "#06b6d4");
      aiWaveCtx.strokeStyle = grad;
      aiWaveCtx.lineWidth = 2.6;
      aiWaveCtx.beginPath();
      const slice = w / data.length;
      for (let i = 0; i < data.length; i++) {
        const y = (data[i] / 128) * (h / 2);
        if (i === 0) aiWaveCtx.moveTo(0, y);
        else aiWaveCtx.lineTo(i * slice, y);
      }
      aiWaveCtx.stroke();
    } else {
      // Smooth mic-level bars
      micLevelRms *= 0.92;
      const bars = 36;
      const barW = w / bars;
      const time = performance.now() / 180;
      for (let i = 0; i < bars; i++) {
        const wave = Math.abs(Math.sin(time + i * 0.35));
        const amp = Math.max(0.08, Math.min(1, micLevelRms * 7.5 * (0.4 + 0.6 * wave)));
        const barH = amp * (h * 0.78);
        aiWaveCtx.fillStyle = `rgba(99, 102, 241, ${0.35 + amp * 0.6})`;
        aiWaveCtx.fillRect(i * barW + 3, (h - barH) / 2, barW - 6, barH);
      }
    }

    aiWaveAnim = requestAnimationFrame(draw);
  };
  draw();
}

function stopAiWaveLoop() {
  if (aiWaveAnim) cancelAnimationFrame(aiWaveAnim);
  drawIdleCanvas(aiWaveCtx, aiWaveCanvas);
}

function drawIdleCanvas(ctx, canvas) {
  ctx.clearRect(0, 0, canvas.width, canvas.height);
  ctx.strokeStyle = "rgba(148, 163, 184, 0.25)";
  ctx.lineWidth = 2;
  ctx.beginPath();
  ctx.moveTo(0, canvas.height / 2);
  ctx.lineTo(canvas.width, canvas.height / 2);
  ctx.stroke();
}

// --- Tab 2: Direct 0ms DSP ---
directMicBtn.addEventListener("click", async () => {
  if (directEngine.isRunning) {
    await stopDirectDsp();
  } else {
    try {
      await directEngine.start();
      directMicBtn.classList.add("active");
      directRingWrap.classList.add("active");
      directMicBtn.textContent = "⏹️";
      directMicLabel.textContent = "Live Mic 0ms ĐANG BẬT (Nên đeo tai nghe)";
      directRecordBtn.disabled = false;
      setStatus("listening", "Live Mic 0ms");
      startDirectWaveLoop();
    } catch (err) {
      alert("Không thể bật Live Mic 0ms: " + (err.message || err));
    }
  }
});

async function stopDirectDsp() {
  if (directEngine.isRecording) {
    finalizeDirectRecording();
  }
  await directEngine.stop();
  directMicBtn.classList.remove("active");
  directRingWrap.classList.remove("active");
  directMicBtn.textContent = "⚡";
  directMicLabel.textContent = "Chạm để BẬT Live Mic 0ms (Đã nâng cấp lọc tạp âm)";
  directRecordBtn.disabled = true;
  directRecordBtn.textContent = "⏺️ Ghi âm Live Mic (.wav)";
  setStatus("", "Sẵn sàng");
  if (directWaveAnim) cancelAnimationFrame(directWaveAnim);
  drawIdleCanvas(directWaveCtx, directWaveCanvas);
}

function finalizeDirectRecording() {
  const blob = directEngine.stopRecording();
  directRecordBtn.textContent = "⏺️ Ghi âm Live Mic (.wav)";
  if (!blob) return;
  if (lastDirectWavUrl) URL.revokeObjectURL(lastDirectWavUrl);
  lastDirectWavBlob = blob;
  lastDirectWavUrl = URL.createObjectURL(blob);
  directRecordedAudio.src = lastDirectWavUrl;
  directDownloadWav.href = lastDirectWavUrl;
  directDownloadWav.download = `vietai-livemic-${Date.now()}.wav`;
  directRecordingBox.style.display = "block";
}

calibrateNoiseBtn?.addEventListener("click", async () => {
  calibrateNoiseBtn.disabled = true;
  const prevLabel = calibrateNoiseBtn.textContent;
  calibrateNoiseBtn.textContent = "⏳ Im lặng 2 giây...";
  try {
    const suggested = await directEngine.calibrateNoiseFloor(2000);
    dGateSlider.value = String(suggested);
    updateDirectSliders();
    directMicLabel.textContent = `Đã tự khử ồn phòng: ngưỡng ${suggested} dB`;
  } catch (err) {
    alert("Không đo được ồn phòng: " + (err.message || err));
  } finally {
    calibrateNoiseBtn.disabled = false;
    calibrateNoiseBtn.textContent = prevLabel;
  }
});

directRecordBtn?.addEventListener("click", () => {
  if (!directEngine.isRecording) {
    if (directEngine.startRecording()) {
      directRecordBtn.textContent = "⏹️ Dừng & Lưu .WAV";
    }
  } else {
    finalizeDirectRecording();
  }
});

directShareWavBtn?.addEventListener("click", async () => {
  if (!lastDirectWavBlob) return;
  try {
    const file = new File([lastDirectWavBlob], `vietai-livemic-${Date.now()}.wav`, { type: "audio/wav" });
    if (navigator.canShare?.({ files: [file] })) {
      await navigator.share({ files: [file], title: "Ghi âm Live Mic đổi giọng" });
    } else {
      alert("Trình duyệt này chưa hỗ trợ chia sẻ trực tiếp. Hãy bấm 'Tải file .WAV'.");
    }
  } catch {
    // Canceled
  }
});

// --- Tab Lab: Custom Voice Data Collector ---
function saveCustomVoices() {
  localStorage.setItem(STORAGE_CUSTOM_KEY, JSON.stringify(customVoices));
}

function updateBaseVoiceBadge() {
  if (!baseVoiceBadge) return;
  const label = userBaseF0 >= 165 ? "Nữ" : "Nam";
  baseVoiceBadge.textContent = `~${Math.round(userBaseF0)} Hz (${label})`;
}

function renderCustomVoices() {
  if (customVoiceCount) customVoiceCount.textContent = `${customVoices.length} giọng`;
  if (directCustomProfilesBar) {
    directCustomProfilesBar.innerHTML = "";
    for (const v of customVoices) {
      const btn = document.createElement("button");
      btn.type = "button";
      btn.className = `direct-preset-btn ${activeCustomVoiceId === v.id ? "active" : ""}`;
      btn.textContent = `🧬 ${v.name} (${v.pitchSemitones >= 0 ? "+" : ""}${v.pitchSemitones} st)`;
      btn.addEventListener("click", () => applyCustomVoice(v.id));
      directCustomProfilesBar.appendChild(btn);
    }
  }

  if (!customVoiceList) return;
  if (customVoices.length === 0) {
    customVoiceList.innerHTML =
      '<div class="history-empty">Chưa có mẫu giọng tùy chỉnh nào. Hãy thu mẫu giọng hoặc tải file âm thanh mẫu lên ở trên!</div>';
    return;
  }

  customVoiceList.innerHTML = "";
  for (const v of customVoices) {
    const item = document.createElement("div");
    item.className = "history-item";
    item.innerHTML = `
      <div class="history-meta">
        <strong>🧬 ${escapeHtml(v.name)}</strong>
        <span>~${v.f0} Hz • ${v.pitchSemitones >= 0 ? "+" : ""}${v.pitchSemitones} st • ${v.sampleCount} mẫu</span>
      </div>
    `;
    const actions = document.createElement("div");
    actions.className = "history-actions";

    const useBtn = document.createElement("button");
    useBtn.type = "button";
    useBtn.className = "chip-btn";
    useBtn.textContent = activeCustomVoiceId === v.id ? "✅ Đang dùng" : "Áp dụng cho Mic";
    useBtn.addEventListener("click", () => applyCustomVoice(v.id));

    const addMoreBtn = document.createElement("button");
    addMoreBtn.type = "button";
    addMoreBtn.className = "chip-btn";
    addMoreBtn.textContent = "+ Thu thêm data (5s)";
    addMoreBtn.addEventListener("click", () => collectSampleFromMic(v.name, v.id));

    const delBtn = document.createElement("button");
    delBtn.type = "button";
    delBtn.className = "chip-btn";
    delBtn.textContent = "Xóa";
    delBtn.addEventListener("click", () => {
      customVoices = customVoices.filter((x) => x.id !== v.id);
      if (activeCustomVoiceId === v.id) activeCustomVoiceId = null;
      saveCustomVoices();
      renderCustomVoices();
    });

    actions.append(useBtn, addMoreBtn, delBtn);
    item.appendChild(actions);
    customVoiceList.appendChild(item);
  }
}

function applyCustomVoice(id) {
  const v = customVoices.find((x) => x.id === id);
  if (!v) return;
  activeCustomVoiceId = id;
  dPitchSlider.value = String(v.pitchSemitones);
  dFormantSlider.value = String(v.formantShift);
  directEngine.applyParams({
    pitchSemitones: v.pitchSemitones,
    formantShift: v.formantShift,
    warmthDb: v.warmthDb,
    brightnessDb: v.brightnessDb,
  });
  updateDirectSliders();
  renderCustomVoices();
  voiceLabStatusBox.textContent = `Đã áp dụng giọng "${v.name}" cho Live Mic!`;
}

function upsertCustomVoiceSample(name, samples, sampleRate, appendId = null) {
  const f0 = VoiceProfiler.estimatePitchHz(samples, sampleRate);
  if (!f0) {
    voiceLabStatusBox.textContent = "Chưa nghe rõ giọng nói trong mẫu. Hãy nói/phát to và rõ hơn!";
    return;
  }
  const timbre = VoiceProfiler.analyzeTimbre(samples, sampleRate);

  if (appendId) {
    const idx = customVoices.findIndex((x) => x.id === appendId);
    if (idx !== -1) {
      const old = customVoices[idx];
      const n = old.sampleCount;
      const mergedF0 = Math.round((old.f0 * n + f0) / (n + 1));
      const updated = {
        ...old,
        f0: mergedF0,
        warmthDb: Math.round((old.warmthDb * n + timbre.warmthDb) / (n + 1)),
        brightnessDb: Math.round((old.brightnessDb * n + timbre.brightnessDb) / (n + 1)),
        formantShift: Math.round((old.formantShift * n + timbre.formantShift) / (n + 1)),
        sampleCount: n + 1,
        pitchSemitones: VoiceProfiler.computePitchSemitones(mergedF0, userBaseF0),
      };
      customVoices[idx] = updated;
      saveCustomVoices();
      applyCustomVoice(updated.id);
      voiceLabStatusBox.textContent = `Đã bổ sung thêm data cho "${updated.name}" (${updated.sampleCount} mẫu, ~${updated.f0} Hz)!`;
      return;
    }
  }

  const profile = {
    id: String(Date.now()),
    name: (name || "").trim() || `Giọng mẫu #${customVoices.length + 1}`,
    f0,
    warmthDb: timbre.warmthDb,
    brightnessDb: timbre.brightnessDb,
    formantShift: timbre.formantShift,
    sampleCount: 1,
    pitchSemitones: VoiceProfiler.computePitchSemitones(f0, userBaseF0),
  };
  customVoices.unshift(profile);
  saveCustomVoices();
  applyCustomVoice(profile.id);
  voiceLabStatusBox.textContent = `Đã tạo giọng "${profile.name}" (~${f0} Hz) và áp dụng cho Live Mic!`;
}

async function collectSampleFromMic(name, appendId = null) {
  recordVoiceDataBtn.disabled = true;
  voiceLabStatusBox.textContent = "Đang thu mẫu giọng (5 giây)... hãy nói hoặc phát mẫu giọng mục tiêu!";
  try {
    const { samples, sampleRate } = await VoiceProfiler.captureMicPCM(5000);
    upsertCustomVoiceSample(name, samples, sampleRate, appendId);
    if (!appendId && customVoiceNameInput) customVoiceNameInput.value = "";
  } catch (err) {
    voiceLabStatusBox.textContent = "Lỗi thu mẫu: " + (err.message || err);
  } finally {
    recordVoiceDataBtn.disabled = false;
  }
}

measureBaseVoiceBtn?.addEventListener("click", async () => {
  measureBaseVoiceBtn.disabled = true;
  voiceLabStatusBox.textContent = "Hãy nói bình thường trong 4 giây để đo giọng gốc...";
  try {
    const { samples, sampleRate } = await VoiceProfiler.captureMicPCM(4000);
    const f0 = VoiceProfiler.estimatePitchHz(samples, sampleRate);
    if (f0) {
      userBaseF0 = f0;
      localStorage.setItem(STORAGE_BASE_F0_KEY, String(f0));
      updateBaseVoiceBadge();
      voiceLabStatusBox.textContent = `Đã đo giọng gốc của bạn: ~${f0} Hz.`;
    } else {
      voiceLabStatusBox.textContent = "Chưa nghe rõ giọng nói. Hãy thử lại gần Micro hơn!";
    }
  } catch (err) {
    voiceLabStatusBox.textContent = "Lỗi đo giọng gốc: " + (err.message || err);
  } finally {
    measureBaseVoiceBtn.disabled = false;
  }
});

recordVoiceDataBtn?.addEventListener("click", () => {
  collectSampleFromMic(customVoiceNameInput?.value || "", null);
});

uploadVoiceSampleInput?.addEventListener("change", async (e) => {
  const file = e.target.files?.[0];
  if (!file) return;
  voiceLabStatusBox.textContent = `Đang phân tích file "${file.name}"...`;
  try {
    const { samples, sampleRate } = await VoiceProfiler.decodeFilePCM(file);
    const name = customVoiceNameInput?.value.trim() || file.name.replace(/\.[^.]+$/, "");
    upsertCustomVoiceSample(name, samples, sampleRate, null);
    if (customVoiceNameInput) customVoiceNameInput.value = "";
  } catch (err) {
    voiceLabStatusBox.textContent = "Lỗi đọc file âm thanh: " + (err.message || err);
  } finally {
    uploadVoiceSampleInput.value = "";
  }
});

function startDirectWaveLoop() {
  const data = new Uint8Array(256);
  const draw = () => {
    if (!directEngine.isRunning) return;
    directEngine.getWaveformData(data);
    const w = directWaveCanvas.width;
    const h = directWaveCanvas.height;
    directWaveCtx.clearRect(0, 0, w, h);
    directWaveCtx.strokeStyle = "#06b6d4";
    directWaveCtx.lineWidth = 2.4;
    directWaveCtx.beginPath();
    const slice = w / data.length;
    for (let i = 0; i < data.length; i++) {
      const y = (data[i] / 128) * (h / 2);
      if (i === 0) directWaveCtx.moveTo(0, y);
      else directWaveCtx.lineTo(i * slice, y);
    }
    directWaveCtx.stroke();
    directWaveAnim = requestAnimationFrame(draw);
  };
  draw();
}

directPresetGrid.addEventListener("click", (e) => {
  const btn = e.target.closest(".direct-preset-btn");
  if (!btn) return;
  const preset = DIRECT_PRESETS[btn.dataset.preset];
  if (!preset) return;
  directPresetGrid.querySelectorAll(".direct-preset-btn").forEach((b) => b.classList.toggle("active", b === btn));
  dPitchSlider.value = preset.pitchSemitones;
  dFormantSlider.value = preset.formantShift;
  updateDirectSliders();
  directEngine.applyParams(preset);
});

function updateDirectSliders() {
  const p = Number(dPitchSlider.value);
  const f = Number(dFormantSlider.value);
  const g = Number(dGateSlider.value);
  const v = Number(dVolSlider.value);

  dPitchVal.textContent = `${p > 0 ? "+" : ""}${p} st`;
  dFormantVal.textContent = `${f > 0 ? "+" : ""}${f}%`;
  dGateVal.textContent = `${g} dB`;
  dVolVal.textContent = `${v}%`;

  directEngine.applyParams({
    pitchSemitones: p,
    formantShift: f,
    noiseGateDb: g,
    volume: v / 100,
  });
}

[dPitchSlider, dFormantSlider, dGateSlider, dVolSlider].forEach((el) =>
  el.addEventListener("input", updateDirectSliders)
);

// --- Copy buttons ---
async function copyTextWithFeedback(text, btn) {
  try {
    await navigator.clipboard.writeText(text);
    const old = btn.textContent;
    btn.textContent = "✅ Đã chép!";
    setTimeout(() => (btn.textContent = old), 1500);
  } catch {
    alert(text);
  }
}

copyHttpsUrlBtn.addEventListener("click", () => copyTextWithFeedback(iphoneHttpsUrl.textContent, copyHttpsUrlBtn));
copyHttpApiBtn.addEventListener("click", () => copyTextWithFeedback(iphoneHttpApiUrl.textContent, copyHttpApiBtn));

function escapeHtml(str) {
  return String(str).replace(/[&<>"']/g, (c) => ({
    "&": "&amp;",
    "<": "&lt;",
    ">": "&gt;",
    '"': "&quot;",
    "'": "&#39;",
  }[c]));
}

// --- Init ---
updateSliderLabels();
updateDirectSliders();
updateBaseVoiceBadge();
renderCustomVoices();
drawIdleCanvas(aiWaveCtx, aiWaveCanvas);
drawIdleCanvas(directWaveCtx, directWaveCanvas);
loadServerInfo();
