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
    private let audioEngine = AVAudioEngine()
    private var audioPlayer: AVAudioPlayer?
    private var urlSession: URLSession!

    // Direct 0ms DSP nodes
    private var timePitchNode: AVAudioUnitTimePitch?
    private var eqNode: AVAudioUnitEQ?

    // Anti-duplicate & echo guard
    private var speechQueue: [String] = []
    private var isProcessingQueue = false
    private var spokenCharCount = 0
    private var pauseTimer: Timer?
    private var latestPartialText = ""
    private var echoGuardActive = false
    private var shouldRestartRecognition = false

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
            selector: #selector(handleRouteChange),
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

    @objc private func handleRouteChange() {
        refreshRouteStatus()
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
        let wasRunning = isRunning
        if wasRunning { stop() }
        DispatchQueue.main.async {
            self.selectedMode = mode
            self.statusMessage = "Đã chọn: \(mode.title)"
        }
        if wasRunning {
            start()
        }
    }

    func toggle() {
        if isRunning {
            stop()
        } else {
            start()
        }
    }

    func start() {
        requestPermissions { [weak self] granted, message in
            guard let self = self else { return }
            if !granted {
                DispatchQueue.main.async {
                    self.statusMessage = message
                }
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

        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil

        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
        detachDirectNodes()

        audioPlayer?.stop()
        audioPlayer = nil
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }

        DispatchQueue.main.async {
            self.isRunning = false
            self.isSpeakingAI = false
            self.audioLevel = 0
            self.statusMessage = "Đã dừng"
        }
    }

    func previewVoice() {
        configureAudioSession()
        let sample = selectedGender == .female
            ? "Xin chào bạn, đây là giọng nữ AI tiếng Việt tự nhiên."
            : "Xin chào bạn, đây là giọng nam AI tiếng Việt trầm ấm."
        DispatchQueue.main.async {
            self.liveTranscript = sample
        }
        enqueueSpeech(sample)
    }

    private func requestPermissions(completion: @escaping (Bool, String) -> Void) {
        AVAudioSession.sharedInstance().requestRecordPermission { micGranted in
            guard micGranted else {
                completion(false, "Chưa cấp quyền Micro trong Cài đặt iPhone.")
                return
            }
            if self.selectedMode == .directZeroLatency {
                completion(true, "OK")
                return
            }
            SFSpeechRecognizer.requestAuthorization { authStatus in
                switch authStatus {
                case .authorized:
                    completion(true, "OK")
                default:
                    completion(false, "Chưa cấp quyền Nhận diện giọng nói tiếng Việt.")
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

    // MARK: - Mode 1: AI Realistic Speech-to-Voice
    private func startAIMode() {
        shouldRestartRecognition = true
        beginRecognitionSession()
        DispatchQueue.main.async {
            self.isRunning = true
            self.statusMessage = "Đang nghe tiếng Việt..."
        }
    }

    private func beginRecognitionSession() {
        guard shouldRestartRecognition else { return }

        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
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
        recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0 && format.channelCount > 0 else {
            DispatchQueue.main.async {
                self.statusMessage = "Không tìm thấy luồng Micro hợp lệ (kiểm tra lại tai nghe/mic)."
            }
            return
        }
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self = self else { return }
            self.recognitionRequest?.append(buffer)
            self.updateMeter(from: buffer)
        }

        if !audioEngine.isRunning {
            audioEngine.prepare()
            do {
                try audioEngine.start()
            } catch {
                DispatchQueue.main.async {
                    self.statusMessage = "Không mở được Micro: \(error.localizedDescription)"
                }
                return
            }
        }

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
                self.audioEngine.inputNode.removeTap(onBus: 0)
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

    // MARK: - Mode 2: Direct 0ms Live Mic DSP
    private func startDirectDSPMode() {
        detachDirectNodes()

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        let pitchNode = AVAudioUnitTimePitch()
        let eq = AVAudioUnitEQ(numberOfBands: 3)

        timePitchNode = pitchNode
        eqNode = eq
        applyDirectDSPParams()

        audioEngine.attach(pitchNode)
        audioEngine.attach(eq)

        audioEngine.connect(inputNode, to: pitchNode, format: format)
        audioEngine.connect(pitchNode, to: eq, format: format)
        audioEngine.connect(eq, to: audioEngine.mainMixerNode, format: format)

        eq.removeTap(onBus: 0)
        eq.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            self?.updateMeter(from: buffer)
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
            DispatchQueue.main.async {
                self.isRunning = true
                self.lastEngineSource = "Live Mic 0ms (AVAudioEngine)"
                self.statusMessage = "Live Mic 0ms đang chạy (nên đeo tai nghe)"
            }
        } catch {
            DispatchQueue.main.async {
                self.statusMessage = "Lỗi bật Live Mic 0ms: \(error.localizedDescription)"
            }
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

    private func detachDirectNodes() {
        if let pitch = timePitchNode {
            audioEngine.detach(pitch)
            timePitchNode = nil
        }
        if let eq = eqNode {
            eq.removeTap(onBus: 0)
            audioEngine.detach(eq)
            eqNode = nil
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
