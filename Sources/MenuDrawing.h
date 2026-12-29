#import <AppKit/AppKit.h>
#import "MenuTheme.h"

static inline NSString *processPercent(double percent) {
    return [NSString stringWithFormat:lround(percent * 10) % 10 ? @"%.1f%%" : @"%.0f%%", percent];
}

static inline NSFont *menuFont(CGFloat size) {
    if (menuTheme() == ThemeTerminal) {
        CGFloat points = size > 13 ? size : size * .94;
        return [NSFont monospacedSystemFontOfSize:points weight:NSFontWeightMedium] ?:
               [NSFont systemFontOfSize:points weight:NSFontWeightMedium];
    }
    if (menuTheme() == ThemeOrbit)
        return menuDisplayFont(size);
    if (menuTheme() == ThemeFolio)
        return [NSFont systemFontOfSize:size weight:NSFontWeightMedium];
    if (@available(macOS 26, *))
        return [NSFont systemFontOfSize:size weight:size <= 12 ? NSFontWeightSemibold : NSFontWeightMedium];
    return [NSFont systemFontOfSize:size];
}

static inline NSColor *menuSecondaryLabel(void) {
    if (menuTheme() != ThemeTide)
        return [menuInk() colorWithAlphaComponent:.76];
    if (@available(macOS 26, *))
        return [NSColor.labelColor colorWithAlphaComponent:.85];
    return NSColor.secondaryLabelColor;
}

static inline NSColor *primarySeries(void) {
    if (menuTheme() == ThemeFolio) return menuRGB(0x276078);
    if (menuTheme() == ThemeTerminal) return menuRGB(0x63f699);
    if (menuTheme() == ThemeOrbit) return menuRGB(0x65dcff);
    return [NSColor colorWithSRGBRed:.34 green:.66 blue:1 alpha:1];
}
static inline NSColor *secondarySeries(void) {
    if (menuTheme() == ThemeFolio) return menuRGB(0xb94424);
    if (menuTheme() == ThemeTerminal) return menuRGB(0xe5bb64);
    if (menuTheme() == ThemeOrbit) return menuRGB(0xf39fff);
    return [NSColor colorWithSRGBRed:.81 green:.65 blue:1 alpha:1];
}
static inline NSColor *tertiarySeries(void) {
    if (menuTheme() == ThemeFolio) return menuRGB(0x957225);
    if (menuTheme() == ThemeTerminal) return menuRGB(0x7ad9e8);
    return [NSColor colorWithSRGBRed:1 green:.77 blue:.48 alpha:1];
}

static inline NSImage *menuSymbol(NSString *name) {
    NSImage *symbol = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
    NSImageSymbolConfiguration *config =
        [NSImageSymbolConfiguration configurationWithPaletteColors:@[menuSecondaryLabel()]];
    return [symbol imageWithSymbolConfiguration:config];
}

static inline void drawMenuIcon(NSImage *image, NSRect slot) {
    NSSize size = image.size;
    if (size.width <= 0 || size.height <= 0)
        return;
    CGFloat scale = MIN(NSWidth(slot) / size.width, NSHeight(slot) / size.height);
    NSSize fitted = NSMakeSize(size.width * scale, size.height * scale);
    NSRect rect = NSMakeRect(NSMidX(slot) - fitted.width / 2, NSMidY(slot) - fitted.height / 2, fitted.width,
                             fitted.height);
    [image drawInRect:rect
              fromRect:NSZeroRect
             operation:NSCompositingOperationSourceOver
              fraction:1
        respectFlipped:YES
                 hints:nil];
}
