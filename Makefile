TARGET := iphone:clang:15.6:15.0
INSTALL_TARGET_PROCESSES = SpringBoard
ARCHS = arm64
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = LiteSplitCB

LiteSplitCB_FILES = Tweak.x LSSplitController.m LSSpeedBubbleController.m LSVoiceCommandManager.m
LiteSplitCB_CFLAGS = -fobjc-arc -Os -Wall -Wno-deprecated-declarations -Wno-unused-variable
LiteSplitCB_FRAMEWORKS = UIKit CoreGraphics QuartzCore Foundation CoreLocation Speech AVFoundation AudioToolbox
LiteSplitCB_PRIVATE_FRAMEWORKS = FrontBoard FrontBoardServices SpringBoard

include $(THEOS_MAKE_PATH)/tweak.mk

after-install::
	install.exec "sbreload || killall -9 SpringBoard"
