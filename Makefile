ifeq ($(ROOTLESS),1)
THEOS_PACKAGE_SCHEME=rootless
else ifeq ($(ROOTHIDE),1)
THEOS_PACKAGE_SCHEME=roothide
endif

DEBUG=0
FINALPACKAGE=1
ARCHS = arm64
PACKAGE_VERSION = 3.0.34
TARGET := iphone:clang:16.5:13.0

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = YTLite
$(TWEAK_NAME)_FRAMEWORKS = UIKit Foundation Photos Security SystemConfiguration AVFoundation CoreMedia CoreGraphics QuartzCore
$(TWEAK_NAME)_CFLAGS = -fobjc-arc -DTWEAK_VERSION=$(PACKAGE_VERSION)
$(TWEAK_NAME)_CFLAGS += -I$(CURDIR)
$(TWEAK_NAME)_FILES = $(wildcard *.x Utils/*.m)
$(TWEAK_NAME)_FILES += CommentReplies/CommentReplies.x

include $(THEOS_MAKE_PATH)/tweak.mk

after-stage::
	install -d "$(THEOS_STAGING_DIR)$(THEOS_PACKAGE_INSTALL_PREFIX)/usr/share/doc/com.dvntm.ytlite"
	install -m 644 LICENSE LICENSE.YTLite LICENSE.Reachability LICENSE.YouTube-X "$(THEOS_STAGING_DIR)$(THEOS_PACKAGE_INSTALL_PREFIX)/usr/share/doc/com.dvntm.ytlite/"
	install -m 644 CommentReplies/LICENSE "$(THEOS_STAGING_DIR)$(THEOS_PACKAGE_INSTALL_PREFIX)/usr/share/doc/com.dvntm.ytlite/LICENSE.CommentReplies"
