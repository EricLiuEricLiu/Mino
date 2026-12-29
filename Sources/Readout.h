#import <AppKit/AppKit.h>
#import "Sampler.h"

NSString *memorySize(double bytes);
NSString *transferRate(double bytes);
NSString *batteryStatus(BatterySample battery);

typedef NS_ENUM(NSInteger, ReadoutLayout) {
    ReadoutClassic, ReadoutCompact, ReadoutPairs, ReadoutMeters, ReadoutLabeledMeters
};

typedef NS_OPTIONS(NSUInteger, ReadoutItems) {
    ShowNetwork = 1, ShowCPU = 2, ShowGPU = 4, ShowMemory = 8, ShowBattery = 16,
    ShowMetrics = ShowCPU | ShowGPU | ShowMemory,
    ShowAll = ShowNetwork | ShowMetrics | ShowBattery
};
typedef NS_ENUM(NSInteger, MetricStyle) { NameAndBar, NameAndNumber, BarAndNumber };
typedef NS_ENUM(NSInteger, MetricGrouping) { SeparateMetrics, CombinedMetrics, PairedMetrics };
typedef NS_ENUM(NSInteger, BatteryStyle) { TimeAndPercent, PercentOnly, TimeOnly };
typedef struct {
    ReadoutItems visible;
    BOOL fullUnits;
    MetricGrouping grouping;
    MetricStyle styles[3]; // CPU, GPU, memory
    BatteryStyle battery;
} ReadoutOptions;

ReadoutOptions readoutPreset(ReadoutLayout layout);
ReadoutOptions loadReadoutOptions(NSUserDefaults *defaults);
void saveReadoutOptions(ReadoutOptions options, NSUserDefaults *defaults);

@interface Readout : NSObject
@property(class, nonatomic, readonly) NSArray<NSString *> *layoutNames;
- (NSImage *)imageForLayout:(ReadoutLayout)layout;
- (NSImage *)imageForOptions:(ReadoutOptions)options;
- (NSString *)labelForOptions:(ReadoutOptions)options;
- (instancetype)initWithSystem:(SystemSample)system battery:(BatterySample)battery;
@property(nonatomic, readonly) NSImage *image;
@property(nonatomic, readonly) NSString *accessibilityLabel;
@property(nonatomic, readonly) NSArray<NSString *> *fields;
@end
