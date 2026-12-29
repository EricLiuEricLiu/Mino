#import "MenuTheme.h"

static MenuTheme selected = ThemeTide;

MenuTheme menuTheme(void) { return selected; }

NSArray<NSString *> *menuThemeNames(void) {
    return @[ @"Tide", @"Orbit", @"Folio", @"Terminal" ];
}

MenuTheme menuThemeNamed(NSString *name) {
    NSUInteger index = name ? [menuThemeNames() indexOfObject:name] : NSNotFound;
    return index == NSNotFound ? ThemeTide : (MenuTheme)index;
}

void setMenuTheme(MenuTheme theme) {
    selected = theme >= ThemeTide && theme <= ThemeTerminal ? theme : ThemeTide;
}

NSColor *menuRGB(unsigned int hex) {
    return [NSColor colorWithSRGBRed:(hex >> 16) / 255.0 green:((hex >> 8) & 255) / 255.0
                                blue:(hex & 255) / 255.0 alpha:1];
}

NSColor *menuInk(void) {
    switch (selected) {
    case ThemeFolio: return menuRGB(0x29251e);
    case ThemeTerminal: return menuRGB(0xc0ffd5);
    default: return NSColor.whiteColor;
    }
}

NSColor *menuRule(void) {
    return [menuInk() colorWithAlphaComponent:selected == ThemeFolio ? .23 : .13];
}

NSFont *menuDisplayFont(CGFloat size) {
    NSFont *font = [NSFont systemFontOfSize:size weight:NSFontWeightSemibold];
    switch (selected) {
    case ThemeFolio:
        return [NSFont fontWithName:@"Georgia-Bold" size:size] ?: font;
    case ThemeOrbit:
        return [NSFont fontWithDescriptor:[font.fontDescriptor
                   fontDescriptorWithDesign:NSFontDescriptorSystemDesignRounded] size:size] ?: font;
    case ThemeTerminal:
        return [NSFont monospacedSystemFontOfSize:size weight:NSFontWeightSemibold] ?: font;
    default:
        return font;
    }
}

CGFloat menuCornerRadius(void) {
    switch (selected) {
    case ThemeTide: return 22;
    case ThemeOrbit: return 26;
    case ThemeFolio: return 12;
    case ThemeTerminal: return 3;
    }
}

static void background(MenuTheme theme, NSRect rect, CGFloat radius) {
    NSBezierPath *shape = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:radius yRadius:radius];
    if (theme == ThemeFolio || theme == ThemeTerminal) {
        [menuRGB(theme == ThemeFolio ? 0xfaf5e9 : 0x08130f) setFill];
        [shape fill];
        return;
    }
    NSColor *start = theme == ThemeOrbit ? menuRGB(0x34255b) :
        [NSColor colorWithSRGBRed:.14 green:.21 blue:.31 alpha:.85];
    NSColor *end = theme == ThemeOrbit ? menuRGB(0x100f23) :
        [NSColor colorWithSRGBRed:.06 green:.11 blue:.19 alpha:.89];
    [[[NSGradient alloc] initWithStartingColor:start endingColor:end] drawInBezierPath:shape angle:62];
}

void drawMenuBackground(NSRect rect) {
    background(selected, rect, menuCornerRadius());
}

// Keep the menu previews independent of the live dashboard and the sampler.
NSImage *themePreview(MenuTheme theme) {
    return [NSImage imageWithSize:NSMakeSize(60, 36) flipped:YES drawingHandler:^BOOL(NSRect rect) {
        background(theme, rect, theme == ThemeTerminal ? 3 : 6);
        if (theme == ThemeOrbit) {
            NSArray *tones = @[menuRGB(0xe2b2ff), menuRGB(0x66eeff), menuRGB(0xff92bc)];
            for (NSUInteger i = 0; i < 3; i++) {
                NSBezierPath *ring = [NSBezierPath bezierPath];
                [ring appendBezierPathWithArcWithCenter:NSMakePoint(13 + 17 * i, 12)
                                                 radius:5 startAngle:130 endAngle:400];
                ring.lineWidth = 2.5;
                ring.lineCapStyle = NSLineCapStyleRound;
                [tones[i] setStroke];
                [ring stroke];
            }
            [[NSColor.whiteColor colorWithAlphaComponent:.22] setFill];
            for (int i = 0; i < 2; i++)
                [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(6 + i * 25, 22, 23, 9)
                                                  xRadius:3 yRadius:3] fill];
        } else if (theme == ThemeFolio) {
            [@"Aa" drawAtPoint:NSMakePoint(6, 6) withAttributes:@{
                NSFontAttributeName:[NSFont fontWithName:@"Georgia" size:20] ?: [NSFont systemFontOfSize:20],
                NSForegroundColorAttributeName:menuRGB(0x29251e) }];
            [menuRGB(0xad391f) setFill];
            for (int i = 0; i < 3; i++)
                NSRectFill(NSMakeRect(35, 11 + i * 6, 18 - i * 3, 1.5));
        } else {
            NSArray *tones = @[menuRGB(0x84bdff), menuRGB(0xc5a3ff), menuRGB(0x75e3da)];
            for (int i = 0; i < 3; i++) {
                CGFloat y = 9 + i * 9;
                if (theme == ThemeTerminal) {
                    [menuRGB(0x5df695) setFill];
                    for (int j = 0; j < (i == 1 ? 11 : 6 + i); j++)
                        NSRectFill(NSMakeRect(7 + 4 * j, y - 2, 3, 4));
                } else {
                    [tones[i] setFill];
                    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(6, y - 2, 4, 4)] fill];
                    NSRectFill(NSMakeRect(14, y - 1, 11, 2));
                    NSBezierPath *line = [NSBezierPath bezierPath];
                    [line moveToPoint:NSMakePoint(31, y)];
                    for (int j = 1; j < 13; j++)
                        [line lineToPoint:NSMakePoint(31 + j * 2, y + sin(j * 1.3 + i) * 2.3)];
                    [tones[i] setStroke];
                    [line stroke];
                }
            }
        }
        return YES;
    }];
}

void setMenuPreview(NSMenuItem *item, NSImage *image) {
    item.image = image;
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 270000
    // The preview is part of the choice. AppKit can hide menu icons by default.
    if (@available(macOS 27, *))
        item.preferredImageVisibility = NSMenuItemImageVisibilityVisible;
#endif
}

NSImage *minoMark(NSColor *ink) {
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
        [ink setStroke];
        [path stroke];
        return YES;
    }];
}
