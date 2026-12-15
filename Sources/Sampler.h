#import <Foundation/Foundation.h>

typedef struct {
    double upload, download; // Bytes per second. A negative reading is unavailable.
    int cpu, gpu, memory;
    double user, kernel;                             // CPU breakdown, in percentage points.
    double appMemory, wiredMemory, compressedMemory; // Fractions of physical RAM.
    double gpuBytes;
    uint64_t readBytes, writtenBytes, swapUsed, swapTotal;
    double readRate, writeRate;
    BOOL hasDisk, hasSwap;
} SystemSample;

typedef struct {
    int percent;
    int minutes;
    BOOL externalPower;
    BOOL charging;
} BatterySample;

@interface Sampler : NSObject
- (SystemSample)sample;
- (void)resetIntervals;
@end

BatterySample currentBattery(void);
