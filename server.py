"""
VietAI Voice Changer - Dual HTTP/HTTPS Real-Time AI Voice Server
Supports Vietnamese neural voices (vi-VN-HoaiMyNeural & vi-VN-NamMinhNeural) via edge-tts,
Google Web Speech STT for WAV uploads (no FFmpeg required), dynamic QR & app icon generation,
and downloadable iOS IPA builder package.
"""

import asyncio
import contextlib
import io
import ipaddress
import os
import re
import signal
import socket
import sys
import urllib.parse
import zipfile
from collections import OrderedDict
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Optional

import aiohttp
import edge_tts
import httpx
import qrcode
import speech_recognition as sr
import uvicorn
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.x509.oid import NameOID
from fastapi import FastAPI, File, Form, HTTPException, Query, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, Response
from fastapi.staticfiles import StaticFiles
from PIL import Image, ImageDraw
from pydantic import BaseModel, Field

if sys.platform.startswith("win"):
    try:
        sys.stdout.reconfigure(encoding="utf-8")
        sys.stderr.reconfigure(encoding="utf-8")
    except Exception:
        pass

BASE_DIR = Path(__file__).resolve().parent
PUBLIC_DIR = BASE_DIR / "public"
CERT_DIR = BASE_DIR / "certs"
DIST_DIR = BASE_DIR / "dist"
LOCAL_IPA_FILE = DIST_DIR / "VietAIVoice.ipa"
IPA_REPO_FILE = BASE_DIR / "ipa_repo.txt"
CERT_FILE = CERT_DIR / "cert.pem"
KEY_FILE = CERT_DIR / "key.pem"
CERT_IP_FILE = CERT_DIR / "ip.txt"

HTTP_PORT = int(os.environ.get("HTTP_PORT", "8088"))
HTTPS_PORT = int(os.environ.get("HTTPS_PORT", "8443"))
ACTIVE_HTTP_PORT = HTTP_PORT
ACTIVE_HTTPS_PORT = HTTPS_PORT
MAX_CACHE_ITEMS = 128
MAX_TEXT_LENGTH = 600

VOICE_PROFILES = [
    {
        "id": "female_natural",
        "gender": "female",
        "name": "Nữ Tự Nhiên (Hoài Mỹ)",
        "short_name": "Tự Nhiên",
        "description": "Giọng nữ miền Bắc chuẩn, tự nhiên như người thật",
        "voice": "vi-VN-HoaiMyNeural",
        "fallback_voices": ["en-US-EmmaMultilingualNeural", "en-US-AvaMultilingualNeural"],
        "rate_pct": 0,
        "pitch_hz": 0,
    },
    {
        "id": "female_young",
        "gender": "female",
        "name": "Nữ Trẻ Ngọt Ngào",
        "short_name": "Trẻ Ngọt Ngào",
        "description": "Cao độ sáng nhẹ, tươi trẻ, dễ thương",
        "voice": "vi-VN-HoaiMyNeural",
        "fallback_voices": ["en-US-AvaMultilingualNeural"],
        "rate_pct": 4,
        "pitch_hz": 6,
    },
    {
        "id": "female_gentle",
        "gender": "female",
        "name": "Nữ Dịu Dàng Trầm Ấm",
        "short_name": "Dịu Dàng",
        "description": "Giọng nữ Copilot AI êm dịu, trầm ấm tự nhiên",
        "voice": "en-US-EmmaMultilingualNeural",
        "fallback_voices": ["vi-VN-HoaiMyNeural"],
        "rate_pct": -4,
        "pitch_hz": -4,
    },
    {
        "id": "female_energetic",
        "gender": "female",
        "name": "Nữ Năng Động / Livestream",
        "short_name": "Năng Động",
        "description": "Nhịp nói nhanh, rõ ràng, cuốn hút",
        "voice": "vi-VN-HoaiMyNeural",
        "fallback_voices": ["en-US-AvaMultilingualNeural"],
        "rate_pct": 11,
        "pitch_hz": 3,
    },
    {
        "id": "male_natural",
        "gender": "male",
        "name": "Nam Tự Nhiên (Nam Minh)",
        "short_name": "Tự Nhiên",
        "description": "Giọng nam chuẩn, rõ chữ, chân thực",
        "voice": "vi-VN-NamMinhNeural",
        "fallback_voices": ["en-US-AndrewMultilingualNeural", "en-US-BrianMultilingualNeural"],
        "rate_pct": 0,
        "pitch_hz": 0,
    },
    {
        "id": "male_deep",
        "gender": "male",
        "name": "Nam Trầm Lịch Lãm",
        "short_name": "Trầm Lịch Lãm",
        "description": "Giọng nam Copilot AI trầm ấm, lịch lãm (phản hồi siêu nhanh)",
        "voice": "en-US-AndrewMultilingualNeural",
        "fallback_voices": ["vi-VN-NamMinhNeural", "en-US-BrianMultilingualNeural"],
        "rate_pct": -3,
        "pitch_hz": -6,
    },
    {
        "id": "male_young",
        "gender": "male",
        "name": "Nam Trẻ Trung",
        "short_name": "Trẻ Trung",
        "description": "Giọng nam trẻ trung, gần gũi tự nhiên",
        "voice": "en-US-BrianMultilingualNeural",
        "fallback_voices": ["vi-VN-NamMinhNeural", "en-US-AndrewMultilingualNeural"],
        "rate_pct": 5,
        "pitch_hz": 5,
    },
    {
        "id": "male_mc",
        "gender": "male",
        "name": "Nam Phát Thanh Viên (MC)",
        "short_name": "MC / Tin Tức",
        "description": "Dứt khoát, rành mạch, chuyên nghiệp",
        "voice": "vi-VN-NamMinhNeural",
        "fallback_voices": ["en-US-AndrewMultilingualNeural"],
        "rate_pct": 8,
        "pitch_hz": -3,
    },
]

