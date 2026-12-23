#import "BatteryAlert.h"
#import "MenuDrawing.h"

@implementation BatteryAlert {
    NSColor *_color;
    NSImage *_symbol;
}

+ (instancetype)from:(BatterySample)before to:(BatterySample)after {
    if (before.percent < 0 || before.percent > 100 || after.percent < 0 || after.percent > 100)
        return nil;
    // A single update after sleep may cross several thresholds. Show the most urgent one.
    BatteryAlertKind kind;
    if (before.percent >= 3 && after.percent < 3)
        kind = BatteryCritical;
    else if (before.percent >= 10 && after.percent < 10)
        kind = BatteryVeryLow;
    else if (before.percent >= 20 && after.percent < 20)
        kind = BatteryLow;
    else if (before.externalPower && !after.externalPower && after.percent < 100)
        kind = BatteryUnplugged;
    else if (before.percent < 100 && after.percent == 100 && after.externalPower)
        kind = BatteryFull;
    else
        return nil;

    NSArray *messages = @[ @"Battery low", @"Charge soon", @"Plug in now", @"Unplugged", @"Fully charged" ];
    NSArray *symbols = @[ @"battery.25", @"battery.0", @"exclamationmark.triangle",
                          @"powerplug.fill", @"battery.100" ];
    const unsigned int colors[] = { 0xffd667, 0xffa35b, 0xff6a78, 0x86ccff, 0x7ae6ad };
    unsigned int rgb = colors[kind];
    BatteryAlert *alert = [self new];
    alert->_kind = kind;
    alert->_title = kind == BatteryFull ? messages[kind]
                                       : [NSString stringWithFormat:@"%d%% · %@", after.percent, messages[kind]];
    alert->_color = [NSColor colorWithSRGBRed:(rgb >> 16) / 255.0 green:((rgb >> 8) & 255) / 255.0
                                         blue:(rgb & 255) / 255.0 alpha:1];
    NSImage *symbol = [NSImage imageWithSystemSymbolName:symbols[kind] accessibilityDescription:nil];
    alert->_symbol = [symbol imageWithSymbolConfiguration:
        [NSImageSymbolConfiguration configurationWithPaletteColors:@[NSColor.blackColor]]];
    return alert;
}

- (NSImage *)imageWithWidth:(CGFloat)width progress:(CGFloat)progress {
    return [NSImage imageWithSize:NSMakeSize(width, 22) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        NSBezierPath *pill = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(rect, 0, 1)
                                                             xRadius:10 yRadius:10];
        [self->_color setFill];
        [pill fill];
        [pill addClip];
        CGFloat t = MIN(1, MAX(0, progress)), dx = 0, dy = 0, scale = 1;
        switch (self.kind) {
        case BatteryLow:
            scale += .32 * sin(M_PI * t);
            break;
        case BatteryVeryLow:
            dy = 3 * sin(4 * M_PI * t) * (1 - t);
            break;
        case BatteryCritical:
            dx = 4 * sin(10 * M_PI * t) * (1 - t);
            break;
        case BatteryUnplugged:
            dx = -24 * pow(1 - t, 4) + 2 * sin(2 * M_PI * t) * (1 - t);
            break;
        case BatteryFull: {
            CGFloat x = (width + 50) * t - 25;
            NSGradient *shine = [[NSGradient alloc] initWithColors:@[
                [NSColor colorWithWhite:1 alpha:0], [NSColor colorWithWhite:1 alpha:.65],
                [NSColor colorWithWhite:1 alpha:0] ]];
            [shine drawInRect:NSMakeRect(x - 25, 0, 50, 22) angle:0];
            break;
        }
        }
        CGFloat fontSize = width < 130 ? 10.5 : 11;
        NSDictionary *style = @{ NSFontAttributeName:[NSFont systemFontOfSize:fontSize weight:NSFontWeightSemibold],
                                 NSForegroundColorAttributeName:NSColor.blackColor };
        NSSize size = [self.title sizeWithAttributes:style];
        CGFloat left = round((width - size.width - 21) / 2);
        NSRect slot = NSMakeRect(left + 8 + dx - 8 * scale, 11 + dy - 7 * scale, 16 * scale, 14 * scale);
        drawMenuIcon(self->_symbol, slot);
        [self.title drawAtPoint:NSMakePoint(left + 21, round((22 - size.height) / 2)) withAttributes:style];
        return YES;
    }];
}
@end
