#import <AppKit/AppKit.h>

static inline NSString *processPercent(double percent) {
    return [NSString stringWithFormat:lround(percent * 10) % 10 ? @"%.1f%%" : @"%.0f%%", percent];
}

static inline NSFont *menuFont(CGFloat size) {
    if (@available(macOS 26, *))
        return [NSFont systemFontOfSize:size weight:size <= 12 ? NSFontWeightSemibold : NSFontWeightMedium];
    return [NSFont systemFontOfSize:size];
}

static inline NSColor *menuSecondaryLabel(void) {
    if (@available(macOS 26, *))
        return [NSColor.labelColor colorWithAlphaComponent:.85];
    return NSColor.secondaryLabelColor;
}

static inline NSColor *primarySeries(void) {
    return [NSColor colorWithSRGBRed:.34 green:.66 blue:1 alpha:1];
}
static inline NSColor *secondarySeries(void) {
    return [NSColor colorWithSRGBRed:.81 green:.65 blue:1 alpha:1];
}
static inline NSColor *tertiarySeries(void) {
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
