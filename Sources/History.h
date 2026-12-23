#import "Sampler.h"

// Keep existing sensor history names, reserving "Battery" for state of charge.
static inline NSString *temperatureSeries(NSString *sensor) {
    return [sensor isEqual:@"Battery"] ? @"Battery Temperature" : sensor;
}

typedef struct {
    double first, second;
} GraphPoint;

// The dashboard's live window is separate from the five persisted history ranges.
enum { HistoryHour = 0, HistoryDay = 2, HistoryRecent = 5 };

typedef NS_ENUM(uint8_t, ChargeSource) { ChargeUnplugged, ChargePlugged, ChargeUnknown };
typedef struct {
    double percent;
    ChargeSource source;
    BOOL estimated;
} ChargeBar;

@interface History : NSObject
- (instancetype)initWithArchiveAtURL:(NSURL *)url;
- (void)checkpoint:(BOOL)wait;
@property(class, readonly) NSArray<NSString *> *rangeNames;
- (void)add:(NSString *)key first:(double)first second:(double)second time:(NSTimeInterval)time;
- (NSNumber *)recentTemperature:(NSString *)name time:(NSTimeInterval)time;
- (NSData *)points:(NSString *)key range:(NSUInteger)index time:(NSTimeInterval)time;
- (NSData *)chargeBars:(NSUInteger)count range:(NSUInteger)index time:(NSTimeInterval)time;
- (void)recordBattery:(BatterySample)b at:(NSTimeInterval)time;
+ (History *)batteryLogAtURL:(NSURL *)url since:(NSTimeInterval)start until:(NSTimeInterval)end;
- (void)fillBatteryGapsFrom:(History *)log;
// Seconds of screen-on time keyed by the start of each local clock hour.
@property(nonatomic, copy) NSDictionary<NSNumber *, NSNumber *> *screenOn;
+ (NSDictionary<NSNumber *, NSNumber *> *)screenOnAtURL:(NSURL *)url time:(NSTimeInterval)time;
- (void)recordSystem:(SystemSample)s battery:(BatterySample)b at:(NSTimeInterval)time;
@end
