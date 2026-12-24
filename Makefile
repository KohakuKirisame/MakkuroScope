# SPDX-License-Identifier: AGPL-3.0-only
APP := dist/MakkuroScope.app
CONTENTS := $(APP)/Contents

.PHONY: app build
app: build .build/AppIcon.icns
	mkdir -p $(CONTENTS)/MacOS $(CONTENTS)/Resources
	cp .build/release/MakkuroScope $(CONTENTS)/MacOS/
	cp .build/release/makkuro dist/
	cp -R .build/release/MakkuroScope_Kotodama.bundle dist/
	cp Resources/Info.plist $(CONTENTS)/
	cp LICENSE Resources/Mascot*.svg .build/AppIcon.icns $(CONTENTS)/Resources/
	cp -R Sources/Kotodama/Resources/*.lproj $(CONTENTS)/Resources/
	codesign --force --sign - $(APP)

build:
	swift build -c release

.build/AppIcon.icns: Resources/AppIcon.svg scripts/BuildIcon.swift
	mkdir -p .build
	swift scripts/BuildIcon.swift
	iconutil --convert icns .build/AppIcon.iconset --output $@
