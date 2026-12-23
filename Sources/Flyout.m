#import "Flyout.h"
#import "TideGraph.h"
#import "Readout.h"
#import "MenuDrawing.h"
#import "MenuSurface.h"
#import <SystemConfiguration/SystemConfiguration.h>

static const CGFloat flyoutInset = 8;
static const CGFloat columnGap = 8;

static NSString *units(double value, NSString *unit, int digits) {
    return isfinite(value) ? [NSString stringWithFormat:@"%.*f%@", digits, value, unit] : @"—";
}
static NSString *bytes(double n) {
    if (!isfinite(n) || n < 0)
        return @"—";
    if (n >= 1e12)
        return units(n / 1e12, @" TB", 2);
    if (n >= 1e9)
        return units(n / 1e9, @" GB", 1);
    if (n >= 1e6)
        return units(n / 1e6, @" MB", 1);
    return units(n / 1e3, @" KB", 0);
}
static NSString *electrical(double value, NSString *unit) {
    if (!isfinite(value))
        return @"—";
    if (fabs(value) >= .0005 && fabs(value) < 1 && ![unit isEqual:@"V"])
        return units(value * 1000, [@" m" stringByAppendingString:unit], 0);
    if (fabs(value) < .0005)
        value = 0;
    return units(value, [@" " stringByAppendingString:unit], lround(value * 10) % 10 ? 1 : 0);
}

static NSString *capacityLabel(NSNumber *capacity) {
    if (!capacity)
        return @"—";
    NSString *value = [NSNumberFormatter localizedStringFromNumber:capacity
                                                       numberStyle:NSNumberFormatterDecimalStyle];
    return [value stringByAppendingString:@" mAh"];
}

static NSString *traffic(double n) {
    if (!isfinite(n) || n < 0)
        return @"N/A";
    return n < 1000 ? units(n, @" B/s", 0) : transferRate(n);
}

static NSString *duration(double s) {
    if (s < 0 || !isfinite(s))
        return @"—";
    NSInteger m = s / 60;
    return [NSString stringWithFormat:@"%ldh, %ldm", (long)m / 60, (long)m % 60];
}
static NSString *flag(NSString *code) {
    if (code.length != 2)
        return @"";
    UTF32Char chars[2];
    for (int i = 0; i < 2; i++) {
        unichar c = [code characterAtIndex:i];
        if (c < 'A' || c > 'Z')
            return @"";
        chars[i] = 0x1f1e6 + c - 'A';
    }
    return [[NSString alloc] initWithBytes:chars
                                    length:sizeof(chars)
                                  encoding:NSUTF32LittleEndianStringEncoding];
}
static void label(NSString *s, NSRect r, CGFloat size, NSColor *color, NSTextAlignment alignment) {
    if (!s)
        return;
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.alignment = alignment;
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    [s drawInRect:r
        withAttributes:@{
            NSFontAttributeName : menuFont(size),
            NSForegroundColorAttributeName : color,
            NSParagraphStyleAttributeName : style
        }];
}
static void circle(CGFloat x, CGFloat y, CGFloat radius, NSColor *color) {
    [color setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x - radius, y - radius, radius * 2, radius * 2)] fill];
}
static void ring(CGFloat x, CGFloat y, CGFloat r, CGFloat stroke, double from, double to, NSColor *color) {
    if (!isfinite(to) || to <= from)
        return;
    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
    CGContextSetLineWidth(ctx, stroke);
    CGContextSetStrokeColorWithColor(ctx, color.CGColor);
    CGContextBeginPath(ctx);
    CGContextAddArc(ctx, x, y, r, -M_PI_2 + M_PI * 2 * from, -M_PI_2 + M_PI * 2 * MIN(1, to), 0);
    CGContextStrokePath(ctx);
}
static NSArray *row(NSString *name, NSString *value) { return @[ name ?: @"—", value ?: @"—" ]; }
static NSArray *metric(NSString *name, NSString *value, NSColor *color, NSString *target) {
    return @[ name, value ?: @"—", color ?: NSNull.null, target ?: @"" ];
}
static NSArray *colored(NSString *name, NSString *value, NSColor *color) {
    return metric(name, value, color, nil);
}

typedef NS_ENUM(NSInteger, Kind) {
    List,
    Primary,
    Cores,
    Storage,
    Chart,
    Utilities,
    Disconnect,
    UptimeCard,
    BatteryRings,
    Overview,
    Temperatures,
    DiskActivity
};
@interface Card : NSObject
@property Kind kind;
@property(strong) MountedDisk *volume;
@property double progress;
@property Section section;
@property CGFloat height;
@property(copy) NSString *title, *value, *target;
@property(copy) NSArray<NSArray *> *rows;
@end
@implementation Card
@end

@class FlyoutCanvas;
@interface Flyout ()
- (void)hover:(NSString *)target rect:(NSRect)rect;
- (void)exitCanvas;
- (void)activate:(NSString *)target sender:(NSView *)view;
@end

