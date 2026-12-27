import Foundation

enum VoiceGender: String, CaseIterable, Identifiable {
    case female = "female"
    case male = "male"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .female: return "Giọng Nữ AI"
        case .male: return "Giọng Nam AI"
        }
    }

    var subtitle: String {
        switch self {
        case .female: return "Hoài Mỹ (Neural)"
        case .male: return "Nam Minh (Neural)"
        }
    }

    var icon: String {
        switch self {
        case .female: return "👩"
        case .male: return "👨"
        }
    }
}

enum ChangerMode: String, CaseIterable, Identifiable {
    case aiRealistic = "ai"
    case directZeroLatency = "direct"
    case voiceLab = "lab"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .aiRealistic: return "Giọng AI"
        case .directZeroLatency: return "Live Mic"
        case .voiceLab: return "Thu Data & Ghi Âm"
        }
    }
}

struct AIVoicePreset: Identifiable, Equatable {
    let id: String
    let gender: VoiceGender
    let shortName: String
    let fullName: String
    let detail: String
    let serverRatePct: Int
    let serverPitchHz: Int
    let iosPitchMultiplier: Float
    let iosRateOffset: Float
    let dspPitchCents: Float
    let dspFormantGainDb: Float

    static let all: [AIVoicePreset] = [
        AIVoicePreset(
            id: "female_natural",
            gender: .female,
            shortName: "Tự Nhiên",
            fullName: "Nữ Tự Nhiên (Hoài Mỹ)",
            detail: "Chuẩn tự nhiên như người thật",
            serverRatePct: 0,
            serverPitchHz: 0,
            iosPitchMultiplier: 1.24,
            iosRateOffset: 0.0,
            dspPitchCents: 550,
            dspFormantGainDb: 5.0
        ),
        AIVoicePreset(
            id: "female_young",
            gender: .female,
            shortName: "Trẻ Ngọt Ngào",
            fullName: "Nữ Trẻ Ngọt Ngào",
            detail: "Cao độ sáng nhẹ, tươi trẻ",
            serverRatePct: 4,
            serverPitchHz: 6,
            iosPitchMultiplier: 1.35,
            iosRateOffset: 0.03,
            dspPitchCents: 720,
            dspFormantGainDb: 6.5
        ),
        AIVoicePreset(
            id: "female_gentle",
            gender: .female,
            shortName: "Dịu Dàng",
            fullName: "Nữ Dịu Dàng Trầm Ấm",
            detail: "Nhẹ nhàng, chậm rãi",
            serverRatePct: -4,
            serverPitchHz: -4,
            iosPitchMultiplier: 1.15,
            iosRateOffset: -0.04,
            dspPitchCents: 420,
            dspFormantGainDb: 3.5
        ),
        AIVoicePreset(
            id: "female_energetic",
            gender: .female,
            shortName: "Năng Động",
            fullName: "Nữ Năng Động / Livestream",
            detail: "Nhịp nói nhanh, rõ chữ",
            serverRatePct: 11,
            serverPitchHz: 3,
            iosPitchMultiplier: 1.28,
            iosRateOffset: 0.07,
            dspPitchCents: 600,
            dspFormantGainDb: 5.5
        ),
        AIVoicePreset(
            id: "male_natural",
            gender: .male,
            shortName: "Tự Nhiên",
            fullName: "Nam Tự Nhiên (Nam Minh)",
            detail: "Chuẩn rõ chữ, chân thực",
            serverRatePct: 0,
            serverPitchHz: 0,
            iosPitchMultiplier: 0.78,
            iosRateOffset: 0.0,
            dspPitchCents: -520,
            dspFormantGainDb: -5.0
        ),
        AIVoicePreset(
            id: "male_deep",
            gender: .male,
            shortName: "Trầm Lịch Lãm",
            fullName: "Nam Trầm Lịch Lãm",
            detail: "Trầm ấm, dày giọng",
            serverRatePct: -3,
            serverPitchHz: -6,
            iosPitchMultiplier: 0.68,
            iosRateOffset: -0.03,
            dspPitchCents: -680,
            dspFormantGainDb: -7.0
        ),
        AIVoicePreset(
            id: "male_young",
            gender: .male,
            shortName: "Trẻ Trung",
            fullName: "Nam Trẻ Trung",
            detail: "Tươi sáng, năng lượng",
            serverRatePct: 5,
            serverPitchHz: 5,
            iosPitchMultiplier: 0.85,
            iosRateOffset: 0.04,
            dspPitchCents: -380,
            dspFormantGainDb: -3.5
        ),
        AIVoicePreset(
            id: "male_mc",
            gender: .male,
            shortName: "MC / Tin Tức",
            fullName: "Nam Phát Thanh Viên (MC)",
            detail: "Dứt khoát, chuyên nghiệp",
            serverRatePct: 8,
            serverPitchHz: -3,
            iosPitchMultiplier: 0.74,
            iosRateOffset: 0.05,
            dspPitchCents: -580,
            dspFormantGainDb: -5.5
        )
    ]

    static func presets(for gender: VoiceGender) -> [AIVoicePreset] {
        all.filter { $0.gender == gender }
    }
}

struct CustomVoiceProfile: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    var sampleCount: Int
    var targetF0Hz: Double
    var userBaseF0Hz: Double
    var pitchSemitones: Double
    var lowGainDb: Float
    var midFreqHz: Float
    var midGainDb: Float
    var highGainDb: Float

    var genderHint: VoiceGender {
        return targetF0Hz >= 165.0 ? .female : .male
    }

    var summaryText: String {
        let sign = pitchSemitones >= 0 ? "+" : ""
        return "\(Int(targetF0Hz.rounded())) Hz • \(sign)\(String(format: "%.1f", pitchSemitones)) st • \(sampleCount) mẫu"
    }
}

struct RecordedClip: Identifiable, Equatable {
    let id: String
    let title: String
    let url: URL
    let sizeKB: Int
    let createdAtText: String
}
