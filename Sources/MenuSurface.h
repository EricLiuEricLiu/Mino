#import <AppKit/AppKit.h>

NSString *menuAppName(void);
NSMenu *menuAppCommands(void);
NSMenu *menuToolbox(id target);
NSURL *networkSettingsURL(void);

@interface MenuBackdrop : NSPanel
+ (void)refreshForWindow:(NSWindow *)window;
- (void)showBehindWindow:(NSWindow *)window;
- (void)dismiss;
@end

@interface MenuScrollView : NSScrollView
@end

@interface MenuCanvas : NSView
@property(nonatomic, readonly) NSView *sheet;
@property(nonatomic) NSUInteger highlightedSection;
- (void)drawSheet:(NSRect)frame;
@end