@interface FlyoutCanvas : MenuCanvas
@property(weak) Flyout *owner;
@property(strong) Details *details;
@property(strong) History *history;
@property(copy) NSString *page;
@property(copy) NSArray<Card *> *cards;
@property(strong) NSCache<NSString *, NSImage *> *icons;
@property NSUInteger rangeIndex;
- (void)layoutCards;
@end
@implementation FlyoutCanvas {
    NSTrackingArea *_tracking;
    NSPopUpButton *_range;
    NSString *_hoverTarget;
    NSMutableArray<NSButton *> *_buttons;
    NSButton *_disconnect;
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
- (void)mouseExited:(NSEvent *)e {
    (void)e;
    _hoverTarget = nil;
    [self.owner exitCanvas];
}
- (void)mouseEntered:(NSEvent *)e {
    [self mouseMoved:e];
}
- (NSString *)targetAt:(NSPoint)p rect:(NSRect *)anchor {
    CGFloat y = flyoutInset, w = NSWidth(self.bounds);
    for (Card *c in _cards) {
        NSRect r = NSMakeRect(8, y, w - 16, c.height);
        if (NSPointInRect(p, r)) {
            *anchor = r;
            if (c.kind == Overview) {
                if (p.y < y + 90 || p.y > y + 169)
                    return nil;
                *anchor = NSMakeRect(24, y + 90, w - 48, 79);
                return c.target;
            }
            if (c.kind == Temperatures) {
                NSInteger index = floor((p.y - y - 23) / 18);
                NSInteger half = (c.rows.count + 1) / 2;
                if (index < 0 || index >= half)
                    return nil;
                *anchor = NSMakeRect(8, y + 23 + 18 * index, w - 16, 18);
                index += p.x < w / 2 ? 0 : half;
                return index < (NSInteger)c.rows.count ? c.rows[index][3] : nil;
            }
            if (c.kind == List) {
                NSInteger i = floor((p.y - y - 6 - (c.title ? 19 : 0)) / 17);
                if (i >= 0 && i < (NSInteger)c.rows.count) {
                    NSArray *a = c.rows[i];
                    if (a.count > 3 && [a[3] length]) {
                        *anchor = NSMakeRect(8, y + 6 + (c.title ? 19 : 0) + 17 * i, w - 16, 17);
                        return a[3];
                    }
                }
            } else if (c.kind == Cores) {
                NSUInteger n = _details.cores.count, cols = (n + 1) / 2;
                if (cols && p.y - y < 72) {
                    NSInteger idx =
                        (NSInteger)floor((p.x - 20) / ((w - 40) / cols)) + (p.y - y < 36 ? 0 : cols);
                    if (idx >= 0 && idx < (NSInteger)n)
                        return [NSString stringWithFormat:@"history/Core %ld", (long)idx + 1];
                }
            } else if (c.section == Memory && c.kind == Primary)
                return p.x < w / 2 ? @"history/Memory Pressure" : @"history/Memory";
            return c.target;
        }
        y += c.height + 7;
    }
    return nil;
}
- (void)mouseMoved:(NSEvent *)e {
    NSRect anchor = NSZeroRect;
    NSPoint point = [self convertPoint:e.locationInWindow fromView:nil];
    if (point.x < flyoutInset || point.x > NSWidth(self.bounds) - flyoutInset)
        return;
    NSString *target = [self targetAt:point rect:&anchor];
    if ([target hasPrefix:@"action/"])
        target = nil;
    if (target == _hoverTarget || [target isEqual:_hoverTarget])
        return;
    _hoverTarget = target;
    [self.owner hover:target rect:[self.window convertRectToScreen:[self convertRect:anchor toView:nil]]];
}
- (void)mouseDown:(NSEvent *)e {
    NSRect r = NSZeroRect;
    NSString *target = [self targetAt:[self convertPoint:e.locationInWindow fromView:nil] rect:&r];
    if ([target hasPrefix:@"action/"])
        [self.owner activate:[target substringFromIndex:7] sender:self];
    else if (target)
        [self.owner hover:target rect:[self.window convertRectToScreen:[self convertRect:r toView:nil]]];
}
- (void)selectedRange:(NSPopUpButton *)sender {
    self.rangeIndex = sender.indexOfSelectedItem;
    sender.superview.needsDisplay = YES;
}
- (void)utility:(NSButton *)sender {
    [self.owner activate:sender.identifier sender:sender];
}
- (void)layoutCards {
    CGFloat y = flyoutInset, w = NSWidth(self.frame);
    BOOL chart = NO, footer = NO;
    _disconnect.hidden = YES;
    NSMutableArray *elements = [NSMutableArray array];
    NSView *section = self.sheet;
    for (Card *c in _cards) {
        if (c.kind == Overview) {
            NSSegmentedControl *picker = self.owner.periodControl;
            if (picker.superview != section)
                [section addSubview:picker];
            picker.frame = NSMakeRect(w - 151, 12, 119, 24);
            [elements addObject:picker];
        } else if (c.kind == Disconnect) {
            if (!_disconnect) {
                _disconnect = [NSButton buttonWithTitle:@"Disconnect" target:self action:@selector(utility:)];
                _disconnect.bezelStyle = NSBezelStyleRounded;
                _disconnect.bezelColor = NSColor.systemRedColor;
            }
            if (_disconnect.superview != section)
                [section addSubview:_disconnect];
            _disconnect.hidden = NO;
            _disconnect.identifier = c.target;
            _disconnect.frame = NSMakeRect(12, y - flyoutInset, w - 40, 26);
            [elements addObject:_disconnect];
        } else if (c.kind == Utilities) {
            footer = YES;
            NSString *utility = [_page isEqual:@"Network"]   ? @"Network Settings"
                                : [_page isEqual:@"Battery"] ? @"Battery Settings"
                                : [_page isEqual:@"Disk"]    ? @"Disk Utility"
                                                             : @"System Information";
            NSArray *names = @[ @"Activity Monitor", @"Console", @"Terminal", utility, menuAppName() ];
            if (!_buttons)
                _buttons = [NSMutableArray array];
            for (NSUInteger i = 0; i < names.count; i++) {
                NSString *name = names[i];
                NSButton *b = i < _buttons.count ? _buttons[i] : nil;
                if (!b) {
                    b = [[NSButton alloc] init];
                    b.bordered = NO;
                    b.target = self;
                    b.action = @selector(utility:);
                    b.imageScaling = NSImageScaleProportionallyDown;
                    b.imagePosition = NSImageOnly;
                    [_buttons addObject:b];
                }
                if (![b.identifier isEqual:name]) {
                    b.identifier = name;
                    b.toolTip = name;
                    b.accessibilityLabel = name;
                    BOOL ownMenu = [name isEqual:menuAppName()];
                    if (ownMenu || [name hasSuffix:@" Settings"])
                        b.image = [NSImage
                            imageWithSystemSymbolName:ownMenu ? @"chart.bar.xaxis"
                                                      : [name isEqual:@"Battery Settings"] ? @"battery.100"
                                                                                           : @"network"
                             accessibilityDescription:name];
                    else
                        b.image = [NSWorkspace.sharedWorkspace
                            iconForFile:[NSString
                                            stringWithFormat:@"/System/Applications/Utilities/%@.app", name]];
                }
                if (b.superview != section)
                    [section addSubview:b];
                b.frame = NSMakeRect(16 + i * (w - 72) / 4, y - flyoutInset + 5, 24, 24);
                b.hidden = NO;
                [elements addObject:b];
            }
        } else if (c.kind == Chart) {
            chart = YES;
            if (!_range) {
                _range = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
                _range.bordered = NO;
                _range.controlSize = NSControlSizeSmall;
                _range.font = [NSFont systemFontOfSize:11];
                [_range addItemsWithTitles:History.rangeNames];
                _range.target = self;
                _range.action = @selector(selectedRange:);
            }
            if (_range.superview != section)
                [section addSubview:_range];
            _range.hidden = NO;
            _range.frame = NSMakeRect(w - 110, 3, 88, 22);
            [_range selectItemAtIndex:_rangeIndex];
            [elements addObject:_range];
        }
        NSMutableArray *phrases = [NSMutableArray arrayWithObject:c.title ?: _page];
        if (c.kind == Overview) {
            [phrases addObject:@"History"];
        } else if (c.kind == Primary) {
            switch (c.section) {
            case CPU: phrases[0] = @"CPU"; break;
            case GPU: phrases[0] = @"GPU"; break;
            case Ping: phrases[0] = _details.latency ? [@"Ping " stringByAppendingString:_details.latency] : @"Ping"; break;
            case Load: phrases[0] = [@"Load " stringByAppendingString:_details.load ?: @"—"]; break;
            case Uptime: phrases[0] = [@"Uptime " stringByAppendingString:_details.uptime ?: @"—"]; break;
            case Accessories: phrases[0] = @"AirPods Pro"; break;
            default: break;
            }
        } else if (c.kind == BatteryRings) {
            BatterySample battery = self.owner.battery;
            [phrases addObject:battery.percent >= 0 ? units(battery.percent, @"%", 0) : @"—"];
            [phrases addObject:@"Health"];
            [phrases
                addObject:_details.batteryHealth ? units(_details.batteryHealth.doubleValue, @"%", 0) : @"—"];
        } else if (c.kind == Storage) {
            double free = c.volume ? c.volume.freeBytes : _details.available;
            double used = c.volume ? c.volume.capacity - c.volume.freeBytes : _details.usedBytes;
            [phrases addObject:[NSString stringWithFormat:@"Used %@, Free %@", bytes(used), bytes(free)]];
        } else if (c.kind == DiskActivity) {
            [phrases addObject:@"Disk Activity"];
        }
        if (c.value.length)
            [phrases addObject:c.value];
        for (NSArray *r in c.rows)
            [phrases addObject:[NSString stringWithFormat:@"%@ %@ %@", r[0], r[1], r.count > 4 ? r[4] : @""]];
        NSAccessibilityElement *el =
            [NSAccessibilityElement accessibilityElementWithRole:NSAccessibilityGroupRole
                                                           frame:NSZeroRect
                                                           label:[phrases componentsJoinedByString:@", "]
                                                          parent:self];
        el.accessibilityFrameInParentSpace = NSMakeRect(8, y, w - 16, c.height);
        [elements addObject:el];
        y += c.height + 7;
    }
    section.toolTip = chart && [_page isEqual:@"history/Battery"]
        ? @"Lighter bars are estimates. The blue stripe marks external power. Dashes mark an unknown power source."
        : nil;
    section.needsDisplay = YES;
    if (!chart)
        _range.hidden = YES;
    if (!footer)
        for (NSButton *b in _buttons)
            b.hidden = YES;
    self.accessibilityChildren = elements;
    [self setFrameSize:NSMakeSize(w, y + 8)];
}
static void progressBar(NSRect frame, double fraction) {
    [[NSColor.labelColor colorWithAlphaComponent:.13] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:frame xRadius:2 yRadius:2] fill];
    if (fraction > 0) {
        frame.size.width *= MIN(1, fraction);
        [primarySeries() setFill];
        [[NSBezierPath bezierPathWithRoundedRect:frame xRadius:2 yRadius:2] fill];
    }
}