PROFILE_MAP = {p["id"]: p for p in VOICE_PROFILES}
tts_cache: "OrderedDict[tuple[str, str, str, str], bytes]" = OrderedDict()
cache_lock = asyncio.Lock()
shared_connector: Optional[aiohttp.TCPConnector] = None


def get_shared_connector() -> aiohttp.TCPConnector:
    global shared_connector
    if shared_connector is None or shared_connector.closed:
        shared_connector = aiohttp.TCPConnector(limit=16, ttl_dns_cache=300)
    return shared_connector


def get_lan_ip() -> str:
    """Detect primary LAN IPv4 address."""
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.connect(("8.8.8.8", 80))
            return s.getsockname()[0]
    except Exception:
        return "127.0.0.1"


def ensure_ssl_cert(lan_ip: str) -> bool:
    """Generate or refresh self-signed TLS certificate for localhost + LAN IP."""
    CERT_DIR.mkdir(parents=True, exist_ok=True)
    saved_ip = CERT_IP_FILE.read_text(encoding="utf-8").strip() if CERT_IP_FILE.exists() else ""

    if CERT_FILE.exists() and KEY_FILE.exists() and saved_ip == lan_ip:
        return True

    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    subject = issuer = x509.Name([
        x509.NameAttribute(NameOID.COMMON_NAME, "VietAI Voice Changer Local"),
    ])

    san_entries = [
        x509.DNSName("localhost"),
        x509.IPAddress(ipaddress.ip_address("127.0.0.1")),
    ]
    try:
        parsed_ip = ipaddress.ip_address(lan_ip)
        if str(parsed_ip) != "127.0.0.1":
            san_entries.append(x509.IPAddress(parsed_ip))
    except ValueError:
        pass

    now = datetime.now(timezone.utc)
    cert = (
        x509.CertificateBuilder()
        .subject_name(subject)
        .issuer_name(issuer)
        .public_key(key.public_key())
        .serial_number(x509.random_serial_number())
        .not_valid_before(now - timedelta(days=1))
        .not_valid_after(now + timedelta(days=365))
        .add_extension(x509.SubjectAlternativeName(san_entries), critical=False)
        .sign(key, hashes.SHA256())
    )

    KEY_FILE.write_bytes(
        key.private_bytes(
            encoding=serialization.Encoding.PEM,
            format=serialization.PrivateFormat.TraditionalOpenSSL,
            encryption_algorithm=serialization.NoEncryption(),
        )
    )
    CERT_FILE.write_bytes(cert.public_bytes(serialization.Encoding.PEM))
    CERT_IP_FILE.write_text(lan_ip, encoding="utf-8")
    return True


def normalize_text(text: str) -> str:
    return re.sub(r"\s+", " ", (text or "").strip())


def clamp(val: int, lo: int, hi: int) -> int:
    return max(lo, min(hi, int(val)))


def format_signed_rate(val: int) -> str:
    return f"{clamp(val, -40, 60):+d}%"


