#import "MenuSurface.h"
#import <QuartzCore/QuartzCore.h>

NSString *menuAppName(void) {
    return [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleName"] ?: NSProcessInfo.processInfo.processName;
}

NSMenu *menuAppCommands(void) {
    NSMenu *menu = [NSMenu new];
    [menu addItemWithTitle:[@"Quit " stringByAppendingString:menuAppName()]
                    action:@selector(terminate:)
             keyEquivalent:@"q"];
    return menu;
}

static const CGFloat sectionCornerRadius = 11;
static const CGFloat backdropExpansion = 156;

// Distances are negative inside a panel. The shadow starts fading under the glass,
// while the blur stays at full strength through the gaps between panels.
static CGFloat edgeOpacity(CGFloat distance, CGFloat start, CGFloat end) {
    CGFloat t = MIN(1, MAX(0, (end - distance) / (end - start)));
    return t * t * (3 - 2 * t);
}

static NSBitmapImageRep *backdropGradient(NSRect frame, NSArray<NSValue *> *panels,
                                          CGFloat start, CGFloat end, CGFloat spacing) {
    // The blur mask controls both radius and opacity. Sample it more finely than the faint
    // shadow, keeping the same screen-space profile when clipped by the menu bar or Dock.
    NSInteger width = ceil(NSWidth(frame) / spacing), height = ceil(NSHeight(frame) / spacing);
    NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                       pixelsWide:width
                                                                       pixelsHigh:height
                                                                    bitsPerSample:8
                                                                  samplesPerPixel:2
                                                                         hasAlpha:YES
                                                                         isPlanar:NO
                                                                   colorSpaceName:NSDeviceWhiteColorSpace
                                                                      bytesPerRow:0
                                                                     bitsPerPixel:0];
    unsigned char *data = bitmap.bitmapData;
    NSInteger stride = bitmap.bytesPerRow;
    memset(data, 0, stride * height);
    CGFloat dx = NSWidth(frame) / width, dy = NSHeight(frame) / height;
    CGFloat horizontal[width];
    for (NSValue *value in panels) {
        NSRect panel = value.rectValue;
        NSInteger left = MAX(0, floor((NSMinX(panel) - end - NSMinX(frame)) / dx));
        NSInteger right = MIN(width, ceil((NSMaxX(panel) + end - NSMinX(frame)) / dx));
        for (NSInteger x = left; x < right; x++) {
            CGFloat px = NSMinX(frame) + (x + .5) * dx;
            horizontal[x] = edgeOpacity(MAX(NSMinX(panel) - px, px - NSMaxX(panel)), start, end);
        }
        for (NSInteger y = 0; y < height; y++) {
            CGFloat py = NSMaxY(frame) - (y + .5) * dy;
            CGFloat top = NSMaxY(panel) == NSMaxY(frame) ? start : py - NSMaxY(panel);
            CGFloat vertical = edgeOpacity(MAX(NSMinY(panel) - py, top), start, end);
            if (vertical == 0)
                continue;
            unsigned char *row = data + y * stride;
            for (NSInteger x = left; x < right; x++) {
                unsigned char alpha = (unsigned char)(255 * horizontal[x] * vertical + .5);
                // Blend overlapping fades into one shape before applying any dimming.
                unsigned char *pixel = &row[x * 2 + 1];
                *pixel += ((255 - *pixel) * alpha + 127) / 255;
            }
        }
    }
    return bitmap;
}

static void collectPanels(NSWindow *window, NSMutableArray<NSValue *> *panels) {
    [panels addObject:[NSValue valueWithRect:window.frame]];
    for (NSWindow *child in window.childWindows)
        if (child.visible && [child.contentView isKindOfClass:MenuScrollView.class])
            collectPanels(child, panels);
}

// These filter controls aren't part of the public AppKit contract. Use them only
// on an existing blur group that supports them, with the masked Gaussian as fallback.
@protocol BackdropFilterFactory <NSObject>
+ (id)filterWithType:(NSString *)type;
@end

