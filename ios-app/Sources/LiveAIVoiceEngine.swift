import AVFoundation
import Combine
import Foundation
import Speech

final class LiveAIVoiceEngine: NSObject, ObservableObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate, URLSessionDelegate {
    @Published var isRunning: Bool = false
    @Published var isSpeakingAI: Bool = false
    @Published var statusMessage: String = "Sẵn sàng"
    @Published var liveTranscript: String = ""
    @Published var audioLevel: Float = 0.0
    @Published var selectedMode: ChangerMode = .aiRealistic
    @Published var selectedGender: VoiceGender = .female
    @Published var selectedPreset: AIVoicePreset = AIVoicePreset.all[0]
    @Published var rateOffsetPct: Double = 0
    @Published var pitchOffsetHz: Double = 0
    @Published var pauseSeconds: Double = 0.65
    @Published var serverURL: String {
        didSet {
            UserDefaults.standard.set(serverURL.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "vietai_server_url")
        }
    }
    @Published var forceHeadphoneMode: Bool = false
    @Published var isHeadphoneConnected: Bool = false
    @Published var lastEngineSource: String = "Độc lập trên iPhone"
    @Published var directPitchSemitones: Double = 5.5 {
        didSet { applyDirectDSPParams() }
    }

    // Denoiser controls
    @Published var noiseGateDb: Double = -42.0 {
        didSet { denoiser.thresholdDb = Float(noiseGateDb) }
    }
    @Published var highCutCleanMode: Bool = true {
        didSet { denoiser.highCutEnabled = highCutCleanMode }
    }
    @Published var isCalibratingNoise: Bool = false

    // Recording controls
    @Published var isRecordingClip: Bool = false
    @Published var recordedClips: [RecordedClip] = []
    @Published var playingClipId: String? = nil

