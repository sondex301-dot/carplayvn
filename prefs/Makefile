TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = CarPlayVNPrefs
CarPlayVNPrefs_FILES = ../src/Fixups.c Prefs.m ../src/Preferences.m
CarPlayVNPrefs_INSTALL_PATH = /Library/PreferenceBundles
CarPlayVNPrefs_FRAMEWORKS = UIKit Foundation
CarPlayVNPrefs_PRIVATE_FRAMEWORKS = Preferences
CarPlayVNPrefs_CFLAGS = -fobjc-arc -Wno-deprecated-declarations
CarPlayVNPrefs_LDFLAGS = -Wl,-no_data_const

include $(THEOS_MAKE_PATH)/bundle.mk

internal-stage::
	$(ECHO_NOTHING)mkdir -p $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences$(ECHO_END)
	$(ECHO_NOTHING)cp entry.plist $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/CarPlayVNPrefs.plist$(ECHO_END)
