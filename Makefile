SHELL := /bin/bash
CXX := clang++
CXXFLAGS := -O3 -std=c++20 -Wall -Wextra -pthread
HEADERS := engine/board.hpp engine/search.hpp engine/pgn.hpp
ID := $(shell cat engine/*.hpp engine/*.cpp | shasum -a 256 | cut -c1-10)
APP := Ember.app/Contents
.PHONY: all core verify format format-check
all: core $(APP)/MacOS/Ember $(APP)/Info.plist $(APP)/Resources/Ember.icns
	mkdir -p $(APP)/Resources
	cp build/arena build/ember build/check $(APP)/Resources/
	mkdir -p $(APP)/Resources/shared $(APP)/Resources/scripts
	cp shared/champion.json $(APP)/Resources/shared/champion.json
	cp scripts/share-candidate.sh $(APP)/Resources/scripts/share-candidate.sh
	codesign --force --sign - Ember.app
core: build/arena build/ember build/check
build/arena: engine/arena.cpp $(HEADERS) engine/main.cpp engine/check.cpp
	mkdir -p build
	$(CXX) $(CXXFLAGS) -DBUILD_ID='"$(ID)"' $< -o $@
build/ember: engine/main.cpp $(HEADERS)
	mkdir -p build
	$(CXX) $(CXXFLAGS) $< -o $@
build/check: engine/check.cpp engine/board.hpp
	mkdir -p build
	$(CXX) $(CXXFLAGS) $< -o $@
$(APP)/MacOS/Ember: $(wildcard app/*.swift) Makefile
	mkdir -p $(APP)/MacOS
	swiftc -target arm64-apple-macosx26.0 -O -parse-as-library -module-cache-path build/modules $(filter %.swift,$^) -o $@
$(APP)/Info.plist: app/Info.plist
	mkdir -p $(APP)
	cp $< $@
$(APP)/Resources/Ember.icns: tools/Icon.swift
	mkdir -p $(APP)/Resources
	swift -module-cache-path build/modules tools/Icon.swift
	iconutil -c icns build/Ember.iconset -o $@
verify: core
	build/check
	build/ember --suite
	build/ember --suite classic
format:
	xcrun clang-format -i engine/*.cpp engine/*.hpp
	xcrun swift-format format --in-place app/*.swift tools/*.swift
format-check:
	xcrun clang-format --dry-run --Werror engine/*.cpp engine/*.hpp
	xcrun swift-format lint --strict app/*.swift tools/*.swift
