#import "Worktrees.h"
#import "WorktreeJob.h"
#import "MenuDrawing.h"
#import "MenuSurface.h"
#import "TideGraph.h"

static NSString *const extraFoldersKey = @"WorktreeScanFolders";
static NSString *const usageKey = @"WorktreeStorageUsage";
static const CGFloat sidebarWidth = 232;

static NSString *sizeText(double bytes) {
    if (bytes >= 1e12) return [NSString stringWithFormat:@"%.2f TB", bytes / 1e12];
    if (bytes >= 1e9) return [NSString stringWithFormat:@"%.2f GB", bytes / 1e9];
    if (bytes >= 1e6) return [NSString stringWithFormat:@"%.1f MB", bytes / 1e6];
    if (bytes >= 1e3) return [NSString stringWithFormat:@"%.0f KB", bytes / 1e3];
    return [NSString stringWithFormat:@"%.0f B", bytes];
}

static double number(id value) {
    return [value isKindOfClass:NSNumber.class] ? [value doubleValue] : 0;
}

static double usage(NSArray *rows) {
    double total = 0;
    for (NSDictionary *row in rows)
        total += number(row[@"bytes"]);
    return total;
}

static BOOL ready(NSDictionary *row) { return [row[@"state"] isEqual:@"ready"]; }
static BOOL missing(NSDictionary *row) { return [row[@"state"] isEqual:@"missing"]; }

typedef NS_ENUM(NSInteger, WorktreeScope) { ScopeAll, ScopeReady, ScopeProtected, ScopeMissing };

static WorktreeScope scopeForRow(NSDictionary *row) {
    return ready(row) ? ScopeReady : missing(row) ? ScopeMissing : ScopeProtected;
}

// The sidebar and the filtered list share the same repository identity and sort order.
static NSArray<NSArray *> *repositoryGroups(NSArray *rows) {
    NSMutableDictionary<NSString *, NSMutableArray *> *groups = [NSMutableDictionary dictionary];
    NSMutableDictionary *totals = [NSMutableDictionary dictionary];
    for (NSDictionary *row in rows) {
        NSString *key = row[@"common"];
        if (!groups[key]) groups[key] = [NSMutableArray array];
        [groups[key] addObject:row];
        totals[key] = @([totals[key] doubleValue] + number(row[@"bytes"]));
    }
    return [groups.allValues sortedArrayUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) {
        NSComparisonResult order = [totals[b.firstObject[@"common"]] compare:totals[a.firstObject[@"common"]]];
        return order ?: [a.firstObject[@"repo"] localizedStandardCompare:b.firstObject[@"repo"]];
    }];
}

static NSString *treeName(NSDictionary *row) {
    NSString *path = row[@"path"];
    if ([path containsString:@"/worktrees/"] && [@[@"Codex", @"Capy", @"Cursor"] containsObject:row[@"source"]])
        return path.stringByDeletingLastPathComponent.lastPathComponent;
    return row[@"name"];
}

static NSString *branchName(NSDictionary *row) {
    if ([row[@"branch"] length]) return row[@"branch"];
    NSString *head = row[@"head"];
    return head.length >= 8 ? [@"Detached · " stringByAppendingString:[head substringToIndex:8]] : @"No branch";
}

static NSString *stateName(NSDictionary *row) {
    return @{@"ready":@"Ready", @"dirty":@"Changes", @"missing":@"Missing"}[row[@"state"]] ?: @"Protected";
}

static NSColor *readyInk(void) { return tideColor(Battery); }
static NSColor *mutedInk(void) { return [menuInk() colorWithAlphaComponent:.65]; }

static void drawText(NSString *text, NSRect rect, NSFont *font, NSColor *ink, BOOL right) {
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    style.alignment = right ? NSTextAlignmentRight : NSTextAlignmentLeft;
    [text drawInRect:rect withAttributes:@{NSFontAttributeName:font, NSForegroundColorAttributeName:ink,
                                          NSParagraphStyleAttributeName:style}];
}

@interface TreeDocument : NSView
@end
@implementation TreeDocument
- (BOOL)isFlipped { return YES; }
@end

@interface WorktreeSurface : TreeDocument
@property CGFloat fraction;
@property(strong) NSColor *meterColor;
@end
@implementation WorktreeSurface
- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    drawMenuBackground(NSInsetRect(self.bounds, -10, -10));
    CGFloat width = NSWidth(self.bounds), height = NSHeight(self.bounds);
    [[NSColor.blackColor colorWithAlphaComponent:menuTheme() == ThemeFolio ? .035 : .15] setFill];
    NSRectFillUsingOperation(NSMakeRect(0, 0, sidebarWidth, height), NSCompositingOperationSourceOver);
    NSRect meter = NSMakeRect(sidebarWidth + 22, 97, width - sidebarWidth - 44, 4);
    [menuRule() setFill];
    [[NSBezierPath bezierPathWithRoundedRect:meter xRadius:2 yRadius:2] fill];
    NSRectFill(NSMakeRect(sidebarWidth, 0, .5, height));
    NSRectFill(NSMakeRect(18, 192, sidebarWidth - 36, .5));
    NSRectFill(NSMakeRect(0, height - 59, width, .5));
    meter.size.width *= _fraction;
    if (meter.size.width > 0) {
        [_meterColor setFill];
        [[NSBezierPath bezierPathWithRoundedRect:meter xRadius:2 yRadius:2] fill];
    }
}
@end

@interface WorktreeButton : NSButton
@property BOOL hovered;
@end

@implementation WorktreeButton {
    NSTrackingArea *_area;
}
- (BOOL)isFlipped { return YES; }
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_area) [self removeTrackingArea:_area];
    _area = [[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingActiveInKeyWindow |
        NSTrackingInVisibleRect | NSTrackingMouseEnteredAndExited owner:self userInfo:nil];
    [self addTrackingArea:_area];
}
- (void)mouseEntered:(NSEvent *)event { (void)event; self.hovered = YES; self.needsDisplay = YES; }
- (void)mouseExited:(NSEvent *)event { (void)event; self.hovered = NO; self.needsDisplay = YES; }
- (void)highlightWithColor:(NSColor *)color opacity:(CGFloat)opacity {
    [[color colorWithAlphaComponent:opacity] setFill];
    CGFloat radius = menuTheme() == ThemeTerminal ? 3 : 8;
    [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:radius yRadius:radius] fill];
}
@end

