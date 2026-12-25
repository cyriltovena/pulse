BLOOD ?= $(HOME)/.blood/bin/blood
ICON_BLOOD = $(if $(findstring /,$(BLOOD)),$(abspath $(BLOOD)),$(BLOOD))
export MACOSX_DEPLOYMENT_TARGET = 15.0
APP = build/Pulse.app/Contents
BIN = $(APP)/MacOS/Pulse
BLOOD_SOURCES = $(wildcard *.blood) package.lock
HEADERS = Menu.h GPU.h Docker.h Traffic.h Monitor.h StopPanel.h ProcessView.h Rows.h Dashboard.h Style.h Chart.h Cores.h Timeline.h Ports.h ProcessTarget.h AppKitBridge.h build/pulse.h
NOTICES = third-party/blood/LICENSE third-party/blood/THIRD-PARTY-NOTICES.md third-party/blood/UNICODE-LICENSE.txt
CLANG = xcrun clang -Wall -Wextra -O2 -fobjc-arc -arch arm64 -mmacosx-version-min=15.0 -Ibuild
LIBS = build/libpulse.dylib -Wl,-rpath,@loader_path -framework AppKit -framework IOKit -framework QuartzCore -framework ServiceManagement -lcurl

.PHONY: all test run capture demo release
all: $(BIN)

# The test harness calls the same Blood classes through the native ABI.
build/lib%.dylib build/%.h: %.blood $(BLOOD_SOURCES) Makefile
	mkdir -p build
	$(BLOOD) build $* --release --emit cdylib --emit-header build/$*.h -o build/lib$*.dylib
	@# Blood preserves timestamps when its output bytes match the cache.
	touch -c build/lib$*.dylib build/$*.h

build/%-heart.png build/%-liquid.png build/%.icns: Makefile $(wildcard tools/icon/*.blood) Heart.metal Liquid.metal
	mkdir -p build/Pulse.iconset
	cd tools/icon && $(ICON_BLOOD) build icon.main --release -o ../../build/icon
	build/icon
	iconutil -c icns build/Pulse.iconset

$(BIN): Makefile $(BLOOD_SOURCES) Info.plist LICENSE $(NOTICES) build/Pulse.icns build/Pulse-heart.png build/Pulse-liquid.png
	mkdir -p $(APP)/MacOS $(APP)/Resources/Licenses/blood
	cp Info.plist $(APP)/
	cp build/Pulse.icns build/Pulse-heart.png build/Pulse-liquid.png $(APP)/Resources/
	cp LICENSE $(APP)/Resources/Licenses/
	cp $(NOTICES) $(APP)/Resources/Licenses/blood/
	$(BLOOD) build pulse.main --release -o $@
	codesign --force --sign - build/Pulse.app
	codesign --verify --strict build/Pulse.app

build/PulseTests: Makefile Tests.m tests/SDK.h tests/Engine.h $(HEADERS) build/libpulse.dylib build/Pulse-heart.png build/Pulse-liquid.png
	$(CLANG) Tests.m $(LIBS) -o $@

capture: build/PulseTests
	build/PulseTests --capture

demo: build/PulseTests
	mkdir -p build/demo
	PULSE_CAPTURE_DIR=build/demo build/PulseTests --demo

test: all build/PulseTests
	$(BLOOD) test
	$(BIN) --version
	$(BIN) --sample
	build/PulseTests

release: test
	/usr/bin/python3 scripts/package.py

run: all
	open build/Pulse.app
