import SwiftUI
import UIKit

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct ContentView: View {
    @StateObject private var engine = LiveAIVoiceEngine()
    @State private var showSettings = false
    @State private var newVoiceName = ""
    @State private var shareURL: URL? = nil

    private let accentGradient = LinearGradient(
        colors: [Color(red: 0.39, green: 0.40, blue: 0.95), Color(red: 0.93, green: 0.28, blue: 0.60)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    var body: some View {
        NavigationStack {
            ZStack {
                Color(red: 0.035, green: 0.05, blue: 0.086).ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 16) {
                        modePickerCard

                        if engine.selectedMode == .voiceLab {
                            voiceCollectorCard
                            recordingsCard
                            callRoutingGuideCard
                        } else {
                            genderAndPresetCard
                            if !engine.customProfiles.isEmpty {
                                customProfilesQuickBar
                            }
                            micHeroCard
                            slidersCard
                            statusFooterCard
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
            .navigationTitle("Đổi Giọng AI v1.2")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .foregroundColor(.white)
                    }
                }
            }
            .sheet(isPresented: $showSettings) {
                serverSettingsSheet
            }
            .sheet(isPresented: Binding(
                get: { shareURL != nil },
                set: { if !$0 { shareURL = nil } }
            )) {
                if let url = shareURL {
                    ShareSheet(items: [url])
                }
            }
        }
    }

    private var modePickerCard: some View {
        Picker("Chế độ", selection: Binding(
            get: { engine.selectedMode },
            set: { engine.switchMode($0) }
        )) {
            ForEach(ChangerMode.allCases) { mode in
                Text(mode.title).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .padding(8)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
    }

    private var genderAndPresetCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Chọn giọng đầu ra")
                    .font(.headline)
                Spacer()
                Button("🔊 Nghe thử") {
                    engine.previewVoice()
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.indigo.opacity(0.32), in: Capsule())
                .foregroundColor(.white)
            }

            HStack(spacing: 10) {
                ForEach(VoiceGender.allCases) { gender in
                    let isSelected = engine.activeCustomProfileId == nil && engine.selectedGender == gender
                    Button {
                        engine.selectGender(gender)
                    } label: {
                        HStack(spacing: 8) {
                            Text(gender.icon).font(.title2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(gender.title)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundColor(.white)
                                Text(gender.subtitle)
                                    .font(.caption2)
                                    .foregroundColor(.white.opacity(0.72))
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 14)
                                .fill(isSelected ? (gender == .female ? Color.pink.opacity(0.28) : Color.blue.opacity(0.28)) : Color.white.opacity(0.06))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14)
                                .stroke(isSelected ? (gender == .female ? Color.pink : Color.blue) : Color.white.opacity(0.12), lineWidth: 1.4)
                        )
                    }
                }
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(AIVoicePreset.presets(for: engine.selectedGender)) { preset in
                    let active = engine.activeCustomProfileId == nil && engine.selectedPreset == preset
                    Button {
                        engine.selectPreset(preset)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(preset.shortName)
                                .font(.caption.weight(.bold))
                                .foregroundColor(.white)
                            Text(preset.detail)
                                .font(.caption2)
                                .foregroundColor(.white.opacity(0.68))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 12)
                                .fill(active ? Color.indigo.opacity(0.32) : Color.white.opacity(0.05))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(active ? Color.indigo : Color.white.opacity(0.1), lineWidth: 1)
                        )
                    }
                }
            }
        }
        .padding(16)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
    }

    private var customProfilesQuickBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Giọng đã thu Data của bạn")
                .font(.caption.weight(.bold))
                .foregroundColor(.white.opacity(0.75))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(engine.customProfiles) { profile in
                        let active = engine.activeCustomProfileId == profile.id
                        Button {
                            engine.applyCustomProfile(profile)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("🧬 \(profile.name)")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(.white)
                                Text(profile.summaryText)
                                    .font(.caption2)
                                    .foregroundColor(.white.opacity(0.7))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(active ? Color.pink.opacity(0.32) : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(active ? Color.pink : Color.white.opacity(0.12), lineWidth: 1))
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16))
    }

    private var micHeroCard: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(accentGradient.opacity(engine.isRunning ? 0.35 : 0.12))
                    .frame(width: 118 + CGFloat(engine.audioLevel * 38), height: 118 + CGFloat(engine.audioLevel * 38))
                    .animation(.easeOut(duration: 0.08), value: engine.audioLevel)

                Button {
                    engine.toggle()
                } label: {
                    Image(systemName: engine.isRunning ? "stop.fill" : "mic.fill")
                        .font(.system(size: 36, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 92, height: 92)
                        .background(
                            engine.isRunning
                                ? LinearGradient(colors: [.red, .pink], startPoint: .topLeading, endPoint: .bottomTrailing)
                                : accentGradient
                        )
                        .clipShape(Circle())
                        .shadow(color: (engine.isRunning ? Color.red : Color.indigo).opacity(0.45), radius: 14, y: 6)
                }
            }
            .frame(height: 150)

            Text(engine.statusMessage)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.white)
                .multilineTextAlignment(.center)

            HStack(spacing: 10) {
                Button {
                    engine.toggleClipRecording()
                } label: {
                    Label(engine.isRecordingClip ? "Dừng & Lưu" : "Ghi âm giọng đổi", systemImage: engine.isRecordingClip ? "stop.circle.fill" : "record.circle")
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(engine.isRecordingClip ? Color.red.opacity(0.85) : Color.white.opacity(0.12), in: Capsule())
                }

                if engine.selectedMode == .directZeroLatency {
                    Button {
                        engine.calibrateRoomNoise()
                    } label: {
                        Label(engine.isCalibratingNoise ? "Đang đo ồn..." : "Khử ồn phòng (2s)", systemImage: "waveform.path.ecg")
                            .font(.caption.weight(.bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color.cyan.opacity(0.28), in: Capsule())
                    }
                    .disabled(engine.isCalibratingNoise)
                }
            }

            if engine.selectedMode == .aiRealistic {
                VStack(alignment: .leading, spacing: 4) {
                    Text("LỜI VỪA NÓI")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(.white.opacity(0.55))
                    Text(engine.liveTranscript.isEmpty ? "Hãy chạm Micro và nói tiếng Việt..." : engine.liveTranscript)
                        .font(.body)
                        .foregroundColor(engine.liveTranscript.isEmpty ? .white.opacity(0.45) : .white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12)
                .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
            } else {
                Text("Đang lọc tạp âm 95Hz–6.6kHz + Noise Gate mượt (nên đeo tai nghe / AirPods).")
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .foregroundColor(.yellow.opacity(0.9))
            }

            Toggle("Chế độ tai nghe (nói liên tục)", isOn: $engine.forceHeadphoneMode)
                .font(.caption)
                .tint(.indigo)
                .padding(.top, 2)
        }
        .padding(16)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
    }

    private var slidersCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tinh chỉnh giọng & Lọc tạp âm")
                .font(.headline)

            if engine.selectedMode == .aiRealistic {
                sliderRow(title: "Tốc độ nói", valueText: "\(Int(engine.rateOffsetPct))%", value: $engine.rateOffsetPct, range: -25...35, step: 1)
                sliderRow(title: "Cao độ giọng AI", valueText: "\(Int(engine.pitchOffsetHz)) Hz", value: $engine.pitchOffsetHz, range: -15...15, step: 1)
                sliderRow(title: "Độ nhạy ngắt câu", valueText: String(format: "%.2fs", engine.pauseSeconds), value: $engine.pauseSeconds, range: 0.4...1.4, step: 0.05)
            } else {
                sliderRow(title: "Cao độ trực tiếp (Pitch)", valueText: String(format: "%+.1f st", engine.directPitchSemitones), value: $engine.directPitchSemitones, range: -12...12, step: 0.5)
                sliderRow(title: "Ngưỡng lọc tạp âm (Noise Gate)", valueText: "\(Int(engine.noiseGateDb)) dB", value: $engine.noiseGateDb, range: -65...(-22), step: 1)
                Toggle("Cắt xì tần số cao (Anti-Hiss 6.6kHz)", isOn: $engine.highCutCleanMode)
                    .font(.caption)
                    .tint(.cyan)
            }
        }
        .padding(16)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
    }

    // MARK: - Tab 3: Voice Lab & Recordings
    private var voiceCollectorCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("1. Thu Data Bổ Sung Giọng Mới Cho Mic")
                .font(.headline)
            Text("Đo tần số giọng gốc của bạn, sau đó thu 1 hoặc nhiều mẫu giọng mục tiêu (5s/mẫu). Càng bổ sung nhiều mẫu, thông số cao độ & âm sắc trên Live Mic càng sát giọng đó.")
                .font(.caption)
                .foregroundColor(.white.opacity(0.75))

            HStack {
                Text("Giọng gốc của bạn: ~\(Int(engine.userBaseF0Hz.rounded())) Hz (\(engine.userBaseF0Hz >= 165 ? "Nữ" : "Nam"))")
                    .font(.caption.weight(.bold))
                    .foregroundColor(.indigo)
                Spacer()
                Button(engine.isCapturingVoiceData ? "Đang thu..." : "🎤 Đo lại (4s)") {
                    engine.measureUserBaseVoice()
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.indigo.opacity(0.35), in: Capsule())
                .foregroundColor(.white)
                .disabled(engine.isCapturingVoiceData || engine.isCalibratingNoise)
            }

            HStack(spacing: 8) {
                TextField("Tên giọng mới (vd: Nữ dễ thương)", text: $newVoiceName)
                    .padding(10)
                    .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
                    .foregroundColor(.white)
                    .font(.caption)

                Button(engine.isCapturingVoiceData ? "Đang thu..." : "➕ Thu mẫu (5s)") {
                    engine.collectVoiceSample(name: newVoiceName, appendToId: nil)
                    newVoiceName = ""
                }
                .font(.caption.weight(.bold))
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(accentGradient, in: RoundedRectangle(cornerRadius: 10))
                .foregroundColor(.white)
                .disabled(engine.isCapturingVoiceData || engine.isCalibratingNoise)
            }

            if !engine.voiceLabStatus.isEmpty {
                Text(engine.voiceLabStatus)
                    .font(.caption)
                    .foregroundColor(.yellow.opacity(0.95))
            }

            if engine.customProfiles.isEmpty {
                Text("Chưa có giọng tùy chỉnh nào. Hãy thu mẫu đầu tiên ở trên!")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.5))
                    .padding(.vertical, 6)
            } else {
                ForEach(engine.customProfiles) { profile in
                    let isSelected = engine.activeCustomProfileId == profile.id
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("🧬 \(profile.name)")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundColor(.white)
                                Text(profile.summaryText)
                                    .font(.caption2)
                                    .foregroundColor(.white.opacity(0.7))
                            }
                            Spacer()
                            if isSelected {
                                Text("Đang dùng")
                                    .font(.caption2.weight(.bold))
                                    .foregroundColor(.green)
                            }
                        }
                        HStack(spacing: 8) {
                            Button("Chọn dùng") {
                                engine.applyCustomProfile(profile)
                            }
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.indigo.opacity(0.35), in: Capsule())
                            .foregroundColor(.white)

                            Button("+ Thu thêm data") {
                                engine.collectVoiceSample(name: profile.name, appendToId: profile.id)
                            }
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.pink.opacity(0.3), in: Capsule())
                            .foregroundColor(.white)
                            .disabled(engine.isCapturingVoiceData)

                            Spacer()

                            Button("Xóa") {
                                engine.deleteCustomProfile(profile)
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(.red)
                        }
                    }
                    .padding(10)
                    .background(Color.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
        .padding(16)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
    }

    private var recordingsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("2. Bản Ghi Âm Đã Đổi Giọng")
                    .font(.headline)
                Spacer()
                Text("\(engine.recordedClips.count) file")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.6))
            }

            if engine.recordedClips.isEmpty {
                Text("Bấm nút \"Ghi âm giọng đổi\" ở tab Live Mic hoặc Giọng AI (khi nối Server) để lưu file .wav/.mp3 vào đây.")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.55))
            } else {
                ForEach(engine.recordedClips) { clip in
                    HStack(spacing: 8) {
                        Button {
                            engine.playClip(clip)
                        } label: {
                            Image(systemName: engine.playingClipId == clip.id ? "stop.fill" : "play.fill")
                                .foregroundColor(.white)
                                .frame(width: 34, height: 34)
                                .background(Color.indigo.opacity(0.4), in: Circle())
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(clip.title)
                                .font(.caption.weight(.bold))
                                .foregroundColor(.white)
                                .lineLimit(1)
                            Text("\(clip.createdAtText) • \(clip.sizeKB) KB")
                                .font(.caption2)
                                .foregroundColor(.white.opacity(0.65))
                        }
                        Spacer()
                        Button {
                            shareURL = clip.url
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .foregroundColor(.cyan)
                                .padding(6)
                        }
                        Button {
                            engine.deleteClip(clip)
                        } label: {
                            Image(systemName: "trash")
                                .foregroundColor(.red)
                                .padding(6)
                        }
                    }
                    .padding(8)
                    .background(Color.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
        .padding(16)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
    }

    private var callRoutingGuideCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("3. Để Người Khác Nghe Khi Call / Liên Quân")
                .font(.headline)
            Text("iOS khóa micro riêng từng app (và Garena sẽ khóa tài khoản nếu can thiệp file game). Cách an toàn 100% để đồng đội nghe giọng đã đổi:")
                .font(.caption)
                .foregroundColor(.white.opacity(0.8))
            Text("• Trên iPhone chơi game: Dùng cáp chia Mic TRRS hoặc soundcard mini cắm vào cổng sạc iPhone, đưa âm thanh ra từ máy chạy app này vào đường Mic của máy chơi game.\n• Trên Máy tính (Zalo PC / Discord / Giả lập): Cài VB-Cable miễn phí làm Micro ảo rồi chọn đầu ra CABLE Input trên trang Web của app.")
                .font(.caption2)
                .foregroundColor(.yellow.opacity(0.92))
        }
        .padding(16)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 18))
    }

    private var statusFooterCard: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("Nguồn giọng hiện tại")
                    .font(.caption2)
                    .foregroundColor(.white.opacity(0.55))
                Text(engine.lastEngineSource)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white.opacity(0.9))
            }
            Spacer()
            Button("Cài Server AI") {
                showSettings = true
            }
            .font(.caption.weight(.semibold))
            .foregroundColor(.indigo)
        }
        .padding(14)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
    }

    private func sliderRow(title: String, valueText: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title).font(.caption).foregroundColor(.white.opacity(0.85))
                Spacer()
                Text(valueText).font(.caption.weight(.bold)).foregroundColor(.indigo)
            }
            Slider(value: value, in: range, step: step).tint(.indigo)
        }
    }

    private var serverSettingsSheet: some View {
        NavigationStack {
            Form {
                Section(header: Text("Kết nối Server AI Neural (Tùy chọn)")) {
                    TextField("Ví dụ: http://192.168.1.163:8088", text: $engine.serverURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Text("Để trống nếu muốn app chạy độc lập 100% trên iPhone. Nhập địa chỉ HTTP của máy tính chạy server.py để nâng cấp lên giọng Hoài Mỹ / Nam Minh giống người thật nhất.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Section(header: Text("Trạng thái thiết bị")) {
                    HStack {
                        Text("Tai nghe / AirPods")
                        Spacer()
                        Text(engine.isHeadphoneConnected ? "Đã kết nối" : "Đang dùng loa ngoài")
                            .foregroundColor(engine.isHeadphoneConnected ? Color.green : Color.secondary)
                    }
                    Button("Xóa Server URL (chạy độc lập)") {
                        engine.serverURL = ""
                    }
                    .foregroundColor(.red)
                }
            }
            .navigationTitle("Cài đặt Server AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Xong") { showSettings = false }
                }
            }
        }
    }
}
