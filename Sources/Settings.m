#import "Settings.h"

// Previews leave Settings key so keyboard navigation stays on the theme buttons.
@interface SettingsWindow : NSWindow
@end

@implementation SettingsWindow
- (void)cancelOperation:(id)sender {
    (void)sender;
    [(SettingsController *)self.windowController endThemePreview];
}
@end

@interface SettingsGroup : NSView
@end

@implementation SettingsGroup
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSBezierPath *shape = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, .25, .25)
                                                        xRadius:11 yRadius:11];
    [[NSColor.labelColor colorWithAlphaComponent:.035] setFill];
    [shape fill];
    [NSColor.separatorColor setStroke];
    shape.lineWidth = .5;
    [shape stroke];
}
@end

// Keep the preview and its selection ring together as one keyboard-accessible button.
@interface ThemeButton : NSButton
@property(nonatomic, strong) NSImage *preview;
@property(nonatomic) BOOL hovered;
@end

@interface SettingsController () <NSMenuDelegate, NSWindowDelegate>
- (void)showTheme:(ThemeButton *)button;
- (void)leaveTheme:(ThemeButton *)button;
@end

@implementation ThemeButton
- (void)mouseEntered:(NSEvent *)event {
    (void)event;
    [(SettingsController *)self.target showTheme:self];
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    [(SettingsController *)self.target leaveTheme:self];
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    BOOL selected = self.state == NSControlStateValueOn;
    NSRect tile = NSInsetRect(self.bounds, 5, 5);
    tile.size.height -= 21;
    if (selected || self.highlighted || self.hovered) {
        NSBezierPath *ring = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(tile, -3, -3)
                                                          xRadius:12 yRadius:12];
        [[NSColor.controlAccentColor colorWithAlphaComponent:selected ? 1 : .45] setStroke];
        ring.lineWidth = 2.5;
        [ring stroke];
    }
    [self.preview drawInRect:tile fromRect:NSZeroRect operation:NSCompositingOperationSourceOver
                    fraction:self.highlighted ? .78 : 1 respectFlipped:YES hints:nil];
    NSDictionary *style = @{ NSFontAttributeName:[NSFont systemFontOfSize:12 weight:
                                selected ? NSFontWeightSemibold : NSFontWeightRegular],
                             NSForegroundColorAttributeName:NSColor.labelColor };
    CGFloat width = [self.title sizeWithAttributes:style].width;
    [self.title drawAtPoint:NSMakePoint(round((NSWidth(self.bounds) - width) / 2), NSMaxY(tile) + 8)
             withAttributes:style];
}
@end

@implementation SettingsController {
    ThemeButton *_themes[4];
    MenuTheme _selectedTheme;
    ThemeButton *_hoveredTheme;
    BOOL _keepPreviewOpen;
    NSSwitch *_toggles[5];
    NSPopUpButton *_styles[5];
    NSTextField *_combined[3];
    NSSegmentedControl *_group;
    NSImageView *_preview;
    Readout *_readout;
    ReadoutOptions _options;
}

static const CGFloat windowWidth = 494, inset = 22;
static const CGFloat rowHeight = 41;

- (instancetype)initWithOptions:(ReadoutOptions)options {
    NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable;
    NSWindow *window = [[SettingsWindow alloc] initWithContentRect:NSMakeRect(0, 0, windowWidth, 524)
                                                        styleMask:style backing:NSBackingStoreBuffered defer:NO];
    window.title = @"Mino Settings";
    window.releasedWhenClosed = NO;
    window.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace;
    if ((self = [super initWithWindow:window])) {
        window.delegate = self;
        _selectedTheme = menuTheme();
        _options = options;
        [self buildControls];
        [window center];
    }
    return self;
}

- (ReadoutOptions)options { return _options; }

- (void)add:(NSView *)view x:(CGFloat)x top:(CGFloat)y width:(CGFloat)width height:(CGFloat)height {
    NSView *content = self.window.contentView;
    view.frame = NSMakeRect(x, NSHeight(content.bounds) - y - height, width, height);
    [content addSubview:view];
}

- (NSTextField *)label:(NSString *)text x:(CGFloat)x top:(CGFloat)y heading:(BOOL)heading {
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = [NSFont systemFontOfSize:13 weight:heading ? NSFontWeightSemibold : NSFontWeightRegular];
    [self add:label x:x top:y width:180 height:18];
    return label;
}

- (void)boxAt:(CGFloat)top height:(CGFloat)height {
    [self add:[SettingsGroup new] x:inset top:top width:windowWidth - 2 * inset height:height];
}

- (void)separatorAt:(CGFloat)top {
    NSBox *line = [NSBox new];
    line.boxType = NSBoxSeparator;
    [self add:line x:inset + 14 top:top - 2 width:windowWidth - 2 * (inset + 14) height:5];
}

