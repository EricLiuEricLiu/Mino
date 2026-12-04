#import <AppKit/AppKit.h>

static inline NSColor *primarySeries(void) { return NSColor.labelColor; }
static inline NSColor *secondarySeries(void) { return [NSColor.labelColor colorWithAlphaComponent:.60]; }
static inline NSColor *tertiarySeries(void) { return [NSColor.labelColor colorWithAlphaComponent:.34]; }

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