def format_signed_pitch(val: int) -> str:
    return f"{clamp(val, -30, 30):+d}Hz"


async def synthesize_mp3(
    text: str,
    profile_id: str,
    rate_offset: int = 0,
    pitch_offset: int = 0,
) -> tuple[bytes, str, bool]:
    clean_text = normalize_text(text)
    if not clean_text or not any(ch.isalnum() for ch in clean_text):
        raise HTTPException(status_code=400, detail="Văn bản rỗng hoặc không hợp lệ.")

    if len(clean_text) > MAX_TEXT_LENGTH:
        clean_text = clean_text[:MAX_TEXT_LENGTH]

    profile = PROFILE_MAP.get(profile_id, VOICE_PROFILES[0])
    primary_voice = profile["voice"]
    candidate_voices = [primary_voice, *profile.get("fallback_voices", [])]
    rate_str = format_signed_rate(profile["rate_pct"] + rate_offset)
    pitch_str = format_signed_pitch(profile["pitch_hz"] + pitch_offset)

    cache_key = (clean_text, profile["id"], rate_str, pitch_str)
    async with cache_lock:
        if cache_key in tts_cache:
            tts_cache.move_to_end(cache_key)
            return tts_cache[cache_key], primary_voice, True

    async def _stream_once(voice_name: str) -> bytes:
        communicate = edge_tts.Communicate(
            text=clean_text,
            voice=voice_name,
            rate=rate_str,
            pitch=pitch_str,
            connector=get_shared_connector(),
            max_retries=0,
            connect_timeout=5,
            receive_timeout=8,
        )
        audio_chunks = bytearray()
        async for chunk in communicate.stream():
            if chunk.get("type") == "audio" and chunk.get("data"):
                audio_chunks.extend(chunk["data"])
        return bytes(audio_chunks)

    last_exc = None
    mp3_bytes = b""
    used_voice = primary_voice
    for cand_voice in candidate_voices:
        try:
            mp3_bytes = await asyncio.wait_for(_stream_once(cand_voice), timeout=5.5)
            if mp3_bytes:
                used_voice = cand_voice
                break
        except Exception as exc:
            last_exc = exc

    if not mp3_bytes:
        detail_msg = (
            f"Không thể kết nối dịch vụ giọng AI (edge-tts): {last_exc}"
            if last_exc
            else "Không nhận được dữ liệu âm thanh từ dịch vụ giọng AI."
        )
        raise HTTPException(status_code=502, detail=detail_msg)

    async with cache_lock:
        tts_cache[cache_key] = mp3_bytes
        tts_cache.move_to_end(cache_key)
        while len(tts_cache) > MAX_CACHE_ITEMS:
            tts_cache.popitem(last=False)

    return mp3_bytes, used_voice, False


class TTSRequest(BaseModel):
    text: str = Field(..., min_length=1, max_length=1000)
    profile_id: str = Field(default="female_natural")
    rate_offset: int = Field(default=0, ge=-40, le=60)
    pitch_offset: int = Field(default=0, ge=-30, le=30)


app = FastAPI(title="VietAI Voice Changer Server", version="1.0.0")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["*"],
    expose_headers=["X-Transcript", "X-Voice-Used", "X-Cache"],
)


def find_free_port(preferred: int, max_tries: int = 20) -> int:
    """Return preferred port if bindable, otherwise increment to the next free port."""
    for offset in range(max_tries):
        candidate = preferred + offset
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
            try:
                s.bind(("0.0.0.0", candidate))
                return candidate
            except OSError:
                continue
    return preferred


class NoSignalUvicornServer(uvicorn.Server):
    """Prevents dual uvicorn.Server instances from fighting over signal handlers."""

    @contextlib.contextmanager
    def capture_signals(self):
        yield


@app.get("/api/info")
async def api_info():
    lan_ip = get_lan_ip()
    return {
        "name": "VietAI Voice Changer",
        "lan_ip": lan_ip,
        "http_port": ACTIVE_HTTP_PORT,
        "https_port": ACTIVE_HTTPS_PORT,
        "localhost_url": f"http://localhost:{ACTIVE_HTTP_PORT}",
        "http_url": f"http://{lan_ip}:{ACTIVE_HTTP_PORT}",
        "https_url": f"https://{lan_ip}:{ACTIVE_HTTPS_PORT}",
        "profiles": VOICE_PROFILES,
    }


