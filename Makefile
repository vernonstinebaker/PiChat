.PHONY: lint check test dead-code all

all: lint check test dead-code

lint:
	swiftlint --strict
	swiftformat --lint Sources
	@if grep -rnE "swiftlint:disable\b" Sources App | grep -v " -- "; then \
		echo "error: swiftlint:disable requires a ' -- <reason>' justification comment"; \
		exit 1; \
	fi

check:
	swift build
	xcodebuild build -project PiChat.xcodeproj -scheme PiChatApp -destination 'platform=macOS' -quiet

test:
	swift test --filter PiChatTests --no-parallel

dead-code:
	Scripts/periphery-scan.sh