- (void)metric:(NSUInteger)i name:(NSString *)name formats:(NSArray *)formats top:(CGFloat)y {
    [self label:name x:inset + 14 top:y + 12 heading:NO];
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [popup addItemsWithTitles:formats];
    popup.tag = i;
    popup.target = self;
    popup.action = @selector(changeFormat:);
    popup.accessibilityLabel = [name stringByAppendingString:@" format"];
    [self add:popup x:windowWidth - 270 top:y + 8 width:166 height:26];
    _styles[i] = popup;
    NSSwitch *toggle = [NSSwitch new];
    toggle.target = self;
    toggle.action = @selector(toggleItem:);
    toggle.tag = i;
    toggle.accessibilityLabel = [@"Show " stringByAppendingString:name];
    [self add:toggle x:windowWidth - 84 top:y + 9 width:40 height:23];
    _toggles[i] = toggle;
    if (i >= 1 && i <= 3) {
        NSTextField *caption = [self label:@"" x:windowWidth - 264 top:y + 12 heading:NO];
        caption.textColor = NSColor.secondaryLabelColor;
        caption.alignment = NSTextAlignmentRight;
        caption.frame = NSMakeRect(NSMinX(caption.frame), NSMinY(caption.frame), 160, 18);
        _combined[i - 1] = caption;
    }
}

- (void)buildControls {
    [self label:@"Dashboard theme" x:inset top:15 heading:YES];
    NSTextField *hint = [self label:@"Hover to preview" x:windowWidth - inset - 180 top:15 heading:NO];
    hint.font = [NSFont systemFontOfSize:12];
    hint.alignment = NSTextAlignmentRight;
    hint.textColor = NSColor.secondaryLabelColor;
    NSArray *names = menuThemeNames();
    for (NSUInteger i = 0; i < names.count; i++) {
        ThemeButton *button = [ThemeButton new];
        button.bordered = NO;
        button.title = names[i];
        button.accessibilityLabel = names[i];
        button.preview = themePreview(i);
        button.tag = i;
        button.target = self;
        button.action = @selector(chooseTheme:);
        button.buttonType = NSButtonTypePushOnPushOff;
        [button addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
                options:NSTrackingInVisibleRect | NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow
                  owner:button userInfo:nil]];
        [self add:button x:inset + i * 115 top:43 width:105 height:88];
        _themes[i] = button;
    }

    [self label:@"Menu bar" x:inset top:153 heading:YES];
    NSPopUpButton *presets = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
    [presets addItemWithTitle:@"Presets"];
    [presets addItemsWithTitles:Readout.layoutNames];
    presets.menu.delegate = self;
    presets.accessibilityLabel = @"Menu bar presets";
    presets.target = self;
    presets.action = @selector(choosePreset:);
    [self add:presets x:windowWidth - inset - 97 top:148 width:99 height:26];

    [self boxAt:183 height:48];
    _preview = [NSImageView new];
    _preview.imageScaling = NSImageScaleNone;
    [self add:_preview x:inset top:183 width:windowWidth - 2 * inset height:48];

    CGFloat top = 243;
    [self boxAt:top height:4 * rowHeight];
    [self label:@"Metric layout" x:inset + 14 top:top + 12 heading:NO];
    _group = [NSSegmentedControl segmentedControlWithLabels:@[@"Separate", @"Combined", @"Pairs"]
                                              trackingMode:NSSegmentSwitchTrackingSelectOne
                                                    target:self action:@selector(changeGroup:)];
    _group.accessibilityLabel = @"CPU, GPU and memory layout";
    [self add:_group x:windowWidth - 304 top:top + 7 width:270 height:27];
    for (NSUInteger i = 1; i <= 3; i++) {
        [self separatorAt:top + rowHeight * i];
        [self metric:i name:@[@"CPU", @"GPU", @"Memory"][i - 1]
              formats:@[@"Name + bar", @"Name + number", @"Bar + number"] top:top + rowHeight * i];
    }
    top += rowHeight * 4 + 13;
    [self boxAt:top height:2 * rowHeight];
    [self metric:0 name:@"Network" formats:@[@"Short units", @"Full units"] top:top];
    [self separatorAt:top + rowHeight];
    [self metric:4 name:@"Battery" formats:@[@"Time + percent", @"Percent", @"Time"] top:top + rowHeight];
    [self refreshControls];
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    for (NSUInteger i = 0; i < Readout.layoutNames.count; i++)
        setMenuPreview([menu itemAtIndex:i + 1], [_readout imageForLayout:i]);
}

