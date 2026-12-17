DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer
export DEVELOPER_DIR

# First available iPhone simulator (works locally and on CI regardless of Xcode version)
# DEVELOPER_DIR is passed inline because $(shell) does not see `export`ed vars on make 3.81
SIM_NAME ?= $(shell DEVELOPER_DIR=$(DEVELOPER_DIR) xcrun simctl list devices available | grep -oE 'iPhone [A-Za-z0-9 ]+' | head -1 | sed 's/ *$$//')
DEST := platform=iOS Simulator,name=$(SIM_NAME)

XCBUILD := xcodebuild -project aPlusTerminal.xcodeproj -scheme aPlusTerminal -destination '$(DEST)'
# The App Store candidate: same app, built WITHOUT meshyy (no MESHYY condition,
# no Meshyy package). See project.yml targetTemplates.
XCBUILD_APPSTORE := xcodebuild -project aPlusTerminal.xcodeproj -scheme aPlusTerminalAppStore -destination '$(DEST)'

# Packages/PlusRemote (RemoteCore, PlusRFB, PlusARD). Built and tested alone,
# with no Xcode project: the package has to keep working outside this repo.
PLUSREMOTE := Packages/PlusRemote

.PHONY: generate build test build-appstore test-appstore check-appstore check-deps check-plusremote test-plusremote test-plusremote-ios test-plusremote-release test-plusrfb-live bench-plusremote test-meshyy-live test-scroll-oracle clean

generate:
	xcodegen generate

build: generate
	$(XCBUILD) build

test: generate check-deps check-plusremote test-plusremote
	$(XCBUILD) test

build-appstore: generate
	$(XCBUILD_APPSTORE) build

# The no-meshyy Settings UI test, against the App Store candidate.
test-appstore: generate
	$(XCBUILD_APPSTORE) test

# Binary proof on the simulator build from build-appstore (run that first).
check-appstore:
	@app=$$($(XCBUILD_APPSTORE) -showBuildSettings -json 2>/dev/null | python3 -I -c 'import json,sys; s=[t["buildSettings"] for t in json.load(sys.stdin) if t["target"]=="aPlusTerminalAppStore"][0]; print(s["BUILT_PRODUCTS_DIR"]+"/"+s["WRAPPER_NAME"])'); \
	  ./scripts/check-no-meshyy.sh "$$app"

# The dependency policy: fails on any package, pin or manifest that is not on
# the allowed list. Bash only.
check-deps:
	./scripts/check-deps.sh

# The rules that keep Packages/PlusRemote ready to move to its own repo, and
# RoyalVNC behind RemoteDesktopBackend. Bash only.
check-plusremote:
	./scripts/check-plusremote.sh

# The package alone on macOS. Uses Xcode's toolchain through DEVELOPER_DIR
# (exported above): the command line tools alone have no XCTest. The capture
# tool is one file run as a script that nothing else compiles, so it is
# type-checked here, in the package's language mode.
test-plusremote:
	cd $(PLUSREMOTE) && swift build && swift test && xcrun swiftc -typecheck -swift-version 6 scripts/rfbcap.swift

# The same tests in an optimised build, which is what ships. It is not the
# same check: an overlapping access to memory stopped PlusRFB's client here
# while every test of the debug build passed. CI runs it; `make test` runs the
# debug build.
test-plusremote-release:
	cd $(PLUSREMOTE) && swift test -c release -Xswiftc -enable-testing

# The package alone for the iOS simulator. `swift test` cannot run on a
# simulator; xcodebuild inside the package folder builds the package's own
# scheme and runs all three test targets there.
test-plusremote-ios:
	cd $(PLUSREMOTE) && xcodebuild -scheme PlusRemote-Package -destination '$(DEST)' test

