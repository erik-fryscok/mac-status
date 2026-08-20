DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer
DERIVED_DATA ?= .build/DerivedData

.PHONY: build test install

build:
	DEVELOPER_DIR="$(DEVELOPER_DIR)" xcodebuild -project MacStatus.xcodeproj -scheme MacStatus -configuration Debug -derivedDataPath "$(DERIVED_DATA)" build

test:
	DEVELOPER_DIR="$(DEVELOPER_DIR)" xcodebuild -project MacStatus.xcodeproj -scheme MacStatus -configuration Debug -derivedDataPath "$(DERIVED_DATA)" test -destination 'platform=macOS,arch=arm64'

install:
	./scripts/build-install.sh
