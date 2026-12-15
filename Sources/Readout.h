#import <AppKit/AppKit.h>
#import "Sampler.h"

NSString *memorySize(double bytes);
NSString *transferRate(double bytes);
NSString *batteryStatus(BatterySample battery);

@interface Readout : NSObject
- (instancetype)initWithSystem:(SystemSample)system battery:(BatterySample)battery;
@property(nonatomic, readonly) NSImage *image;
@property(nonatomic, readonly) NSString *accessibilityLabel;
@property(nonatomic, readonly) NSArray<NSString *> *fields;
@end
