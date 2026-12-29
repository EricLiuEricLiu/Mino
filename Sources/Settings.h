#import "Readout.h"
#import "MenuTheme.h"

@interface SettingsController : NSWindowController
- (instancetype)initWithOptions:(ReadoutOptions)options;
@property(nonatomic, readonly) ReadoutOptions options;
@property(nonatomic, copy) void (^onChange)(ReadoutOptions options, MenuTheme theme);
- (void)updatePreview:(Readout *)readout;
@end