    // Custom Voice Data Collector controls
    @Published var userBaseF0Hz: Double {
        didSet { UserDefaults.standard.set(userBaseF0Hz, forKey: "vietai_user_base_f0") }
    }
    @Published var customProfiles: [CustomVoiceProfile] = []
    @Published var activeCustomProfileId: String? = nil
    @Published var isCapturingVoiceData: Bool = false
    @Published var voiceLabStatus: String = ""

    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "vi-VN"))
    private let synthesizer = AVSpeechSynthesizer()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let recognitionLock = NSLock()

    // Created fresh after AVAudioSession activation to avoid stale hardware formats
    private var audioEngine: AVAudioEngine?
    private var audioPlayer: AVAudioPlayer?
    private var clipPlayer: AVAudioPlayer?
    private var urlSession: URLSession!

    // Direct 0ms DSP nodes (Tap -> Denoiser -> AVAudioPlayerNode -> TimePitch -> EQ -> mainMixerNode)
    private let denoiser = RealtimeDenoiser()
    private var livePlayerNode: AVAudioPlayerNode?
    private var timePitchNode: AVAudioUnitTimePitch?
    private var eqNode: AVAudioUnitEQ?
    private let bufferLock = NSLock()
    private var pendingLiveBuffers: Int = 0
    private var isDirectRunning: Bool = false

    // Active recording file
    private let recordLock = NSLock()
    private var activeRecordingFile: AVAudioFile?
    private var activeRecordingURL: URL?

    // One-shot capture (noise calibration / voice sample collection)
    private var captureEngine: AVAudioEngine?
    private var captureSamples: [Float] = []
    private var captureSampleRate: Double = 48000
    private let captureLock = NSLock()

    // Anti-duplicate & echo guard
    private var speechQueue: [String] = []
    private var isProcessingQueue = false
    private var spokenCharCount = 0
    private var pauseTimer: Timer?
    private var latestPartialText = ""
    private var echoGuardActive = false
    private var shouldRestartRecognition = false
    private var isRestartingForRoute = false

    private let customProfilesKey = "vietai_custom_profiles_v1"

    override init() {
        self.serverURL = UserDefaults.standard.string(forKey: "vietai_server_url") ?? ""
        let storedBase = UserDefaults.standard.double(forKey: "vietai_user_base_f0")
        self.userBaseF0Hz = storedBase >= 70 ? storedBase : 135.0
        super.init()
        self.denoiser.thresholdDb = Float(self.noiseGateDb)
        self.denoiser.highCutEnabled = self.highCutCleanMode
        self.synthesizer.delegate = self
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        self.urlSession = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        loadCustomProfiles()
        loadRecordedClips()
        refreshRouteStatus()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleRouteChange(_:)),
            name: AVAudioSession.routeChangeNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        stop()
        stopClipPlayback()
        stopCaptureEngine()
    }

    // Allow self-signed HTTPS certs when user connects to local PC server
    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }

    @objc private func handleRouteChange(_ notification: Notification) {
        refreshRouteStatus()
        guard let reasonRaw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw) else {
            return
        }
        guard reason == .oldDeviceUnavailable || reason == .newDeviceAvailable else {
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isRunning, !self.isRestartingForRoute else { return }
            self.isRestartingForRoute = true
            self.stop()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
                guard let self = self else { return }
                self.isRestartingForRoute = false
                if self.selectedMode != .voiceLab {
                    self.start()
                }
            }
        }
    }

    private func refreshRouteStatus() {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        let headphone = outputs.contains { port in
            switch port.portType {
            case .headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .usbAudio:
                return true
            default:
                return false
            }
        }
        DispatchQueue.main.async {
            self.isHeadphoneConnected = headphone
        }
    }

    private var shouldGuardEcho: Bool {
        return !forceHeadphoneMode && !isHeadphoneConnected
    }

    // MARK: - Selection & Mode Switching
    func selectGender(_ gender: VoiceGender) {
        DispatchQueue.main.async {
            self.activeCustomProfileId = nil
            self.selectedGender = gender
            if let first = AIVoicePreset.presets(for: gender).first {
                self.selectedPreset = first
                self.directPitchSemitones = Double(first.dspPitchCents / 100.0)
            }
        }
    }

    func selectPreset(_ preset: AIVoicePreset) {
        DispatchQueue.main.async {
            self.activeCustomProfileId = nil
            self.selectedPreset = preset
            self.selectedGender = preset.gender
            self.directPitchSemitones = Double(preset.dspPitchCents / 100.0)
        }
    }

    func applyCustomProfile(_ profile: CustomVoiceProfile) {
        DispatchQueue.main.async {
            self.activeCustomProfileId = profile.id
            self.selectedGender = profile.genderHint
            if let first = AIVoicePreset.presets(for: profile.genderHint).first {
                self.selectedPreset = first
            }
            self.directPitchSemitones = profile.pitchSemitones
            let targetOffsetHz = max(-15.0, min(15.0, profile.pitchSemitones * 1.8))
            self.pitchOffsetHz = targetOffsetHz
            self.applyDirectDSPParams()
            self.statusMessage = "Đang dùng giọng đã thu: \(profile.name)"
        }
    }

    func deleteCustomProfile(_ profile: CustomVoiceProfile) {
        DispatchQueue.main.async {
            self.customProfiles.removeAll { $0.id == profile.id }
            if self.activeCustomProfileId == profile.id {
                self.activeCustomProfileId = nil
            }
            self.saveCustomProfiles()
        }
    }

    func switchMode(_ mode: ChangerMode) {
        DispatchQueue.main.async {
            let wasRunning = self.isRunning
            if wasRunning {
                self.stop()
            }
            if mode == .voiceLab {
                self.stopCaptureEngine()
            }
            self.selectedMode = mode
            self.statusMessage = "Đã chọn: \(mode.title)"
            if wasRunning && mode != .voiceLab {
                self.start()
            }
        }
    }

    func toggle() {
        DispatchQueue.main.async {
            if self.selectedMode == .voiceLab { return }
            if self.isRunning {
                self.stop()
            } else {
                self.start()
            }
        }
    }

    func start() {
        guard selectedMode != .voiceLab else { return }
        stopCaptureEngine()
        stopClipPlayback()
        requestPermissions { [weak self] granted, message in
            guard let self = self else { return }
            if !granted {
                self.statusMessage = message
                return
            }
            self.configureAudioSession()
            if self.selectedMode == .aiRealistic {
                self.startAIMode()
            } else {
                self.startDirectDSPMode()
            }
        }
    }

    func stop() {
        shouldRestartRecognition = false
        pauseTimer?.invalidate()
        pauseTimer = nil
        speechQueue.removeAll()
        isProcessingQueue = false
        echoGuardActive = false

        finishLiveRecordingFileIfNeeded()
        setRecognitionRequest(nil)
        recognitionTask?.cancel()
        recognitionTask = nil

        teardownAudioEngine()

        audioPlayer?.stop()
        audioPlayer = nil
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }

        let updateUI = {
            self.isRunning = false
            self.isSpeakingAI = false
            self.isRecordingClip = false
            self.audioLevel = 0
            self.statusMessage = "Đã dừng"
        }
        if Thread.isMainThread {
            updateUI()
        } else {
            DispatchQueue.main.async(execute: updateUI)
        }
    }

    private func teardownAudioEngine() {
        bufferLock.lock()
        isDirectRunning = false
        pendingLiveBuffers = 0
        bufferLock.unlock()

        livePlayerNode?.stop()

        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.mainMixerNode.removeTap(onBus: 0)
            if engine.isRunning {
                engine.stop()
            }
            engine.reset()
        }

        livePlayerNode = nil
        timePitchNode = nil
        eqNode = nil
        audioEngine = nil
    }

    func previewVoice() {
        DispatchQueue.main.async {
            self.configureAudioSession()
            let sample = self.selectedGender == .female
                ? "Xin chào bạn, đây là giọng nữ AI tiếng Việt tự nhiên."
                : "Xin chào bạn, đây là giọng nam AI tiếng Việt trầm ấm."
            self.liveTranscript = sample
            self.enqueueSpeech(sample)
        }
    }

    private func requestPermissions(requireSpeech: Bool? = nil, completion: @escaping (Bool, String) -> Void) {
        let needSpeech = requireSpeech ?? (selectedMode == .aiRealistic)
        AVAudioSession.sharedInstance().requestRecordPermission { micGranted in
            guard micGranted else {
                DispatchQueue.main.async {
                    completion(false, "Chưa cấp quyền Micro trong Cài đặt iPhone.")
                }
                return
            }
            if !needSpeech {
                DispatchQueue.main.async {
                    completion(true, "OK")
                }
                return
            }
            SFSpeechRecognizer.requestAuthorization { authStatus in
                DispatchQueue.main.async {
                    switch authStatus {
                    case .authorized:
                        completion(true, "OK")
                    default:
                        completion(false, "Chưa cấp quyền Nhận diện giọng nói tiếng Việt.")
                    }
                }
            }
        }
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            let options: AVAudioSession.CategoryOptions = [
                .allowBluetooth,
                .allowBluetoothA2DP,
                .defaultToSpeaker
            ]
            try session.setCategory(.playAndRecord, mode: .default, options: options)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            refreshRouteStatus()
        } catch {
            DispatchQueue.main.async {
                self.statusMessage = "Lỗi AudioSession: \(error.localizedDescription)"
            }
        }
    }

    private func setRecognitionRequest(_ req: SFSpeechAudioBufferRecognitionRequest?) {
        recognitionLock.lock()
        let prev = recognitionRequest
        recognitionRequest = req
        recognitionLock.unlock()
        if prev !== req {
            prev?.endAudio()
        }
    }

    private func currentRecognitionRequest() -> SFSpeechAudioBufferRecognitionRequest? {
        recognitionLock.lock()
        let req = recognitionRequest
        recognitionLock.unlock()
        return req
    }

    // MARK: - Mode 1: AI Realistic Speech-to-Voice
    private func startAIMode() {
        teardownAudioEngine()
        denoiser.reset()

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let hwFormat = inputNode.outputFormat(forBus: 0)
        guard hwFormat.sampleRate > 0, hwFormat.channelCount > 0,
              let tapFormat = AVAudioFormat(standardFormatWithSampleRate: hwFormat.sampleRate, channels: hwFormat.channelCount) else {
            statusMessage = "Không tìm thấy luồng Micro hợp lệ (kiểm tra lại tai nghe/mic)."
            return
        }

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: tapFormat) { [weak self] buffer, _ in
            guard let self = self else { return }
            self.currentRecognitionRequest()?.append(buffer)
            self.updateMeter(from: buffer)
        }

        self.audioEngine = engine
        engine.prepare()
        do {
            try engine.start()
        } catch {
            teardownAudioEngine()
            statusMessage = "Không mở được Micro: \(error.localizedDescription)"
            return
        }

        shouldRestartRecognition = true
        isRunning = true
        statusMessage = "Đang nghe tiếng Việt..."
        beginRecognitionSession()
    }

    private func beginRecognitionSession() {
        guard shouldRestartRecognition else { return }

        recognitionTask?.cancel()
        recognitionTask = nil
        spokenCharCount = 0
        latestPartialText = ""

        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            DispatchQueue.main.async {
                self.statusMessage = "Bộ nhận diện tiếng Việt chưa sẵn sàng (cần mạng hoặc bật Dictation)."
            }
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        setRecognitionRequest(request)

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self = self else { return }

            if let result = result {
                let fullText = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                if self.shouldGuardEcho && self.echoGuardActive {
                    self.spokenCharCount = fullText.count
                } else {
                    let delta = self.extractNewText(from: fullText)
                    if !delta.isEmpty {
                        DispatchQueue.main.async {
                            self.liveTranscript = delta
                        }
                        self.latestPartialText = fullText
                        self.schedulePauseFlush(isFinal: result.isFinal)
                    }
                }

                if result.isFinal {
                    self.flushPendingPhrase(from: fullText)
                }
            }

            if error != nil || (result?.isFinal ?? false) {
                self.setRecognitionRequest(nil)
                if self.shouldRestartRecognition {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                        self?.beginRecognitionSession()
                    }
                }
            }
        }
    }

    private func extractNewText(from fullText: String) -> String {
        guard fullText.count > spokenCharCount else { return "" }
        let startIdx = fullText.index(fullText.startIndex, offsetBy: spokenCharCount)
        return String(fullText[startIdx...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func schedulePauseFlush(isFinal: Bool) {
        DispatchQueue.main.async {
            self.pauseTimer?.invalidate()
            if isFinal { return }
            self.pauseTimer = Timer.scheduledTimer(withTimeInterval: self.pauseSeconds, repeats: false) { [weak self] _ in
                guard let self = self else { return }
                self.flushPendingPhrase(from: self.latestPartialText)
            }
        }
    }

    private func flushPendingPhrase(from fullText: String) {
        guard !(shouldGuardEcho && echoGuardActive) else {
            spokenCharCount = fullText.count
            return
        }
        let phrase = extractNewText(from: fullText)
        guard phrase.count >= 2 else { return }
        spokenCharCount = fullText.count
        enqueueSpeech(phrase)
    }

    private func enqueueSpeech(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        speechQueue.append(clean)
        processNextSpeechItem()
    }

    private func processNextSpeechItem() {
        guard !isProcessingQueue, !speechQueue.isEmpty else { return }
        isProcessingQueue = true
        let text = speechQueue.removeFirst()

        if shouldGuardEcho {
            echoGuardActive = true
        }

        let trimmedURL = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedURL.isEmpty {
            requestServerTTS(baseURL: trimmedURL, text: text) { [weak self] success in
                if !success {
                    self?.speakWithNativeiOSVoice(text)
                }
            }
        } else {
            speakWithNativeiOSVoice(text)
        }
    }

    private func requestServerTTS(baseURL: String, text: String, completion: @escaping (Bool) -> Void) {
        let normalizedBase = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        guard let url = URL(string: "\(normalizedBase)/api/tts") else {
            completion(false)
            return
        }

        DispatchQueue.main.async {
            self.statusMessage = "Đang tạo giọng AI Neural..."
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "text": text,
            "profile_id": selectedPreset.id,
            "rate_offset": Int(rateOffsetPct.rounded()),
            "pitch_offset": Int(pitchOffsetHz.rounded())
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        urlSession.dataTask(with: req) { [weak self] data, response, error in
            guard let self = self,
                  error == nil,
                  let http = response as? HTTPURLResponse,
                  http.statusCode == 200,
                  let audioData = data,
                  !audioData.isEmpty else {
                completion(false)
                return
            }

            DispatchQueue.main.async {
                if self.isRecordingClip {
                    self.saveMP3Clip(audioData, label: "AI_\(self.selectedPreset.shortName)")
                }
                do {
                    self.audioPlayer = try AVAudioPlayer(data: audioData)
                    self.audioPlayer?.delegate = self
                    self.audioPlayer?.prepareToPlay()
                    self.isSpeakingAI = true
                    self.lastEngineSource = "AI Neural (Hoài Mỹ / Nam Minh)"
                    self.statusMessage = "Đang phát: \(self.selectedPreset.shortName)"
                    self.audioPlayer?.play()
                    completion(true)
                } catch {
                    completion(false)
                }
            }
        }.resume()
    }

    private func speakWithNativeiOSVoice(_ text: String) {
        DispatchQueue.main.async {
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = self.bestVietnameseVoice()
            let baseRate = AVSpeechUtteranceDefaultSpeechRate
            let sliderDelta = Float(self.rateOffsetPct / 100.0) * 0.2
            utterance.rate = max(0.32, min(0.68, baseRate + self.selectedPreset.iosRateOffset + sliderDelta))
            let pitchDelta = Float(self.pitchOffsetHz / 30.0) * 0.25
            utterance.pitchMultiplier = max(0.5, min(2.0, self.selectedPreset.iosPitchMultiplier + pitchDelta))
            utterance.volume = 1.0

            self.isSpeakingAI = true
            self.lastEngineSource = "Độc lập trên iPhone (iOS Voice)"
            self.statusMessage = "Đang phát: \(self.selectedPreset.shortName)"
            self.synthesizer.speak(utterance)
        }
    }

    private func bestVietnameseVoice() -> AVSpeechSynthesisVoice? {
        let viVoices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.lowercased().hasPrefix("vi") }
        if let premium = viVoices.first(where: { $0.quality == .premium }) { return premium }
        if let enhanced = viVoices.first(where: { $0.quality == .enhanced }) { return enhanced }
        return viVoices.first ?? AVSpeechSynthesisVoice(language: "vi-VN")
    }

    private func finishCurrentPlayback() {
        DispatchQueue.main.async {
            self.isSpeakingAI = false
            self.isProcessingQueue = false
            if self.shouldGuardEcho {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { [weak self] in
                    self?.echoGuardActive = false
                }
            }
            if !self.speechQueue.isEmpty {
                self.processNextSpeechItem()
            } else if self.isRunning {
                self.statusMessage = "Đang nghe tiếng Việt..."
            } else {
                self.statusMessage = "Sẵn sàng"
            }
        }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        if player === clipPlayer {
            DispatchQueue.main.async {
                self.playingClipId = nil
            }
            return
        }
        finishCurrentPlayback()
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        if player === clipPlayer {
            DispatchQueue.main.async {
                self.playingClipId = nil
            }
            return
        }
        finishCurrentPlayback()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        finishCurrentPlayback()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        finishCurrentPlayback()
    }

    // MARK: - Mode 2: Direct 0ms Live Mic DSP (Denoiser -> PlayerNode -> TimePitch -> EQ -> Mixer)
    private func startDirectDSPMode() {
        teardownAudioEngine()
        configureAudioSession()
        denoiser.reset()
        denoiser.thresholdDb = Float(noiseGateDb)
        denoiser.highCutEnabled = highCutCleanMode

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let hwFormat = inputNode.outputFormat(forBus: 0)
        guard hwFormat.sampleRate > 0, hwFormat.channelCount > 0,
              let streamFormat = AVAudioFormat(standardFormatWithSampleRate: hwFormat.sampleRate, channels: hwFormat.channelCount) else {
            self.statusMessage = "Không lấy được định dạng Micro hợp lệ."
            return
        }

        let playerNode = AVAudioPlayerNode()
        let pitchNode = AVAudioUnitTimePitch()
        let eq = AVAudioUnitEQ(numberOfBands: 3)

        self.audioEngine = engine
        self.livePlayerNode = playerNode
        self.timePitchNode = pitchNode
        self.eqNode = eq
        applyDirectDSPParams()

        engine.attach(playerNode)
        engine.attach(pitchNode)
        engine.attach(eq)

        engine.connect(playerNode, to: pitchNode, format: streamFormat)
        engine.connect(pitchNode, to: eq, format: streamFormat)
        engine.connect(eq, to: engine.mainMixerNode, format: streamFormat)

        bufferLock.lock()
        pendingLiveBuffers = 0
        isDirectRunning = false
        bufferLock.unlock()

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 512, format: streamFormat) { [weak self] buffer, _ in
            guard let self = self else { return }
            self.denoiser.process(buffer: buffer)
            self.updateMeter(from: buffer)
            self.scheduleLiveBuffer(buffer)
        }

        // Recording tap captures the exact transformed voice from mainMixerNode
        let mixerFormat = engine.mainMixerNode.outputFormat(forBus: 0)
        if mixerFormat.sampleRate > 0 && mixerFormat.channelCount > 0 {
            engine.mainMixerNode.removeTap(onBus: 0)
            engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: mixerFormat) { [weak self] buffer, _ in
                self?.writeLiveRecordingBuffer(buffer)
            }
        }

        engine.prepare()
        do {
            try engine.start()
            playerNode.play()
            bufferLock.lock()
            isDirectRunning = true
            bufferLock.unlock()
            self.isRunning = true
            self.lastEngineSource = "Live Mic + Lọc Ồn (v1.2)"
            self.statusMessage = "Live Mic đang chạy (nên đeo tai nghe)"
        } catch {
            self.teardownAudioEngine()
            self.statusMessage = "Lỗi bật Live Mic: \(error.localizedDescription)"
        }
    }

    private func scheduleLiveBuffer(_ buffer: AVAudioPCMBuffer) {
        bufferLock.lock()
        let shouldSchedule = isDirectRunning && pendingLiveBuffers < 4
        if shouldSchedule {
            pendingLiveBuffers += 1
        }
        let player = livePlayerNode
        bufferLock.unlock()

        guard shouldSchedule, let player = player else { return }
        player.scheduleBuffer(buffer, at: nil, options: [], completionCallbackType: .dataConsumed) { [weak self] _ in
            guard let self = self else { return }
            self.bufferLock.lock()
            self.pendingLiveBuffers = max(0, self.pendingLiveBuffers - 1)
            self.bufferLock.unlock()
        }
    }

    private func applyDirectDSPParams() {
        guard let pitchNode = timePitchNode, let eq = eqNode else { return }
        pitchNode.pitch = Float(directPitchSemitones * 100.0)
        pitchNode.rate = 1.0

        let band0 = eq.bands[0]
        band0.filterType = .lowShelf
        band0.frequency = 180
        band0.bypass = false

        let band1 = eq.bands[1]
        band1.filterType = .parametric
        band1.bandwidth = 1.0
        band1.bypass = false

        let band2 = eq.bands[2]
        band2.filterType = .highShelf
        band2.frequency = 4000
        band2.bypass = false

        if let activeId = activeCustomProfileId,
           let custom = customProfiles.first(where: { $0.id == activeId }) {
            band0.gain = custom.lowGainDb
            band1.frequency = custom.midFreqHz
            band1.gain = custom.midGainDb
            band2.gain = custom.highGainDb
            return
        }

        let isFemale = directPitchSemitones >= 0
        band0.gain = isFemale ? -5.0 : 6.0
        band1.frequency = isFemale ? 2400 : 1200
        band1.gain = isFemale ? 5.5 : -3.5
        band2.gain = isFemale ? 4.5 : -2.5
    }

    // MARK: - Recording Transformed Audio Clips (.wav / .mp3)
    private func recordingsDirectory() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Recordings", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    func toggleClipRecording() {
        DispatchQueue.main.async {
            if self.isRecordingClip {
                self.isRecordingClip = false
                self.finishLiveRecordingFileIfNeeded()
                self.loadRecordedClips()
                self.statusMessage = "Đã lưu bản ghi âm!"
                return
            }

            if self.selectedMode == .directZeroLatency {
                if !self.isRunning {
                    self.statusMessage = "Hãy bật Live Mic trước khi ghi âm."
                    return
                }
                guard let engine = self.audioEngine else { return }
                let fmt = engine.mainMixerNode.outputFormat(forBus: 0)
                guard fmt.sampleRate > 0 && fmt.channelCount > 0 else {
                    self.statusMessage = "Không lấy được định dạng ghi âm."
                    return
                }
                let fileName = "LiveMic_\(Self.timestampForFile()).wav"
                let url = self.recordingsDirectory().appendingPathComponent(fileName)
                let settings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVSampleRateKey: fmt.sampleRate,
                    AVNumberOfChannelsKey: fmt.channelCount,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false
                ]
                do {
                    let file = try AVAudioFile(
                        forWriting: url,
                        settings: settings,
                        commonFormat: .pcmFormatFloat32,
                        interleaved: false
                    )
                    self.recordLock.lock()
                    self.activeRecordingFile = file
                    self.activeRecordingURL = url
                    self.recordLock.unlock()
                    self.isRecordingClip = true
                    self.statusMessage = "Đang ghi âm giọng đã đổi..."
                } catch {
                    self.statusMessage = "Lỗi tạo file ghi âm: \(error.localizedDescription)"
                }
            } else {
                self.isRecordingClip = true
                self.statusMessage = "Sẽ tự lưu các câu Giọng AI (khi nối Server)."
            }
        }
    }

    private func writeLiveRecordingBuffer(_ buffer: AVAudioPCMBuffer) {
        recordLock.lock()
        guard let file = activeRecordingFile else {
            recordLock.unlock()
            return
        }
        try? file.write(from: buffer)
        recordLock.unlock()
    }

    private func finishLiveRecordingFileIfNeeded() {
        recordLock.lock()
        activeRecordingFile = nil
        activeRecordingURL = nil
        recordLock.unlock()
    }

    private func saveMP3Clip(_ data: Data, label: String) {
        let safeLabel = label.replacingOccurrences(of: " ", with: "_")
        let url = recordingsDirectory().appendingPathComponent("\(safeLabel)_\(Self.timestampForFile()).mp3")
        try? data.write(to: url)
        loadRecordedClips()
    }

    func loadRecordedClips() {
        let dir = recordingsDirectory()
        let items = (try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.fileSizeKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        let df = DateFormatter()
        df.dateFormat = "HH:mm dd/MM"

        let clips: [RecordedClip] = items
            .filter { ["wav", "mp3", "m4a"].contains($0.pathExtension.lowercased()) }
            .compactMap { url in
                let values = try? url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey])
                let sizeKB = max(1, (values?.fileSize ?? 0) / 1024)
                let dateText = values?.creationDate.map { df.string(from: $0) } ?? ""
                return RecordedClip(
                    id: url.lastPathComponent,
                    title: url.lastPathComponent,
                    url: url,
                    sizeKB: sizeKB,
                    createdAtText: dateText
                )
            }
            .sorted { $0.id > $1.id }

        DispatchQueue.main.async {
            self.recordedClips = clips
        }
    }

    func playClip(_ clip: RecordedClip) {
        DispatchQueue.main.async {
            if self.playingClipId == clip.id {
                self.stopClipPlayback()
                return
            }
            self.stopClipPlayback()
            self.configureAudioSession()
            do {
                let player = try AVAudioPlayer(contentsOf: clip.url)
                player.delegate = self
                player.prepareToPlay()
                player.play()
                self.clipPlayer = player
                self.playingClipId = clip.id
            } catch {
                self.statusMessage = "Không phát được file: \(error.localizedDescription)"
            }
        }
    }

    func stopClipPlayback() {
        clipPlayer?.stop()
        clipPlayer = nil
        playingClipId = nil
    }

    func deleteClip(_ clip: RecordedClip) {
        if playingClipId == clip.id {
            stopClipPlayback()
        }
        try? FileManager.default.removeItem(at: clip.url)
        loadRecordedClips()
    }

    private static func timestampForFile() -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd_HHmmss"
        return df.string(from: Date())
    }

    // MARK: - Room Noise Calibration & Voice Data Collector
    func calibrateRoomNoise() {
        guard !isCalibratingNoise && !isCapturingVoiceData else { return }
        let wasRunning = isRunning
        if wasRunning { stop() }

        requestPermissions(requireSpeech: false) { [weak self] granted, msg in
            guard let self = self else { return }
            guard granted else {
                self.statusMessage = msg
                return
            }
            self.isCalibratingNoise = true
            self.statusMessage = "Giữ im lặng 2 giây để đo ồn phòng..."
            self.voiceLabStatus = "Đang đo tạp âm phòng (2 giây)..."
            self.captureMicSamples(durationSeconds: 2.0) { samples, _ in
                self.isCalibratingNoise = false
                let suggested = RealtimeDenoiser.computeSuggestedThresholdDb(samples: samples)
                self.noiseGateDb = Double(suggested.rounded())
                let msg = "Đã tự khử ồn phòng: ngưỡng \(Int(self.noiseGateDb)) dB"
                self.statusMessage = msg
                self.voiceLabStatus = msg
                if wasRunning && self.selectedMode != .voiceLab {
                    self.start()
                }
            }
        }
    }

    func measureUserBaseVoice() {
        guard !isCapturingVoiceData && !isCalibratingNoise else { return }
        if isRunning { stop() }

        requestPermissions(requireSpeech: false) { [weak self] granted, msg in
            guard let self = self else { return }
            guard granted else {
                self.voiceLabStatus = msg
                return
            }
            self.isCapturingVoiceData = true
            self.voiceLabStatus = "Hãy nói bình thường trong 4 giây để đo giọng gốc..."
            self.captureMicSamples(durationSeconds: 4.0) { samples, sr in
                self.isCapturingVoiceData = false
                if let f0 = VoiceAnalyzerDSP.estimatePitchHz(samples: samples, sampleRate: sr) {
                    self.userBaseF0Hz = f0
                    let genderLabel = f0 >= 165 ? "Nữ" : "Nam"
                    self.voiceLabStatus = "Đã đo giọng gốc: ~\(Int(f0.rounded())) Hz (\(genderLabel))."
                } else {
                    self.voiceLabStatus = "Chưa nghe rõ giọng nói. Hãy nói to hơn gần Micro!"
                }
            }
        }
    }

    func collectVoiceSample(name: String, appendToId: String? = nil) {
        guard !isCapturingVoiceData && !isCalibratingNoise else { return }
        if isRunning { stop() }

        requestPermissions(requireSpeech: false) { [weak self] granted, msg in
            guard let self = self else { return }
            guard granted else {
                self.voiceLabStatus = msg
                return
            }
            self.isCapturingVoiceData = true
            self.voiceLabStatus = "Đang thu mẫu giọng (5 giây)... hãy nói hoặc phát mẫu giọng mục tiêu!"
            self.captureMicSamples(durationSeconds: 5.0) { samples, sr in
                self.isCapturingVoiceData = false
                guard let targetF0 = VoiceAnalyzerDSP.estimatePitchHz(samples: samples, sampleRate: sr) else {
                    self.voiceLabStatus = "Không phân tích được cao độ mẫu. Hãy thu to và rõ hơn!"
                    return
                }
                let timbre = VoiceAnalyzerDSP.analyzeTimbre(samples: samples, sampleRate: sr)

                if let existingId = appendToId,
                   let idx = self.customProfiles.firstIndex(where: { $0.id == existingId }) {
                    var p = self.customProfiles[idx]
                    let n = Float(p.sampleCount)
                    let nextN = n + 1.0
                    p.targetF0Hz = (p.targetF0Hz * Double(n) + targetF0) / Double(nextN)
                    p.lowGainDb = (p.lowGainDb * n + timbre.lowGainDb) / nextN
                    p.midGainDb = (p.midGainDb * n + timbre.midGainDb) / nextN
                    p.highGainDb = (p.highGainDb * n + timbre.highGainDb) / nextN
                    p.midFreqHz = timbre.midFreqHz
                    p.sampleCount += 1
                    let rawSemis = 12.0 * log2(max(50.0, p.targetF0Hz) / max(50.0, self.userBaseF0Hz))
                    p.pitchSemitones = max(-12.0, min(12.0, rawSemis))
                    self.customProfiles[idx] = p
                    self.saveCustomProfiles()
                    self.applyCustomProfile(p)
                    self.voiceLabStatus = "Đã bổ sung data cho \"\(p.name)\" (\(p.sampleCount) mẫu, ~\(Int(p.targetF0Hz.rounded())) Hz)!"
                } else {
                    let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let finalName = cleanName.isEmpty ? "Giọng mẫu #\(self.customProfiles.count + 1)" : cleanName
                    let rawSemis = 12.0 * log2(max(50.0, targetF0) / max(50.0, self.userBaseF0Hz))
                    let clampedSemis = max(-12.0, min(12.0, rawSemis))
                    let profile = CustomVoiceProfile(
                        id: UUID().uuidString,
                        name: finalName,
                        sampleCount: 1,
                        targetF0Hz: targetF0,
                        userBaseF0Hz: self.userBaseF0Hz,
                        pitchSemitones: clampedSemis,
                        lowGainDb: timbre.lowGainDb,
                        midFreqHz: timbre.midFreqHz,
                        midGainDb: timbre.midGainDb,
                        highGainDb: timbre.highGainDb
                    )
                    self.customProfiles.insert(profile, at: 0)
                    self.saveCustomProfiles()
                    self.applyCustomProfile(profile)
                    self.voiceLabStatus = "Đã tạo \"\(profile.name)\" (~\(Int(targetF0.rounded())) Hz) & áp dụng ngay!"
                }
            }
        }
    }

    private func captureMicSamples(durationSeconds: Double, completion: @escaping ([Float], Double) -> Void) {
        stopCaptureEngine()
        configureAudioSession()

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let hwFormat = inputNode.outputFormat(forBus: 0)
        guard hwFormat.sampleRate > 0, hwFormat.channelCount > 0,
              let fmt = AVAudioFormat(standardFormatWithSampleRate: hwFormat.sampleRate, channels: 1) else {
            DispatchQueue.main.async {
                completion([], 48000)
            }
            return
        }

        captureLock.lock()
        captureSamples = []
        captureSampleRate = fmt.sampleRate
        captureLock.unlock()

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [weak self] buffer, _ in
            guard let self = self, let ptr = buffer.floatChannelData?[0] else { return }
            let count = Int(buffer.frameLength)
            self.captureLock.lock()
            for i in 0..<count {
                self.captureSamples.append(ptr[i])
            }
            self.captureLock.unlock()
            self.updateMeter(from: buffer)
        }

        captureEngine = engine
        engine.prepare()
        do {
            try engine.start()
        } catch {
            stopCaptureEngine()
            DispatchQueue.main.async {
                completion([], fmt.sampleRate)
            }
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + durationSeconds) { [weak self] in
            guard let self = self else { return }
            self.stopCaptureEngine()
            self.captureLock.lock()
            let collected = self.captureSamples
            let sr = self.captureSampleRate
            self.captureSamples = []
            self.captureLock.unlock()
            self.audioLevel = 0
            completion(collected, sr)
        }
    }

    private func stopCaptureEngine() {
        if let eng = captureEngine {
            eng.inputNode.removeTap(onBus: 0)
            if eng.isRunning {
                eng.stop()
            }
            eng.reset()
            captureEngine = nil
        }
    }

    private func saveCustomProfiles() {
        if let encoded = try? JSONEncoder().encode(customProfiles) {
            UserDefaults.standard.set(encoded, forKey: customProfilesKey)
        }
    }

    private func loadCustomProfiles() {
        if let data = UserDefaults.standard.data(forKey: customProfilesKey),
           let decoded = try? JSONDecoder().decode([CustomVoiceProfile].self, from: data) {
            self.customProfiles = decoded
        }
    }

    private func updateMeter(from buffer: AVAudioPCMBuffer) {
        guard let channel = buffer.floatChannelData?[0] else { return }
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return }
        var sumSq: Float = 0
        for i in 0..<frameLength {
            let s = channel[i]
            sumSq += s * s
        }
        let rms = sqrt(sumSq / Float(frameLength))
        let level = min(1.0, rms * 8.0)
        DispatchQueue.main.async {
            self.audioLevel = level
        }
    }
}
