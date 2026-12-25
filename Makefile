# SPDX-License-Identifier: AGPL-3.0-only
APP := dist/MakkuroScope.app
CONTENTS := $(APP)/Contents
CLI_RESOURCES := dist/MakkuroScope_Kotodama.bundle/Contents
-include Signing.local.mk
CODE_SIGN_IDENTITY ?= -
VERSION := $(shell /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
DMG := dist/MakkuroScope-$(VERSION)-$(shell uname -m).dmg

.PHONY: app build dmg
app: build .build/AppIcon.icns
	mkdir -p $(CONTENTS)/MacOS $(CONTENTS)/Resources $(CLI_RESOURCES)/Resources
	strip -S -x -o $(CONTENTS)/MacOS/MakkuroScope .build/release/MakkuroScope
	strip -S -x -o dist/makkuro .build/release/makkuro
	cp .build/release/MakkuroScope_Kotodama.bundle/Contents/Info.plist $(CLI_RESOURCES)/
	cp -R Sources/Kotodama/Resources/*.lproj $(CLI_RESOURCES)/Resources/
	cp Resources/Info.plist $(CONTENTS)/
	cp LICENSE Resources/Mascot*.svg .build/AppIcon.icns $(CONTENTS)/Resources/
	# Discard the previous layout on incremental builds. Only the app needs the packed frames.
	rm -rf "$(CONTENTS)/Resources/Pets"
	cp .build/release/MakkuroScope_Kotodama.bundle/Contents/Resources/Kotodama-*.lz4 $(CONTENTS)/Resources/
	cp -R Sources/Kotodama/Resources/*.lproj $(CONTENTS)/Resources/
	@codesign --force --sign "$(CODE_SIGN_IDENTITY)" dist/makkuro
	@codesign --force --sign "$(CODE_SIGN_IDENTITY)" $(APP)
	codesign --verify --strict dist/makkuro
	codesign --verify --strict $(APP)

dmg: app
	@set -eu; \
	stage=$$(mktemp -d .build/dmg.XXXXXX); \
	trap 'rm -rf "$$stage"' EXIT; \
	ditto "$(APP)" "$$stage/MakkuroScope.app"; \
	ln -s /Applications "$$stage/Applications"; \
	mkdir -p "$$stage/Command Line Tools/Resources"; \
	cp Resources/AppIcon.svg Resources/Stats-comparison.svg "$$stage/Command Line Tools/Resources/"; \
	cp dist/makkuro README.md README.zh-CN.md LICENSE CONTRIBUTING.md "$$stage/Command Line Tools/"; \
	ditto dist/MakkuroScope_Kotodama.bundle "$$stage/Command Line Tools/MakkuroScope_Kotodama.bundle"; \
	hdiutil create -quiet -ov -format ULMO -fs HFS+ -volname "MakkuroScope $(VERSION)" -srcfolder "$$stage" "$(DMG)"; \
	codesign --force --sign "$(CODE_SIGN_IDENTITY)" "$(DMG)"; \
	codesign --verify --strict "$(DMG)"; \
	echo "Created $(DMG)"

build:
	swift build -c release

.build/AppIcon.icns: Resources/AppIcon.svg scripts/BuildIcon.swift
	mkdir -p .build
	swift scripts/BuildIcon.swift
	iconutil --convert icns .build/AppIcon.iconset --output $@
