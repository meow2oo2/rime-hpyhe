PACKAGE_NAME ?= rime-hpyhe
ZIP_LEVEL ?= 9

.PHONY: build clean

build:
	PACKAGE_NAME="$(PACKAGE_NAME)" ZIP_LEVEL="$(ZIP_LEVEL)" bash scripts/build.sh

clean:
	rm -rf dist
