#import "Dashboard.h"
#import "Flyout.h"
#import "MenuDrawing.h"

static const CGFloat dashboardWidth = 301;
static NSString *fmt(double number, NSString *suffix) {
    return isfinite(number) && number >= 0 ? [NSString stringWithFormat:@"%.0f%@", number, suffix] : @"—";
}
static NSString *storage(double bytes) {
    if (bytes < 0 || !isfinite(bytes))
        return @"—";
    if (bytes >= 1e12)
        return [NSString stringWithFormat:@"%.2f TB", bytes / 1e12];
    if (bytes >= 1e9)
        return [NSString stringWithFormat:@"%.1f GB", bytes / 1e9];
    return [NSString stringWithFormat:@"%.0f MB", bytes / 1e6];
}
static NSColor *blue(void) { return [NSColor colorWithSRGBRed:0.035 green:0.48 blue:0.985 alpha:1]; }
static NSColor *pink(void) { return [NSColor colorWithSRGBRed:0.96 green:0.30 blue:0.62 alpha:1]; }
static NSColor *gold(void) { return [NSColor colorWithSRGBRed:1 green:0.78 blue:0.10 alpha:1]; }

static void text(NSString *str, NSRect rect, CGFloat size, NSColor *color, NSTextAlignment align) {
    if (!str)
        return;
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.alignment = align;
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    [str drawInRect:rect
        withAttributes:@{
            NSFontAttributeName : [NSFont systemFontOfSize:size],
            NSForegroundColorAttributeName : color,
            NSParagraphStyleAttributeName : style
        }];
}
static void dot(CGFloat x, CGFloat y, NSColor *color) {
    [color setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x, y, 8, 8)] fill];
}
static void lineRow(NSString *left, NSString *right, NSRect row) {
    CGFloat leftWidth =
        ceil([left sizeWithAttributes:@{NSFontAttributeName : [NSFont systemFontOfSize:12]}].width);
    NSRect title, value;
    NSDivideRect(row, &title, &value, leftWidth + 4, NSMinXEdge);
    text(left, title, 12, blue(), NSTextAlignmentLeft);
    text(right, value, 12, NSColor.labelColor, NSTextAlignmentRight);
}
static void bar(NSRect rect, double fraction) {
    NSBezierPath *outline = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(rect, 0.5, 0.5)
                                                            xRadius:2
                                                            yRadius:2];
    [NSColor.separatorColor setStroke];
    [outline stroke];
    rect.size.width *= fmin(1, fmax(0, fraction));
    if (rect.size.width > 0) {
        [blue() setFill];
        [[NSBezierPath bezierPathWithRoundedRect:rect xRadius:2 yRadius:2] fill];
    }
}
static void arc(CGContextRef cg, CGFloat x, CGFloat y, CGFloat radius, double start, double end,
                NSColor *color) {
    if (end <= start)
        return;
    CGContextSetStrokeColorWithColor(cg, color.CGColor);
    CGContextBeginPath(cg);
    CGContextAddArc(cg, x, y, radius, -M_PI_2 + start * M_PI * 2, -M_PI_2 + end * M_PI * 2, 0);
    CGContextStrokePath(cg);
}
static void gauge(CGFloat x, CGFloat y, CGFloat diameter, NSString *value, NSString *label, CGFloat valueSize,
                  double fraction, double second, double third) {
    CGContextRef cg = NSGraphicsContext.currentContext.CGContext;
    CGFloat stroke = diameter >= 90 ? 6 : diameter == 72 ? 2 : diameter >= 50 ? 3.8 : 2;
    CGContextSetLineWidth(cg, stroke);
    CGFloat r = (diameter - stroke) / 2;
    arc(cg, x, y, r, 0, 1, [NSColor.labelColor colorWithAlphaComponent:0.15]);
    double end = fmin(1, fmax(0, fraction));
    arc(cg, x, y, r, 0, end, blue());
    double next = fmin(1, end + fmax(0, second));
    arc(cg, x, y, r, end, next, pink());
    arc(cg, x, y, r, next, fmin(1, next + fmax(0, third)), gold());
    CGFloat labelSize = diameter > 75 ? 10.5 : 9.5;
    CGFloat top = y - (label ? (valueSize + labelSize + 4) / 2 : valueSize * .63);
    if ([value hasSuffix:@"%"] && valueSize >= 14) {
        NSMutableAttributedString *number = [[NSMutableAttributedString alloc]
            initWithString:value
                attributes:@{
                    NSFontAttributeName : [NSFont systemFontOfSize:valueSize],
                    NSForegroundColorAttributeName : NSColor.labelColor
                }];
        [number addAttribute:NSFontAttributeName
                       value:[NSFont systemFontOfSize:valueSize * .64]
                       range:NSMakeRange(value.length - 1, 1)];
        [number drawAtPoint:NSMakePoint(x - number.size.width / 2, top)];
    } else {
        text(value, NSMakeRect(x - diameter / 2, top, diameter, valueSize * 1.4), valueSize,
             NSColor.labelColor, NSTextAlignmentCenter);
    }
    if (label)
        text(label, NSMakeRect(x - diameter / 2, top + valueSize + 1, diameter, 16), labelSize,
             NSColor.secondaryLabelColor, NSTextAlignmentCenter);
}

