#import "Readout.h"
#import "MenuDrawing.h"
#import <CoreText/CoreText.h>

static NSString *percentage(int value) {
    return value < 0 ? @"—" : [NSString stringWithFormat:@"%d%%", value];
}

NSString *memorySize(double bytes) {
    if (!isfinite(bytes) || bytes < 0)
        return @"—";
    if (bytes >= 1073741824)
        return [NSString stringWithFormat:@"%.1f GB", bytes / 1073741824];
    if (bytes >= 1048576)
        return [NSString stringWithFormat:@"%.1f MB", bytes / 1048576];
    return [NSString stringWithFormat:@"%.0f KB", bytes / 1024];
}

NSString *transferRate(double bytes) {
    if (bytes < 0 || !isfinite(bytes))
        return @"—";
    if (bytes < 1e6)
        return [NSString stringWithFormat:@"%.0f KB/s", floor(bytes / 1000)];
    if (bytes >= 100e6 && bytes < 1e9)
        return [NSString stringWithFormat:@"%.0f MB/s", bytes / 1e6];
    if (bytes < 1e9)
        return [NSString stringWithFormat:@"%.1f MB/s", bytes / 1e6];
    return [NSString stringWithFormat:@"%.1f GB/s", bytes / 1e9];
}

static NSString *menuRate(double bytes) {
    if (!isfinite(bytes) || bytes < 1e6)
        return transferRate(bytes);
    if (bytes >= 999.5e6)
        return [NSString stringWithFormat:@"%.0f GB/s", round(bytes / 1e9)];
    return [NSString stringWithFormat:@"%.0f MB/s", round(bytes / 1e6)];
}

static NSString *batteryTime(BatterySample battery) {
    if (battery.percent < 0)
        return @"—";
    if (battery.externalPower && !battery.charging)
        return battery.percent == 100 ? @"Full" : @"AC";
    if (battery.minutes < 0)
        return @"—";
    return [NSString stringWithFormat:@"%d:%02d", battery.minutes / 60, battery.minutes % 60];
}

NSString *batteryStatus(BatterySample battery) {
    if (battery.percent < 0)
        return @"—";
    if (battery.externalPower && !battery.charging)
        return battery.percent == 100 ? @"Charged" : @"Power adapter";
    if (battery.minutes < 0)
        return battery.charging ? @"Charging" : @"Calculating…";
    return [NSString
        stringWithFormat:@"%@ %@", batteryTime(battery), battery.charging ? @"until full" : @"remaining"];
}

static NSDictionary *textStyle(CGFloat size) {
    NSFont *font = [NSFont monospacedDigitSystemFontOfSize:size weight:NSFontWeightRegular] ?: [NSFont systemFontOfSize:size];
    return @{ NSFontAttributeName : font, NSForegroundColorAttributeName : NSColor.textColor };
}

static void drawText(NSString *text, NSDictionary *style, CGFloat x, CGFloat baseline, BOOL rightAligned) {
    NSAttributedString *string = [[NSAttributedString alloc] initWithString:text attributes:style];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)string);
    if (rightAligned)
        x -= CTLineGetTypographicBounds(line, NULL, NULL, NULL);
    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
    CGContextSetTextPosition(ctx, x, baseline);
    CTLineDraw(line, ctx);
    CFRelease(line);
}

static void drawArrow(CGFloat center, BOOL up) {
    CGFloat tip = center + (up ? 3 : -3);
    CGFloat tail = center + (up ? -3 : 3);
    CGFloat wing = tip + (up ? -2.3 : 2.3);
    NSBezierPath *path = NSBezierPath.bezierPath;
    path.lineWidth = 1;
    path.lineCapStyle = NSLineCapStyleRound;
    path.lineJoinStyle = NSLineJoinStyleRound;
    [path moveToPoint:NSMakePoint(3.5, tail)];
    [path lineToPoint:NSMakePoint(3.5, tip)];
    [path moveToPoint:NSMakePoint(1.2, wing)];
    [path lineToPoint:NSMakePoint(3.5, tip)];
    [path lineToPoint:NSMakePoint(5.8, wing)];
    [path stroke];
}

