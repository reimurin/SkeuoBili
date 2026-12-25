THEOS       ?= $(HOME)/theos
SDK         := $(if $(wildcard $(THEOS)/sdks/iPhoneOS6.1.sdk),$(THEOS)/sdks/iPhoneOS6.1.sdk,$(THEOS)/sdks/iPhoneOS9.3.sdk)
CLANG       := $(THEOS)/toolchain/linux/iphone/bin/clang
LDID        := $(THEOS)/bin/ldid
BUILD_DIR   ?= ../build/app
APP_BUNDLE  := $(BUILD_DIR)/SkeuoBili.app

SRCS := \
	main.m \
	AppDelegate.m \
	Theme/SBTheme.m \
	Services/SBSettings.m \
	Services/SBCoreClient.m \
	Services/SBImageLoader.m \
	Views/SBVideoCell.m \
	Views/SBDanmakuView.m \
	Views/SBQRCodeView.m \
	Controllers/SBHomeViewController.m \
	Controllers/SBSearchViewController.m \
	Controllers/SBDetailViewController.m \
	Controllers/SBCacheSelectViewController.m \
	Controllers/SBCacheViewController.m \
	Controllers/SBHistoryViewController.m \
	Controllers/SBLoginViewController.m \
	Controllers/SBMeViewController.m \
	Controllers/SBSettingsViewController.m

COMMON_FLAGS := \
	-target armv7-apple-ios6.0 \
	-isysroot $(SDK) \
	-miphoneos-version-min=6.0 \
	-O2 \
	-Wno-deprecated-declarations \
	-I.

CFLAGS := $(COMMON_FLAGS) -fobjc-arc -ObjC -Wall -Wextra -Wno-unused-parameter

LDFLAGS := \
	-target armv7-apple-ios6.0 \
	-isysroot $(SDK) \
	-miphoneos-version-min=6.0 \
	-B$(THEOS)/toolchain/linux/iphone/bin \
	-framework Foundation \
	-framework UIKit \
	-framework CoreGraphics \
	-framework QuartzCore \
	-framework AVFoundation \
	-framework CoreMedia \
	-framework AudioToolbox \
	-framework MediaPlayer \
	-lobjc

OBJS := $(SRCS:.m=.o)
MEM_OBJ := $(BUILD_DIR)/mem_compat.o

.PHONY: all clean

all: $(APP_BUNDLE)/SkeuoBili

%.o: %.m
	$(CLANG) $(CFLAGS) -c "$<" -o "$@"

$(MEM_OBJ): mem_compat.c
	mkdir -p "$(BUILD_DIR)"
	$(CLANG) $(COMMON_FLAGS) -fno-builtin -c "$<" -o "$@"

$(APP_BUNDLE)/SkeuoBili: $(OBJS) $(MEM_OBJ) Info.plist
	mkdir -p "$(APP_BUNDLE)"
	$(CLANG) $(OBJS) $(MEM_OBJ) $(LDFLAGS) -o "$@"
	cp Info.plist "$(APP_BUNDLE)/Info.plist"
	cp Resources/*.png "$(APP_BUNDLE)/"
	$(LDID) -S "$@"
	rm -f $(OBJS)
	@echo "Built and signed: $(APP_BUNDLE)"

clean:
	rm -rf "$(BUILD_DIR)"
