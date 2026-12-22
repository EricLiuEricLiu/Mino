#import <AppKit/AppKit.h>
#import "Details.h"
#import "History.h"

// A rise in free space or charge is favorable. Temperature has the opposite sign.
typedef NS_ENUM(NSInteger, TideDirection) { TideLoss = -1, TideSteady, TideGain };
TideDirection tideDirection(Section section, double previous, double current);
NSColor *tideChangeColor(TideDirection direction);
NSColor *tideColor(Section section);
void drawTideGraph(History *history, Section section, NSUInteger range, NSTimeInterval time,
                   NSRect rect, BOOL miniature);
