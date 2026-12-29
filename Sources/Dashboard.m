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

static void styledText(NSString *str, NSRect rect, NSFont *font, NSColor *color, NSTextAlignment align) {
    if (!str)
        return;
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.alignment = align;
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    [str drawInRect:rect
        withAttributes:@{
            NSFontAttributeName : font,
            NSForegroundColorAttributeName : color,
            NSParagraphStyleAttributeName : style
        }];
}
static void text(NSString *str, NSRect rect, CGFloat size, NSColor *color, NSTextAlignment align) {
    styledText(str, rect, menuFont(size), color, align);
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
    text(right, value, 12, menuInk(), NSTextAlignmentRight);
}
static void bar(NSRect rect, double fraction) {
    NSBezierPath *outline = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(rect, 0.5, 0.5)
                                                            xRadius:2
                                                            yRadius:2];
    [[menuInk() colorWithAlphaComponent:.14] setFill];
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
    arc(cg, x, y, r, 0, 1, [menuInk() colorWithAlphaComponent:0.15]);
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
                    NSForegroundColorAttributeName : menuInk()
                }];
        [number addAttribute:NSFontAttributeName
                       value:menuFont(valueSize * .64)
                       range:NSMakeRange(value.length - 1, 1)];
        [number drawAtPoint:NSMakePoint(x - number.size.width / 2, top)];
    } else {
        text(value, NSMakeRect(x - diameter / 2, top, diameter, valueSize * 1.4), valueSize,
             menuInk(), NSTextAlignmentCenter);
    }
    if (label)
        text(label, NSMakeRect(x - diameter / 2, top + valueSize + 1, diameter, 16), labelSize,
             menuSecondaryLabel(), NSTextAlignmentCenter);
}

static void drawNetworkHistory(NSData *data, NSRect rect) {
    const SystemSample *samples = data.bytes;
    NSUInteger count = data.length / sizeof(*samples);
    CGFloat pitch = NSWidth(rect) / 89, h = NSHeight(rect) / 2;
    double peakUp = 1, peakDown = 1;
    for (NSUInteger i = 0; i < count; i++) {
        peakUp = fmax(peakUp, samples[i].upload);
        peakDown = fmax(peakDown, samples[i].download);
    }
    for (NSUInteger i = 0; i < count; i++) {
        CGFloat x = NSMaxX(rect) - pitch * (count - i);
        CGFloat up = fmax(0, samples[i].upload) / peakUp * h;
        CGFloat down = fmax(0, samples[i].download) / peakDown * h;
        [secondarySeries() setFill];
        NSRectFill(NSMakeRect(x, NSMidY(rect) - up, pitch - 1, up));
        [primarySeries() setFill];
        NSRectFill(NSMakeRect(x, NSMidY(rect), pitch - 1, down));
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
static const CGFloat rowsTop = 16, sheetInset = 8;

static NSRect metricFrame(NSUInteger i) {
    CGFloat width = dashboardWidth - 32;
    if (menuTheme() == ThemeOrbit) {
        if (i < 3) {
            CGFloat cell = (width - 16) / 3;
            return NSMakeRect(16 + (cell + 8) * i, rowsTop, cell, 108);
        }
        CGFloat cell = (width - 8) / 2;
        return NSMakeRect(16 + (cell + 8) * ((i - 3) % 2), rowsTop + 116 + ((i - 3) / 2) * 108, cell, 100);
    }
    CGFloat height = menuTheme() == ThemeFolio ? 48 : menuTheme() == ThemeTerminal ? 31 : 40;
    return NSMakeRect(16, rowsTop + i * height, width, height);
}

static NSString *rowName(Section section) {
    switch (section) {
    case Disk: return @"Storage";
    case Sensors: return @"Thermals";
    default: return pageForSection(section);
    }
}

static NSImage *toolboxIcon(void) {
    NSImage *image = [NSImage imageWithSize:NSMakeSize(18, 16) flipped:YES drawingHandler:^BOOL(NSRect rect) {
        (void)rect;
        [NSColor.blackColor setStroke];
        NSBezierPath *casePath = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(1, 4, 16, 11)
                                                                 xRadius:2 yRadius:2];
        casePath.lineWidth = 1.3;
        casePath.lineJoinStyle = NSLineJoinStyleRound;
        [casePath moveToPoint:NSMakePoint(6, 4)];
        [casePath lineToPoint:NSMakePoint(6, 1.5)];
        [casePath lineToPoint:NSMakePoint(12, 1.5)];
        [casePath lineToPoint:NSMakePoint(12, 4)];
        [casePath moveToPoint:NSMakePoint(1, 8.5)];
        [casePath lineToPoint:NSMakePoint(17, 8.5)];
        for (CGFloat x = 5; x <= 13; x += 8) {
            [casePath moveToPoint:NSMakePoint(x, 7)];
            [casePath lineToPoint:NSMakePoint(x, 11)];
        }
        [casePath stroke];
        return YES;
    }];
    image.template = YES;
    return image;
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
        [[menuInk() colorWithAlphaComponent:.72] setStroke];
        [path stroke];
        return YES;
    }];
}

