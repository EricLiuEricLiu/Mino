#import <AppKit/AppKit.h>

@interface WorktreeController : NSWindowController
@property(nonatomic, readonly) BOOL removing;
+ (NSString *)storageSummary;
- (void)reloadTheme;
@end
