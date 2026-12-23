#import <AppKit/AppKit.h>
#import "Sampler.h"

NSString *memorySize(double bytes);
NSString *transferRate(double bytes);
NSString *batteryStatus(BatterySample battery);

typedef NS_ENUM(NSInteger, ReadoutLayout) {
    ReadoutClassic, ReadoutCompact, ReadoutPairs, ReadoutMeters, ReadoutLabeledMeters
};

@interface Readout : NSObject
@property(class, nonatomic, readonly) NSArray<NSString *> *layoutNames;
- (NSImage *)imageForLayout:(ReadoutLayout)layout;
- (instancetype)initWithSystem:(SystemSample)system battery:(BatterySample)battery;
@property(nonatomic, readonly) NSImage *image;
@property(nonatomic, readonly) NSString *accessibilityLabel;
@property(nonatomic, readonly) NSArray<NSString *> *fields;
@end
