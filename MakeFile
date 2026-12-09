TARGET := iphone:clang:latest:14.0
ARCHS := arm64

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = UI
UI_FILES = UI.m
UI_FRAMEWORKS = UIKit Foundation
UI_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/library.mk