@interface WorktreeDestination : WorktreeButton
@property(copy) NSString *symbol, *repository, *subtitle, *countText;
@property BOOL warning;
@end

@implementation WorktreeDestination
- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    BOOL current = self.state == NSControlStateValueOn;
    if (current || self.hovered || self.highlighted)
        [self highlightWithColor:current ? tideColor(Disk) : menuInk()
                         opacity:self.highlighted ? .22 : current ? .16 : .075];
    NSColor *ink = current ? tideColor(Disk) : menuInk();
    NSColor *secondary = current ? ink : mutedInk();
    CGFloat width = NSWidth(self.bounds), mid = NSMidY(self.bounds);
    NSImage *icon = [NSImage imageWithSystemSymbolName:_symbol accessibilityDescription:nil];
    NSImageSymbolConfiguration *palette = [NSImageSymbolConfiguration configurationWithPaletteColors:@[secondary]];
    drawMenuIcon([icon imageWithSymbolConfiguration:palette], NSMakeRect(10, mid - 8, 16, 16));
    NSFont *font = current ? menuDisplayFont(13) : menuFont(13);
    drawText(self.title, NSMakeRect(35, mid - (_subtitle ? 16 : 8), width - 72, 18), font, ink, NO);
    if (_subtitle)
        drawText(_subtitle, NSMakeRect(35, mid + 2, width - 46, 15), menuFont(11), mutedInk(), NO);
    if (_warning) {
        secondary = menuTheme() == ThemeTerminal ? secondarySeries() : tideColor(Disk);
        NSImage *warning = [NSImage imageWithSystemSymbolName:@"exclamationmark.triangle" accessibilityDescription:nil];
        NSImageSymbolConfiguration *tint = [NSImageSymbolConfiguration configurationWithPaletteColors:@[secondary]];
        CGFloat countWidth = [_countText sizeWithAttributes:@{NSFontAttributeName:menuFont(12)}].width;
        drawMenuIcon([warning imageWithSymbolConfiguration:tint], NSMakeRect(width - 31 - countWidth, mid - 7, 14, 14));
    }
    drawText(_countText, NSMakeRect(width - 41, mid - 7, 30, 16), menuFont(12), secondary, YES);
}
@end

// A full-width detail button and a separate checkbox keep inspection distinct from selection.
@interface WorktreeLine : WorktreeButton
@property(copy) NSDictionary *row;
@property(copy) NSString *groupPath, *groupSummary, *total, *date;
@property BOOL collapsed;
@property CGFloat fraction;
@end

@implementation WorktreeLine
- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    CGFloat w = NSWidth(self.bounds);
    if (self.hovered || self.highlighted || _groupPath)
        [self highlightWithColor:_groupPath ? tideColor(Disk) : menuInk()
                         opacity:self.highlighted ? .19 : self.hovered ? .12 : .075];
    if (_groupPath) {
        drawMenuIcon(menuSymbol(_collapsed ? @"chevron.right" : @"chevron.down"), NSMakeRect(10, 11, 11, 11));
        drawText(_groupPath, NSMakeRect(31, 8, w - 438, 18), menuDisplayFont(13), tideColor(Disk), NO);
        NSRect bar = NSMakeRect(w - 397, 15, 104, 3);
        [menuRule() setFill];
        [[NSBezierPath bezierPathWithRoundedRect:bar xRadius:1.5 yRadius:1.5] fill];
        if (_fraction > 0) {
            bar.size.width = MAX(2, bar.size.width * _fraction);
            [tideColor(Disk) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:bar xRadius:1.5 yRadius:1.5] fill];
        }
        drawText(_groupSummary, NSMakeRect(w - 300, 9, 170, 17), menuFont(11.5), mutedInk(), YES);
        drawText(_total, NSMakeRect(w - 125, 8, 90, 18), menuDisplayFont(13), menuInk(), YES);
        return;
    }
    drawText(treeName(_row), NSMakeRect(4, 6, w - 399, 18), menuDisplayFont(13), menuInk(), NO);
    drawText(branchName(_row), NSMakeRect(4, 25, w - 395, 16), menuFont(11.5), mutedInk(), NO);
    drawText(_row[@"source"], NSMakeRect(w - 380, 15, 78, 18), menuFont(12), mutedInk(), NO);
    drawText(_date, NSMakeRect(w - 301, 15, 72, 18), menuFont(12), mutedInk(), NO);
    NSColor *status = ready(_row) ? readyInk() : missing(_row) ? mutedInk() :
                      menuTheme() == ThemeTerminal ? secondarySeries() : tideColor(Disk);
    [status setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(w - 220, 20, 6, 6)] fill];
    drawText(stateName(_row), NSMakeRect(w - 207, 15, 80, 18), menuFont(12), status, NO);
    drawText(_total, NSMakeRect(w - 127, 15, 92, 18), menuFont(12.5), menuInk(), YES);
    drawMenuIcon(menuSymbol(@"chevron.right"), NSMakeRect(w - 19, 17, 10, 12));
}
@end

@interface WorktreeWindow : NSWindow
@property(weak) NSSearchField *search;
@end
@implementation WorktreeWindow
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if ((event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask) == NSEventModifierFlagCommand) {
        NSString *key = event.charactersIgnoringModifiers;
        if ([key isEqual:@"w"]) { [self performClose:nil]; return YES; }
        if ([key isEqual:@"f"]) { [self makeFirstResponder:_search]; [_search selectText:nil]; return YES; }
        if ([self.firstResponder isKindOfClass:NSText.class]) {
            NSString *action = @{@"c":@"copy:", @"x":@"cut:", @"v":@"paste:", @"a":@"selectAll:"}[key];
            if (action) return [NSApp sendAction:NSSelectorFromString(action) to:self.firstResponder from:self];
        }
    }
    return [super performKeyEquivalent:event];
}
@end

