#import <AppKit/AppKit.h>
#import "Details.h"
#import "History.h"
#import "Readout.h"

@interface Dashboard : NSViewController
@property(copy) void (^sectionChanged)(Section);
@property(strong) History *archive;
- (void)dismissFlyouts;
- (void)reloadTheme;
- (void)update:(SystemSample)sample
       battery:(BatterySample)battery
       history:(NSData *)history
       details:(Details *)details;
- (void)sizeForScreen:(NSScreen *)screen;
@end
