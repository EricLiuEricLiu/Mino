#import "Dashboard.h"
#import "TideGraph.h"
#import "Flyout.h"
#import "MenuDrawing.h"
#import "MenuSurface.h"

static const CGFloat dashboardWidth = 364;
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

static void text(NSString *str, NSRect rect, CGFloat size, NSColor *color, NSTextAlignment align) {
    if (!str)
        return;
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.alignment = align;
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    [str drawInRect:rect
        withAttributes:@{
            NSFontAttributeName : menuFont(size),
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
        ceil([left sizeWithAttributes:@{NSFontAttributeName : menuFont(12)}].width);
    NSRect title, value;
    NSDivideRect(row, &title, &value, leftWidth + 4, NSMinXEdge);
    text(left, title, 12, tideColor(CPU), NSTextAlignmentLeft);
    text(right, value, 12, NSColor.labelColor, NSTextAlignmentRight);
}
static void bar(NSRect rect, double fraction) {
    NSBezierPath *outline = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(rect, 0.5, 0.5)
                                                            xRadius:2
                                                            yRadius:2];
    [[NSColor.labelColor colorWithAlphaComponent:.14] setFill];
    [outline fill];
    rect.size.width *= fmin(1, fmax(0, fraction));
    if (rect.size.width > 0) {
        [primarySeries() setFill];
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
    arc(cg, x, y, r, 0, end, primarySeries());
    double next = fmin(1, end + fmax(0, second));
    arc(cg, x, y, r, end, next, secondarySeries());
    arc(cg, x, y, r, next, fmin(1, next + fmax(0, third)), tertiarySeries());
    CGFloat labelSize = diameter > 75 ? 10.5 : 9.5;
    CGFloat top = y - (label ? (valueSize + labelSize + 4) / 2 : valueSize * .63);
    if ([value hasSuffix:@"%"] && valueSize >= 14) {
        NSMutableAttributedString *number = [[NSMutableAttributedString alloc]
            initWithString:value
                attributes:@{
                    NSFontAttributeName : menuFont(valueSize),
                    NSForegroundColorAttributeName : NSColor.labelColor
                }];
        [number addAttribute:NSFontAttributeName
                       value:menuFont(valueSize * .64)
                       range:NSMakeRange(value.length - 1, 1)];
        [number drawAtPoint:NSMakePoint(x - number.size.width / 2, top)];
    } else {
        text(value, NSMakeRect(x - diameter / 2, top, diameter, valueSize * 1.4), valueSize,
             NSColor.labelColor, NSTextAlignmentCenter);
    }
    if (label)
        text(label, NSMakeRect(x - diameter / 2, top + valueSize + 1, diameter, 16), labelSize,
             menuSecondaryLabel(), NSTextAlignmentCenter);
}

static void drawHistory(NSData *data, Section section, NSSize size) {
    const SystemSample *samples = data.bytes;
    NSUInteger count = data.length / sizeof(*samples);
    CGFloat w = size.width, h = size.height;
    CGFloat columns = floor(w / 3);
    NSUInteger first = count > columns ? count - (NSUInteger)columns : 0;
    double peakUp = 1, peakDown = 1;
    if (section == Network)
        for (NSUInteger i = first; i < count; i++) {
            peakUp = fmax(peakUp, samples[i].upload);
            peakDown = fmax(peakDown, samples[i].download);
        }
    for (NSUInteger i = first; i < count; i++) {
        SystemSample s = samples[i];
        CGFloat x = w - 3 * (count - i);
        if (section == Network) {
            [secondarySeries() setFill];
            CGFloat up = fmax(0, s.upload) / peakUp * h / 2;
            NSRectFill(NSMakeRect(x, h / 2 - up, 2, up));
            [primarySeries() setFill];
            NSRectFill(NSMakeRect(x, h / 2, 2, fmax(0, s.download) / peakDown * h / 2));
        } else {
            double a = section == CPU ? s.user : section == GPU ? s.gpu : s.memory;
            CGFloat firstHeight = fmax(0, a) * h / 100;
            [primarySeries() setFill];
            NSRectFill(NSMakeRect(x, h - firstHeight, 2, firstHeight));
            if (section == CPU) {
                CGFloat secondHeight = fmax(0, s.kernel) * h / 100;
                [secondarySeries() setFill];
                NSRectFill(NSMakeRect(x, h - firstHeight - secondHeight, 2, secondHeight));
            }
        }
    }
}
static NSString *pageForSection(Section section) {
    NSArray *pages = @[
        @"Network", @"Network", @"CPU", @"GPU", @"Memory", @"Battery", @"Disk", @"Sensors", @"CPU", @"CPU",
        @"Battery"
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

@interface DashboardCanvas : MenuCanvas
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

static const Section rows[] = { CPU, GPU, Memory, Network, Battery, Disk, Sensors };
static const NSUInteger ranges[] = { HistoryRecent, HistoryHour, HistoryDay };
static const CGFloat rowsTop = 211, rowHeight = 40, sheetInset = 8;

static NSString *rowName(Section section) {
    switch (section) {
    case Disk: return @"Storage";
    case Sensors: return @"Thermals";
    default: return pageForSection(section);
    }
}

static NSImage *minoMark(void) {
    return [NSImage imageWithSize:NSMakeSize(20, 16) flipped:YES drawingHandler:^BOOL(NSRect rect) {
        (void)rect;
        NSBezierPath *path = [NSBezierPath bezierPath];
        [path moveToPoint:NSMakePoint(2, 12)];
        [path lineToPoint:NSMakePoint(6, 4)];
        [path curveToPoint:NSMakePoint(8.4, 4.3) controlPoint1:NSMakePoint(6.6, 2.7)
             controlPoint2:NSMakePoint(8.2, 3)];
        [path lineToPoint:NSMakePoint(9.7, 11.5)];
        [path curveToPoint:NSMakePoint(12.1, 11.6) controlPoint1:NSMakePoint(10, 13)
             controlPoint2:NSMakePoint(11.5, 13)];
        [path lineToPoint:NSMakePoint(15.4, 4)];
        [path curveToPoint:NSMakePoint(17.6, 4.3) controlPoint1:NSMakePoint(16, 2.7)
             controlPoint2:NSMakePoint(17.5, 2.9)];
        [path lineToPoint:NSMakePoint(18, 12)];
        path.lineCapStyle = NSLineCapStyleRound;
        path.lineWidth = 2.2;
        [[NSColor colorWithWhite:1 alpha:.72] setStroke];
        [path stroke];
        return YES;
    }];
}

@implementation DashboardCanvas {
    NSRect _rects[Launchers];
    NSInteger _period[Launchers];
    NSCache<NSNumber *, NSImage *> *_icons;
    NSArray<NSImage *> *_symbols;
    NSButton *_logo;
    NSSegmentedControl *_range;
    NSView *_sheet;
    Flyout *_flyout;
    Section _reported, _selected, _hovered;
    NSTrackingArea *_tracking;
    BOOL _pinned, _alignAtTop;
}
- (instancetype)initWithFrame:(NSRect)rect {
    if ((self = [super initWithFrame:rect])) {
        self.unified = YES;
        _hovered = _reported = NoSection;
        _selected = CPU;
        _icons = [NSCache new];
        _icons.countLimit = 32;
        NSArray *names = @[ @"cpu", @"cube", @"memorychip", @"arrow.up.arrow.down", @"battery.75",
                            @"internaldrive", @"thermometer.medium" ];
        NSMutableArray *symbols = [NSMutableArray array];
        for (NSUInteger i = 0; i < names.count; i++) {
            Section s = rows[i];
            _period[s] = s == Battery ? 2 : (s == Disk || s == Sensors ? 0 : 1);
            _rects[s] = NSMakeRect(16, rowsTop + i * rowHeight, dashboardWidth - 32, rowHeight);
            NSImage *image = [NSImage imageWithSystemSymbolName:names[i] accessibilityDescription:nil];
            NSImageSymbolConfiguration *config =
                [NSImageSymbolConfiguration configurationWithPaletteColors:@[tideColor(s)]];
            [symbols addObject:[image imageWithSymbolConfiguration:config] ?: NSImage.new];
        }
        _symbols = symbols;
        [self setFrameSize:NSMakeSize(dashboardWidth, rowsTop + names.count * rowHeight + 49)];
        _sheet = [self contentForSection:0 frame:NSInsetRect(self.bounds, sheetInset, sheetInset)];
        _range = [NSSegmentedControl segmentedControlWithLabels:@[ @"5m", @"1h", @"24h" ]
                                                  trackingMode:NSSegmentSwitchTrackingSelectOne
                                                        target:self action:@selector(selectPeriod:)];
        _range.accessibilityLabel = @"Chart interval";
        _range.controlSize = NSControlSizeSmall;
        _range.selectedSegment = _period[_selected];
        _range.frame = NSMakeRect(NSWidth(_sheet.bounds) - 135, 12, 119, 24);
        [_sheet addSubview:_range];
        _logo = [NSButton buttonWithImage:minoMark() target:self action:@selector(launch:)];
        _logo.bordered = NO;
        _logo.toolTip = [menuAppName() stringByAppendingString:@" menu"];
        _logo.accessibilityLabel = menuAppName();
        _logo.frame = NSMakeRect(NSMidX(_sheet.bounds) - 19, NSHeight(_sheet.bounds) - 34, 38, 29);
        [_sheet addSubview:_logo];
    }
    return self;
}
- (void)selectPeriod:(NSSegmentedControl *)control {
    _period[_selected] = control.selectedSegment;
    _sheet.needsDisplay = YES;
}
- (NSString *)valueFor:(Section)s {
    switch (s) {
    case CPU: return _fields[2];
    case GPU: return _fields[3];
    case Memory: return _fields[4];
    case Network: return _fields[1];
    case Battery: return _fields[6];
    case Disk: return _details.capacity ? storage(_details.available) : @"—";
    case Sensors: return fmt(_details ? _details.hardware.cpuTemperature : NAN, @"°C");
    default: return @"—";
    }
}
- (NSString *)metricTitle:(Section)s {
    switch (s) {
    case CPU: return @"Processor";
    case GPU: return @"Graphics";
    case Memory: return @"Memory pressure";
    case Network: return @"Download";
    case Disk: return @"Available storage";
    case Sensors: return @"CPU temperature";
    default: return rowName(s);
    }
}
- (NSArray<NSString *> *)facts {
    Details *d = _details;
    HardwareSample h = d ? d.hardware : (HardwareSample){NAN, NAN, NAN, NAN, NAN, NAN, NAN};
    switch (_selected) {
    case CPU:
        return @[ @"Clock", isfinite(h.cpuGHz) ? [NSString stringWithFormat:@"%.2f GHz", h.cpuGHz] : @"—",
                  @"CPU die", fmt(h.cpuTemperature, @"°C") ];
    case GPU:
        return @[ @"Frame rate", fmt(h.fps, @" FPS"), @"GPU die", fmt(h.gpuTemperature, @"°C") ];
    case Memory: {
        uint64_t total = NSProcessInfo.processInfo.physicalMemory;
        double used = _sample.appMemory + _sample.wiredMemory + _sample.compressedMemory;
        return @[ @"Used", used >= 0 ? memorySize(total * used) : @"—", @"Installed", memorySize(total) ];
    }
    case Network:
        return @[ @"Upload", _fields[0], @"Ping", d.latency ?: @"—" ];
    case Battery:
        return @[ @"", batteryStatus(_battery), @"Health",
                  d.batteryHealth ? fmt(d.batteryHealth.doubleValue, @"%") : @"—" ];
    case Disk:
        return @[ @"Used", d.capacity ? storage(d.usedBytes) : @"—",
                  @"Capacity", d.capacity ? storage(d.capacity) : @"—" ];
    case Sensors:
        return @[ @"GPU die", fmt(h.gpuTemperature, @"°C"), @"Fans", fmt(h.fanPercent, @"%") ];
    default:
        return @[];
    }
}
- (void)refresh {
    _sheet.needsDisplay = YES;
    NSMutableArray *accessibility = [NSMutableArray array];
    __weak DashboardCanvas *weakSelf = self;
    for (NSUInteger i = 0; i < _symbols.count; i++) {
        Section s = rows[i];
        NSRect rect = _rects[s];
        NSString *label = [NSString stringWithFormat:@"%@, %@, %@", rowName(s), [self metricTitle:s],
                           [self valueFor:s]];
        SectionButton *element = [SectionButton accessibilityElementWithRole:NSAccessibilityButtonRole
            frame:NSZeroRect label:label parent:self];
        element.accessibilityEnabled = YES;
        element.press = ^BOOL {
            DashboardCanvas *canvas = weakSelf;
            if (!canvas.window.visible)
                return NO;
            canvas->_alignAtTop = canvas->_pinned = NO;
            [canvas scrollRectToVisible:rect];
            [canvas showSection:s];
            return YES;
        };
        element.accessibilityFrameInParentSpace = rect;
        [accessibility addObject:element];
    }
    [accessibility addObjectsFromArray:@[_range, _logo]];
    self.accessibilityChildren = accessibility;
    if (_flyout.panel.visible)
        [self showSection:_hovered];
}
- (void)launch:(NSButton *)button {
    NSMenu *menu = menuAppCommands();
    [menu insertItem:NSMenuItem.separatorItem atIndex:0];
    for (NSString *name in @[ @"System Information", @"Terminal", @"Console", @"Activity Monitor" ]) {
        NSMenuItem *item = [menu insertItemWithTitle:name action:@selector(openUtility:)
                                      keyEquivalent:@"" atIndex:0];
        item.target = self;
    }
    [menu popUpMenuPositioningItem:nil atLocation:NSZeroPoint inView:button];
}
- (void)openUtility:(NSMenuItem *)item {
    [self launchName:item.title sender:self];
}
- (void)launchName:(NSString *)name sender:(NSView *)button {
    if ([name isEqual:menuAppName()]) {
        NSMenu *menu = menuAppCommands();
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
    self.highlightedSection = NSNotFound;
    _pinned = _alignAtTop = NO;
    if (_hovered != NoSection)
        _sheet.needsDisplay = YES;
    _hovered = NoSection;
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
- (Section)rowAtPoint:(NSPoint)point {
    for (NSUInteger i = 0; i < _symbols.count; i++)
        if (NSPointInRect(point, _rects[rows[i]]))
            return rows[i];
    return NoSection;
}
- (void)mouseMoved:(NSEvent *)event {
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    Section section = [self rowAtPoint:point];
    BOOL alignAtTop = (event.modifierFlags & NSEventModifierFlagOption) != 0;
    if (section == NoSection) {
        // Keep the flyout open while crossing the side margin to its window.
        if (point.y < rowsTop || point.y >= NSMaxY(_rects[Sensors]))
            [self hideSection];
    } else if (!_pinned && (section != _hovered || alignAtTop != _alignAtTop)) {
        _alignAtTop = alignAtTop;
        [self showSection:section];
    }
}
- (void)mouseDown:(NSEvent *)event {
    Section s = [self rowAtPoint:[self convertPoint:event.locationInWindow fromView:nil]];
    if (s == NoSection)
        return;
    // Hold a clicked row while the pointer travels over other rows to the chart.
    _pinned = s != _hovered || !_pinned;
    _alignAtTop = (event.modifierFlags & NSEventModifierFlagOption) != 0;
    [self showSection:s];
}
- (void)showSection:(Section)section {
    if (section < 0 || section >= Launchers || !self.window.visible)
        return;
    _selected = _hovered = section;
    self.highlightedSection = section;
    _range.selectedSegment = _period[section];
    _sheet.needsDisplay = YES;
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
    NSRect anchor = [self.window convertRectToScreen:[self convertRect:_rects[section] toView:nil]];
    if (_alignAtTop)
        anchor.origin.y = NSMaxY(self.window.frame) - sheetInset - NSHeight(anchor);
    _flyout.battery = _battery;
    _flyout.shortHistory = _history;
    [_flyout presentPage:pageForSection(section)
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
            icon = menuSymbol(@"app");
        if (icon)
            [_icons setObject:icon forKey:key];
    }
    CGFloat x = NSMinX(rect), y = NSMinY(rect);
    drawMenuIcon(icon, NSMakeRect(x, y, 15, 15));
    NSString *value = processPercent(row.gpu);
    CGFloat valueWidth =
        ceil([value sizeWithAttributes:@{NSFontAttributeName : menuFont(12)}].width) + 1;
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
                     [legend sizeWithAttributes:@{NSFontAttributeName : menuFont(12)}].width -
                     13) /
                        2;
            dot(start, y + 29, i ? primarySeries() : secondarySeries());
            text(legend, NSMakeRect(start + 12, y + 25, 85, 18), 12, menuSecondaryLabel(),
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
            dot(x, y + 105, i ? secondarySeries() : primarySeries());
            text(i ? @"System" : @"User", NSMakeRect(x + 12, y + 100, column - 52, 17), 12, label,
                 NSTextAlignmentLeft);
            text(fmt(i ? _sample.kernel : _sample.user, @"%"), NSMakeRect(x + column - 40, y + 100, 40, 17),
                 12, label, NSTextAlignmentRight);
        }
        break;
    case GPU: {
        lineRow(@"GPU", fmt(h.fps, @" FPS"), NSMakeRect(left, y + 5, w, 17));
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
        lineRow(@"BATTERY", batteryStatus(_battery), NSMakeRect(left, y + 5, w, 17));
        bar(NSMakeRect(left, y + 24, w, 8), _battery.percent / 100.0);
        break;
    }
    case Disk: {
        double used = d.capacity ? (double)d.usedBytes / d.capacity : NAN;
        gauge(left + 13, y + 21, 26, fmt(100 * used, @""), nil, 10, used, 0, 0);
        text(d.diskName ?: @"Macintosh HD", NSMakeRect(left + 32, y + 4, w - 52, 16), 12,
             menuSecondaryLabel(), NSTextAlignmentLeft);
        text(d.capacity ? [NSString stringWithFormat:@"%@ available", storage(d.available)] : @"—",
             NSMakeRect(left + 32, y + 21, w - 52, 16), 12, label, NSTextAlignmentLeft);
        dot(right - 8, y + 9, [secondarySeries() colorWithAlphaComponent:_sample.readRate > 0 ? 1 : .2]);
        dot(right - 8, y + 26, [primarySeries() colorWithAlphaComponent:_sample.writeRate > 0 ? 1 : .2]);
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
                text(ghz, NSMakeRect(x - 32, y + 51, 64, 16), 11, menuSecondaryLabel(),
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
            NSImage *icon = menuSymbol(symbols[i]);
            drawMenuIcon(icon, NSMakeRect(x - 9, y + 53, 18, 16));
        }
        break;
    }
    case Launchers:
        break;
    }
}
- (void)drawHeader:(NSRect)frame time:(NSTimeInterval)time {
    CGFloat x = NSMinX(frame) + 19, y = NSMinY(frame), right = NSMaxX(frame) - 19;
    NSColor *dim = [NSColor colorWithWhite:1 alpha:.68];
    text([self metricTitle:_selected], NSMakeRect(x, y + 16, 165, 22), 14,
         tideColor(_selected), NSTextAlignmentLeft);
    NSString *value = [self valueFor:_selected];
    NSUInteger end = [value rangeOfCharacterFromSet:
        [[NSCharacterSet characterSetWithCharactersInString:@"0123456789.,"] invertedSet]].location;
    if (!end || end == NSNotFound)
        end = value.length;
    NSString *number = [value substringToIndex:end];
    NSString *unit = [[value substringFromIndex:end] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    CGFloat size = 42;
    while (size > 26) {
        CGFloat width = [number sizeWithAttributes:@{NSFontAttributeName:menuFont(size)}].width +
                        [unit sizeWithAttributes:@{NSFontAttributeName:menuFont(size * .53)}].width;
        if (width <= 162)
            break;
        size--;
    }
    NSFont *font = [NSFont systemFontOfSize:size weight:NSFontWeightSemibold];
    NSDictionary *style = @{ NSFontAttributeName:font, NSForegroundColorAttributeName:NSColor.whiteColor };
    [number drawAtPoint:NSMakePoint(x - 1, y + 77 - font.ascender) withAttributes:style];
    NSFont *suffix = menuFont(size * .53);
    [unit drawAtPoint:NSMakePoint(x + [number sizeWithAttributes:style].width + 2, y + 77 - suffix.ascender)
        withAttributes:@{ NSFontAttributeName:suffix, NSForegroundColorAttributeName:menuSecondaryLabel() }];
    NSArray *facts = self.facts;
    for (NSUInteger i = 0; i < facts.count; i += 2) {
        NSString *reading = facts[i + 1];
        CGFloat w = ceil([reading sizeWithAttributes:@{ NSFontAttributeName:menuFont(12) }].width);
        w = MIN(w + 2, 144);
        CGFloat top = y + 44 + i * 9.5;
        text(facts[i], NSMakeRect(right - 156, top, 150 - w, 17), 12, dim, NSTextAlignmentRight);
        text(reading, NSMakeRect(right - w, top, w, 17), 12, NSColor.whiteColor, NSTextAlignmentRight);
    }
    NSInteger segment = _period[_selected];
    NSRect chart = NSMakeRect(x - 2, y + 91, right - x + 4, 77);
    [[NSColor colorWithWhite:1 alpha:.10] setFill];
    for (NSUInteger i = 0; i <= 3; i++)
        NSRectFillUsingOperation(NSMakeRect(x, round(NSMinY(chart) + i * NSHeight(chart) / 3),
                                            right - x, .5), NSCompositingOperationSourceOver);
    drawTideGraph(_archive, _selected, ranges[segment], time, chart, NO);
    text((@[ @"5m ago", @"1h ago", @"24h ago" ])[segment], NSMakeRect(x, y + 174, 53, 16),
         10.5, dim, NSTextAlignmentLeft);
    text(@"Now", NSMakeRect(right - 32, y + 174, 32, 16), 10.5, dim, NSTextAlignmentRight);
    NSArray *legend = _selected == Disk ? @[ @"Freed", @"Used" ] :
                      _selected == Sensors ? @[ @"Cooling", @"Warming" ] :
                      _selected == Battery ? @[ @"Charging", @"Draining" ] : nil;
    if (legend) {
        NSArray *labels = @[ legend[0], @"Steady", legend[1] ];
        for (NSUInteger i = 0; i < labels.count; i++) {
            CGFloat start = NSMidX(frame) - 90 + i * 67;
            dot(start, y + 177, tideChangeColor(i == 0 ? TideGain : i == 1 ? TideSteady : TideLoss));
            text(labels[i], NSMakeRect(start + 11, y + 174, 55, 16), 10.5, dim, NSTextAlignmentLeft);
        }
    }
}
- (void)drawSectionAtIndex:(NSUInteger)index inFrame:(NSRect)frame {
    (void)index;
    NSTimeInterval time = NSDate.date.timeIntervalSince1970;
    [self drawHeader:frame time:time];
    for (NSUInteger i = 0; i < _symbols.count; i++) {
        Section s = rows[i];
        NSRect r = _rects[s];
        CGFloat x = NSMinX(r), y = NSMidY(r), right = NSMaxX(r);
        NSColor *tone = tideColor(s);
        if (s == _selected) {
            [[tone colorWithAlphaComponent:s == _hovered ? .22 : .14] setFill];
            [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, 0, 1) xRadius:12 yRadius:12] fill];
        }
        drawMenuIcon(_symbols[i], NSMakeRect(x + 11, y - 8, 18, 16));
        text(rowName(s), NSMakeRect(x + 38, y - 9, 90, 19), 13,
             s == _selected ? tone : NSColor.whiteColor, NSTextAlignmentLeft);
        NSRect spark = NSMakeRect(right - 188, y - 11, 82, 22);
        if (s == Disk && _details.capacity) {
            NSRect track = NSInsetRect(spark, 2, 8);
            [[tone colorWithAlphaComponent:.2] setFill];
            [[NSBezierPath bezierPathWithRoundedRect:track xRadius:3 yRadius:3] fill];
            track.size.width *= MIN(1, (double)_details.usedBytes / _details.capacity);
            [tone setFill];
            [[NSBezierPath bezierPathWithRoundedRect:track xRadius:3 yRadius:3] fill];
        } else {
            NSUInteger range = s == Battery ? HistoryDay : s == Sensors ? HistoryRecent : HistoryHour;
            drawTideGraph(_archive, s, range, time, spark, YES);
        }
        text([self valueFor:s], NSMakeRect(right - 104, y - 9, 92, 19), 13,
             s == _selected ? tone : NSColor.whiteColor, NSTextAlignmentRight);
    }
    [[NSColor colorWithWhite:1 alpha:.13] setFill];
    NSRectFillUsingOperation(NSMakeRect(NSMinX(frame) + 18, NSMaxY(frame) - 37, NSWidth(frame) - 36, .5),
                             NSCompositingOperationSourceOver);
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
    _scroll = [[MenuScrollView alloc] initWithFrame:NSMakeRect(0, 0, dashboardWidth, 500)];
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
