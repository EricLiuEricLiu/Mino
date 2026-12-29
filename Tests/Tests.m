#import "Readout.h"
#import "Settings.h"
#import "Worktrees.h"
#import "BatteryAlert.h"
#import "Dashboard.h"
#import "TideGraph.h"
#import "MenuSurface.h"
#import "MenuTheme.h"
#import <sqlite3.h>
#import <unistd.h>

#define CHECK(x)                                                                                             \
    do {                                                                                                     \
        if (!(x)) {                                                                                          \
            NSLog(@"Failed on line %d: %s", __LINE__, #x);                                                   \
            return 1;                                                                                        \
        }                                                                                                    \
    } while (0)

static int checkReadoutInk(NSImage *image, NSAppearanceName appearance, CGFloat expected) {
    NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                       pixelsWide:2 * image.size.width
                                                                       pixelsHigh:2 * image.size.height
                                                                    bitsPerSample:8
                                                                  samplesPerPixel:4
                                                                         hasAlpha:YES
                                                                         isPlanar:NO
                                                                   colorSpaceName:NSDeviceRGBColorSpace
                                                                      bytesPerRow:0
                                                                     bitsPerPixel:0];
    bitmap.size = image.size;
    [[NSAppearance appearanceNamed:appearance] performAsCurrentDrawingAppearance:^{
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
        [image drawAtPoint:NSZeroPoint fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
        [NSGraphicsContext restoreGraphicsState];
    }];
    // Look for opaque strokes in the labels, excluding the network arrows.
    NSInteger strokes = 0;
    for (NSInteger y = 0; y < bitmap.pixelsHigh / 2; y++)
        for (NSInteger x = 16; x < bitmap.pixelsWide; x++) {
            NSColor *pixel = [bitmap colorAtX:x y:y];
            if (pixel.alphaComponent > .98) {
                CHECK(fabs(pixel.redComponent - expected) < .05);
                strokes++;
            }
        }
    CHECK(strokes > 50);
    return 0;
}

static int checkMenuBarOptions(Readout *readout) {
    NSString *suite = [@"local.statsmenu.tests." stringByAppendingString:NSUUID.UUID.UUIDString];
    NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
    [defaults setObject:@"Labeled Meters" forKey:@"ReadoutLayout"];
    ReadoutOptions o = loadReadoutOptions(defaults);
    CHECK(o.visible == ShowAll && o.grouping == SeparateMetrics && !o.fullUnits && o.styles[2] == NameAndBar);
    CGFloat separate = [readout imageForOptions:o].size.width;
    o.grouping = CombinedMetrics;
    CGFloat combined = [readout imageForOptions:o].size.width;
    CHECK(combined < separate);
    o.visible = ShowCPU | ShowMemory;
    CHECK([[readout labelForOptions:o] isEqual:@"CPU 17%, memory 33%"]);
    CHECK([readout imageForOptions:o].size.width < combined);
    o.styles[1] = NameAndNumber;
    o.battery = PercentOnly;
    saveReadoutOptions(o, defaults);
    ReadoutOptions saved = loadReadoutOptions(defaults);
    CHECK(saved.visible == o.visible && saved.grouping == CombinedMetrics && saved.battery == PercentOnly);
    CHECK(saved.styles[0] == NameAndBar && saved.styles[1] == NameAndNumber && saved.styles[2] == NameAndBar);
    [defaults setObject:@{@"visible":@999, @"styles":@[@"?", @-1, @999]} forKey:@"MenuBar"];
    CHECK(loadReadoutOptions(defaults).visible == ShowAll && loadReadoutOptions(defaults).styles[1] == NameAndBar);
    [defaults removePersistentDomainForName:suite];

    for (MetricGrouping group = SeparateMetrics; group <= PairedMetrics; group++) {
        o.grouping = group;
        for (NSUInteger mask = 0; mask <= ShowAll; mask++) {
            for (BatteryStyle power = TimeAndPercent; power <= TimeOnly; power++) {
                @autoreleasepool {
                    o.visible = mask;
                    o.battery = power;
                    NSString *label = [readout labelForOptions:o];
                    CHECK([label containsString:@"GPU"] == !!(mask & ShowGPU));
                    CHECK([label containsString:@"Upload"] == !!(mask & ShowNetwork));
                    CHECK([label containsString:@"battery"] == ((mask & ShowBattery) && power != TimeOnly));
                    CHECK([label containsString:@"power time"] == ((mask & ShowBattery) && power != PercentOnly));
                    NSImage *image = [readout imageForOptions:o];
                    CHECK(image.size.width > 0 && image.TIFFRepresentation.length);
                    CHECK(mask ? image.size.height == 22 : [label isEqual:@"Mino"]);
                }
            }
        }
    }
    return 0;
}

static int checkHistory(void) {
    NSURL *url = [NSURL
        fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
    NSTimeInterval t = 1800000000;
    History *history = [[History alloc] initWithArchiveAtURL:url];
    [history add:@"CPU" first:10 second:2 time:t];
    [history add:@"CPU" first:30 second:6 time:t + 1];
    NSData *recent = [history points:@"CPU" range:HistoryRecent time:t + 3];
    CHECK(recent.length == 100 * sizeof(GraphPoint));
    const GraphPoint *live = recent.bytes;
    CHECK(live[98].first == 20 && live[98].second == 4 && isnan(live[99].first));
    NSData *expired = [history points:@"CPU" range:HistoryRecent time:t + 300];
    CHECK(isnan(((const GraphPoint *)expired.bytes)[0].first));
    CHECK(tideDirection(Battery, 31, 35) == TideGain && tideDirection(Battery, 31, 30) == TideLoss);
    CHECK(tideDirection(Disk, 21, 23) == TideGain && tideDirection(Disk, 22, 21) == TideLoss);
    CHECK(tideDirection(Sensors, 52, 50) == TideGain && tideDirection(Sensors, 50, 51) == TideLoss);
    CHECK(tideDirection(Sensors, 53, 53.04) == TideSteady && tideDirection(Disk, NAN, 2) == TideSteady);
    SystemSample sample = {.cpu = -1,
                           .hasSwap = YES,
                           .swapUsed = 3,
                           .swapTotal = 4,
                           .hasDisk = YES,
                           .readRate = 2300000,
                           .writeRate = 41000};
    [history recordSystem:sample battery:(BatterySample){.percent = 85, .externalPower = YES} at:t];
    [history add:temperatureSeries(@"Battery") first:35 second:0 time:t];
    CHECK([[history recentTemperature:@"Battery" time:t + 29] isEqual:@35]);
    CHECK([history recentTemperature:@"Battery" time:t + 31] == nil);
    [history checkpoint:YES];
    History *reopened = [[History alloc] initWithArchiveAtURL:url];
    [NSFileManager.defaultManager removeItemAtURL:url error:nil];
    for (NSUInteger index = 0; index < History.rangeNames.count; index++) {
        NSData *data = [reopened points:@"CPU" range:index time:t + 1];
        const GraphPoint *p = data.bytes;
        NSUInteger n = data.length / sizeof(GraphPoint);
        CHECK(n > 1 && p[n - 1].first == 20 && p[n - 1].second == 4 && isnan(p[n - 2].first));
        for (NSArray *entry in @[
                 @[ @"Battery", @85, @0 ], @[ @"Battery Temperature", @35, @0 ], @[ @"Swap", @75, @0 ],
                 @[ @"Disk Activity", @2300000, @41000 ]
             ]) {
            NSData *saved = [reopened points:entry[0] range:index time:t + 1];
            const GraphPoint *points = saved.bytes;
            CHECK(points[n - 1].first == [entry[1] doubleValue] &&
                  points[n - 1].second == [entry[2] doubleValue]);
        }
    }
    NSData *empty = [reopened points:@"CPU" range:0 time:t + 4000];
    const GraphPoint *points = empty.bytes;
    for (NSUInteger i = 0; i < empty.length / sizeof(*points); i++)
        CHECK(isnan(points[i].first));
    return 0;
}

static int checkBatteryAlerts(void) {
    BatteryAlertPanel *panel = [BatteryAlertPanel new];
    [panel center];
    NSScreen *screen = panel.screen;
    CHECK(screen && fabs(NSMidX(panel.frame) - NSMidX(screen.frame)) <= .5);
    CHECK(fabs(NSMidY(panel.frame) - NSMidY(screen.frame)) <= .5);
    CHECK(!panel.canBecomeKeyWindow && !panel.canBecomeMainWindow && panel.ignoresMouseEvents);
    CHECK(!panel.hidesOnDeactivate && panel.level > NSPopUpMenuWindowLevel);
    CHECK(panel.styleMask & NSWindowStyleMaskNonactivatingPanel);
    CHECK(panel.collectionBehavior & NSWindowCollectionBehaviorCanJoinAllSpaces);
    CHECK(panel.collectionBehavior & NSWindowCollectionBehaviorCanJoinAllApplications);
    CHECK(panel.collectionBehavior & NSWindowCollectionBehaviorFullScreenAuxiliary);
    BatterySample unknown = {.percent = -1}, ac = {.percent = 68, .externalPower = YES};
    BatterySample full = {.percent = 100, .externalPower = YES};
    BatterySample lostPower = {.percent = 68}, fullOnBattery = {.percent = 100};
    CHECK(![BatteryAlert from:unknown to:full] && ![BatteryAlert from:ac to:unknown]);
    CHECK(![BatteryAlert from:full to:fullOnBattery] && ![BatteryAlert from:full to:full]);
    CHECK(![BatteryAlert from:fullOnBattery to:full] && ![BatteryAlert from:lostPower to:ac]);
    CHECK([BatteryAlert from:ac to:full].kind == BatteryFull);
    CHECK([BatteryAlert from:ac to:lostPower].kind == BatteryUnplugged);
    const int thresholds[] = { 20, 10, 3 };
    for (int i = 0; i < 3; i++) {
        BatterySample at = {.percent = thresholds[i]}, below = {.percent = at.percent - 1};
        BatterySample above = {.percent = at.percent + 1};
        CHECK(![BatteryAlert from:above to:at] && ![BatteryAlert from:below to:at]);
        CHECK(![BatteryAlert from:below to:below]);
        BatteryAlert *alert = [BatteryAlert from:at to:below];
        NSString *level = [NSString stringWithFormat:@"%d%%", below.percent];
        CHECK(alert && alert.kind == i && [alert.title hasPrefix:level]);
        NSImage *frame = [alert imageAtProgress:.5];
        CHECK(!frame.template && frame.size.width == 172 && frame.size.height == 30);
        CHECK(NSEqualSizes(frame.size, panel.contentView.bounds.size));
    }
    BatterySample depleted = {.percent = 2};
    CHECK([BatteryAlert from:ac to:depleted].kind == BatteryCritical);
    return 0;
}

static int checkChargeHistory(void) {
    History *history = [History new];
    NSTimeInterval t = 1800000000, slot = 86400 / 160;
    [history recordBattery:(BatterySample){.percent = 0} at:t];
    [history recordBattery:(BatterySample){.percent = 80, .externalPower = YES, .charging = YES} at:t + 4 * slot];
    [history recordBattery:(BatterySample){.percent = 100, .externalPower = YES} at:t + 6 * slot];
    [history recordBattery:(BatterySample){.percent = -1} at:t + 7 * slot];
    NSTimeInterval end = t + 7 * slot;
    NSData *data = [history chargeBars:160 range:2 time:end];
    const ChargeBar *bars = data.bytes;
    CHECK(data.length == 160 * sizeof(ChargeBar));
    CHECK(isnan(bars[151].percent) && isnan(bars[159].percent));
    CHECK(bars[152].percent == 0 && !bars[152].estimated);
    CHECK(bars[154].percent == 40 && bars[154].estimated && bars[154].source == ChargeUnknown);
    CHECK(bars[157].percent == 90 && bars[157].estimated && bars[157].source == ChargePlugged);
    NSData *raw = [history points:@"Battery" range:2 time:end];
    CHECK(isnan(((const GraphPoint *)raw.bytes)[154].first));

    NSURL *url = [NSURL
        fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
    CHECK(![History batteryLogAtURL:url since:t until:end]);
    CHECK(![NSFileManager.defaultManager fileExistsAtPath:url.path]);
    sqlite3 *db = NULL;
    CHECK(sqlite3_open(url.fileSystemRepresentation, &db) == SQLITE_OK);
    CHECK(![History batteryLogAtURL:url since:t until:end]);
    const char *sql = "CREATE TABLE PLBatteryAgent_EventBackward_Battery"
                      "(timestamp REAL, Level REAL, ExternalConnected INTEGER);"
                      "INSERT INTO PLBatteryAgent_EventBackward_Battery VALUES "
                      "(1799999460,5,0), (1800000000,55,1), (1800001080,20,1), (1800001110,30,1),"
                      "(1800001620,NULL,0), (1800001621,150,1), (1800001622,30,NULL), (1800003780,90,1)";
    CHECK(sqlite3_exec(db, sql, NULL, NULL, NULL) == SQLITE_OK);
    sqlite3_close(db);
    History *log = [History batteryLogAtURL:url since:t until:end - 1];
    CHECK([History screenOnAtURL:url time:end].count == 0);
    CHECK(sqlite3_open(url.fileSystemRepresentation, &db) == SQLITE_OK);
    const char *newLog = "ALTER TABLE PLBatteryAgent_EventBackward_Battery ADD COLUMN IsCharging INTEGER;"
                         "UPDATE PLBatteryAgent_EventBackward_Battery SET IsCharging=1;"
                         "CREATE TABLE PLDisplayAgent_Aggregate_ScreenOn"
                         "(timestamp REAL, timeInterval REAL, ScreenOn INTEGER);"
                         "INSERT INTO PLDisplayAgent_Aggregate_ScreenOn VALUES "
                         "(1799999999,3600,3600), (1800003599,3600,126), (1800007199,3600,42),"
                         "(1799996399,3600,3601), (1799992799,900,200), (1799909999,3600,200)";
    CHECK(sqlite3_exec(db, newLog, NULL, NULL, NULL) == SQLITE_OK);
    sqlite3_close(db);
    NSDictionary *hours = [History screenOnAtURL:url time:end];
    CHECK(hours.count == 2 && [hours[@1800000000] isEqual:@3600] && [hours[@1800003600] isEqual:@126]);
    History *active = [History batteryLogAtURL:url since:t until:end - 1];
    [NSFileManager.defaultManager removeItemAtURL:url error:nil];
    CHECK(log != nil);
    [history fillBatteryGapsFrom:nil];
    [history fillBatteryGapsFrom:log];
    [history fillBatteryGapsFrom:log];
    data = [history chargeBars:160 range:2 time:end];
    bars = data.bytes;
    CHECK(isnan(bars[151].percent) && isnan(bars[159].percent));
    CHECK(bars[152].percent == 0 && !bars[152].estimated);
    CHECK(bars[154].percent == 25 && !bars[154].estimated && bars[154].source == ChargePlugged);
    CHECK(bars[155].estimated && bars[155].percent == 52.5);
    NSData *states = [history points:@"Charging" range:HistoryDay time:end];
    const GraphPoint *flags = states.bytes;
    CHECK(isnan(flags[154].first) && flags[156].first == 1 && flags[158].first == 0);
    [history fillBatteryGapsFrom:active];
    states = [history points:@"Charging" range:HistoryDay time:end];
    flags = states.bytes;
    CHECK(flags[152].first == 0 && flags[154].first == 1 && isnan(flags[155].first));

    // A day of real samples remains continuous at both chart widths, even across a ring wrap.
    for (int i = 0; i < 160; i++)
        [history recordBattery:(BatterySample){.percent = 98, .externalPower = YES} at:t + 86400 + i * slot];
    [history fillBatteryGapsFrom:log];
    for (NSNumber *width in @[ @69, @96 ]) {
        NSUInteger count = width.unsignedIntegerValue;
        data = [history chargeBars:count range:2 time:t + 86400 + 159 * slot];
        bars = data.bytes;
        CHECK(data.length == count * sizeof(ChargeBar));
        for (NSUInteger i = 0; i < count; i++)
            CHECK(!bars[i].estimated && bars[i].percent == 98 && bars[i].source == ChargePlugged);
    }
    [history recordBattery:(BatterySample){.percent = 50} at:t + 5 * 86400];
    data = [history chargeBars:96 range:3 time:t + 5 * 86400];
    CHECK(isnan(((const ChargeBar *)data.bytes)[80].percent));
    return 0;
}

static NSView *firstSubviewOfClass(NSView *view, Class type) {
    if ([view isKindOfClass:type])
        return view;
    for (NSView *child in view.subviews) {
        NSView *found = firstSubviewOfClass(child, type);
        if (found)
            return found;
    }
    return nil;
}

// Isolate the first Memory ring from the desktop material when measuring its two diameters.
static int checkMemoryRing(NSView *view) {
    NSRect area = NSMakeRect(12, 215, NSWidth(view.bounds) / 2 - 12, 104);
    if (@available(macOS 26, *)) {
        NSGlassEffectView *glass = (NSGlassEffectView *)firstSubviewOfClass(view, NSGlassEffectView.class);
        CHECK(glass.contentView != nil);
        CHECK(glass.style == NSGlassEffectViewStyleClear && glass.tintColor == nil);
        CHECK([glass.effectiveAppearance.name isEqual:NSAppearanceNameDarkAqua]);
        area = [glass.contentView convertRect:area fromView:view];
        view = glass.contentView;
    }
    NSBitmapImageRep *bitmap = [view bitmapImageRepForCachingDisplayInRect:area];
    [view cacheDisplayInRect:area toBitmapImageRep:bitmap];
    NSInteger minX = bitmap.pixelsWide, minY = bitmap.pixelsHigh, maxX = -1, maxY = -1;
    for (NSInteger y = 0; y < bitmap.pixelsHigh; y++)
        for (NSInteger x = 0; x < bitmap.pixelsWide; x++) {
            NSColor *pixel = [[bitmap colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            // Isolate the sky-blue arc from the white text and dark glass across display profiles.
            if (pixel.alphaComponent > .75 && pixel.blueComponent - pixel.redComponent > .40 &&
                pixel.blueComponent - pixel.greenComponent > .20) {
                minX = MIN(minX, x);
                maxX = MAX(maxX, x);
                minY = MIN(minY, y);
                maxY = MAX(maxY, y);
            }
        }
    CGFloat xDiameter = (maxX - minX + 1) * NSWidth(area) / bitmap.pixelsWide;
    CGFloat yDiameter = (maxY - minY + 1) * NSHeight(area) / bitmap.pixelsHigh;
    CHECK(fabs(xDiameter - 96) <= 1 && fabs(yDiameter - 96) <= 1);
    return 0;
}

@interface WorktreeController (SidebarTests)
- (void)loadInventory:(NSDictionary *)report;
@end

static NSDictionary *checkout(NSString *repo, NSString *name, NSString *state, NSUInteger bytes) {
    return @{@"id":name, @"name":name, @"path":[@"/work" stringByAppendingPathComponent:name],
             @"common":[repo stringByAppendingPathComponent:@".git"], @"repo":repo,
             @"state":state, @"bytes":bytes ? @(bytes) : NSNull.null, @"source":@"Git"};
}

static int checkWorktreeSidebar(void) {
    WorktreeController *controller = [WorktreeController new];
    NSArray *rows = @[checkout(@"/a/project", @"one", @"ready", 200),
                      checkout(@"/b/project", @"two", @"ready", 100),
                      checkout(@"/a/project", @"three", @"dirty", 50),
                      checkout(@"/b/project", @"four", @"missing", 0)];
    [controller loadInventory:@{@"rows":rows}];
    [controller reloadTheme];
    NSArray<NSButton *> *views = [controller valueForKey:@"views"];
    NSView *repos = [controller valueForKey:@"repoList"];
    NSTextField *size = [controller valueForKey:@"size"], *status = [controller valueForKey:@"status"];
    NSSegmentedControl *scope = [controller valueForKey:@"scope"];
    NSButton *select = [controller valueForKey:@"select"];
    CHECK(views.count == 4 && views[0].state == NSControlStateValueOn && scope.hidden);
    CHECK([views[0].accessibilityLabel isEqual:@"All worktrees, 4"]);
    CHECK(repos.subviews.count == 2 && [size.stringValue isEqual:@"350 B"]);
    NSButton *first = (id)repos.subviews[0], *second = (id)repos.subviews[1];
    CHECK([first.title isEqual:second.title] && [first.toolTip containsString:@"/a/project"]);
    CHECK([second.toolTip containsString:@"/b/project"]);
    [views[1] performClick:nil];
    CHECK([size.stringValue isEqual:@"300 B"] && [select.title isEqual:@"Select 2 ready"]);
    [views[2] performClick:nil];
    CHECK([size.stringValue isEqual:@"50 B"] && !select.enabled);
    [views[3] performClick:nil];
    CHECK([size.stringValue isEqual:@"—"] && !select.enabled);
    [first performClick:nil];
    CHECK(!scope.hidden && scope.selectedSegment == 0 && [size.stringValue isEqual:@"250 B"]);
    CHECK([select.title isEqual:@"Select 1 ready"]);
    [select performClick:nil];
    [second performClick:nil];
    CHECK([size.stringValue isEqual:@"100 B"] && [status.stringValue containsString:@"1 outside view"]);
    CHECK([WorktreeController.storageSummary isEqual:@"350 B"]);
    [select performClick:nil];
    scope.selectedSegment = 3;
    CHECK([scope sendAction:scope.action to:scope.target]);
    CHECK([status.stringValue hasPrefix:@"1 shown"] && !select.enabled);
    [controller loadInventory:@{@"rows":@[rows.firstObject]}];
    [controller reloadTheme];
    CHECK(views[0].state == NSControlStateValueOn && scope.hidden && repos.subviews.count == 1);
    CHECK([size.stringValue isEqual:@"200 B"] && [select.title isEqual:@"Select 1 ready"]);
    [controller close];
    return 0;
}

static int checkScrollFade(void) {
    MenuScrollView *scroll = [[MenuScrollView alloc] initWithFrame:NSMakeRect(0, 0, 270, 180)];
    NSView *document = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 270, 490)];
    scroll.documentView = document;
    [scroll tile];
    NSClipView *clip = scroll.contentView;
    [clip scrollToPoint:NSMakePoint(0, 77)];
    [scroll reflectScrolledClipView:clip];
    CHECK(clip.bounds.origin.y == 77 && clip.layer.mask && NSEqualRects(clip.bounds, clip.layer.mask.frame));
    [document setFrameSize:NSMakeSize(270, 140)];
    [scroll tile];
    CHECK(clip.layer.mask == nil);
    return 0;
}

static NSWindow *menuChild(NSWindow *parent) {
    for (NSWindow *child in parent.childWindows)
        if ([child.contentView isKindOfClass:MenuScrollView.class])
            return child;
    return nil;
}

static int checkAlignment(NSView *source, NSRect row, NSWindow *flyout) {
    NSRect anchor = [source.window convertRectToScreen:[source convertRect:row toView:nil]];
    NSView *detail = [(NSScrollView *)flyout.contentView documentView];
    NSView *first;
    if (menuTheme() != ThemeTide)
        first = [(MenuCanvas *)detail sheet];
    else if (@available(macOS 26, *))
        first = firstSubviewOfClass(detail, NSGlassEffectView.class);
    else
        first = firstSubviewOfClass(detail, NSVisualEffectView.class);
    CHECK(first != nil);
    NSRect card = [flyout convertRectToScreen:[first convertRect:first.bounds toView:nil]];
    NSRect screen = source.window.screen.visibleFrame;
    CHECK(NSContainsRect(screen, flyout.frame));
    NSRect parent = NSInsetRect(source.window.frame, 8, 0);
    CGFloat room = MAX(NSMinX(parent) - NSMinX(screen), NSMaxX(screen) - NSMaxX(parent));
    CGFloat gap = MAX(NSMinX(parent) - NSMaxX(card), NSMinX(card) - NSMaxX(parent));
    if (room >= NSWidth(flyout.frame))
        CHECK(fabs(gap - (menuTheme() == ThemeTerminal ? 2 : 8)) <= .5);
    CGFloat expected = MIN(NSMaxY(screen) - 8, MAX(NSMaxY(anchor), NSMinY(screen) + NSHeight(card) + 8));
    CHECK(fabs(expected - NSMaxY(card)) <= .5);
    return 0;
}

static int checkBackdrop(MenuBackdrop *backdrop, NSWindow *menu) {
    CHECK(backdrop.visible && backdrop.ignoresMouseEvents && !backdrop.hasShadow);
    CHECK(!backdrop.opaque && backdrop.backgroundColor.alphaComponent == 0);
    NSView *blur = firstSubviewOfClass(backdrop.contentView, NSVisualEffectView.class);
    CHECK(blur && NSEqualRects(blur.frame, backdrop.contentView.bounds));
    CALayer *mask = blur.layer.mask;
    CHECK(mask.contents && NSEqualRects(mask.frame, backdrop.contentView.bounds));
    NSBitmapImageRep *pixels = [[NSBitmapImageRep alloc] initWithCGImage:(__bridge CGImageRef)mask.contents];
    NSRect bounds = menu.frame;
    NSRect visible = menu.screen.visibleFrame;
    for (NSWindow *panel = menu; panel; panel = menuChild(panel)) {
        bounds = NSUnionRect(bounds, panel.frame);
        // Include the row gaps and the overlapping margins between columns.
        NSRect area = NSIntersectionRect(NSInsetRect(panel.frame, -2, 0), visible);
        for (CGFloat y = NSMinY(area) + .5; y < NSMaxY(area); y += 3)
            for (int i = 0; i <= 2; i++) {
                CGFloat x = NSMinX(area) + .5 + (NSWidth(area) - 1) * i / 2;
                NSInteger px = (x - NSMinX(backdrop.frame)) * pixels.pixelsWide / NSWidth(backdrop.frame);
                NSInteger py = (NSMaxY(backdrop.frame) - y) * pixels.pixelsHigh / NSHeight(backdrop.frame);
                CHECK(px >= 0 && px < pixels.pixelsWide && py >= 0 && py < pixels.pixelsHigh);
                CHECK([pixels colorAtX:px y:py].alphaComponent == 1);
            }
    }
    NSRect expanded = NSInsetRect(bounds, -156, -156);
    CHECK(NSEqualRects(backdrop.frame, NSIntersectionRect(expanded, visible)));
    NSInteger y = pixels.pixelsHigh / 2;
    if (!menuChild(menu) && NSMinX(expanded) >= NSMinX(visible)) {
        // The single panel fades continuously over the entire outer margin.
        CGFloat previous = 0;
        for (NSInteger x = 0; x * NSWidth(backdrop.frame) / pixels.pixelsWide < 156; x++) {
            CGFloat alpha = [pixels colorAtX:x y:y].alphaComponent;
            CHECK(alpha >= previous && alpha - previous <= .025);
            previous = alpha;
        }
        CHECK(previous == 1);
    }
    if (NSMaxX(expanded) <= NSMaxX(visible))
        CHECK([pixels colorAtX:pixels.pixelsWide - 1 y:y].alphaComponent == 0);
    if (NSMinX(expanded) >= NSMinX(visible))
        CHECK([pixels colorAtX:0 y:y].alphaComponent == 0);
    return 0;
}

static NSString *panelText(NSView *canvas) {
    NSMutableArray *labels = [NSMutableArray array];
    for (id item in canvas.accessibilityChildren) {
        NSString *label = [item accessibilityLabel];
        if (label)
            [labels addObject:label];
    }
    return [labels componentsJoinedByString:@"\n"];
}

static NSView *hoverPanel(NSView *canvas, CGFloat x, CGFloat y) {
    NSPoint point = [canvas convertPoint:NSMakePoint(x, y) toView:nil];
    [canvas mouseMoved:[NSEvent mouseEventWithType:NSEventTypeMouseMoved
                                          location:point
                                     modifierFlags:0
                                         timestamp:NSProcessInfo.processInfo.systemUptime
                                      windowNumber:canvas.window.windowNumber
                                           context:nil
                                       eventNumber:0
                                        clickCount:0
                                          pressure:0]];
    return [(NSScrollView *)menuChild(canvas.window).contentView documentView];
}

static NSEvent *pointerEvent(NSView *canvas, NSRect row, NSEventType type, NSEventModifierFlags flags) {
    NSPoint point = [canvas convertPoint:NSMakePoint(NSMidX(row), NSMidY(row)) toView:nil];
    return [NSEvent mouseEventWithType:type location:point modifierFlags:flags
                             timestamp:NSProcessInfo.processInfo.systemUptime
                          windowNumber:canvas.window.windowNumber context:nil
                           eventNumber:0 clickCount:0 pressure:0];
}

static dispatch_semaphore_t estimateStarted, releaseEstimate;

@interface SlowVolume : Details
@end
@implementation SlowVolume
+ (NSNumber *)readPurgeableEstimate {
    dispatch_semaphore_signal(estimateStarted);
    if (dispatch_semaphore_wait(releaseEstimate, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC)))
        return @0;
    return @12345;
}
@end

static int checkVolumeSampling(void) {
    estimateStarted = dispatch_semaphore_create(0);
    releaseEstimate = dispatch_semaphore_create(0);
    SlowVolume *first = [SlowVolume new];
    [first readVolumeCapacity];
    CHECK(dispatch_semaphore_wait(estimateStarted, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC)) == 0);
    CHECK(first.capacity && first.rawFree <= first.capacity && first.available == first.rawFree);
    CHECK(!first.hasPurgeableEstimate);
    for (int i = 0; i < 10; i++) {
        SlowVolume *next = [SlowVolume new];
        [next readVolumeCapacity];
        CHECK(next.capacity == first.capacity && next.available == next.rawFree && !next.hasPurgeableEstimate);
    }
    dispatch_semaphore_signal(releaseEstimate);
    for (int i = 0; i < 100 && !first.hasPurgeableEstimate; i++) {
        usleep(10000);
        [first readVolumeCapacity];
    }
    CHECK(first.hasPurgeableEstimate && first.purgeableBytes == MIN(12345ULL, first.capacity - first.rawFree));
    CHECK(dispatch_semaphore_wait(estimateStarted, DISPATCH_TIME_NOW) != 0);
    return 0;
}

static NSEvent *themeEvent(NSWindow *window, NSEventType type) {
    return [NSEvent enterExitEventWithType:type location:NSZeroPoint modifierFlags:0
                                 timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window.windowNumber
                                   context:nil eventNumber:0 trackingNumber:0 userData:NULL];
}

static int checkSettings(Readout *readout) {
    SettingsController *controller = [[SettingsController alloc] initWithOptions:readoutPreset(ReadoutLabeledMeters)];
    NSWindow *window = controller.window;
    CHECK(window && [window.title isEqual:@"Mino Settings"]);
    __block NSUInteger changes = 0;
    __block MenuTheme saved = menuTheme();
    __block BOOL preview = NO;
    controller.onThemePreview = ^(MenuTheme theme, BOOL visible) {
        setMenuTheme(theme);
        preview = visible;
    };
    controller.onChange = ^(ReadoutOptions options, MenuTheme theme) {
        (void)options;
        saved = theme;
        changes++;
    };
    [controller updatePreview:readout];
    NSView *content = window.contentView;
    NSSegmentedControl *layout = (id)firstSubviewOfClass(content, NSSegmentedControl.class);
    NSPopUpButton *formats = nil, *presets = nil;
    NSSwitch *toggle = nil;
    NSMutableArray<NSButton *> *themes = [NSMutableArray array];
    for (NSView *item in content.subviews) {
        if ([item isKindOfClass:NSPopUpButton.class]) {
            NSPopUpButton *popup = (id)item;
            if (popup.pullsDown)
                presets = popup;
            else if (popup.tag == 2)
                formats = popup;
        } else if ([item isKindOfClass:NSSwitch.class] && item.tag == 2) {
            toggle = (id)item;
        } else if ([item isKindOfClass:NSButton.class] && [menuThemeNames() containsObject:[(NSButton *)item title]]) {
            [themes addObject:(NSButton *)item];
        }
    }
    CHECK(themes.count == 4 && presets.numberOfItems == 6 && layout.segmentCount == 3);
    NSRect settings = window.frame;
    NSRect dashboard = NSMakeRect(NSMinX(settings), NSMaxY(settings) - 345, 364, 345);
    NSRect wide = NSInsetRect(settings, -500, 0);
    NSRect side = [controller previewFrameForDashboard:dashboard onScreen:wide];
    CHECK(NSContainsRect(wide, side) && !NSIntersectsRect(settings, side));
    NSRect below = [controller previewFrameForDashboard:dashboard onScreen:settings];
    CHECK(NSContainsRect(settings, below) && NSMaxY(below) < NSMinY([window convertRectToScreen:themes[0].frame]));

    MenuTheme original = saved;
    NSEvent *enter = themeEvent(window, NSEventTypeMouseEntered);
    NSEvent *leave = themeEvent(window, NSEventTypeMouseExited);
    [themes[ThemeOrbit] mouseEntered:enter];
    CHECK(preview && menuTheme() == ThemeOrbit && changes == 0);
    [themes[ThemeOrbit] mouseExited:leave];
    [themes[ThemeFolio] mouseEntered:enter];
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.2]];
    CHECK(preview && menuTheme() == ThemeFolio && themes[original].state == NSControlStateValueOn);
    [themes[ThemeFolio] mouseExited:leave];
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.2]];
    CHECK(!preview && menuTheme() == original && changes == 0);
    for (NSButton *button in themes) {
        [button performClick:nil];
        CHECK(preview && menuTheme() == button.tag && saved == button.tag);
    }
    [themes[ThemeTide] mouseEntered:enter];
    [themes[ThemeTide] mouseExited:leave];
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.2]];
    CHECK(preview && menuTheme() == ThemeTerminal && changes == 4);
    [themes[ThemeOrbit] mouseEntered:enter];
    CHECK(toggle.state == NSControlStateValueOn && formats.indexOfSelectedItem == NameAndBar);
    [formats selectItemAtIndex:NameAndNumber];
    [formats sendAction:formats.action to:formats.target];
    CHECK(!preview && menuTheme() == ThemeTerminal && saved == ThemeTerminal);
    layout.selectedSegment = CombinedMetrics;
    [layout sendAction:layout.action to:layout.target];
    CHECK(formats.hidden && controller.options.grouping == CombinedMetrics);
    toggle.state = NSControlStateValueOff;
    [toggle sendAction:toggle.action to:toggle.target];
    CHECK(!(controller.options.visible & ShowGPU));
    layout.selectedSegment = SeparateMetrics;
    [layout sendAction:layout.action to:layout.target];
    CHECK(!formats.hidden && !formats.enabled && formats.indexOfSelectedItem == NameAndNumber);
    CHECK(controller.options.styles[0] == NameAndBar && controller.options.styles[1] == NameAndNumber);
    [presets selectItemAtIndex:ReadoutPairs + 1];
    [presets sendAction:presets.action to:presets.target];
    CHECK(controller.options.visible == ShowAll && controller.options.grouping == PairedMetrics);
    CHECK(toggle.state == NSControlStateValueOn && changes == 9);
    [themes[ThemeFolio] mouseEntered:enter];
    [window cancelOperation:nil];
    CHECK(!preview && menuTheme() == saved && changes == 9);
    [themes[ThemeTide] mouseEntered:enter];
    [controller close];
    CHECK(!preview && menuTheme() == saved && changes == 9);
    setMenuTheme(ThemeTide);
    return 0;
}

