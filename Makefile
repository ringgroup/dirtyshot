SHELL := /bin/bash
ARCH := $(shell uname -m)
export MACOSX_DEPLOYMENT_TARGET := 15.0
APP := .build/DirtyShot.app
BIN := $(APP)/Contents/MacOS/DirtyShot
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

.PHONY: all test run zip clean
all: $(BIN)

.build:
	mkdir -p .build

.build/compat.yaml: | .build
	touch .build/empty.modulemap
	printf '{"version":0,"roots":[{"type":"file","name":"$(MAPS)/module.modulemap","external-contents":"%s/.build/empty.modulemap"}]}' "$$PWD" > $@

$(LIB): Core/lib.rs | .build
	rustc $(RUST_FLAGS) --crate-type staticlib --crate-name dirtyshot_core -C panic=abort $< -o $@

.build/DirtyShot.icns: Tools/Icon.swift | .build .build/compat.yaml
	swiftc $(COMPAT) -target $(ARCH)-apple-macosx15.0 -module-cache-path .build/swift $< -o .build/icon
	.build/icon
	iconutil --convert icns --output $@ .build/DirtyShot.iconset

$(BIN): $(SOURCES) Core/Bridge.h $(LIB) Info.plist .build/DirtyShot.icns
	mkdir -p $(APP)/Contents/{MacOS,Resources}
	cp Info.plist $(APP)/Contents/
	cp .build/DirtyShot.icns $(APP)/Contents/Resources/
	cp LICENSE $(APP)/Contents/Resources/
	swiftc $(SWIFT_FLAGS) -O $(SOURCES) $(LIB) -Xlinker -dead_strip -o $@
	codesign --force --options runtime --sign "$(SIGN_IDENTITY)" $(APP)
	codesign --verify --strict $(APP)

test: $(LIB) | .build/compat.yaml
	rustc $(RUST_FLAGS) --test Core/lib.rs -o .build/core-tests
	.build/core-tests
	swiftc $(SWIFT_FLAGS) Sources/Pixels.swift Sources/Markup.swift Tests/Tests.swift $(LIB) -o .build/native-tests
	.build/native-tests

run: all
	open $(APP)

zip: all
	ditto -c -k --keepParent --norsrc $(APP) .build/DirtyShot-$(ARCH).zip

clean:
	rm -rf .build