@app.get("/api/qr")
async def api_qr(url: Optional[str] = Query(default=None)):
    lan_ip = get_lan_ip()
    target_url = (url or f"https://{lan_ip}:{ACTIVE_HTTPS_PORT}").strip()
    qr = qrcode.QRCode(
        version=None,
        error_correction=qrcode.constants.ERROR_CORRECT_M,
        box_size=8,
        border=2,
    )
    qr.add_data(target_url)
    qr.make(fit=True)
    img = qr.make_image(fill_color="#0f172a", back_color="#ffffff")
    buf = io.BytesIO()
    img.save(buf, format="PNG")
    return Response(content=buf.getvalue(), media_type="image/png", headers={"Cache-Control": "no-store"})


@app.get("/api/app-icon.png")
async def api_app_icon():
    size = 180
    img = Image.new("RGBA", (size, size), (9, 13, 22, 255))
    draw = ImageDraw.Draw(img)

    # Diagonal indigo -> pink gradient background
    for y in range(size):
        for x in range(size):
            t = (x + y) / (2 * (size - 1))
            r = int(99 + (236 - 99) * t)
            g = int(102 + (72 - 102) * t)
            b = int(241 + (153 - 241) * t)
            img.putpixel((x, y), (r, g, b, 255))

    # Rounded mask aesthetic border
    draw = ImageDraw.Draw(img)
    # Microphone capsule
    draw.rounded_rectangle([70, 34, 110, 102], radius=20, fill=(255, 255, 255, 255))
    # Microphone cradle arc
    draw.arc([50, 58, 130, 126], start=0, end=180, fill=(255, 255, 255, 255), width=11)
    # Stand
    draw.rectangle([85, 122, 95, 146], fill=(255, 255, 255, 255))
    draw.rounded_rectangle([66, 142, 114, 152], radius=5, fill=(255, 255, 255, 255))
    # Subtle sound wave bars
    draw.rounded_rectangle([28, 72, 36, 102], radius=4, fill=(255, 255, 255, 200))
    draw.rounded_rectangle([144, 72, 152, 102], radius=4, fill=(255, 255, 255, 200))

    buf = io.BytesIO()
    img.convert("RGB").save(buf, format="PNG")
    return Response(content=buf.getvalue(), media_type="image/png", headers={"Cache-Control": "public, max-age=86400"})


@app.post("/api/tts")
async def api_tts(payload: TTSRequest):
    mp3_bytes, voice, from_cache = await synthesize_mp3(
        text=payload.text,
        profile_id=payload.profile_id,
        rate_offset=payload.rate_offset,
        pitch_offset=payload.pitch_offset,
    )
    return Response(
        content=mp3_bytes,
        media_type="audio/mpeg",
        headers={
            "X-Voice-Used": voice,
            "X-Cache": "HIT" if from_cache else "MISS",
            "Cache-Control": "no-store",
        },
    )


@app.post("/api/stt-tts")
async def api_stt_tts(
    audio: UploadFile = File(...),
    profile_id: str = Form(default="female_natural"),
    rate_offset: int = Form(default=0),
    pitch_offset: int = Form(default=0),
):
    wav_bytes = await audio.read()
    if not wav_bytes or len(wav_bytes) < 100:
        return Response(status_code=204)

    recognizer = sr.Recognizer()
    try:
        with sr.AudioFile(io.BytesIO(wav_bytes)) as source:
            audio_data = recognizer.record(source)
    except Exception as exc:
        raise HTTPException(
            status_code=400,
            detail=f"Định dạng âm thanh không hợp lệ (cần WAV PCM 16kHz mono): {exc}",
        ) from exc

    try:
        transcript = await asyncio.to_thread(
            recognizer.recognize_google,
            audio_data,
            language="vi-VN",
        )
    except sr.UnknownValueError:
        return Response(status_code=204)
    except sr.RequestError as exc:
        raise HTTPException(
            status_code=502,
            detail=f"Dịch vụ nhận diện giọng nói không phản hồi: {exc}",
        ) from exc

    clean_transcript = normalize_text(transcript)
    if not clean_transcript:
        return Response(status_code=204)

    mp3_bytes, voice, from_cache = await synthesize_mp3(
        text=clean_transcript,
        profile_id=profile_id,
        rate_offset=rate_offset,
        pitch_offset=pitch_offset,
    )

    quoted_transcript = urllib.parse.quote(clean_transcript, safe="")
    return Response(
        content=mp3_bytes,
        media_type="audio/mpeg",
        headers={
            "X-Transcript": quoted_transcript,
            "X-Voice-Used": voice,
            "X-Cache": "HIT" if from_cache else "MISS",
            "Cache-Control": "no-store",
        },
    )


