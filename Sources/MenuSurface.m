#import "MenuSurface.h"
#import "MenuTheme.h"
#import <QuartzCore/QuartzCore.h>

NSString *menuAppName(void) {
    return [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleName"] ?: NSProcessInfo.processInfo.processName;
}

static NSMenu *toolsMenu(id target);

NSMenu *menuAppCommands(void) {
    NSMenu *menu = [NSMenu new];
    NSMenuItem *tools = [menu addItemWithTitle:@"Tools" action:nil keyEquivalent:@""];
    setMenuPreview(tools, [NSImage imageWithSystemSymbolName:@"briefcase" accessibilityDescription:nil]);
    tools.submenu = toolsMenu(NSApp.delegate);
    NSMenuItem *settings = [menu addItemWithTitle:@"Settings…" action:@selector(showSettings:) keyEquivalent:@","];
    settings.target = NSApp.delegate;
    setMenuPreview(settings, [NSImage imageWithSystemSymbolName:@"gearshape" accessibilityDescription:nil]);
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:[@"Quit " stringByAppendingString:menuAppName()]
                    action:@selector(terminate:)
             keyEquivalent:@"q"];
    return menu;
}

NSURL *networkSettingsURL(void) {
    return [NSURL URLWithString:@"x-apple.systempreferences:com.apple.Network-Settings.extension"];
}

static void addShortcut(NSMenu *menu, id target, NSString *name, NSURL *url, NSImage *icon) {
    NSMenuItem *item = [menu addItemWithTitle:name action:@selector(openShortcut:) keyEquivalent:@""];
    item.target = target;
    item.representedObject = url;
    setMenuPreview(item, icon);
}

static NSMenu *toolsMenu(id target) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Tools"];
    NSURL *folder = [NSURL fileURLWithPath:@"/System/Applications/Utilities" isDirectory:YES];
    for (NSString *name in @[ @"Activity Monitor", @"Console", @"Terminal", @"Disk Utility", @"System Information" ]) {
        NSURL *url = [folder URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"app"]];
        NSImage *icon = [[NSWorkspace.sharedWorkspace iconForFile:url.path] copy];
        icon.size = NSMakeSize(20, 20);
        addShortcut(menu, target, name, url, icon);
    }
    [menu addItem:NSMenuItem.separatorItem];
    addShortcut(menu, target, @"Network Settings", networkSettingsURL(),
                [NSImage imageWithSystemSymbolName:@"network" accessibilityDescription:nil]);
    addShortcut(menu, target, @"Battery Settings",
                [NSURL URLWithString:@"x-apple.systempreferences:com.apple.Battery-Settings.extension"],
                [NSImage imageWithSystemSymbolName:@"battery.100" accessibilityDescription:nil]);
    return menu;
}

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

@end
@implementation SectionContent
- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    drawMenuBackground(self.bounds);
    // The shared renderers and hit targets use document coordinates, including while scrolling.
    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform *offset = [NSAffineTransform transform];
    [offset translateXBy:-8 yBy:-8];
    [offset concat];
    [_canvas drawSheet:NSInsetRect(_canvas.bounds, 8, 8)];
    [NSGraphicsContext restoreGraphicsState];
}
@end

@implementation MenuCanvas
- (BOOL)isFlipped {
    return YES;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _highlightedSection = NSNotFound;
        NSRect panel = NSInsetRect(self.bounds, 8, 8);
        SectionContent *content =
            [[SectionContent alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(panel), NSHeight(panel))];
        content.canvas = self;
        content.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        _sheet = content;
        NSView *surface;
        if (menuTheme() != ThemeTide) {
            surface = content;
            surface.frame = panel;
        } else if (@available(macOS 26, *)) {
            NSGlassEffectView *glass = [[NSGlassEffectView alloc] initWithFrame:panel];
            glass.style = NSGlassEffectViewStyleClear;
            glass.cornerRadius = menuCornerRadius();
            glass.contentView = content;
            surface = glass;
        } else {
            NSVisualEffectView *frost = [[NSVisualEffectView alloc] initWithFrame:panel];
            frost.blendingMode = NSVisualEffectBlendingModeWithinWindow;
            frost.material = NSVisualEffectMaterialMenu;
            frost.state = NSVisualEffectStateActive;
            frost.wantsLayer = YES;
            frost.layer.cornerRadius = menuCornerRadius();
            frost.layer.masksToBounds = YES;
            [frost addSubview:content];
            surface = frost;
        }
        surface.appearance = [NSAppearance appearanceNamed:menuTheme() == ThemeFolio ?
                                                          NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
        surface.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self addSubview:surface];
    }
    return self;
}
- (NSView *)hitTest:(NSPoint)point {
    NSView *hit = [super hitTest:point];
    for (NSView *v = hit; v && v != self; v = v.superview)
        if ([v isKindOfClass:NSControl.class])
            return hit;
    return hit ? self : nil;
}
- (void)drawSheet:(NSRect)frame {
    (void)frame;
}
@end
