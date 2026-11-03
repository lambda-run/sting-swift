.PHONY: build test run release
build:
	zsh scripts/build.sh
release:
	zsh scripts/build.sh release
test:
	CLANG_MODULE_CACHE_PATH="$(CURDIR)/.build/ModuleCache" SWIFTPM_MODULECACHE_OVERRIDE="$(CURDIR)/.build/ModuleCache" swift test --disable-sandbox --manifest-cache local
run: build
	open dist/Sting.app