- (void)drawBatteryRingsAt:(CGFloat)y width:(CGFloat)w {
    BatterySample battery = self.owner.battery;
    double levels[] = {battery.percent, _details.batteryHealth ? _details.batteryHealth.doubleValue : -1};
    for (int i = 0; i < 2; i++) {
        CGFloat x = 16 + (i + .5) * (w - 32) / 2;
        ring(x, y + 56, 45, 6, 0, 1, NSColor.quaternaryLabelColor);
        ring(x, y + 56, 45, 6, 0, levels[i] / 100, i ? secondarySeries() : primarySeries());
        NSString *value = levels[i] >= 0 ? units(levels[i], @"%", 0)
                                         : _details.checkingHealth || !_details ? @"…" : @"N/A";
        label(value, NSMakeRect(x - 43, y + 35, 86, 32), 24, NSColor.labelColor, NSTextAlignmentCenter);
        label(i ? @"HEALTH" : @"BATTERY", NSMakeRect(x - 43, y + 66, 86, 16), 10.5, menuSecondaryLabel(),
              NSTextAlignmentCenter);
        if (!i && battery.externalPower) {
            NSImage *plug = menuSymbol(battery.charging ? @"bolt.fill" : @"powerplug.fill");
            drawMenuIcon(plug, NSMakeRect(x - 8, y + 21, 16, 12));
        }
    }
}

- (void)drawChargeForRange:(NSUInteger)range inRect:(NSRect)rect {
    const CGFloat step = 3;
    NSUInteger count = floor((NSWidth(rect) + 1) / step);
    NSData *data = [_history chargeBars:count range:range time:NSDate.date.timeIntervalSince1970];
    const ChargeBar *bars = data.bytes;
    NSUInteger n = data.length / sizeof(ChargeBar);
    CGFloat origin = round(NSMidX(rect) - (step * n - 1) / 2), bottom = NSMaxY(rect) - 13;
    NSInteger start = -1;
    for (NSUInteger i = 0; i <= n; i++) {
        BOOL valid = i < n && isfinite(bars[i].percent);
        BOOL plugged = valid && bars[i].source == ChargePlugged;
        CGFloat x = origin + step * i;
        if (plugged && start < 0)
            start = i;
        if (!plugged && start >= 0) {
            CGFloat left = origin + step * start;
            NSRect stripe = NSMakeRect(left, bottom + 4, x - left - 1, 8);
            progressBar(stripe, 1);
            if (NSWidth(stripe) > 21)
                drawMenuIcon([NSImage imageWithSystemSymbolName:@"bolt.fill" accessibilityDescription:nil],
                             NSMakeRect(NSMidX(stripe) - 6, bottom + 2, 12, 12));
            start = -1;
        }
        if (!valid)
            continue;
        if (bars[i].source == ChargeUnknown) {
            [tideChangeColor(TideSteady) setFill];
            NSRectFill(NSMakeRect(x, bottom + 7, step - 1, 2));
        }
        CGFloat height = (NSHeight(rect) - 13) * bars[i].percent / 100;
        double previous = i ? bars[i - 1].percent : NAN;
        NSColor *color = tideChangeColor(tideDirection(Battery, previous, bars[i].percent));
        [(bars[i].estimated ? [color colorWithAlphaComponent:.68] : color) setFill];
        NSRectFill(NSMakeRect(x, bottom - height, step - 1, height));
    }
}

