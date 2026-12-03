#import "Flyout.h"
#import <SystemConfiguration/SystemConfiguration.h>

static NSColor *blue(void) { return [NSColor colorWithSRGBRed:.035 green:.48 blue:.985 alpha:1]; }
static NSColor *pink(void) { return [NSColor colorWithSRGBRed:.96 green:.30 blue:.62 alpha:1]; }
static NSColor *yellow(void) { return [NSColor colorWithSRGBRed:1 green:.77 blue:.08 alpha:1]; }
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
static NSString *rate(double n) {
    return isfinite(n) && n >= 0 ? [bytes(n) stringByAppendingString:@"/s"] : @"—";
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
            NSFontAttributeName : [NSFont systemFontOfSize:size],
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

typedef NS_ENUM(NSInteger, Kind) { List, Primary, Cores, Storage, Chart, Utilities, Disconnect, UptimeCard };
@interface Card : NSObject
@property Kind kind;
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

@interface FlyoutCanvas : NSView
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
- (BOOL)isFlipped {
    return YES;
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
    CGFloat y = 8, w = NSWidth(self.bounds);
    for (Card *c in _cards) {
        NSRect r = NSMakeRect(8, y, w - 16, c.height);
        if (NSPointInRect(p, r)) {
            *anchor = r;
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
                        (NSInteger)floor((p.x - 12) / ((w - 24) / cols)) + (p.y - y < 36 ? 0 : cols);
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
    NSString *target = [self targetAt:[self convertPoint:e.locationInWindow fromView:nil] rect:&anchor];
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
    self.needsDisplay = YES;
}
- (void)utility:(NSButton *)sender {
    [self.owner activate:sender.identifier sender:sender];
}
- (void)layoutCards {
    CGFloat y = 8, w = NSWidth(self.frame);
    BOOL chart = NO, footer = NO;
    _disconnect.hidden = YES;
    NSMutableArray *elements = [NSMutableArray array];
    for (Card *c in _cards) {
        if (c.kind == Disconnect) {
            if (!_disconnect) {
                _disconnect = [NSButton buttonWithTitle:@"Disconnect" target:self action:@selector(utility:)];
                _disconnect.bezelStyle = NSBezelStyleRounded;
                _disconnect.bezelColor = NSColor.systemRedColor;
                [self addSubview:_disconnect];
            }
            _disconnect.hidden = NO;
            _disconnect.identifier = c.target;
            _disconnect.frame = NSMakeRect(8, y, w - 16, 26);
            [elements addObject:_disconnect];
        } else if (c.kind == Utilities) {
            footer = YES;
            NSArray *names = @[
                @"Activity Monitor", @"Console", @"Terminal",
                [_page isEqual:@"Network"] ? @"Network Settings" : @"System Information", @"Stats Menu"
            ];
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
                    [self addSubview:b];
                }
                if (![b.identifier isEqual:name]) {
                    b.identifier = name;
                    b.toolTip = name;
                    b.accessibilityLabel = name;
                    if ([name isEqual:@"Stats Menu"] || [name isEqual:@"Network Settings"])
                        b.image = [NSImage
                            imageWithSystemSymbolName:[name isEqual:@"Stats Menu"] ? @"chart.bar.xaxis"
                                                                                   : @"network"
                             accessibilityDescription:name];
                    else
                        b.image = [NSWorkspace.sharedWorkspace
                            iconForFile:[NSString
                                            stringWithFormat:@"/System/Applications/Utilities/%@.app", name]];
                }
                b.frame = NSMakeRect(16 + i * (w - 56) / 4, y + 5, 24, 24);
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
                [self addSubview:_range];
            }
            _range.hidden = NO;
            _range.frame = NSMakeRect(w - 102, y + 3, 88, 22);
            [_range selectItemAtIndex:_rangeIndex];
            [elements addObject:_range];
        }
        NSMutableArray *phrases = [NSMutableArray arrayWithObject:c.title ?: _page];
        for (NSArray *r in c.rows)
            [phrases addObject:[NSString stringWithFormat:@"%@ %@", r[0], r[1]]];
        NSAccessibilityElement *el =
            [NSAccessibilityElement accessibilityElementWithRole:NSAccessibilityGroupRole
                                                           frame:NSZeroRect
                                                           label:[phrases componentsJoinedByString:@", "]
                                                          parent:self];
        el.accessibilityFrameInParentSpace = NSMakeRect(8, y, w - 16, c.height);
        [elements addObject:el];
        y += c.height + 7;
    }
    if (!chart)
        _range.hidden = YES;
    if (!footer)
        for (NSButton *b in _buttons)
            b.hidden = YES;
    self.accessibilityChildren = elements;
    [self setFrameSize:NSMakeSize(w, y + 1)];
    self.needsDisplay = YES;
}
- (void)drawChart:(Card *)c y:(CGFloat)y width:(CGFloat)w {
    NSString *key = c.title;
    BOOL mirrored = [key isEqual:@"Network"] || [key isEqual:@"Disk Activity"];
    NSData *data = [_history points:key range:_rangeIndex time:NSDate.date.timeIntervalSince1970];
    const GraphPoint *points = data.bytes;
    NSInteger n = data.length / sizeof(GraphPoint);
    BOOL percent = [@[ @"CPU", @"GPU", @"Memory", @"Memory Pressure", @"Battery" ] containsObject:key] ||
                   [key hasPrefix:@"Core "];
    double peak = percent ? 100 : 1;
    for (int i = 0; i < n; i++) {
        if (isfinite(points[i].first))
            peak = fmax(peak, mirrored ? fmax(points[i].first, points[i].second)
                                       : points[i].first + points[i].second);
    }
    CGFloat top = y + 27, height = c.height - 40 - (mirrored ? 16 : 0), step = (w - 32) / MAX(1, n);
    for (int i = 0; i < n; i++) {
        if (!isfinite(points[i].first))
            continue;
        CGFloat x = 16 + i * step, a = points[i].first / peak * height / (mirrored ? 2 : 1),
                b = points[i].second / peak * height / (mirrored ? 2 : 1);
        CGFloat base = top + height / (mirrored ? 2 : 1);
        [(mirrored ? pink() : blue()) setFill];
        NSRectFill(NSMakeRect(x, base - a, MAX(1, step - .5), a));
        [(mirrored ? blue() : pink()) setFill];
        NSRectFill(NSMakeRect(x, mirrored ? base : base - a - b, MAX(1, step - .5), b));
    }
    if (mirrored) {
        BOOL disk = [key isEqual:@"Disk Activity"];
        CGFloat yy = y + c.height - 20;
        circle(20, yy + 7, 4, pink());
        circle(w / 2 + 9, yy + 7, 4, blue());
        NSString *one = disk ? @"Read" : @"Upload", *two = disk ? @"Write" : @"Download";
        label(one, NSMakeRect(29, yy, w / 2 - 40, 16), 11, NSColor.labelColor, NSTextAlignmentLeft);
        label(two, NSMakeRect(w / 2 + 18, yy, w / 2 - 42, 16), 11, NSColor.labelColor, NSTextAlignmentLeft);
        if (n) {
            label(rate(points[n - 1].first), NSMakeRect(w / 2 - 98, yy, 90, 16), 11, NSColor.labelColor,
                  NSTextAlignmentRight);
            label(rate(points[n - 1].second), NSMakeRect(w - 109, yy, 93, 16), 11, NSColor.labelColor,
                  NSTextAlignmentRight);
        }
    }
}
- (void)drawRect:(NSRect)dirty {
    BOOL dark = [[self.effectiveAppearance
        bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]]
        isEqual:NSAppearanceNameDarkAqua];
    [[NSColor colorWithWhite:dark ? .15 : .96 alpha:1] setFill];
    NSRectFill(dirty);
    CGFloat y = 8, w = NSWidth(self.bounds);
    for (Card *c in _cards) {
        NSRect rect = NSMakeRect(8, y, w - 16, c.height);
        if (NSIntersectsRect(rect, dirty)) {
            NSBezierPath *border = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(rect, .5, .5)
                                                                   xRadius:8
                                                                   yRadius:8];
            [[NSColor.labelColor colorWithAlphaComponent:.09] setStroke];
            [border stroke];
            if (c.title) {
                label(c.title.uppercaseString, NSMakeRect(16, y + 5, w - 36, 17), 12, blue(),
                      NSTextAlignmentLeft);
                label(c.value, NSMakeRect(w / 2, y + 5, w / 2 - 16, 17), 12, NSColor.labelColor,
                      NSTextAlignmentRight);
            }
            if (c.kind == Primary) {
                [NSGraphicsContext saveGraphicsState];
                NSAffineTransform *t = [NSAffineTransform transform];
                [t translateXBy:0 yBy:y];
                [t scaleXBy:w / 301 yBy:1];
                [t concat];
                if (self.owner.drawPrimary)
                    self.owner.drawPrimary(c.section, c.height);
                [NSGraphicsContext restoreGraphicsState];
                if (c.section == Network && c.rows.count) {
                    NSArray *peaks = c.rows[0];
                    label(peaks[0], NSMakeRect(16, y + c.height - 20, w / 2 - 17, 16), 11, NSColor.labelColor,
                          NSTextAlignmentLeft);
                    label(peaks[1], NSMakeRect(w / 2, y + c.height - 20, w / 2 - 16, 16), 11,
                          NSColor.labelColor, NSTextAlignmentRight);
                }
            } else if (c.kind == UptimeCard) {
                CGFloat yy = y + 5;
                for (NSArray *r in c.rows) {
                    label([r[0] uppercaseString], NSMakeRect(16, yy, w - 32, 16), 12, blue(),
                          NSTextAlignmentLeft);
                    label(r[1], NSMakeRect(16, yy + 16, w - 32, 18), 12, NSColor.labelColor,
                          NSTextAlignmentLeft);
                    yy += 39;
                }
            } else if (c.kind == List) {
                CGFloat yy = y + 5 + (c.title ? ([_page isEqual:@"Battery"] ? 16 : 18) : 0);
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
                                [NSRunningApplication runningApplicationWithProcessIdentifier:[icon intValue]]
                                        .icon
                                    ?: [NSImage imageWithSystemSymbolName:@"app"
                                                 accessibilityDescription:nil];
                            if (image)
                                [_icons setObject:image forKey:key];
                        }
                        [image drawInRect:NSMakeRect(16, yy, 15, 15)
                                  fromRect:NSZeroRect
                                 operation:NSCompositingOperationSourceOver
                                  fraction:1
                            respectFlipped:YES
                                     hints:nil];
                        x = 35;
                    } else if ([icon isKindOfClass:NSString.class]) {
                        NSImage *image = [NSImage imageWithSystemSymbolName:icon
                                                   accessibilityDescription:nil];
                        [image drawInRect:NSMakeRect(16, yy, 14, 14)
                                  fromRect:NSZeroRect
                                 operation:NSCompositingOperationSourceOver
                                  fraction:1
                            respectFlipped:YES
                                     hints:nil];
                        x = 35;
                    }
                    NSString *value = a[1];
                    BOOL tempArc = [c.title isEqual:@"Temperature"];
                    CGFloat right = w - 16 - (tempArc ? 16 : 0);
                    if (tempArc) {
                        ring(w - 21, yy + 7, 5.5, 1.5, 0, 1, NSColor.quaternaryLabelColor);
                        if (![value isEqual:@"—"])
                            ring(w - 21, yy + 7, 5.5, 1.5, 0, value.doubleValue / 100, blue());
                    }
                    CGFloat vw =
                        value.length
                            ? MIN(w * .61, ceil([value sizeWithAttributes:@{
                                                    NSFontAttributeName : [NSFont systemFontOfSize:12]
                                                }]
                                                    .width) +
                                               2)
                            : 0;
                    label(a[0], NSMakeRect(x, yy - 1, right - x - 2 - vw, 17), 12, NSColor.labelColor,
                          NSTextAlignmentLeft);
                    label(value, NSMakeRect(right - vw, yy - 1, vw, 17), 12, NSColor.labelColor,
                          NSTextAlignmentRight);
                    yy += ([_page isEqual:@"Battery"] || [_page isEqual:@"Disk"]) ? 16 : 17;
                }
            } else if (c.kind == Cores) {
                NSArray *values = _details.cores;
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
                    ring(x, cy, MIN(12, (w - 28) / cols / 2 - 1), 2.5, 0, v, group ? blue() : pink());
                }
                for (int g = 0; g < 2; g++) {
                    CGFloat yy = y + 70 + 17 * g;
                    circle(20, yy + 7, 4, g ? blue() : pink());
                    label(g ? @"Performance Cores" : @"Efficiency Cores", NSMakeRect(29, yy - 1, 180, 17), 12,
                          NSColor.labelColor, NSTextAlignmentLeft);
                    label(units(counts[g] ? 100 * averages[g] / counts[g] : NAN, @"%", 0),
                          NSMakeRect(w - 75, yy - 1, 59, 17), 12, NSColor.labelColor, NSTextAlignmentRight);
                }
            } else if (c.kind == Storage) {
                double cap = _details.capacity, available = MIN(cap, _details.available),
                       free = MIN(available, _details.rawFree), purge = available - free,
                       used = cap - available;
                CGFloat x = w / 2, cy = y + 100, r = 82;
                ring(x, cy, r, 9, 0, 1, NSColor.quaternaryLabelColor);
                if (cap) {
                    ring(x, cy, r, 9, 0, used / cap, blue());
                    ring(x, cy, r, 9, used / cap, (used + purge) / cap, pink());
                }
                NSArray *names = @[ @"Used", @"Purgeable", @"Free" ],
                        *colors = @[ blue(), pink(), NSColor.tertiaryLabelColor ];
                double sizes[] = {used, purge, free};
                for (int i = 0; i < 3; i++) {
                    CGFloat yy = cy - 56 + i * 39;
                    circle(x - 25, yy + 7, 3.6, colors[i]);
                    label(names[i], NSMakeRect(x - 17, yy - 1, 75, 16), 12, NSColor.labelColor,
                          NSTextAlignmentLeft);
                    label(cap ? bytes(sizes[i]) : @"—", NSMakeRect(x - 50, yy + 14, 100, 17), 12,
                          NSColor.labelColor, NSTextAlignmentCenter);
                }
                NSImage *finder =
                    [NSWorkspace.sharedWorkspace iconForFile:@"/System/Library/CoreServices/Finder.app"];
                [finder drawInRect:NSMakeRect(16, y + 6, 16, 16)
                          fromRect:NSZeroRect
                         operation:NSCompositingOperationSourceOver
                          fraction:1
                    respectFlipped:YES
                             hints:nil];
            } else if (c.kind == Chart)
                [self drawChart:c y:y width:w];
        }
        y += c.height + 7;
    }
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
        _panel.hasShadow = YES;
        _panel.level = NSPopUpMenuWindowLevel;
        _scroll = [[NSScrollView alloc] initWithFrame:_panel.contentView.bounds];
        _scroll.hasVerticalScroller = YES;
        _scroll.scrollerStyle = NSScrollerStyleOverlay;
        _scroll.autohidesScrollers = YES;
        _scroll.drawsBackground = NO;
        _scroll.wantsLayer = YES;
        _scroll.layer.cornerRadius = 10;
        _scroll.layer.masksToBounds = YES;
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
- (void)dismiss {
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [_child dismiss];
    [_panel.parentWindow removeChildWindow:_panel];
    [_panel orderOut:nil];
    _page = nil;
    _pendingTarget = nil;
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
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(showChild) object:nil];
    _pendingTarget = target;
    _childAnchor = rect;
    if (!target) {
        [_child dismiss];
        return;
    }
    [self performSelector:@selector(showChild) withObject:nil afterDelay:.17];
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
    if ([target isEqual:@"Finder"]) {
        [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:@"/"]];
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
    c.height = height;
    c.section = NoSection;
    [_cards addObject:c];
    return c;
}
- (Card *)list:(NSString *)title rows:(NSArray *)rows {
    Card *c = [self card:List height:MAX(25, (title ? 25 : 8) + 17 * rows.count)];
    if ([_page isEqual:@"Battery"])
        c.height = 23 + 16 * rows.count;
    if ([_page isEqual:@"Disk"])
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
        NSString *v = s == Memory ? bytes(p.bytes)
                      : s == Network
                          ? [NSString stringWithFormat:@"%@   %@", bytes(p.upload), bytes(p.download)]
                          : units(s == GPU ? p.gpu : p.cpu, @"%", 1);
        [rows addObject:@[ p.name ?: @"—", v, @(p.pid) ]];
    }
    Card *c = [self list:title rows:rows.count ? rows : @[ row(@"—", nil) ]];
    if (s == Network)
        c.value = @"↑        ↓";
}
- (void)cpu:(Details *)d {
    _width = 272;
    [self primary:CPU height:120 target:@"history/CPU"];
    [self card:Cores height:106];
    [self processes:d.processes title:@"CPU Processes" section:CPU];
    [self primary:GPU height:95 + 17 * MIN(3, d.gpuProcesses.count) target:@"history/GPU"];
    [self primary:Load height:25 target:@"history/Load"];
    [self primary:Uptime height:25 target:@"Uptime"];
    [self card:Utilities height:33];
}
- (void)memory:(Details *)d {
    _width = 270;
    double ram = NSProcessInfo.processInfo.physicalMemory;
    double a = _sample.appMemory, b = _sample.wiredMemory, c = _sample.compressedMemory;
    [self primary:Memory height:112 target:nil];
    [self list:nil
          rows:@[
              colored(@"App", bytes(ram * a), blue()), colored(@"Wired", bytes(ram * b), pink()),
              colored(@"Compressed", bytes(ram * c), yellow()),
              colored(@"Free", bytes(ram * MAX(0, 1 - a - b - c)), NSColor.tertiaryLabelColor)
          ]];
    [self processes:d.memoryProcesses title:@"Processes" section:Memory];
    [self list:nil rows:@[ row(@"Page Ins", bytes(d.pageIns)), row(@"Page Outs", bytes(d.pageOuts)) ]];
    [self list:@"Swap" rows:@[]].value = bytes(d.swap);
    [self card:Utilities height:33];
}
- (void)network:(Details *)d {
    _width = 301;
    [self primary:Network height:150 target:@"history/Network"];
    double peakUp = 0, peakDown = 0;
    NSData *history = [_canvas.history points:@"Network" range:0 time:NSDate.date.timeIntervalSince1970];
    const GraphPoint *points = history.bytes;
    for (NSUInteger i = 0; i < history.length / sizeof(GraphPoint); i++) {
        peakUp = fmax(peakUp, points[i].first);
        peakDown = fmax(peakDown, points[i].second);
    }
    _cards.lastObject.rows = @[ row([@"Upload " stringByAppendingString:rate(peakUp)],
                                    [@"Download " stringByAppendingString:rate(peakDown)]) ];
    for (NSDictionary *iface in d.network[@"interfaces"]) {
        NSString *bsd = iface[@"bsd"], *name = iface[@"name"];
        BOOL tunnel = [bsd hasPrefix:@"utun"];
        NSString *time = @"";
        NSNumber *since = iface[@"vpn"][@"ConnectTime"];
        if (since)
            time = duration(NSProcessInfo.processInfo.systemUptime - since.doubleValue);
        [self
            list:nil
            rows:@[
                @[ name, time, tunnel ? @"lock.fill" : @"wifi", [@"interface/" stringByAppendingString:bsd] ]
            ]];
    }
    [self list:@"Public IP Addresses" rows:@[ row(d.network[@"public"], @"") ]].value =
        flag(d.network[@"country"]);
    NSMutableArray *addresses = [NSMutableArray array];
    for (NSString *s in d.network[@"addresses"])
        [addresses addObject:row(s, @"")];
    [self list:@"IP Addresses" rows:addresses.count ? addresses : @[ row(@"—", @"") ]];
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
    [self list:@"Interface" rows:@[ row(@"BSD", bsd) ]];
    for (NSString *key in @[ @"v4", @"v6" ]) {
        NSDictionary *ip = iface[key];
        if (!ip)
            continue;
        NSPredicate *filter =
            [NSPredicate predicateWithBlock:^BOOL(NSString *address, NSDictionary *bindings) {
                (void)bindings;
                return [address containsString:@":"] == [key isEqual:@"v6"];
            }];
        NSArray *dns = [iface[@"dns"][@"ServerAddresses"] filteredArrayUsingPredicate:filter];
        [self list:[key isEqual:@"v4"] ? @"IPv4" : @"IPv6"
              rows:@[ row(@"Router", ip[@"Router"]), row(@"DNS", [dns componentsJoinedByString:@", "]) ]];
    }
    if ([bsd hasPrefix:@"utun"] && [iface[@"serviceID"] length])
        [self card:Disconnect height:26].target =
            [@"disconnect/" stringByAppendingString:iface[@"serviceID"]];
}
- (void)battery:(Details *)d {
    _width = 225;
    NSDictionary *power = d.power, *data = power[@"BatteryData"];
    double volts = power[@"Voltage"] ? [power[@"Voltage"] doubleValue] / 1000 : NAN;
    double amps = power[@"Amperage"] ? [power[@"Amperage"] intValue] / 1000. : NAN;
    double temp = d.temperatures[@"Battery"]
                      ? [d.temperatures[@"Battery"] doubleValue]
                      : (power[@"Temperature"] ? [power[@"Temperature"] doubleValue] / 100 : NAN);
    [self list:@"Battery"
          rows:@[
              row(@"Power", units(amps * volts, @" W", 1)), row(@"Amperage", units(amps, @" A", 1)),
              row(@"Voltage", units(volts, @" V", 1)), row(@"Temperature", units(temp, @"°", 0))
          ]]
        .target = @"history/Battery";
    NSNumber *design = data[@"DesignCapacity"] ?: power[@"DesignCapacity"],
             *capacity = data[@"NominalChargeCapacity"] ?: power[@"AppleRawMaxCapacity"];
    [self list:@"Health"
          rows:@[
              row(@"Cycles", [power[@"CycleCount"] stringValue]), row(@"Condition", d.batteryCondition),
              row(@"Design Capacity", design ? units(design.doubleValue, @" mAh", 0) : nil),
              row(@"Current Capacity", capacity ? units(capacity.doubleValue, @" mAh", 0) : nil)
          ]];
}
- (void)sensors:(Details *)d {
    _width = 301;
    [self primary:Sensors height:88 target:nil];
    NSMutableArray *rows = [NSMutableArray array];
    NSMutableArray *names = [@[ @"Airflow 1", @"Airflow 2", @"Battery" ] mutableCopy];
    NSArray *coreKinds = @[ @"CPU Efficiency Core", @"CPU Performance Core", @"Graphics" ];
    NSInteger counts[] = {d.efficiencyCoreCount, (NSInteger)d.cores.count - d.efficiencyCoreCount, 4};
    for (NSUInteger g = 0; g < 3; g++)
        for (NSInteger i = 1; i <= counts[g]; i++)
            [names addObject:[NSString stringWithFormat:@"%@ %ld", coreKinds[g], (long)i]];
    [names addObjectsFromArray:@[
        @"Palm Rest 1", @"Palm Rest 2", @"SSD", @"Thunderbolt Left", @"Thunderbolt Right", @"Wi-Fi"
    ]];
    for (NSString *name in names) {
        [rows
            addObject:metric(name,
                             units(d.temperatures[name] ? [d.temperatures[name] doubleValue] : NAN, @"°", 0),
                             nil, [@"history/" stringByAppendingString:name])];
    }
    [self list:@"Temperature" rows:rows.count ? rows : @[ row(@"—", @"") ]].value = @"°C";
    double volts = d.power[@"Voltage"] ? [d.power[@"Voltage"] doubleValue] / 1000 : NAN;
    double amps = d.power[@"Amperage"] ? [d.power[@"Amperage"] intValue] / 1000. : NAN;
    rows = [NSMutableArray arrayWithObject:row(@"Battery", units(volts * amps, @" W", 1))];
    for (NSString *name in @[ @"CPU", @"Display", @"Graphics", @"Neural Engine", @"Total Power" ]) {
        NSNumber *v = d.watts[name];
        [rows addObject:metric(name, units(v ? v.doubleValue : NAN, @" W", 2), nil,
                               [@"history/Power – " stringByAppendingString:name])];
    }
    [self list:@"Power" rows:rows];

    [self list:@"Amperage"
          rows:@[
              row(@"Battery", units(amps, @" A", 1)),
              row(@"Power Bus Rail", units(d ? d.busVoltage : NAN, @" V", 1))
          ]];
    [self list:@"Voltage" rows:@[ row(@"Battery", units(volts, @" V", 1)) ]];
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
    if ([_page hasPrefix:@"history/"]) {
        NSString *key = [_page substringFromIndex:8];
        _width = [key isEqual:@"Battery"] ? 319 : 391;
        Card *chart = [self card:Chart height:[key isEqual:@"Battery"] ? 180 : 200];
        chart.title = key;
        if ([key isEqual:@"Disk Activity"])
            [self list:nil
                  rows:@[ row([@"Data read   " stringByAppendingString:bytes(d.readBytes)],
                              [@"Data written   " stringByAppendingString:bytes(d.writtenBytes)]) ]];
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
    else if ([_page isEqual:@"Sensors"])
        [self sensors:d];
    else if ([_page isEqual:@"Disk"]) {
        _width = 220;
        [self card:Storage height:200].target = @"action/Finder";
        [self list:nil
              rows:@[
                  row(@"SSD Health", units(d ? d.ssdHealth : NAN, @"%", 0)),
                  row(@"Temperature", units(d ? d.ssdTemperature : NAN, @"°", 0))
              ]];
    } else if ([_page isEqual:@"Uptime"]) {
        _width = 170;
        NSString *boot =
            d.boot > 0
                ? [NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:d.boot]
                                                 dateStyle:NSDateFormatterMediumStyle
                                                 timeStyle:NSDateFormatterShortStyle]
                : @"—";
        [self card:UptimeCard height:120].rows = @[
            row(@"Powered On", boot), row(@"Awake", d ? duration(d.awake) : @"—"),
            row(@"Sleeping", d.boot ? duration(NSDate.date.timeIntervalSince1970 - d.boot - d.awake) : @"—")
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
        [_child dismiss];
        _pendingTarget = nil;
        _canvas.rangeIndex = [page isEqual:@"history/Battery"] ? 2 : 0;
    }
    _page = [page copy];
    _anchor = anchor;
    _sample = sample;
    _canvas.page = page;
    _canvas.details = details;
    _canvas.history = history;
    [self configure:details];
    _canvas.cards = _cards;
    [_canvas setFrameSize:NSMakeSize(_width, _canvas.frame.size.height)];
    [_canvas layoutCards];
    NSRect screen = (parent.screen ?: NSScreen.mainScreen).visibleFrame;
    CGFloat h = MIN(screen.size.height, NSHeight(_canvas.frame));
    CGFloat x = NSMinX(parent.frame) - _width - 2;
    if (x < NSMinX(screen))
        x = NSMaxX(parent.frame) + 2;
    x = MAX(NSMinX(screen), MIN(x, NSMaxX(screen) - _width));
    CGFloat y = MAX(NSMinY(screen), MIN(NSMaxY(anchor) - h, NSMaxY(screen) - h));
    NSRect frame = NSMakeRect(x, y, _width, h);
    if (!NSEqualRects(frame, _panel.frame))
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
}
@end