def parse_github_owner_repo(repo_url: str) -> Optional[str]:
    """Extract 'owner/repo' from a GitHub HTTPS or SSH URL."""
    raw = (repo_url or "").strip()
    if not raw:
        return None
    m = re.search(r"github\.com[:/]([^/\s]+)/([^/\s]+?)(?:\.git|/.*)?$", raw, flags=re.IGNORECASE)
    if not m:
        return None
    owner, repo = m.group(1), m.group(2).rstrip("/")
    if not owner or not repo:
        return None
    return f"{owner}/{repo}"


def build_ipa_status_payload() -> dict:
    lan_ip = get_lan_ip()
    repo_url = IPA_REPO_FILE.read_text(encoding="utf-8").strip() if IPA_REPO_FILE.exists() else ""
    owner_repo = parse_github_owner_repo(repo_url)
    has_local = LOCAL_IPA_FILE.exists() and LOCAL_IPA_FILE.stat().st_size > 10_000
    size_mb = round(LOCAL_IPA_FILE.stat().st_size / (1024 * 1024), 2) if has_local else 0.0
    github_ipa_url = (
        f"https://github.com/{owner_repo}/releases/download/latest-ipa/VietAIVoice.ipa"
        if owner_repo
        else ""
    )
    actions_url = f"https://github.com/{owner_repo}/actions" if owner_repo else ""
    return {
        "has_local_ipa": has_local,
        "ipa_size_mb": size_mb,
        "lan_ipa_url": f"http://{lan_ip}:{ACTIVE_HTTP_PORT}/download/VietAIVoice.ipa",
        "repo_url": repo_url,
        "owner_repo": owner_repo or "",
        "github_ipa_url": github_ipa_url,
        "actions_url": actions_url,
    }


class IPASyncRequest(BaseModel):
    repo_url: Optional[str] = Field(default=None)


@app.get("/api/ipa-status")
async def api_ipa_status():
    return build_ipa_status_payload()


@app.post("/api/ipa-sync")
async def api_ipa_sync(payload: Optional[IPASyncRequest] = None):
    if payload and payload.repo_url is not None:
        cleaned = payload.repo_url.strip()
        if cleaned:
            owner_repo_check = parse_github_owner_repo(cleaned)
            if not owner_repo_check:
                raise HTTPException(
                    status_code=400,
                    detail="Link GitHub không hợp lệ. Ví dụ đúng: https://github.com/tenban/viet-ai-voice.git",
                )
            IPA_REPO_FILE.write_text(cleaned, encoding="utf-8")

    status = build_ipa_status_payload()
    github_url = status["github_ipa_url"]
    if not github_url:
        return {
            "ready": status["has_local_ipa"],
            "building": False,
            "message": "Chưa cấu hình link GitHub repository. Hãy dán link repo hoặc chạy push_to_github_build_ipa.bat.",
            **status,
        }

    try:
        async with httpx.AsyncClient(follow_redirects=True, timeout=25.0) as client:
            resp = await client.get(github_url)
    except Exception as exc:
        raise HTTPException(status_code=502, detail=f"Không thể kết nối GitHub Releases: {exc}") from exc

    if resp.status_code == 200 and len(resp.content) > 50_000:
        DIST_DIR.mkdir(parents=True, exist_ok=True)
        LOCAL_IPA_FILE.write_bytes(resp.content)
        updated = build_ipa_status_payload()
        return {
            "ready": True,
            "building": False,
            "source": "downloaded",
            "message": f"Đã tải thành công VietAIVoice.ipa ({updated['ipa_size_mb']} MB) về máy tính!",
            **updated,
        }

    if resp.status_code == 404:
        return {
            "ready": False,
            "building": True,
            "message": "GitHub Actions chưa xuất xong file VietAIVoice.ipa. Đợi khoảng 3–4 phút rồi bấm kiểm tra lại.",
            **status,
        }

    return {
        "ready": False,
        "building": False,
        "message": f"GitHub trả về mã HTTP {resp.status_code}. Kiểm tra lại repo đã để Public chưa.",
        **status,
    }