// AppKit can center a tall accessory's text when it lays out the alert.
@interface WorktreeTextScroll : NSScrollView
@end
@implementation WorktreeTextScroll
- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (self.window) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.contentView scrollToPoint:NSZeroPoint];
            [self reflectScrolledClipView:self.contentView];
        });
    }
}
@end

@interface WorktreeController () <NSWindowDelegate, NSSearchFieldDelegate>
@end

@implementation WorktreeController {
    WorktreeSurface *_surface;
    NSSearchField *_search;
    NSSegmentedControl *_scope;
    NSArray<WorktreeDestination *> *_views;
    NSTextField *_repoTitle, *_repoCount;
    MenuScrollView *_repoScroll;
    TreeDocument *_repoList;
    NSString *_repository;
    WorktreeDestination *_locations;
    NSTextField *_title, *_summary, *_size, *_ready, *_status;
    NSButton *_select, *_review, *_refresh, *_filters, *_disclosure;
    __weak NSButton *_confirm;
    MenuScrollView *_scroll;
    TreeDocument *_document;
    NSDateFormatter *_dates;
    NSDictionary *_report;
    NSArray<NSDictionary *> *_visible, *_eligible;
    NSMutableSet<NSString *> *_selected, *_collapsed;
    NSString *_source;
    NSInteger _age;
    BOOL _oldestFirst, _busy;
}

+ (NSString *)storageSummary {
    NSNumber *value = [NSUserDefaults.standardUserDefaults objectForKey:usageKey];
    if (value) return sizeText(value.doubleValue);
    static NSString *initial;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSArray *rows = worktreeInventory()[@"rows"];
        if (rows) initial = sizeText(usage(rows));
    });
    return initial;
}

- (instancetype)init {
    WorktreeWindow *window = [[WorktreeWindow alloc] initWithContentRect:NSMakeRect(0, 0, sidebarWidth + 788, 688)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable |
                  NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView
        backing:NSBackingStoreBuffered defer:NO];
    if ((self = [super initWithWindow:window])) {
        window.delegate = self;
        window.title = @"Git Worktrees";
        window.titleVisibility = NSWindowTitleHidden;
        window.titlebarAppearsTransparent = YES;
        window.releasedWhenClosed = NO;
        window.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace;
        window.contentMinSize = NSMakeSize(sidebarWidth + 664, 440);
        _selected = [NSMutableSet set];
        _collapsed = [NSMutableSet set];
        _dates = [NSDateFormatter new];
        [_dates setLocalizedDateFormatFromTemplate:@"MMMd"];
        _surface = [[WorktreeSurface alloc] initWithFrame:window.contentView.bounds];
        window.contentView = _surface;
        [self buildControls];
        window.search = _search;
        [self reloadTheme];
        [window center];
        [window setFrameAutosaveName:@"Worktrees"];
    }
    return self;
}

- (NSTextField *)label:(NSString *)title {
    NSTextField *label = [NSTextField labelWithString:title];
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    [_surface addSubview:label];
    return label;
}

- (NSButton *)icon:(NSString *)symbol title:(NSString *)title action:(SEL)action {
    NSImage *image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:title];
    NSButton *button = [NSButton buttonWithImage:image target:self action:action];
    button.bordered = NO;
    button.toolTip = title;
    button.accessibilityLabel = title;
    [_surface addSubview:button];
    return button;
}

- (WorktreeDestination *)destination:(NSString *)title symbol:(NSString *)symbol inView:(NSView *)view {
    WorktreeDestination *item = [[WorktreeDestination alloc] initWithFrame:NSZeroRect];
    item.title = title;
    item.symbol = symbol;
    item.bordered = NO;
    item.target = self;
    item.action = @selector(navigate:);
    [view addSubview:item];
    return item;
}

- (void)buildSidebar {
    _views = @[
        [self destination:@"All worktrees" symbol:@"square.grid.2x2" inView:_surface],
        [self destination:@"Ready to remove" symbol:@"checkmark.circle" inView:_surface],
        [self destination:@"Protected" symbol:@"shield" inView:_surface],
        [self destination:@"Missing" symbol:@"questionmark.folder" inView:_surface]
    ];
    for (NSUInteger i = 0; i < _views.count; i++) {
        _views[i].tag = i;
        _views[i].frame = NSMakeRect(10, 40 + i * 36, sidebarWidth - 20, 34);
    }
    _repoTitle = [self label:@"Repositories"];
    _repoTitle.frame = NSMakeRect(19, 205, sidebarWidth - 74, 18);
    _repoCount = [self label:@""];
    _repoCount.alignment = NSTextAlignmentRight;
    _repoCount.frame = NSMakeRect(sidebarWidth - 58, 205, 39, 18);
    _repoScroll = [[MenuScrollView alloc] initWithFrame:NSZeroRect];
    _repoScroll.accessibilityLabel = @"Repositories";
    _repoList = [TreeDocument new];
    _repoScroll.documentView = _repoList;
    [_surface addSubview:_repoScroll];
    _locations = [self destination:@"Scan locations" symbol:@"folder.badge.gearshape" inView:_surface];
    _locations.action = @selector(locations:);
}

- (void)buildControls {
    [self buildSidebar];
    _title = [self label:@"Git Worktrees"];
    _summary = [self label:@""];
    _size = [self label:@""];
    _ready = [self label:@""];
    _size.alignment = _ready.alignment = NSTextAlignmentRight;
    _disclosure = [self icon:@"chevron.up.chevron.down" title:@"Collapse repositories" action:@selector(disclose:)];
    _search = [NSSearchField new];
    _search.placeholderString = @"Search worktrees or branches";
    _search.toolTip = @"Search worktrees, branches, paths or commits";
    _search.accessibilityLabel = @"Search worktrees";
    _search.delegate = self;
    _search.sendsSearchStringImmediately = YES;
    [_surface addSubview:_search];
    _scope = [NSSegmentedControl segmentedControlWithLabels:@[@"All", @"Ready", @"Protected", @"Missing"]
        trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(filterChanged:)];
    _scope.selectedSegment = 0;
    [_surface addSubview:_scope];
    _filters = [self icon:@"line.3.horizontal.decrease.circle" title:@"Filter and sort" action:@selector(filters:)];
    _refresh = [self icon:@"arrow.clockwise" title:@"Rescan" action:@selector(scan:)];
    _scroll = [[MenuScrollView alloc] initWithFrame:NSZeroRect];
    _document = [TreeDocument new];
    _scroll.documentView = _document;
    [_surface addSubview:_scroll];
    _status = [self label:@""];
    _select = [NSButton buttonWithTitle:@"Select ready" target:self action:@selector(selectReady:)];
    _select.bordered = NO;
    [_surface addSubview:_select];
    _review = [NSButton buttonWithTitle:@"Review Removal…" target:self action:@selector(review:)];
    _review.bezelStyle = NSBezelStyleRounded;
    [_surface addSubview:_review];
    [self layoutControls];
}

