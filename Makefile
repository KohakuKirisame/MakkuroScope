# SPDX-License-Identifier: AGPL-3.0-only
APP := dist/MakkuroScope.app
CONTENTS := $(APP)/Contents
CLI_RESOURCES := dist/MakkuroScope_Kotodama.bundle/Contents
CODE_SIGN_IDENTITY ?= -

.PHONY: app build
app: build .build/AppIcon.icns
	mkdir -p $(CONTENTS)/MacOS $(CONTENTS)/Resources $(CLI_RESOURCES)/Resources
	cp .build/release/MakkuroScope $(CONTENTS)/MacOS/
	cp .build/release/makkuro dist/
	cp .build/release/MakkuroScope_Kotodama.bundle/Contents/Info.plist $(CLI_RESOURCES)/
	cp -R Sources/Kotodama/Resources/*.lproj $(CLI_RESOURCES)/Resources/
	cp Resources/Info.plist $(CONTENTS)/
	cp LICENSE Resources/Mascot*.svg .build/AppIcon.icns $(CONTENTS)/Resources/
	cp -R Sources/Kotodama/Pets $(CONTENTS)/Resources/
	cp -R Sources/Kotodama/Resources/*.lproj $(CONTENTS)/Resources/
	codesign --force --sign "$(CODE_SIGN_IDENTITY)" $(APP)

build:
	swift build -c release

.build/AppIcon.icns: Resources/AppIcon.svg scripts/BuildIcon.swift
	mkdir -p .build
	swift scripts/BuildIcon.swift
	iconutil --convert icns .build/AppIcon.iconset --output $@