@app.get("/download/VietAIVoice.ipa")
async def download_ipa():
    if not LOCAL_IPA_FILE.exists():
        raise HTTPException(
            status_code=404,
            detail="Chưa có file VietAIVoice.ipa trên máy. Hãy chạy push_to_github_build_ipa.bat hoặc bấm 'Kiểm tra / Tải .IPA từ GitHub' trước.",
        )
    return FileResponse(
        path=str(LOCAL_IPA_FILE),
        media_type="application/octet-stream",
        filename="VietAIVoice.ipa",
    )


@app.get("/api/ios-zip")
async def api_ios_zip():
    """Bundle iOS SwiftUI project + GitHub Actions workflow + push script as ZIP."""
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, mode="w", compression=zipfile.ZIP_DEFLATED) as zf:
        ios_dir = BASE_DIR / "ios-app"
        if ios_dir.exists():
            for path in sorted(ios_dir.rglob("*")):
                if path.is_file():
                    zf.write(path, arcname=str(path.relative_to(BASE_DIR)).replace("\\", "/"))

        wf_dir = BASE_DIR / ".github" / "workflows"
        if wf_dir.exists():
            for path in sorted(wf_dir.rglob("*")):
                if path.is_file():
                    zf.write(path, arcname=str(path.relative_to(BASE_DIR)).replace("\\", "/"))

        for extra_name in ("push_to_github_build_ipa.bat", "README.md"):
            extra_path = BASE_DIR / extra_name
            if extra_path.exists():
                zf.write(extra_path, arcname=extra_name)

    return Response(
        content=buf.getvalue(),
        media_type="application/zip",
        headers={
            "Content-Disposition": 'attachment; filename="VietAIVoice-iOS-IPA-Builder.zip"',
            "Cache-Control": "no-store",
        },
    )


PUBLIC_DIR.mkdir(parents=True, exist_ok=True)
app.mount("/", StaticFiles(directory=str(PUBLIC_DIR), html=True), name="static")


async def run_dual_servers():
    global ACTIVE_HTTP_PORT, ACTIVE_HTTPS_PORT
    lan_ip = get_lan_ip()
    has_ssl = ensure_ssl_cert(lan_ip)

    ACTIVE_HTTP_PORT = find_free_port(HTTP_PORT)
    ACTIVE_HTTPS_PORT = find_free_port(HTTPS_PORT)
    if ACTIVE_HTTPS_PORT == ACTIVE_HTTP_PORT:
        ACTIVE_HTTPS_PORT = find_free_port(ACTIVE_HTTPS_PORT + 1)

    print("=" * 68)
    print("  VietAI Voice Changer — Đổi Giọng AI Nam/Nữ Tiếng Việt")
    print("=" * 68)
    print(f"  [PC / Chrome / Edge]      : http://localhost:{ACTIVE_HTTP_PORT}")
    print(f"  [API cho App iOS (.ipa)]  : http://{lan_ip}:{ACTIVE_HTTP_PORT}")
    if has_ssl:
        print(f"  [iPhone Safari / PWA]     : https://{lan_ip}:{ACTIVE_HTTPS_PORT}")
        print("\n  * Lần đầu mở HTTPS trên iPhone, chọn 'Chi tiết' -> 'Truy cập trang web'")
        print("    để cấp quyền Micro cho trình duyệt Safari.")
    print("\n  Nhấn Ctrl+C để dừng server.")
    print("=" * 68)

    http_config = uvicorn.Config(
        app,
        host="0.0.0.0",
        port=ACTIVE_HTTP_PORT,
        log_level="warning",
        access_log=False,
    )
    http_server = NoSignalUvicornServer(http_config)
    managed_servers = [http_server]

    if has_ssl:
        https_config = uvicorn.Config(
            app,
            host="0.0.0.0",
            port=ACTIVE_HTTPS_PORT,
            ssl_certfile=str(CERT_FILE),
            ssl_keyfile=str(KEY_FILE),
            log_level="warning",
            access_log=False,
        )
        https_server = NoSignalUvicornServer(https_config)
        managed_servers.append(https_server)

    def _request_shutdown(_signum, _frame):
        for srv in managed_servers:
            srv.should_exit = True

    signal.signal(signal.SIGINT, _request_shutdown)
    if hasattr(signal, "SIGTERM"):
        signal.signal(signal.SIGTERM, _request_shutdown)

    await asyncio.gather(*(srv.serve() for srv in managed_servers))


if __name__ == "__main__":
    try:
        asyncio.run(run_dual_servers())
    except KeyboardInterrupt:
        print("\nĐã tắt VietAI Voice Changer server.")
