#import <Foundation/Foundation.h>

typedef struct {
    double cpuTemperature, gpuTemperature, fanPercent, gpuGHz, maxGPUClock, fps, cpuGHz;
} HardwareSample;

@interface Hardware : NSObject
- (HardwareSample)sample;
- (NSDictionary<NSString *, NSNumber *> *)temperatures;
- (NSDictionary<NSString *, NSNumber *> *)powerReadings;
- (double)busVoltage;
@property(readonly) NSArray<NSNumber *> *cores;
@property(readonly) NSInteger efficiencyCoreCount;
@property(readonly) double efficiencyGHz, performanceGHz;
@end