- (void)drawChart:(Card *)c y:(CGFloat)y width:(CGFloat)w {
    BOOL shortDisk = c.kind == DiskActivity;
    BOOL disk = shortDisk || [c.title isEqual:@"Disk Activity"];
    BOOL mirrored = disk || [c.title isEqual:@"Network"];
    if ([c.title isEqual:@"Battery"]) {
        CGFloat inset = 30;
        [self drawChargeForRange:_rangeIndex
                         inRect:NSMakeRect(16, y + inset, w - 32, c.height - inset - 8)];
        return;
    }
    NSString *key = c.title;
    NSData *data;
    if (shortDisk) {
        NSData *samples = self.owner.shortHistory;
        const SystemSample *items = samples.bytes;
        NSUInteger count = samples.length / sizeof(SystemSample);
        NSMutableData *rates = [NSMutableData dataWithLength:89 * sizeof(GraphPoint)];
        GraphPoint *bars = rates.mutableBytes;
        for (NSInteger i = 0; i < 89; i++) {
            NSInteger index = (NSInteger)count - 89 + i;
            bars[i] = index >= 0 && items[index].hasDisk
                          ? (GraphPoint){items[index].readRate, items[index].writeRate}
                          : (GraphPoint){NAN, NAN};
        }
        data = rates;
    } else {
        data = [_history points:key range:_rangeIndex time:NSDate.date.timeIntervalSince1970];
    }
    const GraphPoint *points = data.bytes;
    NSInteger n = data.length / sizeof(GraphPoint);
    BOOL percent = [@[ @"CPU", @"GPU", @"Memory", @"Memory Pressure", @"Swap" ] containsObject:key] ||
                   [key hasPrefix:@"Core "];
    double peak = percent ? 100 : -1, secondPeak = -1;
    NSInteger valid = 0;
    for (NSInteger i = 0; i < n; i++) {
        if (!isfinite(points[i].first))
            continue;
        valid++;
        peak = fmax(peak, mirrored ? points[i].first : points[i].first + points[i].second);
        secondPeak = fmax(secondPeak, points[i].second);
    }
    CGFloat top = y + (shortDisk ? 45 : 27), height = y + c.height - top - (mirrored ? 26 : 13);
    if (valid < 2 || (peak == 0 && secondPeak <= 0))
        label(valid < 2 ? @"Gathering history…" : @"No activity", NSMakeRect(16, top + height / 2 - 9, w - 32, 18),
              12, menuSecondaryLabel(), NSTextAlignmentCenter);
    CGFloat step = (w - 32) / MAX(1, n), scale = height / (mirrored ? 2 : 1);
    for (NSInteger i = 0; i < n; i++) {
        if (!isfinite(points[i].first))
            continue;
        CGFloat x = 16 + i * step, a = points[i].first / fmax(1, peak) * scale;
        CGFloat b = points[i].second / fmax(1, mirrored ? secondPeak : peak) * scale;
        CGFloat base = top + scale;
        [(mirrored ? secondarySeries() : primarySeries()) setFill];
        NSRectFill(NSMakeRect(x, base - a, MAX(1, step - .5), a));
        [(mirrored ? primarySeries() : secondarySeries()) setFill];
        NSRectFill(NSMakeRect(x, mirrored ? base : base - a - b, MAX(1, step - .5), b));
    }
    if (mirrored) {
        for (int i = 0; i < 2; i++) {
            CGFloat column = (w - 32) / 2, x = 16 + i * column;
            NSString *name = disk ? (i ? @"Write" : @"Read") : (i ? @"Download" : @"Upload");
            NSColor *color = i ? primarySeries() : secondarySeries();
            if (shortDisk) {
                double rate = n ? (i ? points[n - 1].second : points[n - 1].first) : NAN;
                label(transferRate(rate), NSMakeRect(x, y + 5, column, 24), 18, NSColor.labelColor,
                      NSTextAlignmentCenter);
                circle(x + column / 2 - 21, y + 33, 4, color);
                label(name, NSMakeRect(x + column / 2 - 13, y + 25, 72, 18), 12, menuSecondaryLabel(),
                      NSTextAlignmentLeft);
            }
            CGFloat yy = y + c.height - 20;
            if (!shortDisk)
                circle(x + 4, yy + 7, 4, color);
            label(name, NSMakeRect(x + (shortDisk ? 0 : 12), yy, 75, 16), 11, NSColor.labelColor,
                  NSTextAlignmentLeft);
            label(transferRate(i ? secondPeak : peak), NSMakeRect(x + column - 83 - (i ? 0 : 10), yy, 83, 16),
                  11, NSColor.labelColor, NSTextAlignmentRight);
        }
    }
}
- (void)drawSheet:(NSRect)frame {
    CGFloat y = NSMinY(frame);
    for (Card *c in _cards) {
        NSRect rect = NSMakeRect(NSMinX(frame), y, NSWidth(frame), c.height);
        if (c.kind == Overview) {
            if (self.owner.drawOverview)
                self.owner.drawOverview(rect);
        } else {
            if (y > NSMinY(frame)) {
                [[NSColor colorWithWhite:1 alpha:.12] setFill];
                NSRectFillUsingOperation(NSMakeRect(NSMinX(frame) + 16, y - 4, NSWidth(frame) - 32, .5),
                                         NSCompositingOperationSourceOver);
            }
            [NSGraphicsContext saveGraphicsState];
            NSAffineTransform *offset = [NSAffineTransform transform];
            [offset translateXBy:8 yBy:0];
            [offset concat];
            rect.size.width -= 16;
            [self drawCard:c inRect:rect];
            [NSGraphicsContext restoreGraphicsState];
        }
        y += c.height + 7;
    }
}
- (void)drawCard:(Card *)c inRect:(NSRect)rect {
    CGFloat y = NSMinY(rect), w = NSWidth(rect) + 16;
    NSColor *accent = tideColor(self.owner.metric);
    if (c.title) {
        NSString *title = [c.title isEqual:@"Memory Pressure"] ? @"Pressure" : c.title;
        label(title, NSMakeRect(16, y + 5, w - 36, 17), 12, accent,
              NSTextAlignmentLeft);
        label(c.value, NSMakeRect(w / 2, y + 5, w / 2 - 16, 17), 12, NSColor.labelColor,
              NSTextAlignmentRight);
    }
    if (c.kind == BatteryRings) {
        [self drawBatteryRingsAt:y width:w];
    } else if (c.kind == Primary) {
        if (self.owner.drawPrimary)
            self.owner.drawPrimary(c.section, rect);
        if (c.section == Network && c.rows.count) {
            NSArray *peaks = c.rows[0];
            label(peaks[0], NSMakeRect(16, y + c.height - 20, w / 2 - 17, 16), 11, NSColor.labelColor,
                  NSTextAlignmentLeft);
            label(peaks[1], NSMakeRect(w / 2, y + c.height - 20, w / 2 - 16, 16), 11, NSColor.labelColor,
                  NSTextAlignmentRight);
        }
    } else if (c.kind == UptimeCard) {
        CGFloat yy = y + 5;
        for (NSArray *r in c.rows) {
            label(r[0], NSMakeRect(16, yy, w - 32, 16), 12, tideColor(CPU),
                  NSTextAlignmentLeft);
            label(r[1], NSMakeRect(16, yy + 16, w - 32, 18), 12, NSColor.labelColor, NSTextAlignmentLeft);
            yy += 39;
        }
    } else if (c.kind == List) {
        BOOL split = c.section == Disk || c.section == Network;
        if (split) {
            label(c.section == Disk ? @"R" : @"↑", NSMakeRect(w - 166, y + 5, 72, 17), 12, NSColor.labelColor,
                  NSTextAlignmentRight);
            label(c.section == Disk ? @"W" : @"↓", NSMakeRect(w - 88, y + 5, 72, 17), 12, NSColor.labelColor,
                  NSTextAlignmentRight);
        }
        if (isfinite(c.progress))
            progressBar(NSMakeRect(16, y + 24, w - 32, 8), c.progress);
        NSUInteger volumeIndex = 0;
        CGFloat yy = y + 5 + (c.title ? ([_page isEqual:@"Battery Details"] ? 16 : 18) : 0);
        for (NSArray *a in c.rows) {
            CGFloat x = 16;
            id icon = a.count > 2 ? a[2] : nil;
            if ([icon isKindOfClass:NSColor.class]) {
                circle(20, yy + 7, 4, icon);
                x = 29;
            } else if ([icon isKindOfClass:NSNumber.class]) {
                NSString *key = [icon stringValue];
                NSImage *image = [_icons objectForKey:key];
                if (!image) {
                    image =
                        [NSRunningApplication runningApplicationWithProcessIdentifier:[icon intValue]].icon
                            ?: menuSymbol(@"app");
                    if (image)
                        [_icons setObject:image forKey:key];
                }
                drawMenuIcon(image, NSMakeRect(16, yy, 15, 15));
                x = 35;
            } else if ([icon isKindOfClass:NSString.class]) {
                NSImage *image = menuSymbol(icon);
                drawMenuIcon(image, NSMakeRect(16, yy, 14, 14));
                x = 35;
            }
            NSString *value = a[1];
            CGFloat right = w - 16;
            if (split && a.count > 4) {
                label(a[4], NSMakeRect(right - 72, yy - 1, 72, 17), 12, NSColor.labelColor,
                      NSTextAlignmentRight);
                right -= 78;
            }
            if ([c.title isEqual:@"Network Disks"] && volumeIndex < _details.networkDisks.count) {
                MountedDisk *v = _details.networkDisks[volumeIndex++];
                if (v.capacity)
                    progressBar(NSMakeRect(right - 80, yy + 3, 80, 8), 1 - (double)v.freeBytes / v.capacity);
                right -= 88;
            }
            CGFloat vw =
                value.length
                    ? MIN(w * .61,
                          ceil(
                              [value sizeWithAttributes:@{NSFontAttributeName : menuFont(12)}]
                                  .width) +
                              2)
                    : 0;
            label(a[0], NSMakeRect(x, yy - 1, right - x - 2 - vw, 17), 12, NSColor.labelColor,
                  NSTextAlignmentLeft);
            label(value, NSMakeRect(right - vw, yy - 1, vw, 17), 12, NSColor.labelColor,
                  NSTextAlignmentRight);
            yy += ([_page isEqual:@"Battery Details"] || [_page isEqual:@"Storage"]) ? 16 : 17;
        }
    } else if (c.kind == Temperatures) {
        NSUInteger half = (c.rows.count + 1) / 2;
        if (!half)
            label(_details.temperatures ? @"No sensors reporting" : @"Reading sensors…",
                  NSMakeRect(16, y + 23, w - 32, 18), 12, menuSecondaryLabel(), NSTextAlignmentLeft);
        CGFloat column = (w - 56) / 2;
        for (NSUInteger i = 0; i < c.rows.count; i++) {
            NSArray *entry = c.rows[i];
            NSString *name = [entry[0] stringByReplacingOccurrencesOfString:@"CPU Efficiency Core" withString:@"Efficiency"];
            name = [name stringByReplacingOccurrencesOfString:@"CPU Performance Core" withString:@"Performance"];
            CGFloat x = 16 + (i / half) * (column + 24), yy = y + 23 + 18 * (i % half);
            NSColor *ink = [entry[1] isEqual:@"N/A"] ? NSColor.secondaryLabelColor : NSColor.labelColor;
            label(name, NSMakeRect(x, yy, column - 34, 18), 11.5, menuSecondaryLabel(), NSTextAlignmentLeft);
            label(entry[1], NSMakeRect(x + column - 35, yy, 35, 18), 12, ink, NSTextAlignmentRight);
        }
    } else if (c.kind == Cores) {
        NSArray *values = _details.cores;
        if (!values.count) {
            label(_details.hasRates ? @"Core activity unavailable" : @"Measuring core activity…",
                  NSMakeRect(16, y + 42, w - 32, 19), 12, menuSecondaryLabel(), NSTextAlignmentCenter);
            return;
        }
        NSUInteger cols = (values.count + 1) / 2;
        double averages[2] = {0};
        NSInteger counts[2] = {0};
        for (NSUInteger i = 0; i < values.count; i++) {
            NSUInteger group = i < (NSUInteger)_details.efficiencyCoreCount ? 0 : 1;
            double v = [values[i] doubleValue];
            averages[group] += v;
            counts[group]++;
            CGFloat x = 12 + (i % cols + .5) * (w - 24) / cols, cy = y + 18 + 34 * (i / cols);
            ring(x, cy, MIN(12, (w - 28) / cols / 2 - 1), 2.5, 0, 1, NSColor.quaternaryLabelColor);
            ring(x, cy, MIN(12, (w - 28) / cols / 2 - 1), 2.5, 0, v,
                 group ? primarySeries() : secondarySeries());
        }
        for (int g = 0; g < 2; g++) {
            CGFloat yy = y + 70 + 17 * g;
            circle(20, yy + 7, 4, g ? primarySeries() : secondarySeries());
            label(g ? @"Performance Cores" : @"Efficiency Cores", NSMakeRect(29, yy - 1, 180, 17), 12,
                  NSColor.labelColor, NSTextAlignmentLeft);
            label(units(counts[g] ? 100 * averages[g] / counts[g] : NAN, @"%", 0),
                  NSMakeRect(w - 75, yy - 1, 59, 17), 12, NSColor.labelColor, NSTextAlignmentRight);
        }
    } else if (c.kind == Storage) {
        // The Free label includes reclaimable space, matching the dashboard's available capacity.
        double cap = _details.capacity, free = _details.available;
        double purge = _details.purgeableBytes, used = _details.usedBytes;
        if (c.volume) {
            cap = c.volume.capacity;
            free = c.volume.freeBytes;
            used = cap - free;
            purge = 0;
        }
        CGFloat x = w / 2, cy = y + 100, r = 82;
        ring(x, cy, r, 9, 0, 1, NSColor.quaternaryLabelColor);
        if (cap) {
            ring(x, cy, r, 9, 0, used / cap, primarySeries());
            ring(x, cy, r, 9, used / cap, (used + purge) / cap, secondarySeries());
        }
        NSArray *names = @[ @"Used", @"Purgeable", @"Free" ],
                *colors = @[ primarySeries(), secondarySeries(), NSColor.tertiaryLabelColor ];
        double sizes[] = {used, purge, free};
        for (int i = 0; i < 3; i++) {
            if (c.volume && i == 1)
                continue;
            CGFloat yy = c.volume ? cy - 36 + i * 19.5 : cy - 56 + i * 39;
            circle(x - 25, yy + 7, 3.6, colors[i]);
            label(names[i], NSMakeRect(x - 17, yy - 1, 75, 16), 12, NSColor.labelColor, NSTextAlignmentLeft);
            label(cap ? bytes(sizes[i]) : @"—", NSMakeRect(x - 50, yy + 14, 100, 17), 12, NSColor.labelColor,
                  NSTextAlignmentCenter);
        }
        NSImage *finder = [_icons objectForKey:@"Finder"];
        if (!finder) {
            finder = [NSWorkspace.sharedWorkspace iconForFile:@"/System/Library/CoreServices/Finder.app"];
            if (finder)
                [_icons setObject:finder forKey:@"Finder"];
        }
        drawMenuIcon(finder, NSMakeRect(16, y + 6, 16, 16));
    } else if (c.kind == Chart || c.kind == DiskActivity)
        [self drawChart:c y:y width:w];
}
@end

