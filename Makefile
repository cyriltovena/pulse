BLOOD ?= $(HOME)/.blood/bin/blood
ICON_BLOOD = $(if $(findstring /,$(BLOOD)),$(abspath $(BLOOD)),$(BLOOD))
export MACOSX_DEPLOYMENT_TARGET = 15.0
export BLOOD_CPU = generic
APP = build/Pulse.app/Contents
BIN = $(APP)/MacOS/Pulse
BLOOD_FLAGS = --release --lto full
BLOOD_SOURCES = $(wildcard *.blood) package.lock
TEST_HEADERS = $(wildcard tests/*.h) build/pulse.h
NOTICES = third-party/blood/LICENSE third-party/blood/THIRD-PARTY-NOTICES.md third-party/blood/UNICODE-LICENSE.txt
CLANG = xcrun clang -Wall -Wextra -O2 -fobjc-arc -arch arm64 -arch x86_64 -mmacosx-version-min=15.0 -Ibuild
LIBS = build/libpulse.dylib -Wl,-rpath,@loader_path -framework AppKit -framework IOKit -framework QuartzCore -framework ServiceManagement -lcurl

.PHONY: all test test-updates test-update-quit run capture demo release
all: $(BIN)

# The test harness calls the same Blood classes through the native ABI.
build/lib%.dylib build/%.h: %.blood $(BLOOD_SOURCES) Makefile
	mkdir -p build/arm64 build/x86_64
	$(BLOOD) build $* $(BLOOD_FLAGS) --target macos-arm64 --emit cdylib --emit-header build/$*.h -o build/arm64/lib$*.dylib
	$(BLOOD) build $* $(BLOOD_FLAGS) --target macos-x64 --emit cdylib --emit-header build/x86_64/$*.h -o build/x86_64/lib$*.dylib
	cmp build/$*.h build/x86_64/$*.h
	lipo -create build/arm64/lib$*.dylib build/x86_64/lib$*.dylib -output build/lib$*.dylib
	codesign --force --sign - build/lib$*.dylib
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
	$(BLOOD) build pulse.main $(BLOOD_FLAGS) --target macos-arm64 -o build/Pulse-arm64
	$(BLOOD) build pulse.main $(BLOOD_FLAGS) --target macos-x64 -o build/Pulse-x86_64
	lipo -create build/Pulse-arm64 build/Pulse-x86_64 -output $@
	codesign --force --sign - build/Pulse.app
	codesign --verify --strict build/Pulse.app

build/PulseTests: Makefile tests/Tests.m $(TEST_HEADERS) build/libpulse.dylib build/Pulse-heart.png build/Pulse-liquid.png
	$(CLANG) tests/Tests.m $(LIBS) -o $@

capture: build/PulseTests
	build/PulseTests --capture

demo: build/PulseTests
	mkdir -p build/demo
	PULSE_CAPTURE_DIR=build/demo build/PulseTests --demo

test: all build/PulseTests test-update-quit
	$(BLOOD) test
	$(BIN) --version
	$(BIN) --sample
	build/PulseTests

# AppKit exits each test host. All provider operations use offline fixtures.
test-update-quit: build/PulseTests
	build/PulseTests --update-quit retry
	build/PulseTests --update-quit cancel
	build/PulseTests --update-quit inspect
	build/PulseTests --update-quit failure

# Keep public HTTPS requests out of the default test suite.
test-updates: build/PulseTests test-update-quit
	mkdir -p build/updates
	PULSE_CAPTURE_DIR=build/updates build/PulseTests --updates
	PULSE_CAPTURE_DIR=build/updates build/PulseTests --live-updates

release: test
	/usr/bin/python3 scripts/package.py

run: all
	open build/Pulse.app
