TARGET := iphone:clang:15.6:15.0
INSTALL_TARGET_PROCESSES = SpringBoard CarPlayApp
ARCHS = arm64
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = SuperFadilpro

SuperFadilpro_FILES = Tweak.x LSDashboardController.m LSSpeedBubbleController.m LSVoiceCommandManager.m
SuperFadilpro_CFLAGS = -fobjc-arc -Os -Wall -Wno-deprecated-declarations -Wno-unused-variable -Wno-nullability-completeness
SuperFadilpro_FRAMEWORKS = UIKit CoreGraphics QuartzCore Foundation CoreLocation Speech AVFoundation AudioToolbox
SuperFadilpro_PRIVATE_FRAMEWORKS = FrontBoard FrontBoardServices SpringBoard

include $(THEOS_MAKE_PATH)/tweak.mk

after-install::
	install.exec "sbreload || killall -9 SpringBoard"
