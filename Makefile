NAME = Mino
APP = build/$(NAME).app
BINARY = $(APP)/Contents/MacOS/$(NAME)
RESOURCES = $(APP)/Contents/Resources
ICON = Assets/Glacier.icon
INSTALLED_APP = $(HOME)/Applications/$(NAME).app
SOURCES = Sources/Settings.m Sources/MenuTheme.m Sources/BatteryAlert.m Sources/TideGraph.m Sources/MenuSurface.m Sources/Sampler.m Sources/Readout.m Sources/Hardware.m Sources/NetworkDetails.m Sources/Details.m Sources/History.m Sources/Flyout.m Sources/Dashboard.m
HEADERS = Sources/Settings.h Sources/MenuTheme.h Sources/BatteryAlert.h Sources/TideGraph.h Sources/MenuSurface.h Sources/MenuDrawing.h Sources/Sampler.h Sources/Readout.h Sources/Hardware.h Sources/NetworkDetails.h Sources/Details.h Sources/History.h Sources/Flyout.h Sources/Dashboard.h
SOURCES += Sources/Worktrees.m Sources/WorktreeJob.m
HEADERS += Sources/Worktrees.h Sources/WorktreeJob.h
WORKTREES = Worktrees/worker.py Worktrees/discover.py Worktrees/inventory.py Worktrees/removal.py
FLAGS = -Os -fobjc-arc -Wall -Wextra -Werror -mmacosx-version-min=13.0
FRAMEWORKS = -framework QuartzCore -framework AppKit -framework IOKit -framework Metal -framework SystemConfiguration -framework CoreWLAN -framework ServiceManagement -lIOReport -lsqlite3

.PHONY: all run install login test
all: build/.signed

build/WorktreeTool: Worktrees/WorktreeTool.mm Makefile
	mkdir -p build
	xcrun clang++ -std=c++17 $(FLAGS) -framework Foundation $< -o $@
	strip -x $@
	codesign --force --sign - $@

build/.signed: build/WorktreeTool $(WORKTREES) Sources/main.m $(SOURCES) $(HEADERS) Info.plist Makefile $(RESOURCES)/Glacier.icns
	mkdir -p "$(APP)/Contents/MacOS" "$(RESOURCES)/Worktrees"
	cp build/WorktreeTool "$(APP)/Contents/MacOS/"
	cp $(WORKTREES) "$(RESOURCES)/Worktrees/"
	xcrun clang $(FLAGS) $(FRAMEWORKS) Sources/main.m $(SOURCES) -o "$(BINARY)"
	strip -x "$(BINARY)"
	cp Info.plist "$(APP)/Contents/Info.plist"
	codesign --force --sign - "$(APP)"
	touch $@

# Command Line Tools alone can use the pre-exported macOS icon.
$(RESOURCES)/Glacier.icns: $(ICON)/icon.json $(ICON)/Assets/Glacier.png Assets/Glacier.icns Makefile
	mkdir -p "$(RESOURCES)"
	@if xcrun --find actool >/dev/null 2>&1; then \
		xcrun actool --compile "$(CURDIR)/$(RESOURCES)" --platform macosx --target-device mac \
			--minimum-deployment-target 13.0 --app-icon Glacier \
			--output-format human-readable-text --output-partial-info-plist "$(CURDIR)/build/icon.plist" \
			"$(CURDIR)/$(ICON)"; \
	else \
		cp Assets/Glacier.icns "$@"; \
	fi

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

test: build/tests build/WorktreeTool
	./build/tests
	/usr/bin/python3 -B Tests/test_worktrees.py build/WorktreeTool

build/tests: Tests/Tests.m $(SOURCES) $(HEADERS) Makefile
	mkdir -p build
	xcrun clang $(FLAGS) -I Sources $(FRAMEWORKS) Tests/Tests.m $(SOURCES) -o $@
