#import "Readout.h"
#import "MenuTheme.h"

@interface SettingsController : NSWindowController
- (instancetype)initWithOptions:(ReadoutOptions)options;
@property(nonatomic, readonly) ReadoutOptions options;
@property(nonatomic, copy) void (^onChange)(ReadoutOptions options, MenuTheme theme);
@property(nonatomic, copy) void (^onThemePreview)(MenuTheme theme, BOOL visible);
- (NSRect)previewFrameForDashboard:(NSRect)frame onScreen:(NSRect)visible;
- (void)endThemePreview;
- (void)updatePreview:(Readout *)readout;
@end
