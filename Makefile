NAME = Mino
APP = build/$(NAME).app
BINARY = $(APP)/Contents/MacOS/$(NAME)
SOURCES = Sources/MenuSurface.m Sources/Sampler.m Sources/Readout.m Sources/Hardware.m Sources/NetworkDetails.m Sources/Details.m Sources/History.m Sources/Flyout.m Sources/Dashboard.m
HEADERS = Sources/MenuSurface.h Sources/MenuDrawing.h Sources/Sampler.h Sources/Readout.h Sources/Hardware.h Sources/NetworkDetails.h Sources/Details.h Sources/History.h Sources/Flyout.h Sources/Dashboard.h
FLAGS = -Os -fobjc-arc -Wall -Wextra -Werror -mmacosx-version-min=13.0
FRAMEWORKS = -framework QuartzCore -framework AppKit -framework IOKit -framework Metal -framework SystemConfiguration -framework CoreWLAN -lIOReport -lsqlite3

.PHONY: all run test
all: build/.signed

build/.signed: Sources/main.m $(SOURCES) $(HEADERS) Info.plist Makefile
	mkdir -p "$(APP)/Contents/MacOS"
	xcrun clang $(FLAGS) $(FRAMEWORKS) Sources/main.m $(SOURCES) -o "$(BINARY)"
	strip -x "$(BINARY)"
	cp Info.plist "$(APP)/Contents/Info.plist"
	codesign --force --sign - "$(APP)"
	touch $@

run: all
	open "$(APP)"

test: build/tests
	./build/tests

build/tests: Tests/Tests.m $(SOURCES) $(HEADERS) Makefile
	mkdir -p build
	xcrun clang $(FLAGS) -I Sources $(FRAMEWORKS) Tests/Tests.m $(SOURCES) -o $@
