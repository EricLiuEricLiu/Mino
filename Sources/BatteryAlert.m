#import "BatteryAlert.h"
#import "MenuDrawing.h"

static const NSSize alertSize = { 172, 30 };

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

- (NSImage *)imageAtProgress:(CGFloat)progress {
    return [NSImage imageWithSize:alertSize flipped:NO drawingHandler:^BOOL(NSRect rect) {
        CGFloat radius = NSHeight(rect) / 2;
        NSBezierPath *pill = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:radius yRadius:radius];
        [self->_color setFill];
        [pill fill];
        [pill addClip];
        CGFloat t = MIN(1, MAX(0, progress)), dx = 0, dy = 0, scale = 1;
        switch (self.kind) {
        case BatteryLow:
            scale += .32 * sin(M_PI * t);
            break;
        case BatteryVeryLow:
            dy = 4 * sin(4 * M_PI * t) * (1 - t);
            break;
        case BatteryCritical:
            dx = 5 * sin(10 * M_PI * t) * (1 - t);
            break;
        case BatteryUnplugged:
            dx = -38 * pow(1 - t, 4) + 3 * sin(2 * M_PI * t) * (1 - t);
            break;
        case BatteryFull: {
            CGFloat x = (NSWidth(rect) + 64) * t - 32;
            NSGradient *shine = [[NSGradient alloc] initWithColors:@[
                [NSColor colorWithWhite:1 alpha:0], [NSColor colorWithWhite:1 alpha:.65],
                [NSColor colorWithWhite:1 alpha:0] ]];
            [shine drawInRect:NSMakeRect(x - 32, 0, 64, NSHeight(rect)) angle:0];
            break;
        }
        }
        NSDictionary *style = @{ NSFontAttributeName:[NSFont systemFontOfSize:14 weight:NSFontWeightSemibold],
                                 NSForegroundColorAttributeName:NSColor.blackColor };
        NSSize size = [self.title sizeWithAttributes:style];
        CGFloat left = round((NSWidth(rect) - size.width - 27) / 2);
        NSRect slot = NSMakeRect(left + 10 + dx - 10 * scale, NSMidY(rect) + dy - 9 * scale,
                                 20 * scale, 18 * scale);
        drawMenuIcon(self->_symbol, slot);
        [self.title drawAtPoint:NSMakePoint(left + 27, round((NSHeight(rect) - size.height) / 2))
                 withAttributes:style];
        return YES;
    }];
}
@end

@implementation BatteryAlertPanel {
    NSImageView *_imageView;
    BatteryAlert *_alert;
    NSTimer *_timer;
    NSTimeInterval _start;
}

- (instancetype)init {
    NSRect rect = { NSZeroPoint, alertSize };
    if ((self = [super initWithContentRect:rect
                                 styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                   backing:NSBackingStoreBuffered defer:YES])) {
        self.opaque = NO;
        self.backgroundColor = NSColor.clearColor;
        self.hasShadow = YES;
        self.hidesOnDeactivate = NO;
        self.ignoresMouseEvents = YES;
        self.animationBehavior = NSWindowAnimationBehaviorNone;
        self.level = NSScreenSaverWindowLevel - 1;
        self.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                                  NSWindowCollectionBehaviorCanJoinAllApplications |
                                  NSWindowCollectionBehaviorFullScreenAuxiliary |
                                  NSWindowCollectionBehaviorStationary |
                                  NSWindowCollectionBehaviorIgnoresCycle;
        _imageView = [[NSImageView alloc] initWithFrame:rect];
        _imageView.imageScaling = NSImageScaleNone;
        self.contentView = _imageView;
    }
    return self;
}

- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }

// NSWindow's default centering places a window above the physical midpoint.
- (void)center {
    NSPoint pointer = NSEvent.mouseLocation;
    NSScreen *display = NSScreen.mainScreen;
    for (NSScreen *screen in NSScreen.screens) {
        if (NSPointInRect(pointer, screen.frame)) {
            display = screen;
            break;
        }
    }
    if (display)
        [self setFrameOrigin:NSMakePoint(round(NSMidX(display.frame) - alertSize.width / 2),
                                         round(NSMidY(display.frame) - alertSize.height / 2))];
}

- (void)presentAlert:(BatteryAlert *)alert {
    [_timer invalidate];
    _alert = alert;
    _start = NSProcessInfo.processInfo.systemUptime;
    [_imageView setAccessibilityLabel:alert.title];
    [self center];
    [self advance:nil];
    [self orderFrontRegardless];
    NSAccessibilityPostNotificationWithUserInfo(NSApp, NSAccessibilityAnnouncementRequestedNotification,
        @{ NSAccessibilityAnnouncementKey:alert.title, NSAccessibilityPriorityKey:@(NSAccessibilityPriorityMedium) });
}

- (void)advance:(NSTimer *)timer {
    (void)timer;
    NSTimeInterval elapsed = NSProcessInfo.processInfo.systemUptime - _start;
    NSTimeInterval remaining = 5 - elapsed;
    if (remaining <= 0) {
        [self dismiss];
        return;
    }
    // Once the entrance settles, the only remaining wakeup is dismissal.
    BOOL reduce = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    CGFloat progress = reduce ? 1 : MIN(1, elapsed / .9);
    _imageView.image = [_alert imageAtProgress:progress];
    _timer = [NSTimer timerWithTimeInterval:progress < 1 ? 1.0 / 24 : remaining
                                     target:self selector:@selector(advance:) userInfo:nil repeats:NO];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (void)dismiss {
    [_timer invalidate];
    _timer = nil;
    [self orderOut:nil];
    _imageView.image = nil;
    _alert = nil;
}
@end
