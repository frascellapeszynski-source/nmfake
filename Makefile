TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

# ---------------- App（桌面图标） ----------------
APPLICATION_NAME = NMFakeApp
NMFakeApp_FILES = app/main.m
NMFakeApp_FRAMEWORKS = UIKit Foundation WebKit
NMFakeApp_CFLAGS = -fobjc-arc
NMFakeApp_INSTALL_PATH = /Applications
NMFakeApp_CODESIGN_FLAGS = -Sapp.entitlements

include $(THEOS_MAKE_PATH)/application.mk

# ---------------- Tweak（注入 PayPal：指纹伪装） ----------------
TWEAK_NAME = NMFake
NMFake_FILES = Tweak.x
NMFake_CFLAGS = -fobjc-arc
NMFake_FRAMEWORKS = UIKit Foundation AdSupport CoreTelephony WebKit

include $(THEOS_MAKE_PATH)/tweak.mk

# ---------------- Tweak（注入 PayPal：RASP 反越狱检测绕过） ----------------
TWEAK_NAME = AntiRASP
AntiRASP_FILES = AntiRASP.x
AntiRASP_CFLAGS = -fobjc-arc
AntiRASP_FRAMEWORKS = UIKit Foundation

include $(THEOS_MAKE_PATH)/tweak.mk

# ---------------- Tweak（注入 SpringBoard，提供飞行模式切换） ----------------
TWEAK_NAME = NMFakeAirplane
NMFakeAirplane_FILES = AirplaneTweak.x
NMFakeAirplane_CFLAGS = -fobjc-arc
NMFakeAirplane_FRAMEWORKS = UIKit Foundation

include $(THEOS_MAKE_PATH)/tweak.mk

# ---------------- 打包 ----------------
after-install::
	install.exec "killall -9 SpringBoard 2>/dev/null || true"
