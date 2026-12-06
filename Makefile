export TARGET = iphone:clang:latest:15.0
export ARCHS = arm64
export FINALPACKAGE = 1
export THEOS_PACKAGE_SCHEME = rootless

THEOS_PACKAGE_DIR = packages
TWEAK_NAME = ExodusOverlay

ExodusOverlay_FILES = Sources/Tweak.m
ExodusOverlay_CFLAGS = -fobjc-arc -Wall -Wextra -Wno-unused-parameter -Werror=return-type
ExodusOverlay_FRAMEWORKS = Foundation UIKit WebKit LocalAuthentication Security
ExodusOverlay_LDFLAGS += -Wl,-install_name,@rpath/ExodusOverlay.dylib

include $(THEOS)/makefiles/common.mk
include $(THEOS_MAKE_PATH)/tweak.mk