ReadoutOptions readoutPreset(ReadoutLayout layout) {
    MetricStyle style = layout == ReadoutLabeledMeters ? NameAndBar :
                        layout == ReadoutMeters ? BarAndNumber : NameAndNumber;
    return (ReadoutOptions){.visible = ShowAll, .fullUnits = layout == ReadoutClassic,
                            .grouping = layout == ReadoutPairs ? PairedMetrics : SeparateMetrics,
                            .styles = {style, style, style}, .battery = TimeAndPercent};
}

static NSInteger option(id value, NSInteger maximum, NSInteger fallback) {
    if (![value isKindOfClass:NSNumber.class])
        return fallback;
    NSInteger n = [value integerValue];
    return n >= 0 && n <= maximum ? n : fallback;
}

ReadoutOptions loadReadoutOptions(NSUserDefaults *defaults) {
    NSString *name = [defaults stringForKey:@"ReadoutLayout"];
    NSUInteger preset = name ? [Readout.layoutNames indexOfObject:name] : NSNotFound;
    ReadoutOptions result = readoutPreset(preset == NSNotFound ? ReadoutClassic : (ReadoutLayout)preset);
    NSDictionary *saved = [defaults dictionaryForKey:@"MenuBar"];
    if (!saved)
        return result;
    result.visible = option(saved[@"visible"], ShowAll, ShowAll);
    result.fullUnits = option(saved[@"fullUnits"], 1, result.fullUnits);
    result.grouping = option(saved[@"grouping"], PairedMetrics, result.grouping);
    result.battery = option(saved[@"battery"], TimeOnly, result.battery);
    NSArray *styles = saved[@"styles"];
    if ([styles isKindOfClass:NSArray.class] && styles.count == 3)
        for (NSUInteger i = 0; i < 3; i++)
            result.styles[i] = option(styles[i], BarAndNumber, result.styles[i]);
    return result;
}

void saveReadoutOptions(ReadoutOptions options, NSUserDefaults *defaults) {
    [defaults setObject:@{
        @"visible":@(options.visible), @"fullUnits":@(options.fullUnits),
        @"grouping":@(options.grouping), @"battery":@(options.battery),
        @"styles":@[@(options.styles[0]), @(options.styles[1]), @(options.styles[2])]
    } forKey:@"MenuBar"];
}

@implementation Readout {
    NSArray<NSString *> *_fields;
    BOOL _charging;
}

- (instancetype)initWithSystem:(SystemSample)system battery:(BatterySample)battery {
    if ((self = [super init])) {
        _charging = battery.percent >= 0 && battery.externalPower && battery.charging;
        _fields = @[
            menuRate(system.upload), menuRate(system.download), percentage(system.cpu),
            percentage(system.gpu), percentage(system.memory), batteryTime(battery),
            percentage(battery.percent)
        ];
    }
    return self;
}

- (NSArray<NSString *> *)fields {
    return _fields;
}

- (NSString *)accessibilityLabel {
    return [self labelForOptions:readoutPreset(ReadoutClassic)];
}

- (NSString *)labelForOptions:(ReadoutOptions)options {
    NSMutableArray *parts = [NSMutableArray arrayWithCapacity:6];
    if (options.visible & ShowNetwork)
        [parts addObject:[NSString stringWithFormat:@"Upload %@, download %@", _fields[0], _fields[1]]];
    NSArray *names = @[@"CPU", @"GPU", @"memory"];
    for (NSUInteger i = 0; i < 3; i++)
        if (options.visible & (ShowCPU << i))
            [parts addObject:[NSString stringWithFormat:@"%@ %@", names[i], _fields[2 + i]]];
    if (options.visible & ShowBattery) {
        if (options.battery != TimeOnly)
            [parts addObject:[NSString stringWithFormat:@"battery %@%@", _fields[6], _charging ? @", charging" : @""]];
        if (options.battery != PercentOnly)
            [parts addObject:[NSString stringWithFormat:@"power time %@", _fields[5]]];
    }
    return parts.count ? [parts componentsJoinedByString:@", "] : @"Mino";
}

+ (NSArray<NSString *> *)layoutNames {
    return @[ @"Classic", @"Compact", @"Pairs", @"Meters", @"Labeled Meters" ];
}

