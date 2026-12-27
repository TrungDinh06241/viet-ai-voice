TARGET := iphone:clang:latest:16.0
ARCHS := arm64

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = VietAIVoice

VietAIVoice_FILES = Sources/Models.swift Sources/VoiceDSP.swift Sources/LiveAIVoiceEngine.swift Sources/ContentView.swift Sources/AIVoiceChangerApp.swift
VietAIVoice_SWIFTFLAGS = -parse-as-library
VietAIVoice_FRAMEWORKS = UIKit Foundation SwiftUI AVFoundation Speech Combine

include $(THEOS_MAKE_PATH)/application.mk
