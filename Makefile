BLOOD ?= $(HOME)/.blood/bin/blood
APP = build/Pulse.app/Contents
BIN = $(APP)/MacOS/Pulse
SOURCES = Menu.m Dashboard.m Rows.m Monitor.m StopPanel.m Traffic.m ProcessView.m
HEADERS = $(SOURCES:.m=.h) GPU.h Docker.h Style.h Chart.h Cores.h Timeline.h Ports.h ProcessTarget.h AppKitBridge.h build/pulse.h
NOTICES = third-party/blood/LICENSE third-party/blood/THIRD-PARTY-NOTICES.md third-party/blood/UNICODE-LICENSE.txt
CLANG = xcrun clang -Wall -Wextra -O2 -fobjc-arc -arch arm64 -mmacosx-version-min=15.0 -Ibuild
LIBS = build/libpulse.a -framework AppKit -framework IOKit -framework QuartzCore -framework ServiceManagement -lcurl

.PHONY: all test run capture demo release
all: $(BIN)

build/lib%.a build/%.h: %.blood $(wildcard *.blood) package.lock Makefile
	mkdir -p build
	$(BLOOD) build $* --release --emit staticlib --emit-header build/$*.h -o build/lib$*.a
	@# Blood preserves timestamps when its output bytes match the cache.
	touch -c build/lib$*.a build/$*.h

build/%-heart.png build/%-liquid.png build/%.icns: Makefile Icon.m Heart.metal Liquid.metal
	mkdir -p build/Pulse.iconset
	$(CLANG) Icon.m -framework AppKit -framework Metal -o build/icon
	build/icon
	iconutil -c icns build/Pulse.iconset

$(BIN): Makefile main.m $(SOURCES) $(HEADERS) build/libpulse.a Info.plist LICENSE $(NOTICES) build/Pulse.icns build/Pulse-heart.png build/Pulse-liquid.png
	mkdir -p $(APP)/MacOS $(APP)/Resources/Licenses/blood
	cp Info.plist $(APP)/
	cp build/Pulse.icns build/Pulse-heart.png build/Pulse-liquid.png $(APP)/Resources/
	cp LICENSE $(APP)/Resources/Licenses/
	cp $(NOTICES) $(APP)/Resources/Licenses/blood/
	$(CLANG) -Wl,-dead_strip main.m $(SOURCES) $(LIBS) -o $@
	codesign --force --sign - build/Pulse.app
	codesign --verify --strict build/Pulse.app

build/PulseTests: Makefile Tests.m tests/SDK.h tests/Engine.h $(SOURCES) $(HEADERS) build/libpulse.a build/Pulse-heart.png build/Pulse-liquid.png
	$(CLANG) Tests.m $(SOURCES) $(LIBS) -o $@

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