@implementation DashboardCanvas {
    NSRect _rects[Launchers];
    NSInteger _period[Launchers];
    NSArray<NSImage *> *_symbols;
    NSButton *_toolbox, *_logo, *_settings;
    NSSegmentedControl *_range;
    Flyout *_flyout;
    Section _reported, _selected, _hovered;
    NSTrackingArea *_tracking;
    BOOL _pinned;
}
- (instancetype)initWithFrame:(NSRect)rect {
    if ((self = [super initWithFrame:rect])) {
        _hovered = _reported = NoSection;
        _selected = CPU;
        NSArray *names = @[ @"cpu", @"cube", @"memorychip", @"arrow.up.arrow.down", @"battery.75",
                            @"internaldrive", @"thermometer.medium" ];
        NSMutableArray *symbols = [NSMutableArray array];
        for (NSUInteger i = 0; i < names.count; i++) {
            Section s = rows[i];
            _period[s] = s == Battery ? 2 : (s == Disk || s == Sensors ? 0 : 1);
            _rects[s] = metricFrame(i);
            NSImage *image = [NSImage imageWithSystemSymbolName:names[i] accessibilityDescription:nil];
            NSImageSymbolConfiguration *config =
                [NSImageSymbolConfiguration configurationWithPaletteColors:@[tideColor(s)]];
            [symbols addObject:[image imageWithSymbolConfiguration:config] ?: NSImage.new];
        }
        _symbols = symbols;
        [self setFrameSize:NSMakeSize(dashboardWidth, NSMaxY(_rects[Sensors]) + 49)];
        _range = [NSSegmentedControl segmentedControlWithLabels:@[ @"5m", @"1h", @"24h" ]
                                                  trackingMode:NSSegmentSwitchTrackingSelectOne
                                                        target:self action:@selector(selectPeriod:)];
        _range.accessibilityLabel = @"Chart interval";
        _range.controlSize = NSControlSizeSmall;
        _range.selectedSegment = _period[_selected];
        _logo = [NSButton buttonWithImage:minoMark() target:self action:@selector(showAppMenu:)];
        _logo.bordered = NO;
        _logo.toolTip = [menuAppName() stringByAppendingString:@" menu"];
        _logo.accessibilityLabel = menuAppName();
        // Glass updates its content bounds on the next layout pass. The metric frames
        // already describe the final height, including on the first open.
        CGFloat footerY = NSHeight(self.bounds) - 2 * sheetInset - 34;
        _logo.frame = NSMakeRect(NSMidX(self.sheet.bounds) - 19, footerY, 38, 29);
        [self.sheet addSubview:_logo];
        _toolbox = [NSButton buttonWithImage:toolboxIcon() target:self action:@selector(showToolbox:)];
        _toolbox.bordered = NO;
        _toolbox.contentTintColor = [menuInk() colorWithAlphaComponent:.78];
        _toolbox.toolTip = @"Toolbox";
        _toolbox.accessibilityLabel = @"Toolbox";
        _toolbox.frame = NSMakeRect(13, footerY, 32, 29);
        [self.sheet addSubview:_toolbox];
        NSImage *gear = [NSImage imageWithSystemSymbolName:@"gearshape" accessibilityDescription:@"Settings"];
        _settings = [NSButton buttonWithImage:gear target:self action:@selector(showSettings:)];
        _settings.bordered = NO;
        _settings.contentTintColor = [menuInk() colorWithAlphaComponent:.78];
        _settings.toolTip = @"Settings";
        _settings.accessibilityLabel = @"Settings";
        _settings.frame = NSMakeRect(NSWidth(self.sheet.bounds) - 45, footerY, 32, 29);
        [self.sheet addSubview:_settings];
    }
    return self;
}
- (void)selectPeriod:(NSSegmentedControl *)control {
    _period[_selected] = control.selectedSegment;
    control.superview.needsDisplay = YES;
}
- (NSString *)valueFor:(Section)s {
    switch (s) {
    case CPU: return _fields[2];
    case GPU: return _fields[3];
    case Memory: return _fields[4];
    case Network: return transferRate(_sample.download);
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
        return @[ @"Clock", isfinite(h.cpuGHz) ? [NSString stringWithFormat:@"%.2f GHz", h.cpuGHz]
                                            : d.hasRates ? @"N/A" : @"Measuring…",
                  @"CPU die", fmt(h.cpuTemperature, @"°C") ];
    case GPU:
        return @[ @"Frame rate", d.hasRates ? fmt(h.fps, @" FPS") : @"Measuring…",
                  @"GPU die", fmt(h.gpuTemperature, @"°C") ];
    case Memory: {
        uint64_t total = NSProcessInfo.processInfo.physicalMemory;
        double used = _sample.appMemory + _sample.wiredMemory + _sample.compressedMemory;
        return @[ @"Used", used >= 0 ? memorySize(total * used) : @"—", @"Installed", memorySize(total) ];
    }
    case Network:
        return @[ @"Upload", transferRate(_sample.upload), @"Ping", d.latency ?: @"Checking…" ];
    case Battery:
        return @[ @"", batteryStatus(_battery) ];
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
    self.sheet.needsDisplay = YES;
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
            canvas->_pinned = NO;
            [canvas scrollRectToVisible:rect];
            [canvas showSection:s];
            return YES;
        };
        element.accessibilityFrameInParentSpace = rect;
        [accessibility addObject:element];
    }
    [accessibility addObject:_toolbox];
    [accessibility addObject:_logo];
    [accessibility addObject:_settings];
    self.accessibilityChildren = accessibility;
    if (_flyout.panel.visible)
        [self showSection:_hovered];
}
- (void)showSettings:(NSButton *)button {
    [self hideSection];
    NSMenu *menu = themeSettingsMenu(NSApp.delegate);
    NSPoint location = NSMakePoint(NSWidth(button.bounds) - menu.size.width, NSHeight(button.bounds));
    [menu popUpMenuPositioningItem:nil atLocation:location inView:button];
}
- (void)showToolbox:(NSButton *)button {
    [self hideSection];
    [menuToolbox(self) popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSHeight(button.bounds))
                                          inView:button];
}
- (void)showAppMenu:(NSButton *)button {
    [self hideSection];
    [menuAppCommands() popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSHeight(button.bounds))
                                              inView:button];
}
- (void)openShortcut:(NSMenuItem *)item {
    if ([NSWorkspace.sharedWorkspace openURL:item.representedObject])
        [self.window close];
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
    _pinned = NO;
    if (_hovered != NoSection)
        self.sheet.needsDisplay = YES;
    _hovered = NoSection;
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [_flyout dismiss];
    [self report:NoSection];
}
- (void)copyPeriodsFrom:(DashboardCanvas *)canvas {
    memcpy(_period, canvas->_period, sizeof(_period));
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
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(settledTile) object:nil];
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
- (void)settledTile {
    NSPoint point = [self convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil];
    Section s = [self rowAtPoint:point];
    if (!_pinned && s != NoSection && s != _hovered)
        [self showSection:s];
}
- (void)mouseMoved:(NSEvent *)event {
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    Section section = [self rowAtPoint:point];
    if (section == NoSection) {
        // Keep the flyout open while crossing the side margin to its window.
        if (point.y < rowsTop || point.y >= NSMaxY(_rects[Sensors]))
            [self hideSection];
    } else if (!_pinned && section != _hovered) {
        // In the tile layout the path to the details panel can cross other metrics.
        // Keep the current one while moving toward it, then switch if the pointer stops.
        if (menuTheme() == ThemeOrbit && _hovered != NoSection && _flyout.panel.visible &&
            NSMinY(_rects[_hovered]) == NSMinY(_rects[section]) &&
            event.deltaX * (NSMidX(_flyout.panel.frame) - NSMidX(self.window.frame)) > 0) {
            [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(settledTile) object:nil];
            [self performSelector:@selector(settledTile) withObject:nil afterDelay:.12];
            return;
        }
        [self showSection:section];
    }
}
- (void)mouseDown:(NSEvent *)event {
    Section s = [self rowAtPoint:[self convertPoint:event.locationInWindow fromView:nil]];
    if (s == NoSection)
        return;
    // Hold a clicked row while the pointer travels over other rows to the chart.
    _pinned = s != _hovered || !_pinned;
    [self showSection:s];
}
- (void)showSection:(Section)section {
    if (section < 0 || section >= Launchers || !self.window.visible)
        return;
    _selected = _hovered = section;
    self.highlightedSection = section;
    if (_range.selectedSegment != _period[section])
        _range.selectedSegment = _period[section];
    self.sheet.needsDisplay = YES;
    if (!_flyout) {
        _flyout = [Flyout new];
        __weak DashboardCanvas *weakSelf = self;
        _flyout.periodControl = _range;
        _flyout.drawOverview = ^(NSRect frame) {
            [weakSelf drawHeader:frame time:NSDate.date.timeIntervalSince1970];
        };
        _flyout.drawPrimary = ^(Section section, NSRect card) {
            [weakSelf drawSection:section inRect:card];
        };
        _flyout.pointerExited = ^{
            [weakSelf scheduleExit];
        };
    }
    NSRect anchor = NSInsetRect(self.window.frame, sheetInset, sheetInset);
    _flyout.metric = section;
    _flyout.shortHistory = _history;
    [_flyout presentPage:pageForSection(section)
                      at:anchor
                  parent:self.window
                 details:_details
                  sample:_sample
                 history:_archive];
    [self report:section];
}
- (void)drawSection:(Section)s inRect:(NSRect)card {
    NSRect content = NSInsetRect(card, 8, 0);
    CGFloat left = NSMinX(content), right = NSMaxX(content), w = NSWidth(content), y = NSMinY(content);
    Details *d = _details;
    HardwareSample h = d ? d.hardware : (HardwareSample){NAN, NAN, NAN, NAN, NAN, NAN, NAN};
    NSColor *label = menuInk();
    switch (s) {
    case NoSection:
        break;
    case Network:
        for (int i = 0; i < 2; i++) {
            CGFloat column = w / 2;
            CGFloat x = left + i * column;
            text(transferRate(i ? _sample.download : _sample.upload), NSMakeRect(x, y + 5, column, 24),
                 18, label, NSTextAlignmentCenter);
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
        drawNetworkHistory(self.history, NSMakeRect(left, y + 45, w, NSHeight(card) - 71));
        break;
    case Ping:
        lineRow(@"PING", nil, NSMakeRect(left, y + 5, w, 17));
        dot(left + 1, y + 27,
            [d.latency hasSuffix:@"ms"] ? NSColor.systemGreenColor : NSColor.tertiaryLabelColor);
        text(@"1.1.1.1", NSMakeRect(left + 15, y + 21, w / 2, 18), 12, label, NSTextAlignmentLeft);
        text(d.latency ?: @"Checking…", NSMakeRect(right - 84, y + 21, 84, 18), 12, label, NSTextAlignmentRight);
        break;
    case CPU:
        for (int i = 0; i < 2; i++) {
            CGFloat gap = 8, column = (w - gap) / 2, x = left + i * (column + gap);
            dot(x, y + 12, i ? secondarySeries() : primarySeries());
            text(i ? @"System" : @"User", NSMakeRect(x + 12, y + 7, column - 52, 17), 12, label,
                 NSTextAlignmentLeft);
            text(fmt(i ? _sample.kernel : _sample.user, @"%"), NSMakeRect(x + column - 40, y + 7, 40, 17),
                 12, label, NSTextAlignmentRight);
        }
        break;
    case GPU: {
        double memory = d.gpuBudget ? _sample.gpuBytes / d.gpuBudget : NAN;
        NSArray *values = @[
            _fields[3], fmt(100 * memory, @"%"), fmt(h.gpuTemperature, @"°"),
            isfinite(h.gpuGHz) ? [NSString stringWithFormat:@"%.2f", h.gpuGHz] : @"—"
        ];
        double fractions[] = {_sample.gpu / 100.0, memory, h.gpuTemperature / 100, h.gpuGHz / h.maxGPUClock};
        NSArray *labels = @[ @"GPU", @"MEM", @"TMP", @"GHZ" ];
        for (int i = 0; i < 4; i++)
            gauge(left + 27 + i * (w - 54) / 3, y + 33, 54, values[i], labels[i], 14, fractions[i], 0, 0);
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
        lineRow(@"Load average", d.load ?: @"—", NSMakeRect(left, y + 4, w, 17));
        break;
    case Uptime:
        lineRow(@"Uptime", d.uptime ?: @"—", NSMakeRect(left, y + 4, w, 17));
        break;
    case Accessories: {
        lineRow(@"AirPods Pro", nil, NSMakeRect(left, y + 5, w, 17));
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
    NSColor *dim = [menuInk() colorWithAlphaComponent:.68];
    NSString *title = [self metricTitle:_selected];
    if (menuTheme() == ThemeTerminal)
        title = title.uppercaseString;
    styledText(title, NSMakeRect(x, y + 16, 174, 22), menuDisplayFont(menuTheme() == ThemeFolio ? 15 : 14),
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
        CGFloat width = [number sizeWithAttributes:@{NSFontAttributeName:menuDisplayFont(size)}].width +
                        [unit sizeWithAttributes:@{NSFontAttributeName:menuFont(size * .53)}].width;
        if (width <= 162)
            break;
        size--;
    }
    NSFont *font = menuDisplayFont(size);
    NSDictionary *style = @{ NSFontAttributeName:font, NSForegroundColorAttributeName:menuInk() };
    [number drawAtPoint:NSMakePoint(x - 1, y + 77 - font.ascender) withAttributes:style];
    NSFont *suffix = menuFont(size * .53);
    [unit drawAtPoint:NSMakePoint(x + [number sizeWithAttributes:style].width + 2, y + 77 - suffix.ascender)
        withAttributes:@{ NSFontAttributeName:suffix, NSForegroundColorAttributeName:menuSecondaryLabel() }];
    NSArray *facts = self.facts;
    for (NSUInteger i = 0; i < facts.count; i += 2) {
        NSString *reading = facts[i + 1];
        CGFloat w = ceil([reading sizeWithAttributes:@{ NSFontAttributeName:menuFont(12) }].width);
        w = MIN(w + 2, 144);
        CGFloat top = y + (facts.count == 2 ? 54 : 44) + i * 9.5;
        text(facts[i], NSMakeRect(right - 156, top, 150 - w, 17), 12, dim, NSTextAlignmentRight);
        text(reading, NSMakeRect(right - w, top, w, 17), 12, menuInk(), NSTextAlignmentRight);
    }
    NSInteger segment = _period[_selected];
    NSRect chart = NSMakeRect(x - 2, y + 91, right - x + 4, 77);
    if (_selected != Battery) {
        [menuRule() setFill];
        for (NSUInteger i = 0; i <= 3; i++)
            NSRectFillUsingOperation(NSMakeRect(x, round(NSMinY(chart) + i * NSHeight(chart) / 3),
                                                right - x, .5), NSCompositingOperationSourceOver);
        if (menuTheme() == ThemeTerminal)
            for (CGFloat xx = x; xx <= right; xx += 26)
                NSRectFillUsingOperation(NSMakeRect(xx, NSMinY(chart), .5, NSHeight(chart)),
                                         NSCompositingOperationSourceOver);
    }
    drawTideGraph(_archive, _selected, ranges[segment], time, chart, NO);
    if (_selected == Battery)
        y += 13; // Leave room for the charging strip and bolt.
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
- (double)fractionFor:(Section)s {
    switch (s) {
    case CPU: return _sample.cpu / 100.;
    case GPU: return _sample.gpu / 100.;
    case Memory: return _sample.memory / 100.;
    case Battery: return _battery.percent / 100.;
    case Disk: return _details.capacity ? (double)_details.usedBytes / _details.capacity : -1;
    default: return -1;
    }
}

- (void)drawHistory:(Section)s rect:(NSRect)rect time:(NSTimeInterval)time {
    if (s == Disk && _details.capacity) {
        NSColor *tone = tideColor(s);
        NSRect track = NSMakeRect(NSMinX(rect) + 2, NSMidY(rect) - 3, NSWidth(rect) - 4, 6);
        CGFloat radius = menuTheme() == ThemeFolio ? 0 : 3;
        [[tone colorWithAlphaComponent:.2] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:track xRadius:radius yRadius:radius] fill];
        track.size.width *= MIN(1, [self fractionFor:s]);
        [tone setFill];
        [[NSBezierPath bezierPathWithRoundedRect:track xRadius:radius yRadius:radius] fill];
    } else {
        NSUInteger range = s == Battery ? HistoryDay : s == Sensors ? HistoryRecent : HistoryHour;
        drawTideGraph(_archive, s, range, time, rect, YES);
    }
}

- (void)drawOrbit:(NSUInteger)i rect:(NSRect)r time:(NSTimeInterval)time {
    Section s = rows[i];
    NSColor *tone = tideColor(s);
    BOOL active = _hovered == s;
    NSBezierPath *tile = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, .5, .5)
                                                        xRadius:18 yRadius:18];
    [(active ? [tone colorWithAlphaComponent:_pinned ? .29 : .19]
             : [NSColor colorWithWhite:1 alpha:.065]) setFill];
    [tile fill];
    if (active) {
        [[tone colorWithAlphaComponent:.78] setStroke];
        [tile stroke];
    }
    CGFloat x = NSMinX(r), y = NSMinY(r), mid = NSMidX(r);
    if (i < 3) {
        CGContextRef cg = NSGraphicsContext.currentContext.CGContext;
        CGContextSaveGState(cg);
        CGContextSetLineWidth(cg, 6);
        CGContextSetLineCap(cg, kCGLineCapRound);
        arc(cg, mid, y + 45, 32, 0, 1, [tone colorWithAlphaComponent:.2]);
        arc(cg, mid, y + 45, 32, 0, MIN(1, [self fractionFor:s]), tone);
        CGContextRestoreGState(cg);
        text([self valueFor:s], NSMakeRect(x, y + 33, NSWidth(r), 27), 19, menuInk(), NSTextAlignmentCenter);
        text(rowName(s), NSMakeRect(x, y + 85, NSWidth(r), 18), 12, tone, NSTextAlignmentCenter);
    } else {
        drawMenuIcon(_symbols[i], NSMakeRect(x + 13, y + 12, 16, 15));
        text(rowName(s), NSMakeRect(x + 34, y + 11, 110, 18), 12, tone, NSTextAlignmentLeft);
        NSString *value = [self valueFor:s];
        CGFloat size = 23;
        while (size > 15 && [value sizeWithAttributes:@{NSFontAttributeName:menuFont(size)}].width > NSWidth(r) - 26)
            size--;
        text(value, NSMakeRect(x + 13, y + 33, NSWidth(r) - 26, 30), size, menuInk(), NSTextAlignmentLeft);
        [self drawHistory:s rect:NSMakeRect(x + 12, y + 66, NSWidth(r) - 24, 23) time:time];
    }
}

- (void)drawFolio:(NSUInteger)i rect:(NSRect)r time:(NSTimeInterval)time {
    Section s = rows[i];
    CGFloat x = NSMinX(r) + 8, y = NSMidY(r), right = NSMaxX(r) - 8;
    NSColor *ink = menuInk(), *accent = menuRGB(0xa93a22);
    if (s == _hovered) {
        [[accent colorWithAlphaComponent:_pinned ? .17 : .09] setFill];
        NSRectFillUsingOperation(r, NSCompositingOperationSourceOver);
        [accent setFill];
        NSRectFill(NSMakeRect(NSMinX(r), NSMinY(r), 2, NSHeight(r)));
    }
    [i ? menuRule() : ink setFill];
    NSRectFillUsingOperation(NSMakeRect(x, NSMinY(r), right - x, i ? .5 : 1.5), NSCompositingOperationSourceOver);
    NSString *index = [NSString stringWithFormat:@"%02lu", i + 1];
    styledText(index, NSMakeRect(x, y - 6, 20, 15), [NSFont monospacedDigitSystemFontOfSize:10
               weight:NSFontWeightMedium], accent, NSTextAlignmentLeft);
    styledText(rowName(s), NSMakeRect(x + 25, y - 11, 94, 24),
               [NSFont fontWithName:@"Georgia" size:17] ?: menuFont(17), ink, NSTextAlignmentLeft);
    [self drawHistory:s rect:NSMakeRect(x + 120, y - 12, 87, 24) time:time];
    NSString *value = [self valueFor:s];
    CGFloat size = 17;
    while (size > 12 && [value sizeWithAttributes:@{NSFontAttributeName:menuDisplayFont(size)}].width > 104)
        size--;
    styledText(value, NSMakeRect(right - 106, y - size * .65, 106, 25), menuDisplayFont(size),
               s == _hovered ? accent : ink, NSTextAlignmentRight);
}

- (void)drawTerminal:(Section)s rect:(NSRect)r time:(NSTimeInterval)time {
    BOOL active = s == _hovered;
    CGFloat x = NSMinX(r) + 7, y = NSMidY(r), right = NSMaxX(r) - 7;
    NSColor *green = primarySeries(), *ink = active ? menuRGB(0x08130f) : menuInk();
    if (active) {
        [green setFill];
        NSRectFill(NSInsetRect(r, 0, 1));
    }
    if (active)
        text(_pinned ? @"*" : @">", NSMakeRect(x, y - 8, 14, 18), 13, ink, NSTextAlignmentLeft);
    text(rowName(s).uppercaseString, NSMakeRect(x + 15, y - 8, 83, 18), 13, ink, NSTextAlignmentLeft);
    NSRect meter = NSMakeRect(x + 96, y - 6, 120, 12);
    double fraction = [self fractionFor:s];
    if (fraction >= 0) {
        NSColor *light = active ? ink : green;
        for (int j = 0; j < 24; j++) {
            [[light colorWithAlphaComponent:j < lround(fraction * 24) ? 1 : .17] setFill];
            NSRectFillUsingOperation(NSMakeRect(NSMinX(meter) + 5 * j, NSMinY(meter), 3.5, 12),
                                     NSCompositingOperationSourceOver);
        }
    } else {
        if (active) {
            [ink setFill];
            NSRectFill(NSInsetRect(meter, -2, -4));
        }
        [self drawHistory:s rect:NSInsetRect(meter, 0, -3) time:time];
    }
    text([self valueFor:s], NSMakeRect(right - 96, y - 8, 96, 18), 13,
         active ? ink : tideColor(s), NSTextAlignmentRight);
}

- (void)drawSheet:(NSRect)frame {
    NSTimeInterval time = NSDate.date.timeIntervalSince1970;
    for (NSUInteger i = 0; i < _symbols.count; i++) {
        Section s = rows[i];
        NSRect r = _rects[s];
        switch (menuTheme()) {
        case ThemeOrbit: [self drawOrbit:i rect:r time:time]; continue;
        case ThemeFolio: [self drawFolio:i rect:r time:time]; continue;
        case ThemeTerminal: [self drawTerminal:s rect:r time:time]; continue;
        case ThemeTide: break;
        }
        CGFloat x = NSMinX(r), y = NSMidY(r), right = NSMaxX(r);
        NSColor *tone = tideColor(s);
        if (s == _hovered) {
            [[tone colorWithAlphaComponent:_pinned ? .30 : .21] setFill];
            [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, 0, 1) xRadius:12 yRadius:12] fill];
        }
        drawMenuIcon(_symbols[i], NSMakeRect(x + 11, y - 8, 18, 16));
        text(rowName(s), NSMakeRect(x + 38, y - 9, 90, 19), 13,
             s == _hovered ? tone : menuInk(), NSTextAlignmentLeft);
        [self drawHistory:s rect:NSMakeRect(right - 188, y - 11, 82, 22) time:time];
        text([self valueFor:s], NSMakeRect(right - 104, y - 9, 92, 19), 13,
             s == _hovered ? tone : menuInk(), NSTextAlignmentRight);
    }
    [menuRule() setFill];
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
- (void)reloadTheme {
    [_canvas hideSection];
    DashboardCanvas *next = [[DashboardCanvas alloc] initWithFrame:_canvas.frame];
    [next copyPeriodsFrom:_canvas];
    _scroll.documentView = next;
    _canvas = next;
    [_canvas scrollPoint:NSZeroPoint];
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