- (void)layoutControls {
    CGFloat w = NSWidth(_surface.bounds), h = NSHeight(_surface.bounds), x = sidebarWidth;
    _repoScroll.frame = NSMakeRect(10, 227, x - 20, h - 292);
    _locations.frame = NSMakeRect(10, h - 47, x - 20, 34);
    _title.frame = NSMakeRect(x + 21, 33, w - x - 279, 34);
    _summary.frame = NSMakeRect(x + 22, 69, w - x - 278, 21);
    _size.frame = NSMakeRect(w - 248, 33, 227, 34);
    _ready.frame = NSMakeRect(w - 248, 69, 226, 21);
    _disclosure.hidden = _repository != nil;
    _disclosure.frame = NSMakeRect(x + 17, 115, 29, 30);
    _scope.hidden = !_repository;
    _scope.frame = NSMakeRect(w - 391, 115, 292, 30);
    CGFloat searchLeft = x + (_repository ? 22 : 53);
    CGFloat searchRight = _repository ? NSMinX(_scope.frame) - 10 : w - 101;
    _search.frame = NSMakeRect(searchLeft, 116, searchRight - searchLeft, 28);
    _filters.frame = NSMakeRect(w - 91, 115, 32, 30);
    _refresh.frame = NSMakeRect(w - 54, 115, 32, 30);
    _scroll.frame = NSMakeRect(x + 14, 155, w - x - 28, h - 220);
    _status.frame = NSMakeRect(x + 22, h - 39, w - x - 341, 23);
    _select.frame = NSMakeRect(w - 316, h - 47, 146, 34);
    _review.frame = NSMakeRect(w - 170, h - 48, 153, 36);
}

- (void)windowDidResize:(NSNotification *)note {
    (void)note;
    [self layoutControls];
    [self drawList];
}