@implementation Flyout {
    FlyoutCanvas *_canvas;
    NSScrollView *_scroll;
    Flyout *_child;
    NSMutableArray<Card *> *_cards;
    NSRect _anchor, _childAnchor;
    SystemSample _sample;
    NSString *_pendingTarget;
    CGFloat _width;
}
- (instancetype)init {
    if ((self = [super init])) {
        _panel = [[NSPanel alloc]
            initWithContentRect:NSMakeRect(0, 0, 270, 200)
                      styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                        backing:NSBackingStoreBuffered
                          defer:NO];
        _panel.releasedWhenClosed = NO;
        _panel.hidesOnDeactivate = NO;
        _panel.opaque = NO;
        _panel.backgroundColor = NSColor.clearColor;
        _panel.hasShadow = NO;
        _panel.level = NSPopUpMenuWindowLevel;
        _scroll = [[MenuScrollView alloc] initWithFrame:_panel.contentView.bounds];
        _panel.contentView = _scroll;
        _canvas = [[FlyoutCanvas alloc] initWithFrame:NSMakeRect(0, 0, 270, 200)];
        _canvas.owner = self;
        _canvas.icons = [NSCache new];
        _canvas.icons.countLimit = 40;
        _scroll.documentView = _canvas;
    }
    return self;
}
- (BOOL)containsPointer {
    return _panel.visible && (NSPointInRect(NSEvent.mouseLocation, _panel.frame) || _child.containsPointer);
}
- (void)detach {
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [_panel.parentWindow removeChildWindow:_panel];
    [_child detach];
    [_panel orderOut:nil];
    _page = nil;
    _pendingTarget = nil;
}
- (void)dismiss {
    NSWindow *parent = _panel.parentWindow;
    [self detach];
    if (parent)
        [MenuBackdrop refreshForWindow:parent];
}
- (void)exitCanvas {
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(closeChildIfOutside)
                                               object:nil];
    [self performSelector:@selector(closeChildIfOutside) withObject:nil afterDelay:.28];
    if (self.pointerExited)
        self.pointerExited();
}
- (void)closeChildIfOutside {
    if (!_child.containsPointer)
        [_child dismiss];
}
- (void)hover:(NSString *)target rect:(NSRect)rect {
    _pendingTarget = target;
    _childAnchor = rect;
    if (!target) {
        [_child dismiss];
        return;
    }
    [self showChild];
}
- (void)showChild {
    if (!_pendingTarget || !_panel.visible)
        return;
    if (!_child) {
        _child = [Flyout new];
        _child.drawPrimary = self.drawPrimary;
        _child.openUtility = self.openUtility;
        __weak Flyout *weakSelf = self;
        _child.pointerExited = ^{
            [weakSelf exitCanvas];
        };
    }
    _child.metric = self.metric;
    _child.battery = self.battery;
    _child.shortHistory = self.shortHistory;
    [_child presentPage:_pendingTarget
                     at:_childAnchor
                 parent:_panel
                details:_canvas.details
                 sample:_sample
                history:_canvas.history];
}
- (void)activate:(NSString *)target sender:(NSView *)view {
    if ([target hasPrefix:@"disconnect/"]) {
        NSString *identifier = [target substringFromIndex:11];
        SCNetworkConnectionRef connection =
            SCNetworkConnectionCreateWithServiceID(NULL, (__bridge CFStringRef)identifier, NULL, NULL);
        BOOL stopped = connection && SCNetworkConnectionStop(connection, true);
        if (connection)
            CFRelease(connection);
        if (stopped)
            [self dismiss];
        else
            [self activate:@"Network Settings" sender:view];
        return;
    }
    if ([target hasPrefix:@"Finder/"]) {
        [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:[target substringFromIndex:6]]];
        return;
    }
    if ([target isEqual:@"Battery Settings"]) {
        [NSWorkspace.sharedWorkspace
            openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.Battery-Settings.extension"]];
        return;
    }
    if ([target isEqual:@"Network Settings"]) {
        [NSWorkspace.sharedWorkspace
            openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.Network-Settings.extension"]];
        return;
    }
    if (self.openUtility)
        self.openUtility(target, view);
}
- (Card *)card:(Kind)kind height:(CGFloat)height {
    Card *c = [Card new];
    c.kind = kind;
    c.progress = NAN;
    c.height = height;
    c.section = NoSection;
    [_cards addObject:c];
    return c;
}
- (Card *)list:(NSString *)title rows:(NSArray *)rows {
    Card *c = [self card:List height:MAX(25, (title ? 25 : 8) + 17 * rows.count)];
    if ([_page isEqual:@"Battery Details"])
        c.height = 23 + 16 * rows.count;
    if ([_page isEqual:@"Storage"])
        c.height = 8 + 16 * rows.count;
    c.title = title;
    c.rows = rows;
    return c;
}
- (void)primary:(Section)s height:(CGFloat)h target:(NSString *)target {
    Card *c = [self card:Primary height:h];
    c.section = s;
    c.target = target;
}
- (void)processes:(NSArray<ProcessRow *> *)processes title:(NSString *)title section:(Section)s {
    NSMutableArray *rows = [NSMutableArray array];
    for (ProcessRow *p in processes) {
        if (s == Network || s == Disk) {
            BOOL disk = s == Disk;
            [rows addObject:@[
                p.name ?: @"—", traffic(disk ? p.readRate : p.upload), @(p.pid), @"",
                traffic(disk ? p.writeRate : p.download)
            ]];
        } else {
            NSString *v = s == Memory    ? memorySize(p.bytes)
                          : s == Battery ? units(p.watts, @" W", 2)
                                         : processPercent(s == GPU ? p.gpu : p.cpu);
            [rows addObject:@[ p.name ?: @"—", v, @(p.pid) ]];
        }
    }
    BOOL pending = !processes || (s != Memory && s != Network && !_canvas.details.hasRates);
    if (pending || !rows.count)
        rows = [NSMutableArray arrayWithObject:row(pending ? @"Measuring…" : @"No activity detected", @"")];
    Card *c = [self list:title rows:rows];
    c.section = s;
}
- (void)cpu:(Details *)d {
    if ([_page isEqual:@"GPU"]) {
        [self primary:GPU height:68 target:@"history/GPU"];
        [self list:@"Graphics hardware" rows:@[
            row(@"Allocated", memorySize(_sample.gpuBytes)),
            row(@"Working set budget", d.gpuBudget ? memorySize(d.gpuBudget) : @"Measuring…"),
            row(@"Peak clock", units(d ? d.hardware.maxGPUClock : NAN, @" GHz", 2))
        ]];
        [self processes:d.gpuProcesses title:@"GPU Processes" section:GPU];
        [self card:Utilities height:33];
        return;
    }
    [self primary:CPU height:31 target:@"history/CPU"];
    [self card:Cores height:106];
    [self processes:d.processes title:@"CPU Processes" section:CPU];
    [self primary:Load height:25 target:@"history/Load"];
    [self primary:Uptime height:25 target:@"Uptime"];
    [self card:Utilities height:33];
}
- (void)memory:(Details *)d {
    double ram = NSProcessInfo.processInfo.physicalMemory;
    double a = _sample.appMemory, b = _sample.wiredMemory, c = _sample.compressedMemory;
    [self primary:Memory height:112 target:nil];
    [self list:nil
          rows:@[
              colored(@"App", memorySize(ram * a), primarySeries()),
              colored(@"Wired", memorySize(ram * b), secondarySeries()),
              colored(@"Compressed", memorySize(ram * c), tertiarySeries()),
              colored(@"Free", memorySize(ram * MAX(0, 1 - a - b - c)), NSColor.tertiaryLabelColor)
          ]];
    [self processes:d.memoryProcesses title:@"Processes" section:Memory];
    [self list:nil
          rows:@[
              row(@"Page Ins", d.hasPaging ? memorySize(d.pageIns) : @"Measuring…"),
              row(@"Page Outs", d.hasPaging ? memorySize(d.pageOuts) : @"Measuring…")
          ]];
    Card *swap = [self list:@"Swap" rows:@[]];
    swap.target = @"history/Swap";
    swap.value = _sample.hasSwap ? memorySize(_sample.swapUsed) : @"—";
    if (_sample.swapTotal) {
        swap.value = [swap.value stringByAppendingFormat:@" of %@", memorySize(_sample.swapTotal)];
        swap.progress = (double)_sample.swapUsed / _sample.swapTotal;
        swap.height = 40;
    }
    [self card:Utilities height:33];
}
- (void)network:(Details *)d {
    [self primary:Network height:150 target:@"history/Network"];
    double peakUp = -1, peakDown = -1;
    const SystemSample *points = _shortHistory.bytes;
    for (NSUInteger i = 0; i < _shortHistory.length / sizeof(SystemSample); i++) {
        peakUp = fmax(peakUp, points[i].upload);
        peakDown = fmax(peakDown, points[i].download);
    }
    _cards.lastObject.rows = @[ row([@"Upload " stringByAppendingString:transferRate(peakUp)],
                                    [@"Download " stringByAppendingString:transferRate(peakDown)]) ];
    for (NSDictionary *iface in d.network[@"interfaces"]) {
        NSString *bsd = iface[@"bsd"], *name = iface[@"name"];
        BOOL tunnel = [bsd hasPrefix:@"utun"];
        NSString *time = @"";
        NSNumber *since = iface[@"vpn"][@"ConnectTime"];
        if (since)
            time = duration(NSProcessInfo.processInfo.systemUptime - since.doubleValue);
        [self list:nil
              rows:@[ @[
                  name, time,
                  tunnel                   ? @"lock.fill"
                  : [iface[@"wifi"] count] ? @"wifi"
                                           : @"network",
                  [@"interface/" stringByAppendingString:bsd]
              ] ]];
    }
    [self primary:Ping height:42 target:@"history/Ping"];
    NSMutableArray *publicRows = [NSMutableArray array];
    for (NSString *address in d.network[@"publicAddresses"])
        [publicRows addObject:row(address, @"")];
    BOOL pending = !d.network || [d.network[@"lookingUp"] boolValue];
    [self list:@"Public IP Addresses"
          rows:publicRows.count ? publicRows : @[ row(pending ? @"Looking up…" : @"Unavailable", @"") ]].value =
        flag(d.network[@"country"]);
    NSMutableArray *addresses = [NSMutableArray array];
    for (NSString *s in d.network[@"addresses"])
        [addresses addObject:row(s, @"")];
    [self list:@"IP Addresses"
          rows:addresses.count ? addresses : @[ row(d.network ? @"No active interface" : @"Reading interfaces…", @"") ]];
    [self processes:d.networkProcesses title:@"Processes" section:Network];
    [self card:Utilities height:33];
}
- (void)interface:(Details *)d {
    _width = 220;
    NSString *bsd = [_page substringFromIndex:10];
    NSDictionary *iface = nil;
    for (NSDictionary *item in d.network[@"interfaces"])
        if ([item[@"bsd"] isEqual:bsd])
            iface = item;
    NSDictionary *wifi = iface[@"wifi"];
    BOOL tunnel = [bsd hasPrefix:@"utun"];
    if (!tunnel)
        _width = 310;
    NSMutableArray *info = [NSMutableArray arrayWithObject:row(@"BSD", bsd)];
    if (wifi[@"mac"])
        [info addObject:row(@"MAC Address", wifi[@"mac"])];
    [self list:@"Interface" rows:info];
    if (wifi.count) {
        double rssi = [wifi[@"rssi"] doubleValue], noise = [wifi[@"noise"] doubleValue];
        [self list:@"Wi-Fi"
              rows:@[
                  row(@"Mode", wifi[@"mode"]),
                  row(@"Transmit Rate", units([wifi[@"rate"] doubleValue], @" Mbps", 0)),
                  row(@"RSSI", rssi ? units(rssi, @" dBm", 0) : nil),
                  row(@"Noise", noise ? units(noise, @" dBm", 0) : nil),
                  row(@"SNR", rssi && noise ? units(rssi - noise, @" dB", 0) : nil),
                  row(@"Channel", wifi[@"channel"])
              ]];
    }
    if (!tunnel && [iface[@"local"] count]) {
        NSMutableArray *local = [NSMutableArray array];
        for (NSString *ip in iface[@"local"])
            [local addObject:row(ip, @"")];
        [self list:@"IP Addresses" rows:local];
    }
    for (NSString *key in @[ @"v4", @"v6" ]) {
        NSDictionary *ip = iface[key];
        if (!ip.count)
            continue;
        NSPredicate *filter =
            [NSPredicate predicateWithBlock:^BOOL(NSString *address, NSDictionary *bindings) {
                (void)bindings;
                return [address containsString:@":"] == [key isEqual:@"v6"];
            }];
        NSArray *dns = [iface[@"dns"][@"ServerAddresses"] filteredArrayUsingPredicate:filter];
        NSMutableArray *rows = [NSMutableArray array];
        if ([ip[@"SubnetMasks"] count])
            [rows addObject:row(@"Subnet Mask", [ip[@"SubnetMasks"] firstObject])];
        [rows addObject:row(@"Router", ip[@"Router"])];
        [rows addObject:row(@"DNS", dns.firstObject)];
        for (NSUInteger i = 1; i < dns.count; i++)
            [rows addObject:row(@"", dns[i])];
        [self list:[key isEqual:@"v4"] ? @"IPv4" : @"IPv6" rows:rows];
    }
    if (tunnel && [iface[@"serviceID"] length])
        [self card:Disconnect height:26].target =
            [@"disconnect/" stringByAppendingString:iface[@"serviceID"]];
}
- (void)battery:(Details *)d {
    [self card:BatteryRings height:112].target = @"Battery Details";
    [self list:@"Energy Mode" rows:@[]].value =
        d.energyMode ?: (d.checkingHealth || !d ? @"Checking…" : @"Unavailable");
    if (d.accessories.count)
        [self primary:Accessories height:90 target:@"AirPods Pro"];
    NSMutableArray *apps = [NSMutableArray array];
    for (ProcessRow *p in d.energyApps)
        [apps addObject:@[ p.name, @"", @(p.pid) ]];
    [self list:@"Using Significant Energy"
          rows:apps.count ? apps : @[ row(d.hasRates ? @"None" : @"Measuring…", @"") ]];
    [self processes:d.energyProcesses title:@"Processes" section:Battery];
    [self card:Utilities height:33];
}
- (void)batteryDetails:(Details *)d {
    _width = 225;
    NSDictionary *power = d.power, *data = power[@"BatteryData"];
    NSNumber *adapter = power[@"AdapterDetails"][@"Watts"];
    if (adapter)
        [self list:@"Power Adapter" rows:@[ row(@"Power", units(adapter.doubleValue, @" W", 0)) ]];
    double volts = power[@"Voltage"] ? [power[@"Voltage"] doubleValue] / 1000 : NAN;
    double amps = power[@"Amperage"] ? [power[@"Amperage"] intValue] / 1000. : NAN;
    double temp = d.temperatures[@"Battery"]
                      ? [d.temperatures[@"Battery"] doubleValue]
                      : (power[@"Temperature"] ? [power[@"Temperature"] doubleValue] / 100 : NAN);
    [self list:@"Battery"
          rows:@[
              row(@"Power", electrical(amps * volts, @"W")), row(@"Amperage", electrical(amps, @"A")),
              row(@"Voltage", electrical(volts, @"V")), row(@"Temperature", units(temp, @"°", 0))
          ]]
        .target = @"history/Battery";
    NSNumber *design = data[@"DesignCapacity"] ?: power[@"DesignCapacity"],
             *capacity = data[@"FullChargeCapacity"] ?: power[@"AppleRawMaxCapacity"] ?: data[@"NominalChargeCapacity"];
    [self
        list:@"Health"
        rows:@[
            row(@"Cycles", [power[@"CycleCount"] stringValue]),
            row(@"Condition", d.batteryCondition ?: (d.checkingHealth ? @"Checking…" : @"Unavailable")),
            row(@"Design Capacity", capacityLabel(design)), row(@"Current Capacity", capacityLabel(capacity))
        ]];
}
- (void)sensors:(Details *)d {
    [self primary:Sensors height:88 target:nil];
    NSMutableArray *rows = [NSMutableArray array];
    NSMutableArray *names = [NSMutableArray array];
    for (NSString *group in @[ @"CPU Efficiency Core", @"CPU Performance Core", @"Graphics" ]) {
        // A temperature sensor can be readable before IOReport has a second sample.
        NSUInteger count = [group isEqual:@"Graphics"] ? 4 :
            [group isEqual:@"CPU Efficiency Core"] ? d.efficiencyCoreCount : d.cores.count - d.efficiencyCoreCount;
        for (NSString *key in d.temperatures)
            if ([key hasPrefix:group])
                count = MAX(count, (NSUInteger)[[key componentsSeparatedByString:@" "].lastObject integerValue]);
        for (NSUInteger i = 1; i <= count; i++)
            [names addObject:[NSString stringWithFormat:@"%@ %lu", group, i]];
    }
    [names addObjectsFromArray:@[ @"Airflow 1", @"Airflow 2", @"Palm Rest 1", @"Palm Rest 2",
                                  @"Thunderbolt Left", @"Thunderbolt Right", @"Wi-Fi", @"SSD", @"Battery" ]];
    BOOL hasRecent = NO;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    for (NSString *name in names) {
        NSNumber *v = d.temperatures[name];
        NSString *reading = v ? units(v.doubleValue, @"°", 0) : @"N/A";
        if (!v) {
            NSNumber *previous = [_canvas.history recentTemperature:name time:now];
            if (previous) {
                reading = [@"~" stringByAppendingString:units(previous.doubleValue, @"°", 0)];
                hasRecent = YES;
            }
        }
        [rows addObject:metric(name, reading, nil,
                               [@"history/" stringByAppendingString:temperatureSeries(name)])];
    }
    Card *temperatures = [self card:Temperatures height:28 + 18 * MAX(1, (rows.count + 1) / 2)];
    temperatures.title = @"Temperature";
    temperatures.value = hasRecent ? @"~ last 30 s   ·   °C" : @"°C";
    temperatures.rows = rows;
    double volts = d.power[@"Voltage"] ? [d.power[@"Voltage"] doubleValue] / 1000 : NAN;
    double amps = d.power[@"Amperage"] ? [d.power[@"Amperage"] intValue] / 1000. : NAN;
    rows = [NSMutableArray arrayWithObject:row(@"Battery", electrical(volts * amps, @"W"))];
    for (NSString *name in @[ @"CPU", @"Display", @"Graphics", @"Neural Engine", @"Total Power" ]) {
        NSNumber *v = d.watts[name];
        [rows addObject:metric(name, electrical(v ? v.doubleValue : NAN, @"W"), nil,
                               [@"history/Power – " stringByAppendingString:name])];
    }
    [self list:@"Power" rows:rows];

    [self list:@"Electrical"
          rows:@[
              row(@"Battery current", electrical(amps, @"A")),
              row(@"Battery voltage", electrical(volts, @"V")),
              row(@"Power bus voltage", electrical(d ? d.busVoltage : NAN, @"V"))
          ]];
    [self list:@"Frequency"
          rows:@[
              row(@"CPU Efficiency Cores", units(d ? d.efficiencyGHz : NAN, @" GHz", 2)),
              row(@"CPU Performance Cores", units(d ? d.performanceGHz : NAN, @" GHz", 2)),
              row(@"Graphics", units(d ? d.hardware.gpuGHz : NAN, @" GHz", 2))
          ]];
    [self card:Utilities height:33];
}
- (void)configure:(Details *)d {
    _width = 270;
    _cards = [NSMutableArray array];
    if (self.drawOverview) {
        Card *header = [self card:Overview height:196];
        NSString *series = self.metric == Memory ? @"Memory Pressure"
                          : self.metric == Disk ? @"Free Storage"
                          : self.metric == Sensors ? @"CPU Temperature" : _page;
        header.target = [@"history/" stringByAppendingString:series];
    }
    if ([_page hasPrefix:@"history/"]) {
        NSString *key = [_page substringFromIndex:8];
        _width = [key isEqual:@"Battery"] ? 319 : 391;
        Card *chart = [self card:Chart height:[key isEqual:@"Battery"] ? 180 : 200];
        chart.title = key;
        if ([key isEqual:@"Disk Activity"])
            [self list:nil
                  rows:@[ row([@"Data read   "
                                  stringByAppendingString:_sample.hasDisk ? bytes(_sample.readBytes) : @"—"],
                              [@"Data written   " stringByAppendingString:_sample.hasDisk
                                                                              ? bytes(_sample.writtenBytes)
                                                                              : @"—"]) ]];
    } else if ([_page isEqual:@"CPU"] || [_page isEqual:@"GPU"])
        [self cpu:d];
    else if ([_page isEqual:@"Memory"])
        [self memory:d];
    else if ([_page isEqual:@"Network"])
        [self network:d];
    else if ([_page hasPrefix:@"interface/"])
        [self interface:d];
    else if ([_page isEqual:@"Battery"])
        [self battery:d];
    else if ([_page isEqual:@"Battery Details"])
        [self batteryDetails:d];
    else if ([_page isEqual:@"Sensors"])
        [self sensors:d];
    else if ([_page isEqual:@"Disk"]) {
        [self primary:Disk height:42 target:@"Storage"];
        if (d.networkDisks.count) {
            NSMutableArray *rows = [NSMutableArray array];
            for (MountedDisk *volume in d.networkDisks)
                [rows addObject:metric(volume.path.lastPathComponent, @"", nil,
                                       [@"volume" stringByAppendingString:volume.path])];
            [self list:@"Network Disks" rows:rows];
        }
        [self card:DiskActivity height:150].target = @"history/Disk Activity";
        [self processes:d.diskProcesses title:@"Processes" section:Disk];
        [self card:Utilities height:33];
    } else if ([_page hasPrefix:@"volume/"]) {
        _width = 220;
        for (MountedDisk *volume in d.networkDisks) {
            if ([volume.path isEqual:[_page substringFromIndex:6]]) {
                Card *storage = [self card:Storage height:200];
                storage.volume = volume;
                storage.target = [@"action/Finder" stringByAppendingString:volume.path];
                return;
            }
        }
        [self list:@"Network Disks" rows:@[ row(@"Disconnected", @"") ]];
    } else if ([_page isEqual:@"Storage"]) {
        _width = 220;
        [self card:Storage height:200].target = @"action/Finder/";
        [self list:nil
              rows:@[
                  row(@"SSD Health", units(d ? d.ssdHealth : NAN, @"%", 0)),
                  row(@"Temperature", units(d ? d.ssdTemperature : NAN, @"°", 0))
              ]];
    } else if ([_page isEqual:@"Uptime"]) {
        _width = 195;
        NSString *boot =
            d.boot > 0
                ? [NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:d.boot]
                                                 dateStyle:NSDateFormatterMediumStyle
                                                 timeStyle:NSDateFormatterShortStyle]
                : @"—";
        [self card:UptimeCard height:120].rows = @[
            row(@"Powered On", boot), row(@"Awake", d ? elapsedDescription(d.awake) : @"—"),
            row(@"Sleeping",
                d.boot ? elapsedDescription(NSDate.date.timeIntervalSince1970 - d.boot - d.awake) : @"—")
        ];
    } else if ([_page isEqual:@"AirPods Pro"]) {
        [self primary:Accessories height:90 target:nil];
        NSMutableArray *levels = [NSMutableArray array];
        for (NSString *name in @[ @"Left", @"Case", @"Right" ]) {
            NSNumber *v = d.accessories[name];
            if (v)
                [levels addObject:row(name, units(v.doubleValue, @"%", 0))];
        }
        [self list:@"Battery Levels" rows:levels];
    }
}
- (void)presentPage:(NSString *)page
                 at:(NSRect)anchor
             parent:(NSWindow *)parent
            details:(Details *)details
             sample:(SystemSample)sample
            history:(History *)history {
    if (!page || !parent.visible)
        return;
    BOOL changed = ![_page isEqual:page];
    if (changed) {
        // Refresh the shared backdrop once, after the replacement page is in place.
        [_child detach];
        _pendingTarget = nil;
        _canvas.rangeIndex = [page isEqual:@"history/Battery"]   ? 2
                             : [page isEqual:@"history/Network"] ? 1
                                                                 : 0;
    }
    _page = [page copy];
    _anchor = anchor;
    _sample = sample;
    _canvas.page = page;
    _canvas.details = details;
    _canvas.history = history;
    [self configure:details];
    // Keep a stable column edge when moving between metrics.
    _width = self.drawOverview ? 364 : _width + 16;
    _canvas.cards = _cards;
    [_canvas setFrameSize:NSMakeSize(_width, _canvas.frame.size.height)];
    [_canvas layoutCards];
    NSRect screen = (parent.screen ?: NSScreen.mainScreen).visibleFrame;
    // Align the glass edges and let longer lists scroll below the hovered row.
    CGFloat firstCard = MIN(NSHeight(screen), _cards.firstObject.height + 2 * flyoutInset);
    CGFloat top = MIN(NSMaxY(screen), MAX(NSMinY(screen) + firstCard, NSMaxY(anchor) + flyoutInset));
    CGFloat h = MIN(top - NSMinY(screen), NSHeight(_canvas.frame));
    // The two transparent window margins share the gap between glass edges.
    CGFloat overlap = 2 * flyoutInset - columnGap;
    CGFloat x = NSMinX(parent.frame) - _width + overlap;
    if (x < NSMinX(screen))
        x = NSMaxX(parent.frame) - overlap;
    x = MAX(NSMinX(screen), MIN(x, NSMaxX(screen) - _width));
    NSRect frame = NSMakeRect(x, top - h, _width, h);
    BOOL moved = !NSEqualRects(frame, _panel.frame);
    BOOL opening = !_panel.visible || _panel.parentWindow != parent;
    if (moved)
        [_panel setFrame:frame display:NO];
    if (changed)
        [_canvas scrollPoint:NSZeroPoint];
    if (_panel.parentWindow != parent) {
        [_panel.parentWindow removeChildWindow:_panel];
        [parent addChildWindow:_panel ordered:NSWindowAbove];
    }
    if (!_panel.visible)
        [_panel orderFront:nil];
    if (_child.panel.visible && _pendingTarget)
        [self showChild];
    if (changed || moved || opening)
        [MenuBackdrop refreshForWindow:parent];
}
@end
