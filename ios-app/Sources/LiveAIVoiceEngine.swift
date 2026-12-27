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

    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "vi-VN"))
    private let synthesizer = AVSpeechSynthesizer()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let recognitionLock = NSLock()

    // Created fresh after AVAudioSession activation to avoid stale hardware formats
    private var audioEngine: AVAudioEngine?
    private var audioPlayer: AVAudioPlayer?
    private var urlSession: URLSession!

    // Direct 0ms DSP nodes (Tap -> AVAudioPlayerNode -> TimePitch -> EQ -> mainMixerNode)
    private var livePlayerNode: AVAudioPlayerNode?
    private var timePitchNode: AVAudioUnitTimePitch?
    private var eqNode: AVAudioUnitEQ?
    private let bufferLock = NSLock()
    private var pendingLiveBuffers: Int = 0
    private var isDirectRunning: Bool = false

    // Anti-duplicate & echo guard
    private var speechQueue: [String] = []
    private var isProcessingQueue = false
    private var spokenCharCount = 0
    private var pauseTimer: Timer?
    private var latestPartialText = ""
    private var echoGuardActive = false
    private var shouldRestartRecognition = false
    private var isRestartingForRoute = false

    override init() {
        self.serverURL = UserDefaults.standard.string(forKey: "vietai_server_url") ?? ""
        super.init()
        self.synthesizer.delegate = self
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        self.urlSession = URLSession(configuration: config, delegate: self, delegateQueue: nil)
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
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self = self else { return }
                self.isRestartingForRoute = false
                self.start()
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

    func selectGender(_ gender: VoiceGender) {
        DispatchQueue.main.async {
            self.selectedGender = gender
            if let first = AIVoicePreset.presets(for: gender).first {
                self.selectedPreset = first
                self.directPitchSemitones = Double(first.dspPitchCents / 100.0)
            }
        }
    }

    func selectPreset(_ preset: AIVoicePreset) {
        DispatchQueue.main.async {
            self.selectedPreset = preset
            self.selectedGender = preset.gender
            self.directPitchSemitones = Double(preset.dspPitchCents / 100.0)
        }
    }

    func switchMode(_ mode: ChangerMode) {
        DispatchQueue.main.async {
            let wasRunning = self.isRunning
            if wasRunning {
                self.stop()
            }
            self.selectedMode = mode
            self.statusMessage = "Đã chọn: \(mode.title)"
            if wasRunning {
                self.start()
            }
        }
    }

    func toggle() {
        DispatchQueue.main.async {
            if self.isRunning {
                self.stop()
            } else {
                self.start()
            }
        }
    }

    func start() {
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

        setRecognitionRequest(nil)
        recognitionTask?.cancel()
        recognitionTask = nil

        teardownAudioEngine()

        audioPlayer?.stop()
        audioPlayer = nil
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }

        if Thread.isMainThread {
            self.isRunning = false
            self.isSpeakingAI = false
            self.audioLevel = 0
            self.statusMessage = "Đã dừng"
        } else {
            DispatchQueue.main.async {
                self.isRunning = false
                self.isSpeakingAI = false
                self.audioLevel = 0
                self.statusMessage = "Đã dừng"
            }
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

    private func requestPermissions(completion: @escaping (Bool, String) -> Void) {
        let modeAtRequest = selectedMode
        AVAudioSession.sharedInstance().requestRecordPermission { micGranted in
            guard micGranted else {
                DispatchQueue.main.async {
                    completion(false, "Chưa cấp quyền Micro trong Cài đặt iPhone.")
                }
                return
            }
            if modeAtRequest == .directZeroLatency {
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

    // MARK: - Mode 1: AI Realistic Speech-to-Voice (Single persistent input tap)
    private func startAIMode() {
        teardownAudioEngine()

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
        finishCurrentPlayback()
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        finishCurrentPlayback()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        finishCurrentPlayback()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        finishCurrentPlayback()
    }

    // MARK: - Mode 2: Direct 0ms Live Mic DSP (Tap -> AVAudioPlayerNode -> TimePitch -> EQ -> Mixer)
    private func startDirectDSPMode() {
        teardownAudioEngine()
        configureAudioSession()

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

        // Safe graph: AVAudioPlayerNode -> AVAudioUnitTimePitch -> AVAudioUnitEQ -> mainMixerNode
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
            self.updateMeter(from: buffer)
            self.scheduleLiveBuffer(buffer)
        }

        engine.prepare()
        do {
            try engine.start()
            playerNode.play()
            bufferLock.lock()
            isDirectRunning = true
            bufferLock.unlock()
            self.isRunning = true
            self.lastEngineSource = "Live Mic (AVAudioEngine v1.1)"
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

        let isFemale = directPitchSemitones >= 0
        let band0 = eq.bands[0]
        band0.filterType = .lowShelf
        band0.frequency = 180
        band0.gain = isFemale ? -5.0 : 6.0
        band0.bypass = false

        let band1 = eq.bands[1]
        band1.filterType = .parametric
        band1.frequency = isFemale ? 2400 : 1200
        band1.bandwidth = 1.0
        band1.gain = isFemale ? 5.5 : -3.5
        band1.bypass = false

        let band2 = eq.bands[2]
        band2.filterType = .highShelf
        band2.frequency = 4000
        band2.gain = isFemale ? 4.5 : -2.5
        band2.bypass = false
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
