#import <AppKit/AppKit.h>
#import "Sampler.h"

typedef NS_ENUM(NSInteger, BatteryAlertKind) {
    BatteryLow, BatteryVeryLow, BatteryCritical, BatteryUnplugged, BatteryFull
};

@interface BatteryAlert : NSObject
@property(nonatomic, readonly) BatteryAlertKind kind;
@property(nonatomic, readonly) NSString *title;
+ (instancetype)from:(BatterySample)before to:(BatterySample)after;
- (NSImage *)imageAtProgress:(CGFloat)progress;
@end

@interface BatteryAlertPanel : NSPanel
- (void)presentAlert:(BatteryAlert *)alert;
- (void)dismiss;
@end