static int checkFlyouts(SystemSample sample, BatterySample battery) {
    Dashboard *dashboard = [Dashboard new];
    dashboard.archive = [History new];
    dashboard.archive.screenOn = @{ @(floor(NSDate.date.timeIntervalSince1970 / 3600) * 3600) : @900 };
    NSPanel *parent =
        [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 301, 650)
                                   styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                     backing:NSBackingStoreBuffered
                                       defer:NO];
    parent.contentViewController = dashboard;
    parent.releasedWhenClosed = NO;
    [dashboard sizeForScreen:NSScreen.mainScreen];
    Details *d = [Details new];
    [dashboard.archive add:@"Airflow 1" first:37 second:0 time:NSDate.date.timeIntervalSince1970];
    d.hasRates = YES;
    d.temperatures = @{@"CPU Efficiency Core 1":@42, @"CPU Performance Core 1":@53, @"Wi-Fi":@48};
    d.diskProcesses = @[[ProcessRow new]];
    d.accessories = @{@"Left" : @74, @"Case" : @100, @"Right" : @72};
    d.batteryHealth = @85;
    d.energyMode = @"Automatic";
    d.batteryCondition = @"Normal";
    d.power = @{
        @"AdapterDetails" : @{@"Watts" : @65},
        @"CycleCount" : @411,
        @"BatteryData" :
            @{@"DesignCapacity" : @6249, @"FullChargeCapacity" : @5088, @"NominalChargeCapacity" : @5240}
    };
    d.network = @{
        @"interfaces" : @[ @{
            @"name" : @"Wi-Fi",
            @"bsd" : @"en0",
            @"wifi" : @{@"rssi" : @-53, @"noise" : @-90, @"mode" : @"802.11ax"},
            @"v4" : @{@"SubnetMasks" : @[ @"255.255.255.0" ]}
        } ],
        @"publicAddresses" : @[ @"192.0.2.1", @"2001:db8::1" ]
    };
    MountedDisk *volume = [MountedDisk new];
    volume.path = @"/Volumes/Media";
    volume.capacity = 2000000000;
    volume.freeBytes = 500000000;
    d.networkDisks = @[ volume ];
    d.ssdHealth = 94;
    d.capacity = 994662584320;
    d.hasPurgeableEstimate = YES;
    d.dataUsed = 915110000000;
    d.available = 64507671084;
    d.rawFree = 44562513920;
    CHECK(d.purgeableBytes == 19945157164 && d.usedBytes == 895164842836);
    CHECK(lround(100.0 * d.usedBytes / d.capacity) == 90);
    sample.hasSwap = YES;
    sample.swapUsed = 3ULL << 30;
    sample.swapTotal = 4ULL << 30;
    sample.memory = 100;
    [dashboard update:sample
              battery:battery
              history:[NSData dataWithBytes:&sample length:sizeof(sample)]
              details:d];
    [parent setContentSize:dashboard.preferredContentSize];
    NSRect visible = NSScreen.mainScreen.visibleFrame;
    [parent setFrameTopLeftPoint:NSMakePoint(NSMaxX(visible) - NSWidth(parent.frame), NSMaxY(visible))];
    [parent orderBack:nil];
    MenuBackdrop *background = [MenuBackdrop new];
    [background showBehindWindow:parent];
    [background makeKeyWindow];
    CHECK(background.keyWindow && !parent.keyWindow);
    CHECK(checkBackdrop(background, parent) == 0);
    MenuCanvas *canvas = [(NSScrollView *)dashboard.view documentView];
    CHECK(canvas.highlightedSection == NSNotFound);
    if (menuTheme() != ThemeTide) {
        NSAppearanceName name = menuTheme() == ThemeFolio ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua;
        CHECK([canvas.sheet.effectiveAppearance.name isEqual:name]);
    } else if (@available(macOS 26, *)) {
        NSGlassEffectView *glass = (NSGlassEffectView *)firstSubviewOfClass(canvas, NSGlassEffectView.class);
        CHECK(glass && glass.style == NSGlassEffectViewStyleClear && !glass.tintColor);
    }
    NSArray *ids = @[@(CPU), @(GPU), @(Memory), @(Network), @(Battery), @(Disk), @(Sensors)];
    NSArray *children = canvas.accessibilityChildren;
    CHECK(children.count == ids.count + 1);
    CHECK(NSHeight(canvas.bounds) <= 410);
    CHECK(firstSubviewOfClass(canvas, NSSegmentedControl.class) == nil);
    NSButton *logo = children.lastObject;
    CHECK([logo.accessibilityLabel isEqual:menuAppName()] && logo.action == @selector(showAppMenu:));
    CHECK(logo.image && NSMidX(logo.frame) == NSWidth(canvas.sheet.bounds) / 2);
    if (menuTheme() == ThemeTerminal)
        CHECK(menuCornerRadius() == 3);
    [parent.contentView layoutSubtreeIfNeeded];
    NSPoint center = [logo convertPoint:NSMakePoint(NSMidX(logo.bounds), NSMidY(logo.bounds))
                                toView:canvas.superview];
    NSView *hit = [canvas hitTest:center];
    CHECK(hit == logo || [hit isDescendantOf:logo]);
    NSMenu *commands = menuAppCommands();
    NSMenu *toolbox = [commands itemWithTitle:@"Tools"].submenu;
    NSArray *utilities = @[ @"Activity Monitor", @"Console", @"Terminal", @"Disk Utility", @"System Information" ];
    NSArray *shortcuts = [utilities arrayByAddingObjectsFromArray:@[ @"Network Settings", @"Battery Settings" ]];
    CHECK(toolbox.numberOfItems == (NSInteger)shortcuts.count + 1);
    for (NSString *name in shortcuts) {
        NSMenuItem *item = [toolbox itemWithTitle:name];
        CHECK(item.image && item.target == NSApp.delegate && item.action == @selector(openShortcut:));
        NSURL *url = item.representedObject;
        if ([utilities containsObject:name])
            CHECK(url.isFileURL && [url.lastPathComponent.stringByDeletingPathExtension isEqual:name]);
        else
            CHECK([url.scheme isEqual:@"x-apple.systempreferences"] &&
                  [url.absoluteString containsString:[name stringByReplacingOccurrencesOfString:@" " withString:@"-"]]);
    }
    CHECK(![toolbox itemWithTitle:menuAppName()]);
    NSMenuItem *settings = [commands itemWithTitle:@"Settings…"];
    CHECK(commands.numberOfItems == 4 && settings.image && !settings.submenu);
    CHECK(settings.action == @selector(showSettings:) && settings.target == NSApp.delegate);
    NSSegmentedControl *period = nil;
    NSRect top = NSInsetRect(canvas.visibleRect, 8, 8);
    NSDictionary *controls = [NSDictionary dictionaryWithObjects:[children subarrayWithRange:NSMakeRange(0, ids.count)]
                                                        forKeys:ids];
    NSMenuItem *quit = commands.itemArray.lastObject;
    CHECK([quit.title isEqual:[@"Quit " stringByAppendingString:menuAppName()]]);
    CHECK(quit.action == @selector(terminate:) && [quit.keyEquivalent isEqual:@"q"]);
    for (NSNumber *number in ids) {
        Section section = number.integerValue;
        NSRect row = [controls[number] accessibilityFrameInParentSpace];
        [canvas mouseMoved:pointerEvent(canvas, row, NSEventTypeMouseMoved, 0)];
        CHECK(canvas.highlightedSection == (NSUInteger)section);
        CHECK(checkAlignment(canvas, top, menuChild(parent)) == 0);
        CHECK([controls[number] accessibilityPerformPress]);
        NSWindow *flyout = menuChild(parent);
        CHECK(flyout.visible && !flyout.hasShadow && parent.childWindows.count == 2);
        [flyout.contentView layoutSubtreeIfNeeded];
        CHECK(!flyout.keyWindow && !parent.keyWindow);
        CHECK(canvas.highlightedSection == (NSUInteger)section);
        CHECK(checkAlignment(canvas, top, flyout) == 0);
        CHECK(checkBackdrop(background, parent) == 0);
        NSView *detail = [(NSScrollView *)flyout.contentView documentView];
        // Force the header and its fractional-size unit font to draw before the next hover.
        [detail display];
        CHECK(detail.accessibilityChildren.count && NSWidth(detail.bounds) == NSWidth(canvas.bounds));
        for (id element in detail.accessibilityChildren)
            CHECK(![element isKindOfClass:NSButton.class] ||
                  (section == Disk && element == detail.accessibilityChildren.lastObject));
        CHECK(detail.subviews.count == 1);
        period = (NSSegmentedControl *)firstSubviewOfClass(detail, NSSegmentedControl.class);
        CHECK(period.segmentCount == 3);
        CHECK([detail hitTest:[period convertPoint:NSMakePoint(NSMidX(period.bounds), NSMidY(period.bounds))
                                              toView:detail.superview]] == period);
        NSString *summary = panelText(detail);
        if (section == CPU || section == GPU) {
            CHECK([summary containsString:section == CPU ? @"CPU Processes" : @"GPU Processes"]);
            CHECK([summary containsString:@"Load"] == (section == CPU));
            CHECK([summary containsString:@"Uptime"] == (section == CPU));
            CHECK(period.selectedSegment == 1);
        }
        if (section == Memory) {
            if (menuTheme() == ThemeTide)
                CHECK(checkMemoryRing(detail) == 0);
            CHECK([summary containsString:@"3.0 GB of 4.0 GB"]);
            for (id item in detail.accessibilityChildren)
                if ([[item accessibilityLabel] hasPrefix:@"Swap"]) {
                    CGFloat y = NSMidY([item accessibilityFrameInParentSpace]);
                    CHECK([panelText(hoverPanel(detail, 42, y)) containsString:@"Swap"]);
                }
        }
        if (section == Battery) {
            CHECK([summary containsString:@"AirPods Pro"]);
            CHECK(period.selectedSegment == 2);
            period.selectedSegment = 0;
            CHECK([period sendAction:period.action to:period.target]);
            CHECK([summary containsString:@"Automatic"] &&
                  [summary containsString:@"Using Significant Energy"]);
            CHECK([summary containsString:@"Screen On Usage"] && [summary containsString:@"15m"]);
            CHECK([summary containsString:@"85%"] && [summary rangeOfString:@"Battery Health"].location >
                  [summary rangeOfString:@"Processes"].location);
            NSString *health = nil;
            for (id item in detail.accessibilityChildren)
                if ([[item accessibilityLabel] hasPrefix:@"Battery Health"])
                    health = panelText(hoverPanel(detail, 45, NSMidY([item accessibilityFrameInParentSpace])));
            CHECK([health containsString:@"65 W"] && [health containsString:@"Normal"]);
            CHECK([health
                containsString:[NSNumberFormatter localizedStringFromNumber:@5088
                                                                numberStyle:NSNumberFormatterDecimalStyle]]);
            CHECK([panelText(hoverPanel(detail, 45, 161)) containsString:@"Battery"]);
        }
        if (section == Disk) {
            NSButton *link = detail.accessibilityChildren.lastObject;
            CHECK([link isKindOfClass:NSButton.class] && [link.title isEqual:@"Git Worktrees"]);
            CHECK(link.action == @selector(showWorktrees:) && link.target == NSApp.delegate && !link.hidden);
            NSPoint center = [link convertPoint:NSMakePoint(NSMidX(link.bounds), NSMidY(link.bounds))
                                        toView:detail.superview];
            CHECK([detail hitTest:center] == link);
            CHECK([summary rangeOfString:@"Git Worktrees"].location > [summary rangeOfString:@"Processes"].location);
            CHECK([summary containsString:@"0 B/s"]);
            CHECK([summary containsString:@"Network Disks"] && [summary containsString:@"Media"]);
            NSString *storage = panelText(hoverPanel(detail, 50, 228));
            CHECK([storage containsString:@"94%"] && [storage containsString:@"895.2 GB"]);
            CHECK([storage containsString:@"64.5 GB"]);
            CHECK([panelText(hoverPanel(detail, 50, 288)) containsString:@"1.5 GB"]);
            CHECK([panelText(hoverPanel(detail, 50, 345)) containsString:@"Disk Activity"]);
        }
        if (section == Network) {
            CHECK([summary containsString:@"Ping"]);
            CHECK([summary containsString:@"192.0.2.1"] && [summary containsString:@"2001:db8::1"]);
            NSString *wifi = panelText(hoverPanel(detail, 38, 382));
            CHECK([wifi containsString:@"37 dB"] && [wifi containsString:@"255.255.255.0"]);
        }
        if (section == Sensors) {
            CHECK([summary containsString:@"CPU Efficiency Core 1 42°"]);
            CHECK([summary containsString:@"Airflow 1 ~37°"] && [summary containsString:@"last 30 s"]);
            CHECK([panelText(hoverPanel(detail, 44, 333)) containsString:@"CPU Efficiency Core 1"]);
            CHECK([panelText(hoverPanel(detail, 250, 405)) containsString:@"Wi-Fi"]);
        }
        if (section == CPU) {
            NSRect plot = NSMakeRect(24, 98, NSWidth(detail.bounds) - 48, 79);
            [detail mouseMoved:pointerEvent(detail, plot, NSEventTypeMouseMoved, 0)];
            // Opening either level must finish in the input event, without a dwell timer.
            NSWindow *chart = menuChild(flyout);
            CHECK(chart.visible && !chart.hasShadow && parent.childWindows.count == 2);
            CHECK(checkAlignment(detail, plot, chart) == 0);
            CHECK(checkBackdrop(background, parent) == 0);
            NSView *graph = [(NSScrollView *)chart.contentView documentView];
            NSPopUpButton *selector = (NSPopUpButton *)firstSubviewOfClass(graph, NSPopUpButton.class);
            CHECK([graph hitTest:[selector convertPoint:NSMakePoint(NSMidX(selector.bounds),
                                                                    NSMidY(selector.bounds))
                                                 toView:graph.superview]] == selector);
            CHECK(selector.numberOfItems == (NSInteger)History.rangeNames.count);
            [selector selectItemAtIndex:3];
            CHECK([selector sendAction:selector.action to:selector.target]);
        }
    }
    [dashboard dismissFlyouts];
    CHECK(canvas.highlightedSection == NSNotFound);
    NSRect batteryRect = [controls[@(Battery)] accessibilityFrameInParentSpace];
    NSRect cpuRect = [controls[@(CPU)] accessibilityFrameInParentSpace];
    [canvas mouseDown:pointerEvent(canvas, batteryRect, NSEventTypeLeftMouseDown, 0)];
    [canvas mouseMoved:pointerEvent(canvas, cpuRect, NSEventTypeMouseMoved, 0)];
    CHECK(canvas.highlightedSection == Battery);
    [canvas mouseMoved:pointerEvent(canvas, NSMakeRect(25, NSHeight(canvas.bounds) - 34, 40, 20),
                                    NSEventTypeMouseMoved, 0)];
    CHECK(canvas.highlightedSection == NSNotFound && period.selectedSegment == 0);
    [canvas mouseMoved:pointerEvent(canvas, cpuRect, NSEventTypeMouseMoved, 0)];
    CHECK(canvas.highlightedSection == CPU && period.selectedSegment == 1);
    [dashboard dismissFlyouts];
    [parent setFrameTopLeftPoint:NSMakePoint(NSMinX(visible), NSMaxY(visible))];
    CHECK([controls[@(Battery)] accessibilityPerformPress] && period.selectedSegment == 0);
    CHECK([controls[@(Network)] accessibilityPerformPress]);
    NSWindow *right = menuChild(parent);
    CHECK(NSMinX(right.frame) > NSMinX(parent.frame));
    CHECK(checkAlignment(canvas, top, right) == 0);
    [dashboard dismissFlyouts];
    CHECK(parent.childWindows.count == 1 && background.visible);
    CHECK(checkBackdrop(background, parent) == 0);
    NSEvent *escape = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0
                                      timestamp:NSProcessInfo.processInfo.systemUptime
                                   windowNumber:background.windowNumber context:nil characters:@"\e"
                    charactersIgnoringModifiers:@"\e" isARepeat:NO keyCode:53];
    [NSApp sendEvent:escape];
    CHECK(!parent.visible);
    [background dismiss];
    CHECK(parent.childWindows.count == 0);
    [parent orderOut:nil];
    return 0;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
        SystemSample sample = {.upload = 11000, .download = 32000, .cpu = 17, .gpu = 37, .memory = 33};
        BatterySample battery = {.percent = 39, .minutes = 121};
        Readout *readout = [[Readout alloc] initWithSystem:sample battery:battery];
        NSArray *reference = @[ @"11 KB/s", @"32 KB/s", @"17%", @"37%", @"33%", @"2:01", @"39%" ];
        CHECK([readout.fields isEqual:reference]);
        NSImage *image = readout.image;
        CHECK(!image.isTemplate && image.size.height == 22);
        CHECK(checkReadoutInk(image, NSAppearanceNameAqua, 0) == 0);
        CHECK(checkReadoutInk(image, NSAppearanceNameDarkAqua, 1) == 0);
        CGFloat referenceWidth = image.size.width;
        CHECK(Readout.layoutNames.count == 5);
        for (ReadoutLayout layout = ReadoutCompact; layout <= ReadoutLabeledMeters; layout++) {
            NSImage *option = [readout imageForLayout:layout];
            CHECK(option.size.height == 22 && option.size.width < referenceWidth);
            CHECK(checkReadoutInk(option, NSAppearanceNameAqua, 0) == 0);
            CHECK(checkReadoutInk(option, NSAppearanceNameDarkAqua, 1) == 0);
        }

        CHECK(checkMenuBarOptions(readout) == 0);
        CHECK(checkSettings(readout) == 0);

        BatterySample plugged = battery;
        plugged.externalPower = YES;
        Readout *paused = [[Readout alloc] initWithSystem:sample battery:plugged];
        CHECK(![paused.accessibilityLabel containsString:@"charging"]);
        plugged.charging = YES;
        Readout *charging = [[Readout alloc] initWithSystem:sample battery:plugged];
        CHECK([charging.accessibilityLabel containsString:@"39%, charging"]);
        for (ReadoutLayout layout = ReadoutClassic; layout <= ReadoutLabeledMeters; layout++) {
            NSImage *onBattery = [readout imageForLayout:layout];
            NSImage *onCharge = [charging imageForLayout:layout];
            CHECK(onCharge.size.height == onBattery.size.height);
            CHECK(![onCharge.TIFFRepresentation isEqual:onBattery.TIFFRepresentation]);
        }

        sample.upload = 6123456;
        sample.download = 0;
        sample.cpu = 100;
        battery.minutes = -1;
        battery.externalPower = YES;
        readout = [[Readout alloc] initWithSystem:sample battery:battery];
        CHECK([readout.fields[0] isEqual:@"6 MB/s"] && [transferRate(sample.upload) isEqual:@"6.1 MB/s"]);
        CHECK([readout.fields[1] isEqual:@"0 KB/s"]);
        CHECK([readout.fields[5] isEqual:@"AC"]);
        CHECK(readout.image.size.width >= referenceWidth);
        sample.upload = 999600000;
        sample.download = 12900000;
        readout = [[Readout alloc] initWithSystem:sample battery:battery];
        CHECK([readout.fields[0] isEqual:@"1 GB/s"] && [readout.fields[1] isEqual:@"13 MB/s"]);
        battery.percent = 100;
        CHECK([[[[Readout alloc] initWithSystem:sample battery:battery] fields][5] isEqual:@"Full"]);
        CHECK([batteryStatus(battery) isEqual:@"Charged"]);
        CHECK([memorySize(36.0 * 1073741824) isEqual:@"36.0 GB"]);
        CHECK([elapsedDescription(195720) isEqual:@"2 days, 6 hours"]);

        battery.charging = YES;
        sample.gpu = -1;
        readout = [[Readout alloc] initWithSystem:sample battery:battery];
        CHECK([readout.fields[3] isEqual:@"—"] && [readout.fields[5] isEqual:@"—"]);

        Sampler *sampler = [Sampler new];
        SystemSample first = [sampler sample];
        CHECK(first.cpu == -1 && first.upload == -1 && first.download == -1);
        CHECK(isnan(first.readRate) && isnan(first.writeRate));
        // Wait up to one normal sample interval for the host CPU tick counters to advance.
        SystemSample second = first;
        for (int attempt = 0; attempt < 12 && second.cpu == -1; attempt++) {
            usleep(250000);
            second = [sampler sample];
        }
        CHECK(second.cpu >= 0 && second.cpu <= 100);
        CHECK(second.memory >= 0 && second.memory <= 100);
        CHECK(second.upload >= 0 && second.download >= 0);
        CHECK(second.gpu >= -1 && second.gpu <= 100);
        if (first.hasDisk && second.hasDisk)
            CHECK(second.readRate >= 0 && second.writeRate >= 0);
        CHECK(!second.hasSwap || second.swapTotal >= second.swapUsed);
        [sampler resetIntervals];
        SystemSample reset = [sampler sample];
        CHECK(reset.cpu == -1 && isnan(reset.readRate) && isnan(reset.writeRate));
        CHECK(checkHistory() == 0);
        CHECK(checkVolumeSampling() == 0);
        CHECK(checkBatteryAlerts() == 0);
        CHECK(checkChargeHistory() == 0);
        CHECK(checkScrollFade() == 0);
        CHECK(checkWorktreeSidebar() == 0);
        CHECK(menuThemeNamed(nil) == ThemeTide && menuThemeNamed(@"unknown") == ThemeTide);
        for (NSString *theme in menuThemeNames()) {
            setMenuTheme(menuThemeNamed(theme));
            CHECK(checkFlyouts(second, battery) == 0);
        }
        setMenuTheme(ThemeTide);
        NSLog(@"Passed settings, readout, sampling, sleep reset, history, storage, battery, network, and flyout checks.");
    }
    return 0;
}
