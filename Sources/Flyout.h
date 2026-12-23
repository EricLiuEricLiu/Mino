#import <AppKit/AppKit.h>
#import "Details.h"
#import "History.h"

@interface Flyout : NSObject
@property(copy) void (^drawOverview)(NSRect frame);
@property(strong) NSSegmentedControl *periodControl;
@property Section metric;
@property(copy) void (^drawPrimary)(Section section, NSRect card);
@property(copy) void (^openUtility)(NSString *name, NSView *sender);
@property(copy) void (^pointerExited)(void);
@property(readonly) NSPanel *panel;
@property(readonly) BOOL containsPointer;
@property(readonly) NSString *page;
@property BatterySample battery;
@property(copy) NSData *shortHistory;
- (void)presentPage:(NSString *)page
                 at:(NSRect)anchor
             parent:(NSWindow *)parent
            details:(Details *)details
             sample:(SystemSample)sample
            history:(History *)history;
- (void)dismiss;
@end