static id graduatedBlur(CALayer *layer, id blur, id mask) {
    Class<BackdropFilterFactory> factory = [blur class];
    @try {
        if (mask && [factory respondsToSelector:@selector(filterWithType:)]) {
            id effect = [factory filterWithType:@"variableBlur"];
            if (effect) {
                [effect setValue:@2.5 forKey:@"inputRadius"];
                [effect setValue:mask forKey:@"inputMaskImage"];
                [effect setValue:@YES forKey:@"inputNormalizeEdges"];
                // The default popover is heavily downsampled, which leaves blocky
                // text at small radii. Keep a single reduced-resolution pass.
                if ([layer respondsToSelector:@selector(setScale:)])
                    [layer setValue:@0.25 forKey:@"scale"];
                return effect;
            }
        }
    } @catch (NSException *exception) {
        // Some systems expose the filter but not all its inputs.
    }
    @try {
        id subtle = [blur copy];
        [subtle setValue:@2.1 forKey:@"inputRadius"];
        return subtle;
    } @catch (NSException *exception) {
        return blur;
    }
}

@interface UntintedBlurView : NSVisualEffectView
@end

@implementation UntintedBlurView
- (void)updateLayer {
    [super updateLayer];
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency)
        return;
    // AppKit groups the blur with tint layers. Only adjust a recognized blur group,
    // leaving the system material intact if its layer structure changes.
    for (CALayer *group in self.layer.sublayers) {
        for (CALayer *layer in group.sublayers) {
            id blur = nil;
            for (id filter in layer.filters)
                if ([filter respondsToSelector:@selector(name)] &&
                    ([[filter name] isEqual:@"gaussianBlur"] || [[filter name] isEqual:@"variableBlur"]))
                    blur = filter;
            if (!blur)
                continue;
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            for (CALayer *overlay in group.sublayers)
                if (overlay != layer)
                    overlay.hidden = YES;
            layer.filters = @[ graduatedBlur(layer, blur, self.layer.mask.contents) ];
            [CATransaction commit];
            return;
        }
    }
}
@end

@implementation MenuBackdrop {
    NSArray<NSValue *> *_panels;
    UntintedBlurView *_blur;
    CALayer *_shadowGradient;
}
// Keep keyboard focus off both glass columns so AppKit gives them the same soft finish.
- (BOOL)canBecomeKeyWindow {
    return YES;
}
- (void)cancelOperation:(id)sender {
    (void)sender;
    [self.parentWindow close];
}
- (instancetype)init {
    if ((self = [super initWithContentRect:NSMakeRect(0, 0, 1, 1)
                                styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                  backing:NSBackingStoreBuffered defer:YES])) {
        self.opaque = NO;
        self.backgroundColor = NSColor.clearColor;
        self.hasShadow = NO;
        self.hidesOnDeactivate = NO;
        self.ignoresMouseEvents = YES;
        self.animationBehavior = NSWindowAnimationBehaviorNone;
        self.level = NSPopUpMenuWindowLevel;
        self.contentView.wantsLayer = YES;
        _blur = [[UntintedBlurView alloc] initWithFrame:self.contentView.bounds];
        _blur.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        _blur.blendingMode = NSVisualEffectBlendingModeBehindWindow;
        _blur.state = NSVisualEffectStateActive;
        _blur.material = NSVisualEffectMaterialPopover;
        _blur.wantsLayer = YES;
        _blur.layer.mask = [CALayer layer];
        [self.contentView addSubview:_blur];
        _shadowGradient = [CALayer layer];
        _shadowGradient.opacity = .10;
        _shadowGradient.zPosition = 1;
        [self.contentView.layer addSublayer:_shadowGradient];
    }
    return self;
}
+ (void)refreshForWindow:(NSWindow *)window {
    while (window.parentWindow)
        window = window.parentWindow;
    for (NSWindow *child in window.childWindows)
        if ([child isKindOfClass:MenuBackdrop.class]) {
            [(MenuBackdrop *)child showBehindWindow:window];
            return;
        }
}
- (void)showBehindWindow:(NSWindow *)window {
    if (!window.screen || !window.visible)
        return;
    NSMutableArray<NSValue *> *panels = [NSMutableArray array];
    collectPanels(window, panels);
    NSRect bounds = window.frame;
    for (NSValue *panel in panels)
        bounds = NSUnionRect(bounds, panel.rectValue);
    NSRect expanded = NSInsetRect(bounds, -backdropExpansion, -backdropExpansion);
    NSRect frame = NSIntersectionRect(expanded, window.screen.visibleFrame);
    if (NSIsEmptyRect(frame)) {
        [self dismiss];
        return;
    }
    if (!NSEqualRects(frame, self.frame) || ![_panels isEqualToArray:panels]) {
        _panels = [panels copy];
        NSBitmapImageRep *mask = backdropGradient(frame, panels, 8, 140, 2);
        NSBitmapImageRep *shadow = backdropGradient(frame, panels, -64, 140, 3);
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        if (!NSEqualRects(frame, self.frame))
            [self setFrame:frame display:NO];
        _blur.layer.mask.frame = self.contentView.bounds;
        _blur.layer.mask.contents = (__bridge id)mask.CGImage;
        _blur.needsDisplay = YES; // Refresh the radius mask even for a same-size flyout move.
        _shadowGradient.frame = self.contentView.bounds;
        _shadowGradient.contents = (__bridge id)shadow.CGImage;
        [CATransaction commit];
    }
    if (self.parentWindow != window) {
        [self.parentWindow removeChildWindow:self];
        [window addChildWindow:self ordered:NSWindowBelow];
    }
}
- (void)dismiss {
    [self.parentWindow removeChildWindow:self];
    [self orderOut:nil];
}
@end

