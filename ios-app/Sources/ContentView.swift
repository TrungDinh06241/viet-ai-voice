import SwiftUI

struct ContentView: View {
    @StateObject private var engine = LiveAIVoiceEngine()
    @State private var showSettings = false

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
                        genderAndPresetCard
                        micHeroCard
                        slidersCard
                        statusFooterCard
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
            .navigationTitle("Đổi Giọng AI v1.1")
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
                    let isSelected = engine.selectedGender == gender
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
                    let active = engine.selectedPreset == preset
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
                Text("Đang xử lý trực tiếp trên giọng thật (nên đeo tai nghe / AirPods để tránh hú loa).")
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
            Text("Tinh chỉnh giọng")
                .font(.headline)

            if engine.selectedMode == .aiRealistic {
                sliderRow(title: "Tốc độ nói", valueText: "\(Int(engine.rateOffsetPct))%", value: $engine.rateOffsetPct, range: -25...35, step: 1)
                sliderRow(title: "Cao độ giọng AI", valueText: "\(Int(engine.pitchOffsetHz)) Hz", value: $engine.pitchOffsetHz, range: -15...15, step: 1)
                sliderRow(title: "Độ nhạy ngắt câu", valueText: String(format: "%.2fs", engine.pauseSeconds), value: $engine.pauseSeconds, range: 0.4...1.4, step: 0.05)
            } else {
                sliderRow(title: "Cao độ trực tiếp (Pitch)", valueText: String(format: "%+.1f st", engine.directPitchSemitones), value: $engine.directPitchSemitones, range: -12...12, step: 0.5)
            }
        }
        .padding(16)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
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