- (void)reloadTheme {
    self.window.appearance = [NSAppearance appearanceNamed:menuTheme() == ThemeFolio ?
        NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
    self.window.backgroundColor = menuRGB(0x172538);
    _repoTitle.font = menuDisplayFont(12);
    _repoCount.font = menuFont(12);
    _repoCount.textColor = _repoTitle.textColor = mutedInk();
    _title.font = _size.font = menuDisplayFont(24);
    _title.textColor = menuInk();
    _size.textColor = tideColor(Disk);
    _summary.font = _ready.font = _status.font = menuFont(12);
    _summary.textColor = _status.textColor = mutedInk();
    _select.font = menuFont(12.5);
    _select.contentTintColor = primarySeries();
    _surface.needsDisplay = YES;
    [self refresh];
}

- (void)showWindow:(id)sender {
    [super showWindow:sender];
    [self.window makeKeyAndOrderFront:sender];
    if (_busy) return;
    [self loadInventory:worktreeInventory()];
    [_selected removeAllObjects];
    [self reloadTheme];
    if (!_report || ![_report[@"extra"] isEqual:[self extraFolders]])
        [self scan:nil];
}

- (NSArray *)extraFolders {
    return [NSUserDefaults.standardUserDefaults stringArrayForKey:extraFoldersKey] ?: @[];
}

- (NSArray *)selectedRows {
    NSMutableArray *items = [NSMutableArray array];
    for (NSDictionary *row in _report[@"rows"])
        if (ready(row) && [_selected containsObject:row[@"id"]]) [items addObject:row];
    return items;
}

- (void)loadInventory:(NSDictionary *)report {
    _report = report;
    NSArray *rows = report[@"rows"] ?: @[];
    if (report)
        [NSUserDefaults.standardUserDefaults setDouble:usage(rows) forKey:usageKey];
    NSUInteger counts[ScopeMissing + 1] = { rows.count };
    for (NSDictionary *row in rows) counts[scopeForRow(row)]++;
    for (WorktreeDestination *item in _views) {
        item.countText = @(counts[item.tag]).stringValue;
        item.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", item.title, item.countText];
    }
    NSInteger issues = [report[@"stats"][@"unreadable"] integerValue] + [report[@"stats"][@"warnings"] count];
    _locations.warning = issues > 0;
    _locations.countText = issues ? @(issues).stringValue : nil;
    _locations.toolTip = issues ? [NSString stringWithFormat:@"%ld scan %@", (long)issues,
        issues == 1 ? @"issue" : @"issues"] : @"Manage folders to scan";
    _locations.accessibilityLabel = [NSString stringWithFormat:@"Scan locations, %@", _locations.toolTip];

    NSArray<NSArray *> *groups = repositoryGroups(rows);
    _repoCount.stringValue = @(groups.count).stringValue;
    NSCountedSet *names = [NSCountedSet set];
    for (NSArray *group in groups)
        [names addObject:[group.firstObject[@"repo"] lastPathComponent]];
    _repoList.subviews = @[];
    CGFloat y = 4;
    WorktreeDestination *active = nil;
    for (NSArray *group in groups) {
        NSString *path = [group.firstObject[@"repo"] stringByAbbreviatingWithTildeInPath];
        NSString *name = path.lastPathComponent;
        WorktreeDestination *item = [self destination:name symbol:@"folder" inView:_repoList];
        item.repository = group.firstObject[@"common"];
        if ([names countForObject:name] > 1) item.subtitle = path;
        item.countText = @(group.count).stringValue;
        NSString *size = sizeText(usage(group));
        item.toolTip = [NSString stringWithFormat:@"%@  ·  %@", path, size];
        item.accessibilityLabel = [NSString stringWithFormat:@"%@, %@, %@", path, item.countText, size];
        item.frame = NSMakeRect(0, y, sidebarWidth - 20, item.subtitle ? 46 : 31);
        y = NSMaxY(item.frame) + 2;
        if ([item.repository isEqual:_repository]) active = item;
    }
    _repoList.frame = NSMakeRect(0, 0, sidebarWidth - 20, y + 4);
    if (_repository && !active) {
        _repository = nil;
        _scope.selectedSegment = ScopeAll;
        [_repoList scrollPoint:NSZeroPoint];
    }
    if (active) [_repoList scrollRectToVisible:active.frame];
    [self layoutControls];
}

- (void)navigate:(WorktreeDestination *)sender {
    if (_removing) return;
    _repository = sender.repository;
    _scope.selectedSegment = _repository ? ScopeAll : sender.tag;
    _search.stringValue = @"";
    _source = nil;
    _age = 0;
    [self layoutControls];
    [self filterChanged:sender];
}

- (void)updateSidebar {
    for (WorktreeDestination *item in [_views arrayByAddingObjectsFromArray:_repoList.subviews]) {
        BOOL current = _repository ? [item.repository isEqual:_repository] :
            !item.repository && item.tag == _scope.selectedSegment;
        item.state = current ? NSControlStateValueOn : NSControlStateValueOff;
        item.accessibilitySelected = current;
        item.enabled = !_removing;
        item.needsDisplay = YES;
    }
    _locations.needsDisplay = YES;
}

- (void)updateHeader:(NSArray *)rows {
    NSString *path = _repository ? [rows.firstObject[@"repo"] stringByAbbreviatingWithTildeInPath] : nil;
    _title.toolTip = _summary.toolTip = path;
    _summary.lineBreakMode = NSLineBreakByTruncatingMiddle;
    double total = usage(rows);
    _size.stringValue = _report ? sizeText(total) : @"—";
    WorktreeScope view = _repository ? ScopeAll : _scope.selectedSegment;
    NSUInteger repos = [NSSet setWithArray:[rows valueForKey:@"common"]].count;
    NSString *context = path ?: [NSString stringWithFormat:@"%lu %@", (unsigned long)repos,
        repos == 1 ? @"repository" : @"repositories"];
    if (view == ScopeAll) {
        NSUInteger absent = 0, available = 0;
        double clean = 0;
        for (NSDictionary *row in rows) {
            if (ready(row)) { available++; clean += number(row[@"bytes"]); }
            if (missing(row)) absent++;
        }
        _title.stringValue = path.lastPathComponent ?: @"Git Worktrees";
        NSString *missingText = absent ? [NSString stringWithFormat:@"  ·  %lu missing", (unsigned long)absent] : @"";
        _summary.stringValue = [NSString stringWithFormat:@"%lu on disk%@  ·  %@", rows.count - absent, missingText, context];
        _ready.stringValue = [NSString stringWithFormat:@"%lu ready to remove  ·  %@", (unsigned long)available, sizeText(clean)];
        _ready.textColor = readyInk();
        _surface.fraction = total ? clean / total : 0;
    } else {
        _title.stringValue = _views[view].title;
        NSString *unit = view == ScopeMissing ? (rows.count == 1 ? @"registration" : @"registrations") :
            (rows.count == 1 ? @"worktree" : @"worktrees");
        _summary.stringValue = [NSString stringWithFormat:@"%lu %@  ·  %@", rows.count, unit, context];
        double overall = usage(_report[@"rows"]);
        _surface.fraction = overall ? total / overall : 0;
        _ready.textColor = view == ScopeReady ? readyInk() : view == ScopeProtected ? tideColor(Disk) : mutedInk();
        _ready.stringValue = view == ScopeMissing ? @"No local checkout" :
            [NSString stringWithFormat:@"%.0f%% of %@ on disk", _surface.fraction * 100, sizeText(overall)];
        if (view == ScopeMissing) _size.stringValue = @"—";
    }
    _surface.meterColor = _ready.textColor;
    _surface.needsDisplay = YES;
}

- (void)refresh {
    [self updateSidebar];
    NSMutableArray *overview = [NSMutableArray array], *visible = [NSMutableArray array];
    NSString *query = [_search.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSTimeInterval cutoff = NSDate.date.timeIntervalSince1970 - _age * 86400;
    for (NSDictionary *row in _report[@"rows"]) {
        if (_repository && ![_repository isEqual:row[@"common"]]) continue;
        BOOL inScope = _scope.selectedSegment == ScopeAll || scopeForRow(row) == _scope.selectedSegment;
        if (_repository || inScope) [overview addObject:row];
        if (!inScope) continue;
        if (_source && ![_source isEqual:row[@"source"]]) continue;
        if (_age && (!number(row[@"modified"]) || number(row[@"modified"]) > cutoff)) continue;
        if (query.length && ![row[@"path"] localizedCaseInsensitiveContainsString:query] &&
            ![row[@"branch"] localizedCaseInsensitiveContainsString:query] &&
            ![row[@"repo"] localizedCaseInsensitiveContainsString:query] &&
            ![row[@"head"] localizedCaseInsensitiveContainsString:query]) continue;
        [visible addObject:row];
    }
    _visible = visible;
    [self updateHeader:overview];
    _filters.contentTintColor = _source || _age || _oldestFirst ? tideColor(Disk) : menuInk();
    [self drawList];
}

- (void)filterChanged:(id)sender {
    (void)sender;
    [_collapsed removeAllObjects];
    [self refresh];
    [_document scrollPoint:NSZeroPoint];
}

- (void)controlTextDidChange:(NSNotification *)note { [self filterChanged:note.object]; }

- (void)drawList {
    if (!_document) return;
    NSPoint origin = _scroll.contentView.bounds.origin;
    _document.subviews = @[];
    BOOL collapsed = [self allCollapsed];
    NSString *disclosure = collapsed ? @"Expand repositories" : @"Collapse repositories";
    _disclosure.toolTip = _disclosure.accessibilityLabel = disclosure;
    _disclosure.enabled = _visible.count > 0;
    _disclosure.image = [NSImage imageWithSystemSymbolName:collapsed ? @"chevron.down" : @"chevron.up"
                                 accessibilityDescription:disclosure];
    double displayed = usage(_visible);
    NSMutableArray *eligible = [NSMutableArray array];
    CGFloat y = 0, width = _scroll.contentSize.width;
    for (NSArray *rows in repositoryGroups(_visible)) {
        if (!_repository) {
            NSString *key = rows.firstObject[@"common"];
            NSString *path = [rows.firstObject[@"repo"] stringByAbbreviatingWithTildeInPath];
            NSUInteger count = 0;
            for (NSDictionary *row in rows) count += ready(row);
            WorktreeLine *group = [[WorktreeLine alloc] initWithFrame:NSMakeRect(0, y, width, 33)];
            group.bordered = NO;
            group.target = self;
            group.action = @selector(toggleGroup:);
            group.identifier = key;
            group.groupPath = path;
            group.toolTip = path;
            group.groupSummary = [NSString stringWithFormat:@"%lu %@ · %lu ready", rows.count,
                                  rows.count == 1 ? @"entry" : @"entries", (unsigned long)count];
            double total = usage(rows);
            group.total = sizeText(total);
            group.fraction = displayed ? total / displayed : 0;
            group.collapsed = [_collapsed containsObject:key];
            group.accessibilityLabel = [NSString stringWithFormat:@"%@ %@, %@, %@", group.collapsed ? @"Expand" : @"Collapse",
                                        path, group.groupSummary, group.total];
            [_document addSubview:group];
            y += 35;
            if (group.collapsed) { y += 4; continue; }
        }
        NSArray *sorted = [rows sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            if (missing(a) != missing(b)) return missing(a) ? NSOrderedDescending : NSOrderedAscending;
            double diff = self->_oldestFirst ? number(a[@"modified"]) - number(b[@"modified"]) :
                                              number(b[@"bytes"]) - number(a[@"bytes"]);
            if (diff) return diff > 0 ? NSOrderedDescending : NSOrderedAscending;
            return [treeName(a) localizedStandardCompare:treeName(b)];
        }];
        for (NSDictionary *row in sorted) {
            NSString *name = treeName(row);
            WorktreeLine *line = [[WorktreeLine alloc] initWithFrame:NSMakeRect(33, y, width - 33, 46)];
            line.row = row;
            line.bordered = NO;
            line.enabled = !_removing;
            line.target = self;
            line.action = @selector(inspect:);
            line.total = row[@"bytes"] == NSNull.null ? @"—" : sizeText(number(row[@"bytes"]));
            if ([row[@"skipped"] boolValue]) line.total = [@"≥ " stringByAppendingString:line.total];
            double changed = number(row[@"modified"]);
            line.date = changed ? [_dates stringFromDate:[NSDate dateWithTimeIntervalSince1970:changed]] : @"—";
            line.toolTip = ready(row) ? row[@"path"] : row[@"reason"];
            line.accessibilityLabel = [NSString stringWithFormat:@"%@, %@, %@, %@, %@, %@", name,
                branchName(row), row[@"source"], line.date, stateName(row), line.total];
            [_document addSubview:line];
            NSButton *check = [NSButton checkboxWithTitle:@"" target:self action:@selector(check:)];
            check.frame = NSMakeRect(9, y + 12, 22, 22);
            check.accessibilityLabel = [@"Select " stringByAppendingString:name];
            check.identifier = row[@"id"];
            check.state = [_selected containsObject:row[@"id"]] ? NSControlStateValueOn : NSControlStateValueOff;
            check.enabled = ready(row) && !_busy;
            check.toolTip = ready(row) ? @"Select for review" : row[@"reason"];
            [_document addSubview:check];
            if (ready(row)) [eligible addObject:row];
            y += 47;
        }
        y += 6;
    }
    if (!_visible.count) {
        NSTextField *empty = [NSTextField labelWithString:_busy ? @"Looking for linked worktrees…" :
                                [_report[@"rows"] count] ? @"No worktrees match these filters." :
                                @"No linked worktrees found. Check scan locations."];
        empty.frame = NSMakeRect(0, MAX(40, NSHeight(_scroll.bounds) / 2 - 10), width, 24);
        empty.alignment = NSTextAlignmentCenter;
        empty.font = menuFont(13);
        empty.textColor = mutedInk();
        [_document addSubview:empty];
    }
    _eligible = eligible;
    _document.frame = NSMakeRect(0, 0, width, MAX(y, NSHeight(_scroll.bounds)));
    [_document scrollPoint:origin];
    [self updateSelection];
}

- (BOOL)allCollapsed {
    if (!_visible.count) return NO;
    for (NSDictionary *row in _visible)
        if (![_collapsed containsObject:row[@"common"]]) return NO;
    return YES;
}

- (void)disclose:(id)sender {
    (void)sender;
    if (self.allCollapsed) [_collapsed removeAllObjects];
    else [_collapsed addObjectsFromArray:[_visible valueForKey:@"common"]];
    [self drawList];
    [_document scrollPoint:NSZeroPoint];
}

- (void)toggleGroup:(WorktreeLine *)sender {
    if (sender.collapsed) [_collapsed removeObject:sender.identifier];
    else [_collapsed addObject:sender.identifier];
    [self drawList];
}

- (void)check:(NSButton *)sender {
    if (sender.state == NSControlStateValueOn) [_selected addObject:sender.identifier];
    else [_selected removeObject:sender.identifier];
    [self updateSelection];
}

- (void)selectReady:(id)sender {
    (void)sender;
    if (_selected.count) [_selected removeAllObjects];
    else for (NSDictionary *row in _eligible) [_selected addObject:row[@"id"]];
    [self drawList];
}

- (void)updateSelection {
    _select.enabled = !_busy && (_eligible.count || _selected.count);
    _select.title = _selected.count ? @"Clear selection" : !_eligible.count ? @"Select ready" :
        [NSString stringWithFormat:@"Select %lu ready", _eligible.count];
    _review.enabled = !_busy && _selected.count;
    _refresh.enabled = _locations.enabled = !_busy;
    _scope.enabled = _search.enabled = _filters.enabled = !_removing;
    if (_busy) return;
    NSArray *items = self.selectedRows;
    NSUInteger outside = items.count;
    for (NSDictionary *row in _eligible) if ([_selected containsObject:row[@"id"]]) outside--;
    if (items.count) {
        NSString *other = outside ? [NSString stringWithFormat:@"  ·  %lu outside view", (unsigned long)outside] : @"";
        _status.stringValue = [NSString stringWithFormat:@"%lu selected  ·  %@%@", items.count, sizeText(usage(items)), other];
    } else if (_report) {
        NSString *date = [NSDateFormatter localizedStringFromDate:
            [NSDate dateWithTimeIntervalSince1970:number(_report[@"scanned"])]
            dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterShortStyle];
        _status.stringValue = [NSString stringWithFormat:@"%lu shown  ·  %@  ·  Scanned %@",
            _visible.count, sizeText(usage(_visible)), date];
    } else _status.stringValue = @"Scan to check your worktrees";
}

- (void)filters:(NSButton *)sender {
    NSMenu *menu = [NSMenu new];
    void (^choice)(NSString *, id, BOOL) = ^(NSString *title, id value, BOOL checked) {
        NSMenuItem *item = [menu addItemWithTitle:title action:@selector(choose:) keyEquivalent:@""];
        item.representedObject = value;
        item.target = self;
        item.state = checked ? NSControlStateValueOn : NSControlStateValueOff;
    };
    choice(@"Largest first", @(-1), !_oldestFirst);
    choice(@"Oldest first", @(-2), _oldestFirst);
    [menu addItem:NSMenuItem.separatorItem];
    choice(@"Any age", @0, !_age);
    for (NSNumber *n in @[@7,@30,@90]) choice([NSString stringWithFormat:@"Unchanged for %@+ days", n], n, _age == n.integerValue);
    [menu addItem:NSMenuItem.separatorItem];
    choice(@"All sources", @"", !_source);
    NSArray *sources = [NSSet setWithArray:[_report[@"rows"] valueForKey:@"source"] ?: @[]].allObjects;
    for (NSString *s in [sources sortedArrayUsingSelector:@selector(compare:)])
        choice(s, s, [_source isEqual:s]);
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSHeight(sender.bounds)) inView:sender];
}