@implementation MenuScrollView {
    CAGradientLayer *_scrollFade;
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

        // A partial glass card should fade away as it scrolls across the viewport edge.
        self.contentView.wantsLayer = YES;
        _scrollFade = [CAGradientLayer layer];
        id clear = (__bridge id)NSColor.clearColor.CGColor, solid = (__bridge id)NSColor.whiteColor.CGColor;
        _scrollFade.colors = @[ clear, clear, solid, solid, clear, clear ];
        [self updateScrollFade];
    }
    return self;
}
- (void)reflectScrolledClipView:(NSClipView *)clip {
    [super reflectScrolledClipView:clip];
    if (clip == self.contentView)
        [self updateScrollFade];
}
- (void)updateScrollFade {
    NSRect bounds = self.contentView.bounds;
    if (!_scrollFade || NSHeight(bounds) < 1)
        return;
    if (NSHeight([self.documentView frame]) <= NSHeight(bounds)) {
        self.contentView.layer.mask = nil;
        return;
    }
    if (self.contentView.layer.mask == _scrollFade && NSEqualRects(_scrollFade.frame, bounds))
        return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (NSHeight(_scrollFade.frame) != NSHeight(bounds)) {
        CGFloat clear = MIN(.1, 2 / NSHeight(bounds)), solid = MIN(.4, 8 / NSHeight(bounds));
        _scrollFade.locations = @[ @0, @(clear), @(solid), @(1 - solid), @(1 - clear), @1 ];
    }
    _scrollFade.frame = bounds;
    self.contentView.layer.mask = _scrollFade;
    [CATransaction commit];
}
- (void)tile {
    [super tile];
    [self updateScrollFade];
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
    CGFloat radius = _canvas.unified ? 22 : sectionCornerRadius;
    NSBezierPath *shape = [NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:radius yRadius:radius];
    NSGradient *wash = [[NSGradient alloc]
        initWithStartingColor:[NSColor colorWithSRGBRed:.14 green:.21 blue:.31 alpha:.85]
                  endingColor:[NSColor colorWithSRGBRed:.06 green:.11 blue:.19 alpha:.89]];
    [wash drawInBezierPath:shape angle:62];
    if (!_canvas.unified && _canvas.highlightedSection == _index) {
        [[NSColor colorWithWhite:1 alpha:.16] setFill];
        [shape fill];
    }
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
- (void)setHighlightedSection:(NSUInteger)index {
    if (_highlightedSection == index)
        return;
    if (_highlightedSection < _contents.count)
        _contents[_highlightedSection].needsDisplay = YES;
    _highlightedSection = index;
    if (index < _contents.count)
        _contents[index].needsDisplay = YES;
}
- (BOOL)isFlipped {
    return YES;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _highlightedSection = NSNotFound;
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
            // Regular glass casts a shadow that gets cut off at the scroll view's bounds.
            glass.style = NSGlassEffectViewStyleClear;
            glass.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
            glass.cornerRadius = self.unified ? 22 : sectionCornerRadius;
            glass.contentView = content;
            surface = glass;
        } else {
            NSVisualEffectView *frost = [[NSVisualEffectView alloc] initWithFrame:frame];
            frost.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
            frost.blendingMode = NSVisualEffectBlendingModeWithinWindow;
            frost.material = NSVisualEffectMaterialMenu;
            frost.state = NSVisualEffectStateActive;
            frost.wantsLayer = YES;
            frost.layer.cornerRadius = self.unified ? 22 : sectionCornerRadius;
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