static void drawHistory(NSData *data, Section section, NSSize size) {
    const SystemSample *samples = data.bytes;
    NSUInteger count = data.length / sizeof(*samples);
    CGFloat w = size.width, h = size.height;
    CGFloat columns = floor(w / 3);
    NSUInteger first = count > columns ? count - (NSUInteger)columns : 0;
    double peak = 1;
    if (section == Network)
        for (NSUInteger i = first; i < count; i++)
            peak = fmax(peak, fmax(samples[i].upload, samples[i].download));
    for (NSUInteger i = first; i < count; i++) {
        SystemSample s = samples[i];
        CGFloat x = w - 3 * (count - i);
        if (section == Network) {
            [pink() setFill];
            CGFloat up = fmax(0, s.upload) / peak * h / 2;
            NSRectFill(NSMakeRect(x, h / 2 - up, 2, up));
            [blue() setFill];
            NSRectFill(NSMakeRect(x, h / 2, 2, fmax(0, s.download) / peak * h / 2));
        } else {
            double a = section == CPU ? s.user : section == GPU ? s.gpu : s.memory;
            CGFloat firstHeight = fmax(0, a) * h / 100;
            [blue() setFill];
            NSRectFill(NSMakeRect(x, h - firstHeight, 2, firstHeight));
            if (section == CPU) {
                CGFloat secondHeight = fmax(0, s.kernel) * h / 100;
                [pink() setFill];
                NSRectFill(NSMakeRect(x, h - firstHeight - secondHeight, 2, secondHeight));
            }
        }
    }
}
static NSString *pageForSection(Section section) {
    NSArray *pages = @[
        @"Network", @"history/Ping", @"CPU", @"GPU", @"Memory", @"Battery", @"Disk", @"Sensors",
        @"history/Load", @"Uptime", @"AirPods Pro"
    ];
    return pages[section];
}

@interface SectionButton : NSAccessibilityElement
@property(copy) BOOL (^press)(void);
@end
@implementation SectionButton
- (BOOL)accessibilityPerformPress {
    return self.press && self.press();
}
@end

@interface DashboardCanvas : NSView
@property(copy) void (^sectionChanged)(Section);
@property(strong) History *archive;
- (void)hideSection;
@property SystemSample sample;
@property BatterySample battery;
@property(copy) NSData *history;
@property(strong) Details *details;
@property(copy) NSArray<NSString *> *fields;
- (void)refresh;
@end