// The narrow layouts use K, M and G for the same decimal byte rates as Classic.
static NSString *shortRate(NSString *rate) {
    return [[rate stringByReplacingOccurrencesOfString:@"B/s" withString:@""]
                  stringByReplacingOccurrencesOfString:@" " withString:@""];
}

static void drawRates(NSArray *rates, NSDictionary *style) {
    [NSColor.textColor setStroke];
    drawArrow(16.5, YES);
    drawArrow(5.5, NO);
    drawText(rates[0], style, 8, 13, NO);
    drawText(rates[1], style, 8, 2, NO);
}

static void meter(NSString *percent, NSRect rect) {
    CGFloat radius = NSHeight(rect) / 2;
    NSBezierPath *track = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:radius yRadius:radius];
    [[NSColor.textColor colorWithAlphaComponent:.32] setFill];
    [track fill];
    if (![percent hasSuffix:@"%"])
        return;
    [NSGraphicsContext saveGraphicsState];
    [track addClip];
    [NSColor.textColor setFill];
    rect.size.width *= percent.doubleValue / 100;
    NSRectFill(rect);
    [NSGraphicsContext restoreGraphicsState];
}

static const CGFloat boltWidth = 6;

- (CGFloat)chargeWidth:(NSDictionary *)style {
    return [_fields[6] sizeWithAttributes:style].width + (_charging ? boltWidth : 0);
}

- (void)drawChargeAt:(CGFloat)x style:(NSDictionary *)style baseline:(CGFloat)y {
    if (_charging) {
        NSImage *bolt = [NSImage imageWithSystemSymbolName:@"bolt.fill" accessibilityDescription:nil];
        NSImageSymbolConfiguration *tint =
            [NSImageSymbolConfiguration configurationWithPaletteColors:@[ NSColor.textColor ]];
        drawMenuIcon([bolt imageWithSymbolConfiguration:tint], NSMakeRect(x, y - 1.5, boltWidth, 10));
        x += boltWidth;
    }
    drawText(_fields[6], style, x, y, NO);
}

- (NSImage *)imageForLayout:(ReadoutLayout)layout {
    return [self imageForOptions:readoutPreset(layout)];
}

- (NSImage *)image {
    return [self imageForLayout:ReadoutClassic];
}

static CGFloat widthOf(NSString *value, NSDictionary *style) {
    return ceil([value sizeWithAttributes:style].width);
}

static void centered(NSString *value, NSDictionary *style, CGFloat middle, CGFloat baseline) {
    drawText(value, style, middle - [value sizeWithAttributes:style].width / 2, baseline, NO);
}

