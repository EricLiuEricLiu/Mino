#import "MenuSurface.h"

@implementation MenuScrollView {
    NSVisualEffectView *_backdrop;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.hasVerticalScroller = YES;
        self.scrollerStyle = NSScrollerStyleOverlay;
        self.autohidesScrollers = YES;
        self.drawsBackground = NO;
        self.contentView.drawsBackground = NO;
        self.borderType = NSNoBorder;
        self.wantsLayer = YES;
        self.layer.cornerRadius = 18;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.masksToBounds = YES;

        _backdrop = [[NSVisualEffectView alloc] initWithFrame:self.bounds];
        _backdrop.blendingMode = NSVisualEffectBlendingModeBehindWindow;
        _backdrop.state = NSVisualEffectStateActive;
        _backdrop.material = NSVisualEffectMaterialPopover;
        _backdrop.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        _backdrop.maskImage =
            [NSImage imageWithSize:NSMakeSize(2, 256)
                           flipped:NO
                    drawingHandler:^BOOL(NSRect rect) {
                        NSGradient *fade = [[NSGradient alloc]
                            initWithStartingColor:[NSColor.whiteColor colorWithAlphaComponent:.38]
                                      endingColor:NSColor.whiteColor];
                        [fade drawInRect:rect angle:90];
                        return YES;
                    }];
        [self addSubview:_backdrop positioned:NSWindowBelow relativeTo:self.contentView];
    }
    return self;
}
- (void)tile {
    [super tile];
    _backdrop.frame = self.bounds;
}
@end

@interface FlippedMenuView : NSView
@end
@implementation FlippedMenuView
- (BOOL)isFlipped {
    return YES;
}
@end

@interface SectionContent : FlippedMenuView
@property(weak) MenuCanvas *canvas;
@property NSUInteger index;
@property NSRect cardFrame;
@end
@implementation SectionContent
- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    // The shared renderers and hit targets use document coordinates, including while scrolling.
    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform *offset = [NSAffineTransform transform];
    [offset translateXBy:-NSMinX(_cardFrame) yBy:-NSMinY(_cardFrame)];
    [offset concat];
    [_canvas drawSectionAtIndex:_index inFrame:_cardFrame];
    [NSGraphicsContext restoreGraphicsState];
}
@end

@implementation MenuCanvas {
    FlippedMenuView *_stack;
    NSMutableArray<NSView *> *_surfaces;
    NSMutableArray<SectionContent *> *_contents;
}
- (BOOL)isFlipped {
    return YES;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _surfaces = [NSMutableArray array];
        _contents = [NSMutableArray array];
        _stack = [[FlippedMenuView alloc] initWithFrame:self.bounds];
        _stack.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        if (@available(macOS 26, *)) {
            NSGlassEffectContainerView *group =
                [[NSGlassEffectContainerView alloc] initWithFrame:self.bounds];
            group.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            group.contentView = _stack;
            [self addSubview:group];
        } else {
            [self addSubview:_stack];
        }
    }
    return self;
}
- (NSView *)contentForSection:(NSUInteger)index frame:(NSRect)frame {
    if (index == _contents.count) {
        SectionContent *content =
            [[SectionContent alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(frame), NSHeight(frame))];
        content.canvas = self;
        content.index = index;
        content.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        NSView *surface;
        if (@available(macOS 26, *)) {
            NSGlassEffectView *glass = [[NSGlassEffectView alloc] initWithFrame:frame];
            glass.style = NSGlassEffectViewStyleClear;
            glass.cornerRadius = 14;
            glass.contentView = content;
            surface = glass;
        } else {
            NSVisualEffectView *frost = [[NSVisualEffectView alloc] initWithFrame:frame];
            frost.blendingMode = NSVisualEffectBlendingModeWithinWindow;
            frost.material = NSVisualEffectMaterialMenu;
            frost.state = NSVisualEffectStateActive;
            frost.wantsLayer = YES;
            frost.layer.cornerRadius = 14;
            frost.layer.masksToBounds = YES;
            [frost addSubview:content];
            surface = frost;
        }
        [_stack addSubview:surface];
        [_surfaces addObject:surface];
        [_contents addObject:content];
    }
    NSView *surface = _surfaces[index];
    surface.hidden = NSIsEmptyRect(frame);
    if (!NSEqualRects(surface.frame, frame))
        surface.frame = frame;
    SectionContent *content = _contents[index];
    content.cardFrame = frame;
    content.needsDisplay = YES;
    return content;
}
- (void)finishSections:(NSUInteger)count {
    // The same flyout switches pages on hover. Reuse its native effects for the life of that menu.
    for (NSUInteger i = count; i < _surfaces.count; i++)
        _surfaces[i].hidden = YES;
}
- (NSView *)hitTest:(NSPoint)point {
    NSView *hit = [super hitTest:point];
    for (NSView *v = hit; v && v != self; v = v.superview)
        if ([v isKindOfClass:NSControl.class])
            return hit;
    return hit ? self : nil;
}
- (void)drawSectionAtIndex:(NSUInteger)index inFrame:(NSRect)frame {
    (void)index;
    (void)frame;
}
@end

NSImage *monochromeMenuIcon(NSImage *image) {
    NSSize size = image.size;
    if (!image || image.isTemplate || size.width <= 0 || size.height <= 0)
        return image;
    CGFloat scale = 32 / MAX(size.width, size.height);
    NSSize fitted = NSMakeSize(MAX(1, round(size.width * scale)), MAX(1, round(size.height * scale)));
    NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                       pixelsWide:fitted.width * 2
                                                                       pixelsHigh:fitted.height * 2
                                                                    bitsPerSample:8
                                                                  samplesPerPixel:2
                                                                         hasAlpha:YES
                                                                         isPlanar:NO
                                                                   colorSpaceName:NSDeviceWhiteColorSpace
                                                                      bytesPerRow:0
                                                                     bitsPerPixel:0];
    NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
    if (!context)
        return image;
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = context;
    context.imageInterpolation = NSImageInterpolationHigh;
    [image drawInRect:NSMakeRect(0, 0, bitmap.pixelsWide, bitmap.pixelsHigh)];
    [NSGraphicsContext restoreGraphicsState];
    bitmap.size = fitted;
    NSImage *result = [[NSImage alloc] initWithSize:fitted];
    [result addRepresentation:bitmap];
    return result;
}
