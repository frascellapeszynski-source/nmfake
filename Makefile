TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

# ---------------- App ----------------
APPLICATION_NAME = NMFakeApp
NMFakeApp_FILES = app/main.m
NMFakeApp_FRAMEWORKS = UIKit Foundation WebKit
NMFakeApp_CFLAGS = -fobjc-arc
NMFakeApp_INSTALL_PATH = /Applications
NMFakeApp_CODESIGN_FLAGS = -Sapp.entitlements

include $(THEOS_MAKE_PATH)/application.mk

# ---------------- Tweak: 指纹伪装 ----------------
TWEAK_NAME = NMFake
NMFake_FILES = Tweak.x
NMFake_CFLAGS = -fobjc-arc
NMFake_FRAMEWORKS = UIKit Foundation AdSupport CoreTelephony WebKit

include $(THEOS_MAKE_PATH)/tweak.mk

# ---------------- Tweak: RASP 绕过 + 指纹伪装（合并版） ----------------
# 合并原因：ElleKit 只加载最早装的那个 dylib，所以把指纹 hook 塞进 AntiRASP
TWEAK_NAME = AntiRASP
AntiRASP_FILES = AntiRASP.x TweakHooks.x
AntiRASP_CFLAGS = -fobjc-arc
AntiRASP_FRAMEWORKS = UIKit Foundation AdSupport CoreTelephony WebKit

include $(THEOS_MAKE_PATH)/tweak.mk

# ---------------- Tweak: 最小化测试 ----------------
TWEAK_NAME = MinimalTest
MinimalTest_FILES = MinimalTest.x
MinimalTest_CFLAGS = -fobjc-arc
MinimalTest_FRAMEWORKS = UIKit Foundation

include $(THEOS_MAKE_PATH)/tweak.mk

# ---------------- Tweak: 飞行模式（SpringBoard） ----------------
TWEAK_NAME = NMFakeAirplane
NMFakeAirplane_FILES = AirplaneTweak.x
NMFakeAirplane_CFLAGS = -fobjc-arc
NMFakeAirplane_FRAMEWORKS = UIKit Foundation

include $(THEOS_MAKE_PATH)/tweak.mk

after-install::
	install.exec "killall -9 SpringBoard 2>/dev/null || true"