// Use the same layout pass for the live menu bar and the Settings preview.
// Hidden columns contribute neither width nor padding.
- (NSImage *)imageForOptions:(ReadoutOptions)o {
    if (!o.visible)
        return minoMark(NSColor.textColor);
    static NSDictionary *small, *label, *number, *large, *initial;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        small = textStyle(9);
        label = textStyle(8);
        number = textStyle(10);
        large = textStyle(11);
        initial = @{NSFontAttributeName:[NSFont systemFontOfSize:7 weight:NSFontWeightSemibold],
                    NSForegroundColorAttributeName:NSColor.textColor};
    });

    NSArray *f = _fields;
    NSArray *rates = o.fullUnits ? f : @[shortRate(f[0]), shortRate(f[1])];
    NSArray *names = @[@"CPU", @"GPU", @"MEM"];
    CGFloat cursor = 0;
    if (o.visible & ShowNetwork)
        cursor = MAX(o.fullUnits ? 52 : 32, 8 + MAX(widthOf(rates[0], small), widthOf(rates[1], small)));

    NSMutableArray<NSNumber *> *active = [NSMutableArray arrayWithCapacity:3];
    for (NSUInteger i = 0; i < 3; i++)
        if (o.visible & (ShowCPU << i))
            [active addObject:@(i)];
    if (cursor && active.count)
        cursor += 6;
    CGFloat start = cursor;
    NSDictionary *value = o.fullUnits ? large : number;
    CGFloat pairWidth = 21 + widthOf(@"99%", small);
    NSMutableArray *centers = [NSMutableArray arrayWithCapacity:3];
    for (NSNumber *key in active) {
        NSUInteger i = key.unsignedIntegerValue;
        if (o.grouping == PairedMetrics)
            pairWidth = MAX(pairWidth, 21 + widthOf(f[i + 2], small));
        if (o.grouping != SeparateMetrics)
            continue;
        CGFloat width = 20;
        if (o.styles[i] == NameAndNumber)
            width = MAX(o.fullUnits ? 26 : 21, widthOf(f[i + 2], value));
        else if (o.styles[i] == BarAndNumber)
            width = MAX(17, widthOf([f[i + 2] stringByReplacingOccurrencesOfString:@"%" withString:@""], value));
        [centers addObject:@(cursor + width / 2)];
        cursor += width + 4;
    }
    if (active.count) {
        if (o.grouping == CombinedMetrics)
            cursor += 38;
        else if (o.grouping == PairedMetrics)
            cursor += ((active.count + 1) / 2) * (pairWidth + 6) - 6;
        else
            cursor -= 4;
    }

    BOOL pairedPower = o.grouping == PairedMetrics && active.count % 2 && o.battery == TimeAndPercent;
    BOOL single = o.battery != TimeAndPercent;
    NSDictionary *powerStyle = single ? large : small;
    CGFloat timeWidth = widthOf(f[5], powerStyle);
    CGFloat chargeWidth = [self chargeWidth:powerStyle];
    if (o.visible & ShowBattery) {
        if (pairedPower)
            cursor += MAX(0, timeWidth + ceil(chargeWidth) + 3 - pairWidth);
        else {
            if (cursor)
                cursor += 5;
            cursor += o.battery == TimeOnly ? timeWidth : o.battery == PercentOnly ? ceil(chargeWidth) :
                      MAX(24, MAX(ceil(chargeWidth), timeWidth));
        }
    }
    return [NSImage imageWithSize:NSMakeSize(cursor, 22) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        CGContextSetTextMatrix(NSGraphicsContext.currentContext.CGContext, CGAffineTransformIdentity);
        if (o.visible & ShowNetwork)
            drawRates(rates, small);
        for (NSUInteger row = 0; row < active.count; row++) {
            NSUInteger i = active[row].unsignedIntegerValue;
            NSString *name = names[i], *percent = f[i + 2];
            if (o.grouping == CombinedMetrics) {
                CGFloat y = 11 + ((active.count - 1) * .5 - row) * 7;
                centered([name substringToIndex:1], initial, start + 3.5, y - 2.5);
                if ([percent hasSuffix:@"%"])
                    meter(percent, NSMakeRect(start + 9, y - 1.5, 29, 3));
                else
                    centered(@"—", initial, start + 23.5, y - 2.5);
            } else if (o.grouping == PairedMetrics) {
                CGFloat x = start + (row / 2) * (pairWidth + 6);
                CGFloat y = row % 2 ? 2 : (row + 1 == active.count && !(pairedPower && (o.visible & ShowBattery))) ? 7.5 : 13;
                drawText(name, label, x, y + .5, NO);
                drawText(percent, small, x + pairWidth, y, YES);
            } else {
                CGFloat mid = [centers[row] doubleValue];
                if (o.styles[i] == BarAndNumber)
                    meter(percent, NSMakeRect(mid - 8, 15, 16, 3));
                else
                    centered(name, label, mid, 13.5);
                if (o.styles[i] == NameAndBar && [percent hasSuffix:@"%"])
                    meter(percent, NSMakeRect(mid - 9, 4, 18, 4));
                else {
                    NSString *reading = o.styles[i] == BarAndNumber ?
                        [percent stringByReplacingOccurrencesOfString:@"%" withString:@""] : percent;
                    centered(reading, value, mid, 2);
                }
            }
        }
        if (o.visible & ShowBattery) {
            CGFloat end = NSWidth(rect);
            if (pairedPower)
                drawText(f[5], small, end - MAX(pairWidth, timeWidth + ceil(chargeWidth) + 3), 2, NO);
            else if (o.battery != PercentOnly)
                drawText(f[5], powerStyle, end, single ? 7 : 13, YES);
            if (o.battery != TimeOnly)
                [self drawChargeAt:end - chargeWidth style:powerStyle baseline:single ? 7 : 2];
        }
        return YES;
    }];
}
@end
