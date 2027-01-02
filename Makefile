PYTHON ?= python3
CMAKE ?= $(shell command -v cmake 2>/dev/null || ls -1 "$(HOME)"/Library/Android/sdk/cmake/*/bin/cmake 2>/dev/null | tail -1)
CTEST ?= $(dir $(CMAKE))ctest

.PHONY: help check replay pixels test-cpu test-metal test-flutter

help:
	@echo "make check         Verify SHA-256 manifests and split archives"
	@echo "make replay        Recompute CPU, GPU, Flutter and mathematical results offline"
	@echo "make pixels        Decode and verify the original CPU buffers without saving them"
	@echo "make test-cpu      Build and test the SIMD and portable libraries with CMake"
	@echo "make test-metal    Test Swift and Smooth on a Mac with the Metal toolchain"
	@echo "make test-flutter  Analyze the package and test Flutter, Metal and video_player"

check replay pixels:
	$(PYTHON) -B tools/evidence.py $@

test-cpu:
	@test -x "$(CMAKE)" || { echo "Set CMAKE to the path of CMake 3.16 or newer"; exit 1; }
	@set -e; for enabled in ON OFF; do \
	  dir="build/cpu-$$enabled"; \
	  "$(CMAKE)" -S native/cpu -B "$$dir" -DCMAKE_BUILD_TYPE=Release \
	    -DHYPERBLUR_SIMD="$$enabled" -DBUILD_SHARED_LIBS="$$enabled"; \
	  "$(CMAKE)" --build "$$dir" --config Release --parallel; \
	  (cd "$$dir" && "$(CTEST)" -C Release --output-on-failure); \
	done

test-metal:
	swift test -c release --package-path native/HyperBlurMetal
	cd native/metal/Smooth && bash test.sh

test-flutter:
	@set -e; for package in . example packages/hyperblur_metal packages/hyperblur_video_player; do \
	  (cd "$$package" && flutter pub get && flutter test --no-pub); \
	done
	flutter analyze --no-pub lib test example
