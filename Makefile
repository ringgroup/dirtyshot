SHELL := /bin/bash
ARCH := $(shell uname -m)
export MACOSX_DEPLOYMENT_TARGET := 15.0
BIN := .build/DirtyShot
ARCHIVE := .build/DirtyShot-$(ARCH).zip
LIB := .build/libdirtyshot_core.a
SOURCES := $(wildcard Sources/*.swift)
# Some Command Line Tools upgrades leave two definitions of SwiftBridging.
# In that case hide the older map only for this compiler invocation.
MAPS := /Library/Developer/CommandLineTools/usr/include/swift
ifneq ($(and $(wildcard $(MAPS)/module.modulemap),$(wildcard $(MAPS)/bridging.modulemap)),)
ifeq ($(shell grep -l '^module SwiftBridging' $(MAPS)/{module,bridging}.modulemap | wc -l | tr -d ' '),2)
VFS := $(abspath .build/compat.yaml)
COMPAT := -vfsoverlay "$(VFS)" -Xcc -ivfsoverlay -Xcc "$(VFS)"
endif
endif
SWIFT_FLAGS := $(COMPAT) -swift-version 5 -target $(ARCH)-apple-macosx15.0 -module-cache-path .build/swift -import-objc-header Core/Bridge.h -parse-as-library -whole-module-optimization
RUST_FLAGS := --edition=2021 -O
SIGN_IDENTITY ?= -

.PHONY: all test run zip dmg clean
all: $(ARCHIVE)

.build:
	mkdir -p .build

.build/compat.yaml: | .build
	touch .build/empty.modulemap
	printf '{"version":0,"roots":[{"type":"file","name":"$(MAPS)/module.modulemap","external-contents":"%s/.build/empty.modulemap"}]}' "$$PWD" > $@

$(LIB): Core/lib.rs | .build
	rustc $(RUST_FLAGS) --crate-type staticlib --crate-name dirtyshot_core -C panic=abort $< -o $@

.build/DirtyShot.icns: Tools/Icon.swift Sources/Brand.swift | .build .build/compat.yaml
	swiftc $(COMPAT) -target $(ARCH)-apple-macosx15.0 -module-cache-path .build/swift -parse-as-library $^ -o .build/icon
	.build/icon
	test -s $@

$(BIN): $(SOURCES) Core/Bridge.h $(LIB) Makefile
	swiftc $(SWIFT_FLAGS) -O $(SOURCES) $(LIB) -Xlinker -dead_strip -o $@

# File providers can attach Finder metadata to a bundle in Documents.
# Sign and archive in a fresh staging directory on a local volume instead.
$(ARCHIVE): $(BIN) Info.plist .build/DirtyShot.icns LICENSE
	@set -eu; \
	stage=$$(mktemp -d "$${TMPDIR:-/tmp}/dirtyshot.XXXXXXXX"); \
	trap 'rm -rf "$$stage"' EXIT; \
	app="$$stage/DirtyShot.app"; \
	mkdir -p "$$app/Contents/MacOS" "$$app/Contents/Resources"; \
	cp -X Info.plist "$$app/Contents/"; \
	cp -X .build/DirtyShot.icns LICENSE "$$app/Contents/Resources/"; \
	cp -X $(BIN) "$$app/Contents/MacOS/"; \
	codesign --force --options runtime --sign "$(SIGN_IDENTITY)" "$$app"; \
	codesign --verify --strict "$$app"; \
	ditto -c -k --keepParent --norsrc "$$app" "$$stage/DirtyShot.zip"; \
	mv "$$stage/DirtyShot.zip" "$@"

test: $(LIB) | .build/compat.yaml
	rustc $(RUST_FLAGS) --test Core/lib.rs -o .build/core-tests
	.build/core-tests
	swiftc $(SWIFT_FLAGS) Sources/Pixels.swift Sources/Markup.swift Sources/RecordingPhase.swift Sources/AreaShortcut.swift Sources/CaptureAccess.swift Tests/AreaShortcutTests.swift Tests/Tests.swift $(LIB) -o .build/native-tests
	.build/native-tests

run: all
	@set -eu; \
	dest=$$(mktemp -d "$${TMPDIR:-/tmp}/dirtyshot-run.XXXXXXXX"); \
	ditto -x -k "$(ARCHIVE)" "$$dest"; \
	open "$$dest/DirtyShot.app"

zip: $(ARCHIVE)

dmg: $(ARCHIVE)
	bash Tools/package-dmg.sh "$(ARCHIVE)" ".build/DirtyShot-$(ARCH).dmg"

clean:
	rm -rf .build