@implementation DashboardCanvas {
    NSMutableArray<NSValue *> *_rects;
    NSArray<NSString *> *_accessoryNames;
    NSCache<NSNumber *, NSImage *> *_icons;
    NSMutableArray<NSButton *> *_launchers;
    Flyout *_flyout;
    Section _reported;
    NSString *_target;
    NSTrackingArea *_tracking;
    NSInteger _hovered;
}
- (BOOL)isFlipped {
    return YES;
}
- (instancetype)initWithFrame:(NSRect)rect {
    if ((self = [super initWithFrame:rect])) {
        _hovered = NoSection;
        _reported = NoSection;
        _launchers = [NSMutableArray array];
        NSArray *utilityNames =
            @[ @"Activity Monitor", @"Console", @"Terminal", @"System Information", @"Stats Menu" ];
        for (NSString *name in utilityNames) {
            NSURL *url = [NSURL fileURLWithPath:[@"/System/Applications/Utilities"
                                                    stringByAppendingPathComponent:
                                                        [name stringByAppendingPathExtension:@"app"]]];
            BOOL ownMenu = [name isEqual:@"Stats Menu"];
            NSImage *icon = ownMenu ? [NSImage imageWithSystemSymbolName:@"chart.bar.xaxis"
                                                accessibilityDescription:name]
                                    : [NSWorkspace.sharedWorkspace iconForFile:url.path];
            NSButton *button = [NSButton buttonWithImage:icon target:self action:@selector(launch:)];
            button.bordered = NO;
            button.imagePosition = NSImageOnly;
            button.imageScaling = NSImageScaleProportionallyDown;
            button.toolTip = name;
            button.accessibilityLabel = name;
            button.identifier = name;
            [_launchers addObject:button];
            [self addSubview:button];
        }
        _icons = [NSCache new];
        _icons.countLimit = 32;
    }
    return self;
}
- (NSArray<NSString *> *)sectionInfo:(Section)section {
    Details *d = self.details;
    uint64_t ram = NSProcessInfo.processInfo.physicalMemory;
    switch (section) {
    case NoSection:
        return @[ @"Stats Menu", @"" ];
    case Network:
        return @[
            @"Network", [NSString stringWithFormat:@"Upload %@\nDownload %@", self.fields[0], self.fields[1]]
        ];
    case Ping:
        return @[ @"Ping", [NSString stringWithFormat:@"1.1.1.1   %@", d.latency ?: @"—"] ];
    case CPU:
        return @[
            @"CPU", [NSString stringWithFormat:@"User %@   System %@\nTemperature %@",
                                               fmt(_sample.user, @"%"), fmt(_sample.kernel, @"%"),
                                               fmt(d ? d.hardware.cpuTemperature : NAN, @"°C")]
        ];
    case GPU:
        return @[
            @"GPU",
            [NSString stringWithFormat:@"Utilization %@\nMemory %@\nFrequency %@", self.fields[3],
                                       storage(_sample.gpuBytes),
                                       d && isfinite(d.hardware.gpuGHz)
                                           ? [NSString stringWithFormat:@"%.2f GHz", d.hardware.gpuGHz]
                                           : @"—"]
        ];
    case Memory: {
        NSMutableString *lines = [NSMutableString
            stringWithFormat:@"App %@\nWired %@\nCompressed %@\nInstalled %@",
                             storage(_sample.appMemory * ram), storage(_sample.wiredMemory * ram),
                             storage(_sample.compressedMemory * ram), storage(ram)];
        for (ProcessRow *row in d.memoryProcesses)
            [lines appendFormat:@"\n%@   %@", row.name, storage(row.bytes)];
        return @[ @"Memory", lines ];
    }
    case Battery:
        return @[
            @"Battery", [NSString stringWithFormat:@"%@   %@\nCycles %@\nVoltage %.2f V", self.fields[6],
                                                   self.fields[5], d.power[@"CycleCount"] ?: @"—",
                                                   [d.power[@"Voltage"] doubleValue] / 1000]
        ];
    case Disk:
        return @[
            @"Disk", [NSString stringWithFormat:@"%@ available of %@\nData read %@\nData written %@",
                                                storage(d.available), storage(d.capacity),
                                                storage(d.readBytes), storage(d.writtenBytes)]
        ];
    case Sensors:
        return @[
            @"Sensors", [NSString stringWithFormat:@"CPU %@   GPU %@   Fans %@",
                                                   fmt(d ? d.hardware.cpuTemperature : NAN, @"°"),
                                                   fmt(d ? d.hardware.gpuTemperature : NAN, @"°"),
                                                   fmt(d ? d.hardware.fanPercent : NAN, @"%")]
        ];
    case Load:
        return @[ @"Load averages", d.load ?: @"—" ];
    case Uptime:
        return @[ @"Uptime", d.uptime ?: @"—" ];
    case Accessories:
        return @[ @"Bluetooth batteries", [_accessoryNames componentsJoinedByString:@", "] ];
    case Launchers:
        return @[ @"Utilities", @"Activity Monitor, Console, Terminal, System Information, Stats Menu" ];
    }
}
- (void)refresh {
    _accessoryNames =
        [_details.accessories.allKeys sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    CGFloat gpuRows = MIN(3, _details.gpuProcesses.count);
    CGFloat heights[] = {
        100, 42, 120, 95 + gpuRows * 17, 112, 40, 42, 88, 25, 25, (_accessoryNames.count ? 90 : 0), 34};
    _rects = [NSMutableArray array];
    [self removeAllToolTips];
    NSMutableArray *accessibility = [NSMutableArray array];
    CGFloat y = 8;
    for (Section s = Network; s <= Launchers; s++) {
        NSRect rect = NSMakeRect(8, y, dashboardWidth - 16, heights[s]);
        [_rects addObject:[NSValue valueWithRect:rect]];
        if (!heights[s])
            continue;

        NSArray *info = [self sectionInfo:s];
        SectionButton *element = [SectionButton
            accessibilityElementWithRole:s == Launchers ? NSAccessibilityGroupRole : NSAccessibilityButtonRole
                                   frame:NSZeroRect
                                   label:[info componentsJoinedByString:@". "]
                                  parent:self];
        element.accessibilityEnabled = YES;
        if (s != Launchers) {
            __weak DashboardCanvas *weakSelf = self;
            element.press = ^BOOL {
                DashboardCanvas *canvas = weakSelf;
                if (!canvas || !canvas.window.visible)
                    return NO;
                canvas->_hovered = s;
                canvas->_target = pageForSection(s);
                [canvas scrollRectToVisible:rect];
                [canvas showSection:s];
                return YES;
            };
        }
        element.accessibilityFrameInParentSpace = rect;
        [accessibility addObject:element];
        y += heights[s] + 7;
    }
    NSRect footer = _rects[Launchers].rectValue;
    for (NSUInteger i = 0; i < _launchers.count; i++) {
        _launchers[i].frame = NSMakeRect(15 + i * 61, footer.origin.y + 5, 26, 24);
    }
    [accessibility addObjectsFromArray:_launchers];
    self.accessibilityChildren = accessibility;
    [self setFrameSize:NSMakeSize(dashboardWidth, y)];
    self.needsDisplay = YES;
    if (_flyout.panel.visible)
        [self showSection:_hovered];
}
- (void)launch:(NSButton *)button {
    [self launchName:button.identifier sender:button];
}
- (void)launchName:(NSString *)name sender:(NSView *)button {
    if ([name isEqual:@"Stats Menu"]) {
        NSMenu *menu = [NSMenu new];
        [menu addItemWithTitle:@"Quit Stats Menu" action:@selector(terminate:) keyEquivalent:@"q"];
        [menu popUpMenuPositioningItem:nil atLocation:NSZeroPoint inView:button];
        return;
    }
    NSURL *url = [NSURL
        fileURLWithPath:[@"/System/Applications/Utilities"
                            stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"app"]]];
    [NSWorkspace.sharedWorkspace openApplicationAtURL:url
                                        configuration:NSWorkspaceOpenConfiguration.configuration
                                    completionHandler:nil];
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_tracking)
        [self removeTrackingArea:_tracking];
    _tracking = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                             options:NSTrackingInVisibleRect | NSTrackingActiveAlways |
                                                     NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited
                                               owner:self
                                            userInfo:nil];
    [self addTrackingArea:_tracking];
}

