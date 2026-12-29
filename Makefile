TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME = rootless
INSTALL_TARGET_PROCESSES = SpringBoard CarPlay

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = CarPlayVN
CarPlayVN_FILES = src/Fixups.c src/Utilities.m src/Preferences.m src/AudioAndGreeting.m src/SpeedBubble.m src/QROverlay.m src/CarplayWindow.m src/CarPlayHooks.m src/SpringBoardHooks.m src/AppHooks.m src/Tweak.m
CarPlayVN_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-unused-function -Wno-unguarded-availability-new
CarPlayVN_LDFLAGS = -Wl,-no_data_const
CarPlayVN_FRAMEWORKS = UIKit Foundation CoreLocation AVFoundation AudioToolbox CoreImage

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += prefs
include $(THEOS_MAKE_PATH)/aggregate.mk

before-package::
	$(ECHO_NOTHING)for f in $(THEOS_STAGING_DIR)/var/jb/Library/MobileSubstrate/DynamicLibraries/CarPlayVN.dylib $(THEOS_STAGING_DIR)/var/jb/Library/PreferenceBundles/CarPlayVNPrefs.bundle/CarPlayVNPrefs $(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/CarPlayVN.dylib $(THEOS_STAGING_DIR)/Library/PreferenceBundles/CarPlayVNPrefs.bundle/CarPlayVNPrefs; do if [ -f "$$f" ]; then python3 tools/fix_arm64e.py "$$f" && CODESIGN_ALLOCATE="$(TARGET_CODESIGN_ALLOCATE)" $(TARGET_CODESIGN) -S "$$f"; fi; done$(ECHO_END)
