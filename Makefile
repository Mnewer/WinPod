# WinPod: build an iOS 4.2.1 armv6 app on a current Mac.
# See docs/build-log.md for how each piece was found.
#
#   make toolchain   build ld64 (cctools-port) into toolchain/cctools   (once)
#   make stubs       link stubs from the iPod's dyld cache               (once)
#   make             build build/WinPod.app
#   make install     copy to the iPod over USB SSH and refresh the home screen
#   make kiosk       build the SpringBoard tweak that keeps WinPod in front
#   make install-kiosk  copy it to the iPod and restart SpringBoard (needs MobileSubstrate)
#
# Needs: Xcode (any recent), python3, and toolchain/ios421/dyld_shared_cache_armv6
# taken from your own iPod2,1 4.2.1 firmware (see docs/build-log.md).

TOOLCHAIN := toolchain
LD        := $(TOOLCHAIN)/cctools/bin/arm-apple-darwin11-ld
CACHE     := $(TOOLCHAIN)/ios421/dyld_shared_cache_armv6
STUBS     := $(TOOLCHAIN)/stubs
SDK       := $(shell xcrun --sdk iphoneos --show-sdk-path)
LDID      ?= ldid
SSH_CFG   := tools/ssh_config

TARGET    := armv6-apple-ios4.2
# MRC, not ARC: ARC needs the iOS 5 runtime. No selector stubs: they need a newer libobjc.
CFLAGS    := -target $(TARGET) -isysroot $(SDK) -Os -fno-objc-arc -fno-objc-msgsend-selector-stubs \
             -Wall -Wno-incompatible-sysroot -Wno-unused-command-line-argument
FRAMEWORKS := UIKit Foundation CoreFoundation CoreGraphics QuartzCore AudioToolbox AVFoundation
# libgcc_s: 64-bit int <-> double helpers (___floatdidf ...) that armv6 code calls.
STUB_IMAGES := /usr/lib/libSystem.B.dylib /usr/lib/libobjc.A.dylib /usr/lib/libgcc_s.1.dylib \
               $(foreach f,$(FRAMEWORKS),/System/Library/Frameworks/$(f).framework/$(f))

APP       := build/WinPod.app
SRCS      := $(wildcard src/*.m src/*.c)
OBJS      := $(patsubst src/%,build/obj/%.o,$(SRCS)) build/obj/start.o

all: $(APP)

# private/ is git-ignored: Winamp assets may not be redistributed. Optional files:
#   private/Icon.png  57x57 app icon (without it iOS shows a blank icon)
#   private/demo.mp3  intro played once at launch, copied into the app as intro.mp3
$(APP): build/WinPod res/Info.plist $(wildcard private/Icon.png private/demo.mp3)
	mkdir -p $@
	cp build/WinPod res/Info.plist $@/
	if [ -f private/Icon.png ]; then cp private/Icon.png $@/Icon.png; fi
	if [ -f private/demo.mp3 ]; then cp private/demo.mp3 $@/intro.mp3; fi
	$(LDID) -S $@/WinPod

build/WinPod: $(OBJS) | $(STUBS)
	$(LD) -arch armv6 -ios_version_min 4.2 -e start -dead_strip $(OBJS) \
	  -F$(STUBS)/System/Library/Frameworks $(foreach f,$(FRAMEWORKS),-framework $(f)) \
	  $(STUBS)/usr/lib/libSystem.B.dylib $(STUBS)/usr/lib/libobjc.A.dylib $(STUBS)/usr/lib/libgcc_s.1.dylib -o $@

build/obj/%.o: src/%
	mkdir -p $(dir $@)
	xcrun clang $(CFLAGS) -c $< -o $@

build/obj/start.o: tools/start.s
	mkdir -p $(dir $@)
	xcrun clang -target $(TARGET) -Wno-incompatible-sysroot -c $< -o $@

stubs: $(STUBS)
$(STUBS): $(CACHE) tools/make_stubs.py tools/dsc_exports.py
	python3 -I tools/make_stubs.py $(CACHE) $(LD) $(STUBS) $(STUB_IMAGES)

toolchain: $(LD)
$(LD):
	git clone --depth 1 https://github.com/tpoechtrager/cctools-port.git $(TOOLCHAIN)/cctools-port
	cd $(TOOLCHAIN)/cctools-port/cctools && ./configure --prefix=$(abspath $(TOOLCHAIN))/cctools \
	  --target=arm-apple-darwin11 && $(MAKE) -j4 && $(MAKE) install

# scp -O: the iPod's old sftp-server cannot do the path expansion modern scp needs.
install: $(APP)
	scp -O -F $(SSH_CFG) -r $(APP) ipod:/Applications/
	ssh -F $(SSH_CFG) ipod 'chmod 755 /Applications/WinPod.app/WinPod && su mobile -c uicache'

# Kiosk tweak: a dylib MobileSubstrate loads into SpringBoard. Hooks use the ObjC runtime,
# so it links only Foundation, CoreFoundation, libobjc and libSystem, not CydiaSubstrate.
KIOSK     := build/WinPodKiosk.dylib
KIOSK_DIR := /Library/MobileSubstrate/DynamicLibraries
kiosk: $(KIOSK)
$(KIOSK): kiosk/WinPodKiosk.m | $(STUBS)
	mkdir -p build/obj
	xcrun clang $(CFLAGS) -c $< -o build/obj/WinPodKiosk.o
	$(LD) -arch armv6 -ios_version_min 4.2 -dylib -install_name $(KIOSK_DIR)/WinPodKiosk.dylib \
	  build/obj/WinPodKiosk.o -F$(STUBS)/System/Library/Frameworks -framework Foundation -framework CoreFoundation \
	  $(STUBS)/usr/lib/libSystem.B.dylib $(STUBS)/usr/lib/libobjc.A.dylib -o $@
	$(LDID) -S $@

# Kill switch: ssh ipod touch /var/mobile/Media/WinPod/kiosk-off  (no respring needed)
install-kiosk: $(KIOSK)
	scp -O -F $(SSH_CFG) $(KIOSK) kiosk/WinPodKiosk.plist ipod:$(KIOSK_DIR)/
	ssh -F $(SSH_CFG) ipod 'chmod 755 $(KIOSK_DIR)/WinPodKiosk.dylib && killall SpringBoard'

# Host checks on the Mac: EQ and preset tests, and a PNG of the skin windows.
HOSTCC := xcrun clang -O2 -Wall
HOSTFW := -framework CoreGraphics -framework ImageIO -framework CoreFoundation
SKIN   ?= private/skins/base
test:
	mkdir -p build
	$(HOSTCC) tests/eq_test.c src/eq.c -o build/eq_test && build/eq_test
	$(HOSTCC) tests/eq_presets_test.c src/eq_presets.c -o build/eq_presets_test && build/eq_presets_test
	$(HOSTCC) tests/vis_test.c src/vis.c -o build/vis_test && build/vis_test
preview:
	mkdir -p build
	$(HOSTCC) tools/skin_preview.c src/skin.c src/bmp.c src/vis.c $(HOSTFW) -o build/skin_preview
	build/skin_preview $(SKIN) build/preview.png

clean:
	rm -rf build

.PHONY: all stubs toolchain install kiosk install-kiosk test preview clean
