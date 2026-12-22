#import <AppKit/AppKit.h>

NSString *menuAppName(void);
NSMenu *menuAppCommands(void);

@interface MenuBackdrop : NSPanel
+ (void)refreshForWindow:(NSWindow *)window;
- (void)showBehindWindow:(NSWindow *)window;
- (void)dismiss;
@end

@interface MenuScrollView : NSScrollView
@end

@interface MenuCanvas : NSView
@property(nonatomic) BOOL unified;
@property(nonatomic) NSUInteger highlightedSection;
- (NSView *)contentForSection:(NSUInteger)index frame:(NSRect)frame;
- (void)finishSections:(NSUInteger)count;
- (void)drawSectionAtIndex:(NSUInteger)index inFrame:(NSRect)frame;
@end
