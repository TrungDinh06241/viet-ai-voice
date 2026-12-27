# VietAI Voice Changer — Đổi Giọng AI Nam ↔ Nữ Tiếng Việt (Web / PWA / App iOS `.ipa`)

Ứng dụng cho phép **nói trực tiếp vào Micro → phát giọng AI Nam / Nữ tiếng Việt giống người thật** ra loa hoặc tai nghe ngay lập tức, chạy trên **PC**, **iPhone Safari/PWA**, và hỗ trợ **đóng gói file `.ipa`** cài vào iPhone qua **Sideloadly / AltStore** từ máy Windows.

## Tính năng chính
- **Giọng AI tiếng Việt tự nhiên (Neural)**: Sử dụng `vi-VN-HoaiMyNeural` (Nữ) và `vi-VN-NamMinhNeural` (Nam) qua `edge-tts` với **8 sắc thái giọng** (Tự Nhiên, Trẻ Ngọt Ngào, Dịu Dàng, Năng Động, Trầm Lịch Lãm, Trẻ Trung, MC/Tin Tức).
- **Chống lặp âm thông minh**:
  - Chế độ **Loa ngoài**: Tự tạm khóa nhận diện khi loa đang phát giọng AI (+320ms chống vang).
  - Chế độ **Tai nghe / AirPods**: Cho phép nói liên tục nối tiếp câu theo hàng đợi FIFO.
- **Tab phụ Live Mic 0ms**: Biến đổi cao độ & vòm họng trực tiếp không qua chuyển chữ (dùng `AudioWorklet` trên Web và `AVAudioEngine` trên iOS).
- **Không cần FFmpeg / Không cần GPU**: Trình duyệt tự đóng gói âm thanh 16kHz PCM `.wav` gửi lên server khi dùng chế độ Chuẩn Server.
- **App iOS Native (`ios-app/`)**: Chạy **độc lập 100% trên iPhone** (nhận diện `vi-VN` + giọng iOS tích hợp + Live Mic 0ms) và tự nâng cấp lên giọng Neural Hoài Mỹ / Nam Minh khi nhập địa chỉ Server LAN.

## 1. Chạy ngay trên Windows (PC & iPhone cùng Wi-Fi)
Bấm đúp vào **`run.bat`** hoặc chạy:
```powershell
python -m pip install -r requirements.txt
python server.py
```
- **Trên PC**: Mở `http://localhost:8088`
- **Trên iPhone (cùng Wi-Fi)**: Quét mã QR trong tab **📱 App iPhone (.ipa)** hoặc mở `https://<IP-LAN>:8443` bằng **Safari** → chọn *Hiện chi tiết → Truy cập trang web* → *Chia sẻ → Thêm vào MH chính*.

## 2. Đóng gói file `.ipa` cài vào iPhone qua Sideloadly / AltStore (từ Windows)
Vì Windows không có Xcode/macOS SDK để biên dịch iOS trực tiếp, dự án đã tích hợp sẵn **XcodeGen (`ios-app/project.yml`)** và **GitHub Actions (`.github/workflows/build-ipa.yml`)** tự build trên máy Mac đám mây miễn phí của GitHub:
1. Tạo 1 repository trống trên GitHub (ví dụ `viet-ai-voice`).
2. Chạy file **`push_to_github_build_ipa.bat`** và dán link repo vào.
3. Chờ 3–4 phút trong tab **Actions** trên GitHub cho đến khi dấu tích xanh ✅ hiện lên.
4. Tải artifact **`VietAIVoice-iPhone-IPA`**, giải nén lấy **`VietAIVoice-iPhone-Unsigned.ipa`**.
5. Cắm cáp iPhone vào PC, kéo thả file `.ipa` vào **Sideloadly** hoặc **AltStore** để cài lên iPhone.
6. Mở app → Vào biểu tượng ⚙️ (Cài đặt) nếu muốn nhập `http://<IP-LAN>:8088` để dùng giọng AI Neural `Hoài Mỹ / Nam Minh`.

## Cấu trúc thư mục
```
viet-ai-voice-changer/
├── server.py                      # FastAPI dual HTTP (:8088) / HTTPS (:8443)
├── requirements.txt
├── run.bat                        # Chạy nhanh server trên Windows
├── push_to_github_build_ipa.bat   # Tự động đẩy GitHub build file .ipa
├── public/                        # Giao diện Web & PWA cho iPhone/PC
│   ├── index.html
│   ├── manifest.json
│   ├── sw.js
│   ├── css/style.css
│   ├── js/
│   │   ├── app.js
│   │   ├── wav-vad.js
│   │   └── direct-dsp.js
│   └── worklets/pitch-worklet.js
├── ios-app/                       # Mã nguồn SwiftUI Native iOS (XcodeGen)
│   ├── project.yml
│   └── Sources/
│       ├── AIVoiceChangerApp.swift
│       ├── Models.swift
│       ├── LiveAIVoiceEngine.swift
│       └── ContentView.swift
└── .github/workflows/build-ipa.yml # Workflow macOS tự xuất .ipa unsigned
```