- (void)refreshControls {
    for (NSInteger i = 0; i < (NSInteger)menuThemeNames().count; i++) {
        _themes[i].state = i == _selectedTheme ? NSControlStateValueOn : NSControlStateValueOff;
        _themes[i].needsDisplay = YES;
    }
    _group.selectedSegment = _options.grouping;
    for (NSUInteger i = 0; i < 5; i++) {
        BOOL visible = (_options.visible & (1 << i)) != 0;
        _toggles[i].state = visible ? NSControlStateValueOn : NSControlStateValueOff;
        _styles[i].enabled = visible;
        if (i == 0)
            [_styles[i] selectItemAtIndex:_options.fullUnits ? 1 : 0];
        else if (i == 4)
            [_styles[i] selectItemAtIndex:_options.battery];
        else {
            [_styles[i] selectItemAtIndex:_options.styles[i - 1]];
            _styles[i].hidden = _options.grouping != SeparateMetrics;
            _combined[i - 1].hidden = !_styles[i].hidden || !visible;
            _combined[i - 1].stringValue = _options.grouping == CombinedMetrics ?
                @[@"C  +  bar", @"G  +  bar", @"M  +  bar"][i - 1] : @"Name + number";
        }
    }
}

- (void)updatePreview:(Readout *)readout {
    _readout = readout;
    _preview.image = [readout imageForOptions:_options];
    _preview.accessibilityLabel = [@"Menu bar preview, " stringByAppendingString:[readout labelForOptions:_options]];
}

- (void)apply {
    [self endThemePreview];
    [self refreshControls];
    if (self.onChange)
        self.onChange(_options, _selectedTheme);
}

- (NSRect)previewFrameForDashboard:(NSRect)frame onScreen:(NSRect)visible {
    // Use the normal menu position unless it would obscure Settings.
    NSRect settings = self.window.frame;
    if (!NSIntersectsRect(frame, NSInsetRect(settings, -24, 0)))
        return frame;
    CGFloat right = NSMaxX(visible) - NSWidth(frame);
    CGFloat left = NSMinX(settings) - NSWidth(frame);
    if (right >= NSMaxX(settings))
        frame.origin.x = MIN(right, NSMaxX(settings) + 48);
    else if (left >= NSMinX(visible))
        frame.origin.x = MAX(NSMinX(visible), left - 48);
    else {
        NSRect tile = [self.window convertRectToScreen:_themes[0].frame];
        CGFloat below = NSMinY(tile) - 16 - NSMinY(visible);
        CGFloat above = NSMaxY(visible) - NSMaxY(settings);
        frame.size.height = MIN(NSHeight(frame), MAX(below, above));
        frame.origin.y = below >= above ? NSMinY(tile) - 16 - NSHeight(frame) : NSMaxY(visible) - NSHeight(frame);
    }
    return frame;
}

- (void)showTheme:(ThemeButton *)button {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(leaveThemeRow) object:nil];
    _hoveredTheme.hovered = NO;
    _hoveredTheme.needsDisplay = YES;
    _hoveredTheme = button;
    button.hovered = YES;
    button.needsDisplay = YES;
    if (self.onThemePreview)
        self.onThemePreview(button.tag, YES);
}

- (void)leaveTheme:(ThemeButton *)button {
    if (_hoveredTheme != button)
        return;
    // Keep one dashboard open while the pointer crosses the gaps between tiles.
    [self performSelector:@selector(leaveThemeRow) withObject:nil afterDelay:.14
                  inModes:@[NSRunLoopCommonModes]];
}

- (void)leaveThemeRow {
    _hoveredTheme.hovered = NO;
    _hoveredTheme.needsDisplay = YES;
    _hoveredTheme = nil;
    if (self.onThemePreview)
        self.onThemePreview(_selectedTheme, _keepPreviewOpen);
}

- (void)endThemePreview {
    if (!_hoveredTheme && !_keepPreviewOpen)
        return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(leaveThemeRow) object:nil];
    _keepPreviewOpen = NO;
    [self leaveThemeRow];
}

- (void)windowDidResignKey:(NSNotification *)note {
    (void)note;
    [self endThemePreview];
}

- (void)windowWillClose:(NSNotification *)note {
    (void)note;
    [self endThemePreview];
}

- (void)chooseTheme:(ThemeButton *)sender {
    _selectedTheme = sender.tag;
    _keepPreviewOpen = YES;
    [self showTheme:sender];
    [self refreshControls];
    if (self.onChange)
        self.onChange(_options, _selectedTheme);
}

- (void)choosePreset:(NSPopUpButton *)sender {
    NSInteger index = sender.indexOfSelectedItem - 1;
    if (index >= 0 && index < (NSInteger)Readout.layoutNames.count) {
        _options = readoutPreset(index);
        [self apply];
    }
}

- (void)changeGroup:(NSSegmentedControl *)sender {
    _options.grouping = sender.selectedSegment;
    [self apply];
}

- (void)toggleItem:(NSSwitch *)sender {
    ReadoutItems item = 1 << sender.tag;
    if (sender.state == NSControlStateValueOn)
        _options.visible |= item;
    else
        _options.visible &= ~item;
    [self apply];
}

- (void)changeFormat:(NSPopUpButton *)sender {
    NSInteger index = sender.indexOfSelectedItem;
    if (sender.tag == 0)
        _options.fullUnits = index == 1;
    else if (sender.tag == 4)
        _options.battery = index;
    else
        _options.styles[sender.tag - 1] = index;
    [self apply];
}
@end