- (void)choose:(NSMenuItem *)item {
    id value = item.representedObject;
    if ([value isKindOfClass:NSString.class]) _source = [value length] ? value : nil;
    else if ([value integerValue] < 0) _oldestFirst = [value integerValue] == -2;
    else _age = [value integerValue];
    [self filterChanged:item];
}

static NSScrollView *readableText(NSString *text, CGFloat height) {
    NSScrollView *view = [[WorktreeTextScroll alloc] initWithFrame:NSMakeRect(0, 0, 480, height)];
    view.hasVerticalScroller = YES;
    view.autohidesScrollers = YES;
    view.borderType = NSBezelBorder;
    NSTextView *content = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, view.contentSize.width, height)];
    content.editable = NO;
    content.textContainerInset = NSMakeSize(7, 8);
    content.string = text;
    content.font = [NSFont monospacedSystemFontOfSize:11.5 weight:NSFontWeightRegular];
    content.textColor = NSColor.labelColor;
    content.autoresizingMask = NSViewWidthSizable;
    content.verticallyResizable = YES;
    content.textContainer.widthTracksTextView = YES;
    view.documentView = content;
    [content setSelectedRange:NSMakeRange(0, 0)];
    [content.layoutManager ensureLayoutForTextContainer:content.textContainer];
    [content scrollRangeToVisible:NSMakeRange(0, 0)];
    return view;
}