- (void)report:(Section)section {
    if (_reported == section)
        return;
    _reported = section;
    if (self.sectionChanged)
        self.sectionChanged(section);
}
- (void)hideSection {
    _hovered = NoSection;
    _target = nil;
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [_flyout dismiss];
    [self report:NoSection];
}
- (void)viewWillMoveToWindow:(NSWindow *)window {
    if (!window)
        [self hideSection];
    [super viewWillMoveToWindow:window];
}
- (void)leaveIfOutside {
    if (!_flyout.containsPointer && !NSPointInRect(NSEvent.mouseLocation, self.window.frame))
        [self hideSection];
}
- (void)scheduleExit {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(leaveIfOutside) object:nil];
    [self performSelector:@selector(leaveIfOutside) withObject:nil afterDelay:.32];
}
- (void)mouseExited:(NSEvent *)event {
    (void)event;
    [self scheduleExit];
}
- (void)mouseEntered:(NSEvent *)event {
    [self mouseMoved:event];
}
- (void)mouseMoved:(NSEvent *)event {
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    Section section = NoSection;
    for (Section i = Network; i < Launchers; i++)
        if (NSPointInRect(point, _rects[i].rectValue)) {
            section = i;
            break;
        }
    if (section == NoSection) {
        if (NSPointInRect(point, _rects[Launchers].rectValue))
            [self hideSection];
        return;
    }
    NSString *page = pageForSection(section);
    NSRect rect = _rects[section].rectValue;
    if (section == Battery && point.y >= NSMinY(rect) + 21)
        page = @"history/Battery";
    if (section == Disk && point.x > NSMaxX(rect) - 32)
        page = @"history/Disk Activity";
    if (section == _hovered && [_target isEqual:page])
        return;
    _hovered = section;
    _target = page;
    [self showSection:section];
}
- (void)mouseDown:(NSEvent *)event {
    [self mouseMoved:event];
}
- (void)showSection:(Section)section {
    if (section < 0 || section >= Launchers || !self.window.visible)
        return;
    if (!_flyout) {
        _flyout = [Flyout new];
        __weak DashboardCanvas *weakSelf = self;
        _flyout.drawPrimary = ^(Section section, NSRect card) {
            [weakSelf drawSection:section inRect:card];
        };
        _flyout.openUtility = ^(NSString *name, NSView *sender) {
            [weakSelf launchName:name sender:sender];
        };
        _flyout.pointerExited = ^{
            [weakSelf scheduleExit];
        };
    }
    NSRect anchor = [self.window convertRectToScreen:[self convertRect:_rects[section].rectValue toView:nil]];
    [_flyout presentPage:_target
                      at:anchor
                  parent:self.window
                 details:_details
                  sample:_sample
                 history:_archive];
    [self report:section];
}
- (void)graph:(BOOL)network inRect:(NSRect)rect {
    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform *offset = [NSAffineTransform transform];
    [offset translateXBy:NSMinX(rect) yBy:NSMinY(rect)];
    [offset concat];
    drawHistory(self.history, network ? Network : CPU, rect.size);
    [NSGraphicsContext restoreGraphicsState];
}
- (void)drawGPUProcess:(ProcessRow *)row inRect:(NSRect)rect {
    NSNumber *key = @(row.pid);
    NSImage *icon = [_icons objectForKey:key];
    if (!icon) {
        icon = [NSRunningApplication runningApplicationWithProcessIdentifier:row.pid].icon;
        if (!icon)
            icon = [NSImage imageWithSystemSymbolName:@"app" accessibilityDescription:nil];
        if (icon)
            [_icons setObject:icon forKey:key];
    }
    CGFloat x = NSMinX(rect), y = NSMinY(rect);
    drawMenuIcon(icon, NSMakeRect(x, y, 15, 15));
    NSString *value = [NSString stringWithFormat:@"%.1f%%", row.gpu];
    CGFloat valueWidth =
        ceil([value sizeWithAttributes:@{NSFontAttributeName : [NSFont systemFontOfSize:12]}].width) + 1;
    text(row.name, NSMakeRect(x + 19, y - 1, NSWidth(rect) - 23 - valueWidth, 17), 12, NSColor.labelColor,
         NSTextAlignmentLeft);
    text(value, NSMakeRect(NSMaxX(rect) - valueWidth, y - 1, valueWidth, 17), 12, NSColor.labelColor,
         NSTextAlignmentRight);
}
- (void)drawSection:(Section)s inRect:(NSRect)card {
    NSRect content = NSInsetRect(card, 8, 0);
    CGFloat left = NSMinX(content), right = NSMaxX(content), w = NSWidth(content), y = NSMinY(content);
    Details *d = _details;
    HardwareSample h = d ? d.hardware : (HardwareSample){NAN, NAN, NAN, NAN, NAN, NAN, NAN};
    NSColor *label = NSColor.labelColor;
    switch (s) {
    case NoSection:
        break;
    case Network:
        for (int i = 0; i < 2; i++) {
            CGFloat column = w / 2;
            CGFloat x = left + i * column;
            text(_fields[i], NSMakeRect(x, y + 5, column, 24), 18, label, NSTextAlignmentCenter);
            NSString *legend = i ? @"Download" : @"Upload";
            CGFloat start =
                x + (column -
                     [legend sizeWithAttributes:@{NSFontAttributeName : [NSFont systemFontOfSize:12]}].width -
                     13) /
                        2;
            dot(start, y + 29, i ? blue() : pink());
            text(legend, NSMakeRect(start + 12, y + 25, 85, 18), 12, NSColor.secondaryLabelColor,
                 NSTextAlignmentLeft);
        }
        [self graph:YES inRect:NSMakeRect(left, y + 45, w, NSHeight(card) > 100 ? NSHeight(card) - 71 : 45)];
        break;
    case Ping:
        lineRow(@"PING", nil, NSMakeRect(left, y + 5, w, 17));
        dot(left + 1, y + 27,
            [d.latency hasSuffix:@"ms"] ? NSColor.systemGreenColor : NSColor.tertiaryLabelColor);
        text(@"1.1.1.1", NSMakeRect(left + 15, y + 21, w / 2, 18), 12, label, NSTextAlignmentLeft);
        text(d.latency ?: @"—", NSMakeRect(right - 84, y + 21, 84, 18), 12, label, NSTextAlignmentRight);
        break;
    case CPU:
        lineRow(@"CPU",
                isfinite(h.cpuGHz)
                    ? [NSString stringWithFormat:@"%.2f GHz, %@", h.cpuGHz, fmt(h.cpuTemperature, @"°")]
                    : fmt(h.cpuTemperature, @"°"),
                NSMakeRect(left, y + 5, w, 17));
        [self graph:NO inRect:NSMakeRect(left, y + 24, w, 72)];
        for (int i = 0; i < 2; i++) {
            CGFloat gap = 8, column = (w - gap) / 2, x = left + i * (column + gap);
            dot(x, y + 105, i ? pink() : blue());
            text(i ? @"System" : @"User", NSMakeRect(x + 12, y + 100, column - 52, 17), 12, label,
                 NSTextAlignmentLeft);
            text(fmt(i ? _sample.kernel : _sample.user, @"%"), NSMakeRect(x + column - 40, y + 100, 40, 17),
                 12, label, NSTextAlignmentRight);
        }
        break;
    case GPU: {
        lineRow(@"GPU",
                fmt(isfinite(h.fps) ? fmin(h.fps, self.window.screen.maximumFramesPerSecond ?: 120) : NAN,
                    @" FPS"),
                NSMakeRect(left, y + 5, w, 17));
        double memory = d.gpuBudget ? _sample.gpuBytes / d.gpuBudget : NAN;
        NSArray *values = @[
            _fields[3], fmt(100 * memory, @"%"), fmt(h.gpuTemperature, @"°"),
            isfinite(h.gpuGHz) ? [NSString stringWithFormat:@"%.2f", h.gpuGHz] : @"—"
        ];
        double fractions[] = {_sample.gpu / 100.0, memory, h.gpuTemperature / 100, h.gpuGHz / h.maxGPUClock};
        NSArray *labels = @[ @"GPU", @"MEM", @"TMP", @"GHZ" ];
        for (int i = 0; i < 4; i++)
            gauge(left + 27 + i * (w - 54) / 3, y + 52, 54, values[i], labels[i], 14, fractions[i], 0, 0);
        for (NSUInteger i = 0; i < MIN(3, d.gpuProcesses.count); i++)
            [self drawGPUProcess:d.gpuProcesses[i] inRect:NSMakeRect(left, y + 86 + i * 17, w, 17)];
        break;
    }
    case Memory:
        gauge(left + w / 4, y + 56, 96, _fields[4], @"PRESSURE", 26, _sample.memory / 100.0, 0, 0);
        gauge(right - w / 4, y + 56, 96,
              fmt(100 * (_sample.appMemory + _sample.wiredMemory + _sample.compressedMemory), @"%"),
              @"MEMORY", 26, _sample.appMemory, _sample.wiredMemory, _sample.compressedMemory);
        break;
    case Battery: {
        NSString *time = [_fields[5] isEqual:@"AC"]
                             ? @"Power adapter"
                             : [NSString stringWithFormat:@"%@ %@", _fields[5],
                                                          _battery.charging ? @"until full" : @"remaining"];
        lineRow(@"BATTERY", time, NSMakeRect(left, y + 5, w, 17));
        bar(NSMakeRect(left, y + 24, w, 8), _battery.percent / 100.0);
        break;
    }
    case Disk: {
        double purgeable = MAX(0., (double)d.available - d.rawFree);
        double used =
            d.capacity ? (d.dataUsed ? MAX(0., d.dataUsed - purgeable) : (double)d.capacity - d.available) /
                             d.capacity
                       : NAN;
        gauge(left + 13, y + 21, 26, fmt(100 * used, @""), nil, 10, used, 0, 0);
        text(d.diskName ?: @"Macintosh HD", NSMakeRect(left + 32, y + 4, w - 52, 16), 12,
             NSColor.secondaryLabelColor, NSTextAlignmentLeft);
        text(d.capacity ? [NSString stringWithFormat:@"%@ available", storage(d.available)] : @"—",
             NSMakeRect(left + 32, y + 21, w - 52, 16), 12, label, NSTextAlignmentLeft);
        dot(right - 8, y + 9, [pink() colorWithAlphaComponent:d.reading ? 1 : .2]);
        dot(right - 8, y + 26, [blue() colorWithAlphaComponent:d.writing ? 1 : .2]);
        break;
    }
    case Sensors: {
        double values[] = {h.cpuTemperature, h.gpuTemperature, h.fanPercent};
        NSArray *labels = @[ @"CPU", @"GPU", @"FANS" ];
        for (int i = 0; i < 3; i++) {
            CGFloat x = left + (i + .5) * w / 3;
            gauge(x, y + 44, 72, @"", nil, 16, values[i] / 100, 0, 0);
            text(labels[i], NSMakeRect(x - 30, y + (i == 2 ? 25 : 16), 60, 16), 10.5, label,
                 NSTextAlignmentCenter);
            text(fmt(values[i], i == 2 ? @"%" : @"°"), NSMakeRect(x - 34, y + (i == 2 ? 38 : 29), 68, 29), 18,
                 label, NSTextAlignmentCenter);
            if (i < 2) {
                double clock = i == 0 ? h.cpuGHz : h.gpuGHz;
                NSString *ghz = isfinite(clock) ? [NSString stringWithFormat:@"%.2fGHz", clock] : @"—";
                text(ghz, NSMakeRect(x - 32, y + 51, 64, 16), 11, NSColor.secondaryLabelColor,
                     NSTextAlignmentCenter);
            }
        }
        break;
    }
    case Load:
        lineRow(@"LOAD", d.load ?: @"—", NSMakeRect(left, y + 4, w, 17));
        break;
    case Uptime:
        lineRow(@"UPTIME", d.uptime ?: @"—", NSMakeRect(left, y + 4, w, 17));
        break;
    case Accessories: {
        lineRow(@"AIRPODS PRO", nil, NSMakeRect(left, y + 5, w, 17));
        NSArray *names = @[ @"Left", @"Case", @"Right" ],
                *symbols =
                    @[ @"airpodpro.left", @"airpodspro.chargingcase.wireless.fill", @"airpodpro.right" ];
        for (NSUInteger i = 0; i < 3; i++) {
            NSNumber *level = d.accessories[names[i]];
            CGFloat x = left + 30 + i * (w - 60) / 2;
            double percent = level ? level.doubleValue : NAN;
            gauge(x, y + 52, 60, @"", nil, 13, percent / 100, 0, 0);
            text(fmt(percent, @"%"), NSMakeRect(x - 24, y + 35, 48, 18), 13, label, NSTextAlignmentCenter);
            NSImage *icon = [NSImage imageWithSystemSymbolName:symbols[i] accessibilityDescription:names[i]];
            drawMenuIcon(icon, NSMakeRect(x - 9, y + 53, 18, 16));
        }
        break;
    }
    case Launchers:
        break;
    }
}
- (void)drawRect:(NSRect)dirty {
    BOOL dark = [[self.effectiveAppearance
        bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]]
        isEqual:NSAppearanceNameDarkAqua];
    [[NSColor colorWithWhite:dark ? 0.15 : 0.96 alpha:1] setFill];
    NSRectFill(dirty);
    for (NSUInteger i = 0; i < _rects.count; i++) {
        NSRect r = _rects[i].rectValue;
        if (!NSIntersectsRect(dirty, r))
            continue;
        NSBezierPath *card = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, .5, .5)
                                                             xRadius:8
                                                             yRadius:8];
        [[NSColor.labelColor colorWithAlphaComponent:0.08] setStroke];
        [card stroke];
        [self drawSection:(Section)i inRect:r];
    }
}
@end

