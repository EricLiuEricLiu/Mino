#import "Readout.h"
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
    NSFont *font = [NSFont monospacedDigitSystemFontOfSize:size weight:NSFontWeightRegular];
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

@implementation Readout {
    NSArray<NSString *> *_fields;
}

- (instancetype)initWithSystem:(SystemSample)system battery:(BatterySample)battery {
    if ((self = [super init])) {
        _fields = @[
            transferRate(system.upload), transferRate(system.download), percentage(system.cpu),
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
    return [NSString
        stringWithFormat:@"Upload %@, download %@, CPU %@, GPU %@, memory %@, battery %@, power time %@",
                         _fields[0], _fields[1], _fields[2], _fields[3], _fields[4], _fields[6], _fields[5]];
}

+ (NSArray<NSString *> *)layoutNames {
    return @[ @"Classic", @"Compact", @"Pairs", @"Meters" ];
}

// The narrow layouts use K, M and G for the same decimal byte rates as Classic.
static NSString *shortRate(NSString *rate) {
    return [[rate stringByReplacingOccurrencesOfString:@"B/s" withString:@""]
                  stringByReplacingOccurrencesOfString:@" " withString:@""];
}

static void meter(NSString *percent, CGFloat x, CGFloat width) {
    NSBezierPath *track = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(x, 15, width, 3)
                                                          xRadius:1.5 yRadius:1.5];
    [[NSColor.textColor colorWithAlphaComponent:.32] setFill];
    [track fill];
    if (![percent hasSuffix:@"%"])
        return;
    [NSGraphicsContext saveGraphicsState];
    [track addClip];
    [NSColor.textColor setFill];
    NSRectFill(NSMakeRect(x, 15, width * percent.doubleValue / 100, 3));
    [NSGraphicsContext restoreGraphicsState];
}

- (NSImage *)imageForLayout:(ReadoutLayout)layout {
    if (layout < ReadoutCompact || layout > ReadoutMeters)
        return self.image;
    NSArray *f = _fields;
    NSArray *rates = @[shortRate(f[0]), shortRate(f[1])];
    NSDictionary *small = textStyle(9), *label = textStyle(8), *value = textStyle(10);
    CGFloat edge = MAX(36, 9 + ceil(MAX([rates[0] sizeWithAttributes:small].width,
                                        [rates[1] sizeWithAttributes:small].width)));
    CGFloat start = edge + 6;
    BOOL pairs = layout == ReadoutPairs;
    NSMutableArray<NSString *> *numbers = [NSMutableArray array];
    CGFloat number = ceil([@"99%" sizeWithAttributes:small].width);
    CGFloat pitch = layout == ReadoutMeters ? 21 : 25;
    for (NSUInteger i = 2; i <= 4; i++) {
        NSString *reading = f[i];
        if (layout == ReadoutMeters)
            reading = [reading stringByReplacingOccurrencesOfString:@"%" withString:@""];
        [numbers addObject:reading];
        number = MAX(number, ceil([f[i] sizeWithAttributes:small].width));
        pitch = MAX(pitch, ceil([reading sizeWithAttributes:value].width) + 4);
    }
    CGFloat time = MAX(20, ceil([f[5] sizeWithAttributes:small].width));
    CGFloat charge = MAX(number, ceil([f[6] sizeWithAttributes:small].width));
    CGFloat power = start + pitch * 3;
    CGFloat end = pairs ? start + 21 + number + 6 + time + 3 + charge : power + MAX(charge, time);
    NSImage *image = [NSImage imageWithSize:NSMakeSize(end, 22) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        (void)rect;
        CGContextSetTextMatrix(NSGraphicsContext.currentContext.CGContext, CGAffineTransformIdentity);
        [NSColor.textColor setStroke];
        drawArrow(16.5, YES);
        drawArrow(5.5, NO);
        drawText(rates[0], small, edge, 13, YES);
        drawText(rates[1], small, edge, 2, YES);
        if (pairs) {
            CGFloat first = start + 21 + number;
            drawText(@"CPU", label, start, 13.5, NO);
            drawText(@"GPU", label, start, 2.5, NO);
            drawText(f[2], small, first, 13, YES);
            drawText(f[3], small, first, 2, YES);
            drawText(@"MEM", label, first + 6, 13.5, NO);
            drawText(f[5], small, first + 6, 2, NO);
            drawText(f[4], small, end, 13, YES);
            drawText(f[6], small, end, 2, YES);
        } else {
            NSArray *names = @[@"CPU", @"GPU", @"MEM"];
            for (NSUInteger i = 0; i < names.count; i++) {
                CGFloat middle = start + pitch * (i + .5) - 2;
                if (layout == ReadoutMeters)
                    meter(f[i + 2], middle - 8, 16);
                else
                    drawText(names[i], label, middle - [names[i] sizeWithAttributes:label].width / 2, 13.5, NO);
                drawText(numbers[i], value, middle - [numbers[i] sizeWithAttributes:value].width / 2, 2, NO);
            }
            drawText(f[5], small, end, 13, YES);
            drawText(f[6], small, end, 2, YES);
        }
        return YES;
    }];
    image.template = NO;
    return image;
}

- (NSImage *)image {
    static NSDictionary *small, *label, *value;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        small = textStyle(9);
        label = textStyle(8);
        value = textStyle(11);
    });
    NSArray<NSString *> *f = _fields;
    // Only widen a column if its actual content would collide with the next one.
    CGFloat rateWidth = MAX([f[0] sizeWithAttributes:small].width, [f[1] sizeWithAttributes:small].width);
    CGFloat rateEnd = MAX(52.5, 9 + ceil(rateWidth));
    CGFloat cpu = rateEnd + 5.5;
    CGFloat gpu = cpu + MAX(30, ceil([f[2] sizeWithAttributes:value].width) + 3);
    CGFloat mem = gpu + MAX(30, ceil([f[3] sizeWithAttributes:value].width) + 3);
    CGFloat power = mem + MAX(30, ceil([f[4] sizeWithAttributes:value].width) + 3);
    CGFloat powerWidth = MAX([f[5] sizeWithAttributes:small].width, [f[6] sizeWithAttributes:small].width);
    NSSize size = NSMakeSize(power + MAX(21, ceil(powerWidth)), 22);
    NSImage *image = [NSImage imageWithSize:size
                                    flipped:NO
                             drawingHandler:^BOOL(NSRect rect) {
                                 (void)rect;
                                 CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
                                 CGContextSetTextMatrix(ctx, CGAffineTransformIdentity);
                                 [NSColor.textColor setStroke];
                                 drawArrow(16.5, YES);
                                 drawArrow(5.5, NO);
                                 drawText(f[0], small, rateEnd, 13, YES);
                                 drawText(f[1], small, rateEnd, 2, YES);
                                 drawText(@"CPU", label, cpu, 13.5, NO);
                                 drawText(@"GPU", label, gpu, 13.5, NO);
                                 drawText(@"MEM", label, mem, 13.5, NO);
                                 drawText(f[2], value, cpu, 2, NO);
                                 drawText(f[3], value, gpu, 2, NO);
                                 drawText(f[4], value, mem, 2, NO);
                                 drawText(f[5], small, power, 13, NO);
                                 drawText(f[6], small, power, 2, NO);
                                 return YES;
                             }];
    // The menu bar already dims inactive displays. Template rendering dims these glyphs again.
    image.template = NO;
    return image;
}
@end
