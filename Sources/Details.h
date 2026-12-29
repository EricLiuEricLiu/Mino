#import "Hardware.h"

typedef NS_ENUM(NSInteger, Section) {
    NoSection = -1,
    Network,
    Ping,
    CPU,
    GPU,
    Memory,
    Battery,
    Disk,
    Sensors,
    Load,
    Uptime,
    Accessories,
    Launchers
};
@interface ProcessRow : NSObject
@property pid_t pid;
@property(copy) NSString *name;
@property double cpu, gpu, upload, download, readRate, writeRate, watts;
@property uint64_t bytes;
@end

@interface MountedDisk : NSObject
@property(copy) NSString *path;
@property uint64_t capacity, freeBytes;
@end

NSString *elapsedDescription(NSTimeInterval seconds);

@interface Details : NSObject
- (void)readVolumeCapacity;
@property HardwareSample hardware;
@property(copy) NSArray<ProcessRow *> *processes, *gpuProcesses, *memoryProcesses;
@property(copy) NSArray<ProcessRow *> *diskProcesses, *energyProcesses, *energyApps;
@property(copy) NSArray<MountedDisk *> *networkDisks;
@property(copy) NSString *diskName, *load, *uptime;
@property uint64_t gpuBudget, available, capacity;
@property(copy) NSDictionary<NSString *, NSNumber *> *accessories;
@property(copy) NSDictionary *power;
@property(copy) NSString *latency;
@property(copy) NSArray<NSNumber *> *cores;
@property NSInteger efficiencyCoreCount;
@property(copy) NSDictionary<NSString *, NSNumber *> *temperatures, *watts;
@property double efficiencyGHz, performanceGHz, busVoltage, ssdHealth, ssdTemperature;
@property uint64_t dataUsed, rawFree, pageIns, pageOuts;
@property(readonly) uint64_t usedBytes, purgeableBytes;
@property BOOL hasPaging, hasRates, checkingHealth, hasPurgeableEstimate;
@property(copy) NSDictionary *network;
@property(copy) NSArray<ProcessRow *> *networkProcesses;
@property NSTimeInterval boot, awake;
@property(copy) NSString *batteryCondition, *energyMode;
@property(copy) NSNumber *batteryHealth;
@end

// Each menu session owns a reader. Calls run serially on its worker queue.
@interface DetailsReader : NSObject
- (Details *)readForSection:(Section)section;
@end
