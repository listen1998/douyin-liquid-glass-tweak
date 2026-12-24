TWEAK_NAME ?= DouyinLiquidGlass
MIN_IOS    ?= 26.0
ARCH       ?= arm64

.PHONY: all build clean inspect

all: build

build:
	@TWEAK_NAME="$(TWEAK_NAME)" MIN_IOS="$(MIN_IOS)" ARCH="$(ARCH)" sh scripts/build.sh

inspect:
	@if [ -z "$(IPA)" ]; then echo "用法: make inspect IPA=/path/to/app.ipa"; exit 1; fi
	@./scripts/inspect_ipa.sh "$(IPA)"

clean:
	@rm -rf build dist
	@echo "Cleaned build/ and dist/"