- (void)locations:(id)sender {
    (void)sender;
    NSDictionary *stats = _report[@"stats"];
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Scan Locations";
    alert.informativeText = @"Mino checks your home folder, developer tools and temporary folders. It skips caches, dependencies, cloud-only folders and most of Library. Add another folder or mounted drive below.";
    NSMutableString *text = [NSMutableString string];
    NSArray *extra = self.extraFolders;
    if ([stats[@"errors"] count] || [stats[@"warnings"] count]) {
        [text appendFormat:@"Couldn’t check\n%@\n%@\n\n", [stats[@"errors"] componentsJoinedByString:@"\n"],
             [stats[@"warnings"] componentsJoinedByString:@"\n"]];
    }
    if (extra.count) [text appendFormat:@"Added folders\n%@\n\n", [extra componentsJoinedByString:@"\n"]];
    [text appendString:@"Default locations\n"];
    for (NSString *folder in stats[@"roots"])
        if (![extra containsObject:folder]) [text appendFormat:@"%@\n", folder.stringByAbbreviatingWithTildeInPath];
    alert.accessoryView = readableText(text, 230);
    [alert addButtonWithTitle:@"Done"];
    [alert addButtonWithTitle:@"Add Folder…"];
    if (extra.count) [alert addButtonWithTitle:@"Reset Locations"];
    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse choice) {
        if (choice == NSAlertThirdButtonReturn) {
            [NSUserDefaults.standardUserDefaults removeObjectForKey:extraFoldersKey];
            [self scan:nil];
        } else if (choice == NSAlertSecondButtonReturn) {
            NSOpenPanel *panel = [NSOpenPanel openPanel];
            panel.canChooseFiles = NO;
            panel.canChooseDirectories = YES;
            panel.allowsMultipleSelection = YES;
            panel.prompt = @"Add and Rescan";
            [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
                if (response != NSModalResponseOK) return;
                NSMutableOrderedSet *paths = [NSMutableOrderedSet orderedSetWithArray:extra];
                for (NSURL *url in panel.URLs) [paths addObject:url.URLByResolvingSymlinksInPath.path];
                [NSUserDefaults.standardUserDefaults setObject:paths.array forKey:extraFoldersKey];
                [self scan:nil];
            }];
        }
    }];
}

static void appendFiles(NSMutableString *text, NSDictionary *row, NSString *key, NSString *heading) {
    NSArray *names = row[key];
    NSUInteger total = [row[[key isEqual:@"ignored"] ? @"ignoredCount" : @"changeCount"] unsignedIntegerValue];
    if (!total) return;
    [text appendFormat:@"\n\n%@ (%lu)\n%@", heading, (unsigned long)total, [names componentsJoinedByString:@"\n"]];
    if (total > names.count) [text appendFormat:@"\n… %lu more", total - names.count];
}