@implementation Dashboard {
    DashboardCanvas *_canvas;
    NSScrollView *_scroll;
    CGFloat _maxHeight;
}
- (void)dismissFlyouts {
    [_canvas hideSection];
}
- (void)loadView {
    _canvas = [[DashboardCanvas alloc] initWithFrame:NSMakeRect(0, 0, dashboardWidth, 500)];
    _scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, dashboardWidth, 500)];
    _scroll.hasVerticalScroller = YES;
    _scroll.scrollerStyle = NSScrollerStyleOverlay;
    _scroll.autohidesScrollers = YES;
    _scroll.drawsBackground = NO;
    _scroll.documentView = _canvas;
    self.view = _scroll;
}
- (void)sizeForScreen:(NSScreen *)screen {
    _maxHeight = MAX(180, screen.visibleFrame.size.height);
    self.preferredContentSize = NSMakeSize(dashboardWidth, MIN(_canvas.frame.size.height, _maxHeight));
}
- (void)update:(SystemSample)sample
       battery:(BatterySample)battery
       history:(NSData *)history
       details:(Details *)details {
    (void)self.view;
    _canvas.archive = self.archive;
    _canvas.sectionChanged = self.sectionChanged;
    _canvas.sample = sample;
    _canvas.battery = battery;
    _canvas.history = history;
    _canvas.details = details;
    _canvas.fields = [[[Readout alloc] initWithSystem:sample battery:battery] fields];
    [_canvas refresh];
    self.preferredContentSize = NSMakeSize(dashboardWidth, MIN(_canvas.frame.size.height, _maxHeight ?: 700));
}
@end
