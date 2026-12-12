.PHONY: build debug test test-ui-package test-ui-library test-ui-native test-actions test-actions-stress run release
HOST_OS := $(shell uname -s)
build:
ifeq ($(HOST_OS),Darwin)
	zsh scripts/build.sh
else
	swift build --product stingd
endif
debug:
ifeq ($(HOST_OS),Darwin)
	zsh scripts/build.sh debug
else
	swift build --product stingd
endif
release:
ifeq ($(HOST_OS),Darwin)
	zsh scripts/build.sh release
else
	swift build -c release --product stingd
endif
test: $(if $(filter Darwin,$(HOST_OS)),test-ui-package)
	CLANG_MODULE_CACHE_PATH="$(CURDIR)/.build/ModuleCache" SWIFTPM_MODULECACHE_OVERRIDE="$(CURDIR)/.build/ModuleCache" swift test --disable-sandbox --manifest-cache local --no-parallel
test-ui-package:
	bash scripts/prepare-ui.sh
	CLANG_MODULE_CACHE_PATH="$(CURDIR)/.build/ModuleCache" SWIFTPM_MODULECACHE_OVERRIDE="$(CURDIR)/.build/ModuleCache" swift test --package-path Packages/oneshot-ui-swift --scratch-path .build/oneshot-tests --disable-sandbox --manifest-cache local --jobs $${ONESHOT_TEST_JOBS:-2} --no-parallel
test-ui-library:
	bash scripts/checks/check-ui-library.sh
test-ui-native:
	@test "$(ALLOW_DESKTOP)" = "1" || { echo "Desktop checks require an explicit user request and ALLOW_DESKTOP=1; use make test-ui-library for headless validation." >&2; exit 2; }
	bash scripts/prepare-ui.sh
	CLANG_MODULE_CACHE_PATH="$(CURDIR)/.build/ModuleCache" SWIFTPM_MODULECACHE_OVERRIDE="$(CURDIR)/.build/ModuleCache" swift run --package-path Packages/oneshot-ui-swift --scratch-path .build/oneshot-tests --disable-sandbox --manifest-cache local --jobs $${ONESHOT_TEST_JOBS:-2} OneShotUIEditingCheck --allow-desktop
test-actions:
	CLANG_MODULE_CACHE_PATH="$(CURDIR)/.build/ModuleCache" SWIFTPM_MODULECACHE_OVERRIDE="$(CURDIR)/.build/ModuleCache" swift test --disable-sandbox --manifest-cache local --filter 'ActionCancellationTests|ActionIdentityTests|ActionTests|ToolCallingTests|DaemonSecurityTests|DaemonConcurrencyTests|WorkspaceMutationTests'
test-actions-stress:
	CLANG_MODULE_CACHE_PATH="$(CURDIR)/.build/ModuleCache" SWIFTPM_MODULECACHE_OVERRIDE="$(CURDIR)/.build/ModuleCache" swift test --disable-sandbox --manifest-cache local --filter ActionCancellationTests --maximum-repetitions 20 --repeat-until fail
run: build
ifeq ($(HOST_OS),Darwin)
	open dist/Sting.app
else
	.build/debug/stingd
endif