- (void)inspect:(WorktreeLine *)sender {
    NSDictionary *row = sender.row;
    NSAlert *alert = [NSAlert new];
    alert.messageText = treeName(row);
    alert.informativeText = ready(row) ? @"Clean checkout. Git keeps the branch when this folder moves to Trash." : row[@"reason"];
    NSMutableString *text = [NSMutableString stringWithFormat:@"%@\n\nRepository\n%@\n\n%@\n%@\n\n%@  ·  %@  ·  %@",
        row[@"path"], row[@"repo"], branchName(row), row[@"head"], row[@"source"], stateName(row), sender.total];
    if (number(row[@"modified"])) {
        NSString *date = [NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:number(row[@"modified"])]
            dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle];
        [text appendFormat:@"\nLast file change   %@", date];
    }
    appendFiles(text, row, @"changes", @"Local changes");
    appendFiles(text, row, @"ignored", @"Ignored files and folders");
    alert.accessoryView = readableText(text, 246);
    [alert addButtonWithTitle:@"Done"];
    if (!missing(row)) [alert addButtonWithTitle:@"Show in Finder"];
    [alert addButtonWithTitle:@"Show Repository"];
    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse choice) {
        if (choice != NSAlertSecondButtonReturn && choice != NSAlertThirdButtonReturn) return;
        NSString *path = choice == NSAlertThirdButtonReturn || missing(row) ? row[@"repo"] : row[@"path"];
        [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:path]]];
    }];
}

- (void)acknowledge:(NSButton *)sender {
    _confirm.enabled = sender.state == NSControlStateValueOn;
    _confirm.hasDestructiveAction = _confirm.enabled;
}

- (void)review:(id)sender {
    (void)sender;
    NSArray *rows = self.selectedRows;
    if (_busy || !rows.count) return;
    NSMutableString *text = [NSMutableString string], *ignoredItems = [NSMutableString string];
    for (NSDictionary *row in rows) {
        [text appendFormat:@"%@  ·  %@\n%@\n\n", branchName(row), sizeText(number(row[@"bytes"])),
                           [row[@"path"] stringByAbbreviatingWithTildeInPath]];
        appendFiles(ignoredItems, row, @"ignored", [row[@"path"] stringByAbbreviatingWithTildeInPath]);
    }
    BOOL ignored = ignoredItems.length > 0;
    if (ignored) [text appendFormat:@"IGNORED FILES AND FOLDERS%@", ignoredItems];
    NSAlert *alert = [NSAlert new];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = [NSString stringWithFormat:@"Move %lu %@ to Trash?", rows.count,
                         rows.count == 1 ? @"worktree" : @"worktrees"];
    alert.informativeText = [NSString stringWithFormat:@"%@ on disk. Close any editors or agents using these folders. Mino rechecks each checkout and skips changes. Your repositories and branches stay in Git. Trash keeps using space until emptied.", sizeText(usage(rows))];
    NSView *accessory = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 480, ignored ? 254 : 220)];
    NSScrollView *list = readableText(text, 220);
    [list setFrameOrigin:NSMakePoint(0, ignored ? 34 : 0)];
    [accessory addSubview:list];
    if (ignored) {
        NSButton *ack = [NSButton checkboxWithTitle:@"Include ignored files and folders in Trash" target:self action:@selector(acknowledge:)];
        ack.frame = NSMakeRect(0, 0, 475, 22);
        [accessory addSubview:ack];
    }
    alert.accessoryView = accessory;
    [alert addButtonWithTitle:@"Cancel"];
    NSButton *remove = [alert addButtonWithTitle:@"Move to Trash"];
    remove.hasDestructiveAction = !ignored;
    _confirm = remove;
    remove.enabled = !ignored;
    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse choice) {
        if (choice == NSAlertSecondButtonReturn && remove.enabled) {
            [self start:@{@"action":@"remove", @"ids":[rows valueForKey:@"id"],
                          @"scanned":self->_report[@"scanned"], @"includeIgnored":@(ignored),
                          @"extra":self.extraFolders}];
        }
    }];
}

- (void)scan:(id)sender {
    (void)sender;
    [self start:@{@"action":@"scan", @"extra":self.extraFolders}];
}

- (void)start:(NSDictionary *)command {
    if (_busy) return;
    _busy = YES;
    _removing = [command[@"action"] isEqual:@"remove"];
    [self.window standardWindowButton:NSWindowCloseButton].enabled = !_removing;
    [_selected removeAllObjects];
    _status.stringValue = _removing ? @"Rechecking worktrees…" : @"Finding Git repositories…";
    [self refresh];
    runWorktreeJob(command, ^(NSString *message) {
        self->_status.stringValue = message;
    }, ^(NSDictionary *inventory, NSDictionary *result, NSString *error) {
        self->_busy = self->_removing = NO;
        [self.window standardWindowButton:NSWindowCloseButton].enabled = YES;
        if (inventory) {
            [self loadInventory:inventory];
            [self->_collapsed removeAllObjects];
            if (self->_source && ![[inventory[@"rows"] valueForKey:@"source"] containsObject:self->_source])
                self->_source = nil;
        }
        [self refresh];
        if (!result && !error) return;
        NSAlert *alert = [NSAlert new];
        if (error) {
            alert.messageText = @"Couldn’t complete the operation";
            alert.informativeText = error;
        } else {
            alert.messageText = [NSString stringWithFormat:@"%@ moved to Trash", result[@"moved"]];
            alert.informativeText = @"Look for “Worktree - ” folders in Trash. Each contains the checkout, its Git metadata and recovery instructions.";
            if ([result[@"notes"] count]) {
                alert.alertStyle = NSAlertStyleWarning;
                alert.accessoryView = readableText([result[@"notes"] componentsJoinedByString:@"\n\n"], 184);
            }
        }
        if (self.window.visible) [alert beginSheetModalForWindow:self.window completionHandler:nil];
    });
}

- (BOOL)windowShouldClose:(NSWindow *)sender {
    (void)sender;
    return !_removing;
}

- (void)windowWillClose:(NSNotification *)note {
    (void)note;
    [_selected removeAllObjects];
}
@end