# PlusRFB against our own TigerVNC test container (scripts/vnc-perf), by hand:
# not part of `make test` and not in CI. Needs Docker. Two instances on
# loopback, the second behind an emulated slow link; both are stopped however
# the run ends. Names and ports can be given on the command line, for a Mac
# where those are taken.
PLUSRFB_LIVE_PORT ?= 5975
PLUSRFB_LIVE_LINK_PORT ?= 5976
PLUSRFB_LIVE_NAME ?= aplus-vnc-plusrfb
PLUSRFB_LIVE_LINK_NAME ?= aplus-vnc-plusrfb-link
SERVE := $(CURDIR)/scripts/vnc-perf/serve.sh

test-plusrfb-live:
	@trap '$(SERVE) stop --name $(PLUSRFB_LIVE_NAME); $(SERVE) stop --name $(PLUSRFB_LIVE_LINK_NAME)' EXIT; \
	  $(SERVE) start --geometry 800x600 --port $(PLUSRFB_LIVE_PORT) --name $(PLUSRFB_LIVE_NAME) && \
	  $(SERVE) start --geometry 800x600 --port $(PLUSRFB_LIVE_LINK_PORT) --name $(PLUSRFB_LIVE_LINK_NAME) \
	    --netem 'delay 40ms rate 20mbit' && \
	  cd $(PLUSREMOTE) && \
	  PLUSRFB_LIVE_SERVER=127.0.0.1:$(PLUSRFB_LIVE_PORT) PLUSRFB_LIVE_SERVER_LINK=127.0.0.1:$(PLUSRFB_LIVE_LINK_PORT) \
	    swift test --filter LiveServerTests

# The decoders' benchmarks, optimised, at 1920x1080 and 5120x2880, with their
# limits held. By hand, before a pull request that touches a decoder;
# Packages/PlusRemote/docs/benchmarks.md holds the last table.
bench-plusremote:
	cd $(PLUSREMOTE) && PLUSRFB_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter DecoderBenchmarks

# Live meshyy tests against a real local meshyyd.
#
# The ORDER matters and is the whole point of this target. meshyy's bootstrap tokens
# have a 60-SECOND TTL, so minting them before a build races the compiler: `make test`
# rebuilds first, and by the time the live tests run the tokens have expired and the
# attach is refused — which reads exactly like a broken transport and is not one.
#
# So: build first, mint second, run third.
test-meshyy-live: generate
	$(XCBUILD) build-for-testing
	./scripts/meshyy-live-fixtures.sh
	$(XCBUILD) test-without-building \
	  -only-testing:aPlusTerminalTests/MeshyyLiveTests \
	  -only-testing:aPlusTerminalTests/MeshyySessionPileUpTests \
	  -only-testing:aPlusTerminalTests/MeshyyResizeAtConnectTests \
	  -only-testing:aPlusTerminalTests/MeshyySurvivorFlowTests

# SSH as the oracle for swipe-to-scroll (aPlusTerminalTests/ScrollOracleLiveTests):
# real swipes through the real ScrollBridge over a real SSH pty AND over the real
# launchd meshyyd, judged by what an isolated tmux actually did. Needs this Mac's
# sshd, tmux, and the host UDP relay for the path-drop step:
#   cd ../meshyy && swift build --product meshyy-chaos && cp .build/debug/meshyy-chaos ~/bin/
# Same order as test-meshyy-live: build, then fixtures, then run. Skips on CI
# (no /tmp/aplus-probe-* fixtures); FAILS on a dev Mac whose setup is broken.
test-scroll-oracle: generate
	@test -x $(HOME)/bin/meshyy-chaos || { echo "~/bin/meshyy-chaos missing (see the comment above this target)" >&2; exit 1; }
	$(XCBUILD) build-for-testing
	./scripts/meshyy-repro-setup.sh
	$(XCBUILD) test-without-building \
	  -only-testing:aPlusTerminalTests/ScrollOracleLiveTests

clean:
	rm -rf aPlusTerminal.xcodeproj build DerivedData
