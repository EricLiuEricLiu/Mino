NAME = Mino
APP = build/$(NAME).app
BINARY = $(APP)/Contents/MacOS/$(NAME)
INSTALLED_APP = $(HOME)/Applications/$(NAME).app
SOURCES = Sources/Settings.m Sources/MenuTheme.m Sources/BatteryAlert.m Sources/TideGraph.m Sources/MenuSurface.m Sources/Sampler.m Sources/Readout.m Sources/Hardware.m Sources/NetworkDetails.m Sources/Details.m Sources/History.m Sources/Flyout.m Sources/Dashboard.m
HEADERS = Sources/Settings.h Sources/MenuTheme.h Sources/BatteryAlert.h Sources/TideGraph.h Sources/MenuSurface.h Sources/MenuDrawing.h Sources/Sampler.h Sources/Readout.h Sources/Hardware.h Sources/NetworkDetails.h Sources/Details.h Sources/History.h Sources/Flyout.h Sources/Dashboard.h
FLAGS = -Os -fobjc-arc -Wall -Wextra -Werror -mmacosx-version-min=13.0
FRAMEWORKS = -framework QuartzCore -framework AppKit -framework IOKit -framework Metal -framework SystemConfiguration -framework CoreWLAN -framework ServiceManagement -lIOReport -lsqlite3

.PHONY: all run install login test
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

install: all
	@if [ -e "$(INSTALLED_APP)" ] && [ "$$(plutil -extract CFBundleIdentifier raw "$(INSTALLED_APP)/Contents/Info.plist")" != "$$(plutil -extract CFBundleIdentifier raw Info.plist)" ]; then \
		echo "Another application already uses $(INSTALLED_APP)" >&2; exit 1; \
	fi
	ditto "$(APP)" "$(INSTALLED_APP)"
	codesign --verify --strict "$(INSTALLED_APP)"

login: install
	"$(INSTALLED_APP)/Contents/MacOS/$(NAME)" --enable-login

test: build/tests
	./build/tests

build/tests: Tests/Tests.m $(SOURCES) $(HEADERS) Makefile
	mkdir -p build
	xcrun clang $(FLAGS) -I Sources $(FRAMEWORKS) Tests/Tests.m $(SOURCES) -o $@
