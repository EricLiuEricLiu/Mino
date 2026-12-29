#import "Details.h"
#import "NetworkDetails.h"
#import <AppKit/AppKit.h>
#import <IOKit/IOCFPlugIn.h>
#import <IOKit/storage/nvme/NVMeSMARTLibExternal.h>
#import <IOKit/ps/IOPowerSources.h>
#import <Metal/Metal.h>
#import <IOKit/IOKitLib.h>
#import <sys/mount.h>
#import <libproc.h>
#import <mach/mach.h>
#import <mach/mach_time.h>
#import <sys/sysctl.h>
#import <sys/attr.h>

@interface ProcessRow ()
@property uint64_t totalIO;
@end

@implementation ProcessRow
- (double)diskRate {
    return self.readRate + self.writeRate;
}
@end
@implementation MountedDisk
@end
@implementation Details
// CacheDelete can wait indefinitely for a system service. Only one estimate may
// be in flight, and neither the sampler nor the cache lock waits for its reply.
+ (NSNumber *)readPurgeableEstimate {
    NSDictionary *volume = [[NSURL fileURLWithPath:@"/"] resourceValuesForKeys:@[
        NSURLVolumeAvailableCapacityKey, NSURLVolumeAvailableCapacityForImportantUsageKey
    ] error:nil];
    NSNumber *raw = volume[NSURLVolumeAvailableCapacityKey];
    NSNumber *available = volume[NSURLVolumeAvailableCapacityForImportantUsageKey];
    if (![raw isKindOfClass:NSNumber.class] || ![available isKindOfClass:NSNumber.class])
        return nil;
    return @(MAX(0LL, available.longLongValue - raw.longLongValue));
}

+ (NSNumber *)cachedPurgeableEstimate {
    static NSNumber *estimate;
    static NSTimeInterval started, measured;
    static BOOL pending;
    @synchronized (Details.class) {
        NSTimeInterval now = NSDate.date.timeIntervalSinceReferenceDate;
        if (!pending && fabs(now - started) >= 30) {
            pending = YES;
            started = now;
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                NSNumber *value = [self readPurgeableEstimate];
                @synchronized (Details.class) {
                    if (value) {
                        estimate = value;
                        measured = now;
                    }
                    pending = NO;
                }
            });
        }
        return fabs(now - measured) < 60 ? estimate : nil;
    }
}

- (void)readVolumeCapacity {
    struct statfs fs;
    if (statfs("/", &fs) != 0)
        return;
    self.capacity = fs.f_blocks * (uint64_t)fs.f_bsize;
    self.rawFree = MIN(fs.f_bavail, fs.f_blocks) * (uint64_t)fs.f_bsize;
    NSNumber *estimate = [self.class cachedPurgeableEstimate];
    self.hasPurgeableEstimate = estimate != nil;
    self.available = self.rawFree + MIN(self.capacity - self.rawFree, estimate.unsignedLongLongValue);

    struct attrlist attrs = {.bitmapcount = ATTR_BIT_MAP_COUNT, .volattr = ATTR_VOL_INFO | ATTR_VOL_NAME};
    struct {
        uint32_t size;
        attrreference_t name;
        char buffer[MAXPATHLEN];
    } volume = {0};
    if (getattrlist("/", &attrs, &volume, sizeof(volume), 0) == 0)
        self.diskName = [NSString stringWithUTF8String:(char *)&volume.name + volume.name.attr_dataoffset];

    attrs.volattr = ATTR_VOL_INFO | ATTR_VOL_SPACEUSED;
    struct __attribute__((packed)) {
        uint32_t size;
        off_t bytes;
    } used = {0};
    if (getattrlist("/System/Volumes/Data", &attrs, &used, sizeof(used), 0) == 0 && used.bytes > 0)
        self.dataUsed = used.bytes;
}
- (uint64_t)purgeableBytes {
    return self.available - MIN(self.rawFree, self.available);
}
- (uint64_t)usedBytes {
    if (self.dataUsed)
        return self.dataUsed - MIN(self.dataUsed, self.purgeableBytes);
    return self.capacity - MIN(self.capacity, self.available);
}
@end

// Use the kernel's cached mount data. An unreachable file server must never stall the sampler.
static NSArray<MountedDisk *> *networkDisks(void) {
    struct statfs *mounts = NULL;
    int count = getmntinfo_r_np(&mounts, MNT_NOWAIT);
    NSMutableArray *volumes = [NSMutableArray array];
    for (int i = 0; i < count; i++) {
        struct statfs fs = mounts[i];
        if ((fs.f_flags & (MNT_LOCAL | MNT_DONTBROWSE)) || !fs.f_blocks || !fs.f_bsize)
            continue;
        NSString *path = [NSString stringWithUTF8String:fs.f_mntonname];
        if (![path.stringByDeletingLastPathComponent isEqual:@"/Volumes"] ||
            [path.lastPathComponent hasPrefix:@"."])
            continue;
        MountedDisk *disk = [MountedDisk new];
        disk.path = path;
        disk.capacity = fs.f_blocks * (uint64_t)fs.f_bsize;
        disk.freeBytes = MIN(fs.f_bavail, fs.f_blocks) * (uint64_t)fs.f_bsize;
        [volumes addObject:disk];
    }
    free(mounts);
    return volumes;
}

// Prefix of the XNU coalition_resource_usage ABI. The kernel copies up to the caller's size.
typedef struct {
    uint64_t tasksStarted, tasksExited, timeNonempty, cpu, interruptWakeups, idleWakeups;
    uint64_t bytesRead, bytesWritten, gpu, billedCPU, servicedCPU, energy;
    uint64_t logicalIO[8], billedEnergy, servicedEnergy, performanceTime, qosCount, qos[7];
    uint64_t instructions, cycles, metadataWrites, pmWrites, pInstructions, pCycles, conclave;
    uint64_t neuralTime, neuralEnergy, footprint, gpuEnergy;
} CoalitionUsage;
extern int coalition_info_resource_usage(uint64_t coalition, void *usage, size_t size);
typedef struct {
    uint64_t resource, jetsam, reserved[3];
} CoalitionIDs;

static NSData *runTool(NSString *path, NSArray *arguments) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:path];
    task.arguments = arguments;
    NSPipe *pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    if (![task launchAndReturnError:nil])
        return nil;
    NSData *data = [pipe.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    return task.terminationStatus == 0 ? data : nil;
}

static NSDictionary *accessoryLevels(void) {
    NSData *data =
        runTool(@"/usr/sbin/system_profiler", @[ @"SPBluetoothDataType", @"-json", @"-timeout", @"3" ]);
    NSDictionary *json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSMutableDictionary *levels = [NSMutableDictionary dictionary];
    NSDictionary *parts = @{
        @"device_batteryLevelLeft" : @"Left",
        @"device_batteryLevelRight" : @"Right",
        @"device_batteryLevelCase" : @"Case"
    };
    for (NSDictionary *radio in json[@"SPBluetoothDataType"]) {
        for (NSDictionary *pair in radio[@"device_connected"]) {
            for (NSDictionary *device in pair.allValues) {
                if (!device[@"device_batteryLevelLeft"] && !device[@"device_batteryLevelRight"])
                    continue;
                for (NSString *key in parts) {
                    id value = device[key];
                    if (value)
                        levels[parts[key]] = @([value intValue]);
                }
                return levels;
            }
        }
    }
    return levels;
}

static NSString *latency(void) {
    NSData *data = runTool(@"/sbin/ping", @[ @"-n", @"-q", @"-c", @"1", @"-t", @"2", @"1.1.1.1" ]);
    NSString *output = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
    NSRange range = [output rangeOfString:@" = " options:NSBackwardsSearch];
    if (!output || range.location == NSNotFound)
        return @"—";
    return [NSString stringWithFormat:@"%.0fms", [[output substringFromIndex:NSMaxRange(range)] doubleValue]];
}

static NSDictionary *batteryHealth(void) {
    NSData *report =
        runTool(@"/usr/sbin/system_profiler", @[ @"SPPowerDataType", @"-json", @"-timeout", @"3" ]);
    NSDictionary *json = report ? [NSJSONSerialization JSONObjectWithData:report options:0 error:nil] : nil;
    for (NSDictionary *item in json[@"SPPowerDataType"]) {
        NSDictionary *health = item[@"sppower_battery_health_info"];
        if (health)
            return health;
    }
    return nil;
}

static NSString *energyMode(void) {
    NSData *report = runTool(@"/usr/bin/pmset", @[ @"-g" ]);
    NSString *text = [[NSString alloc] initWithData:report encoding:NSUTF8StringEncoding];
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        NSString *entry = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if ([entry hasPrefix:@"powermode "]) {
            switch ([[entry substringFromIndex:9] integerValue]) {
            case 0:
                return @"Automatic";
            case 1:
                return @"Low Power";
            case 2:
                return @"High Power";
            }
        }
    }
    return NSProcessInfo.processInfo.lowPowerModeEnabled ? @"Low Power" : nil;
}

// Slow external queries populate a small shared cache. Reading the cache never waits for a process.
@interface PeripheralReadings : NSObject
+ (instancetype)shared;
- (void)fill:(Details *)details includeHealth:(BOOL)health;
@end
@implementation PeripheralReadings {
    NSDictionary *_levels;
    NSString *_ping, *_condition, *_mode;
    NSNumber *_maximumCapacity;
    BOOL _checkingHealth;
    NSTimeInterval _nextBluetooth, _nextPing, _nextHealth;
}
+ (instancetype)shared {
    static PeripheralReadings *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [PeripheralReadings new];
    });
    return cache;
}
- (void)fill:(Details *)details includeHealth:(BOOL)health {
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_UTILITY, 0);
    @synchronized(self) {
        details.accessories = _levels;
        details.latency = _ping;
        details.batteryCondition = _condition;
        details.batteryHealth = _maximumCapacity;
        details.energyMode = _mode;
        if (now >= _nextBluetooth) {
            _nextBluetooth = now + 60;
            dispatch_async(queue, ^{
                NSDictionary *levels = accessoryLevels();
                @synchronized(self) {
                    self->_levels = levels;
                }
            });
        }
        if (now >= _nextPing) {
            _nextPing = now + 30;
            dispatch_async(queue, ^{
                NSString *ping = latency();
                @synchronized(self) {
                    self->_ping = ping;
                }
            });
        }
        if (health && now >= _nextHealth) {
            _nextHealth = now + 60;
            _checkingHealth = YES;
            dispatch_async(queue, ^{
                NSDictionary *values = batteryHealth();
                NSString *condition = values[@"sppower_battery_health"];
                NSString *capacity = values[@"sppower_battery_health_maximum_capacity"];
                NSString *mode = energyMode();
                @synchronized(self) {
                    self->_condition = [condition isEqual:@"Good"] ? @"Normal" : condition;
                    self->_maximumCapacity = capacity.intValue > 0 ? @(capacity.intValue) : nil;
                    self->_mode = mode;
                    self->_checkingHealth = NO;
                }
            });
        }
        details.checkingHealth = _checkingHealth;
    }
}
@end

NSString *elapsedDescription(NSTimeInterval seconds) {
    if (!isfinite(seconds) || seconds < 0)
        return @"—";
    NSInteger minutes = seconds / 60;
    NSMutableArray *parts = [NSMutableArray array];
    NSInteger amounts[] = {minutes / 1440, minutes / 60 % 24, minutes % 60};
    NSArray *units = @[ @"day", @"hour", @"minute" ];
    for (int i = 0; i < 3 && parts.count < 2; ++i) {
        if (amounts[i] || (!parts.count && i == 2))
            [parts addObject:[NSString stringWithFormat:@"%ld %@%@", (long)amounts[i], units[i],
                                                        amounts[i] == 1 ? @"" : @"s"]];
    }
    return [parts componentsJoinedByString:@", "];
}

static void diskHealth(Details *d) {
    io_service_t device =
        IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOEmbeddedNVMeBlockDevice"));
    if (!device)
        return;
    IOCFPlugInInterface **plugin = NULL;
    SInt32 score = 0;
    if (IOCreatePlugInInterfaceForService(device, kIONVMeSMARTUserClientTypeID, kIOCFPlugInInterfaceID,
                                          &plugin, &score) == kIOReturnSuccess &&
        plugin) {
        IONVMeSMARTInterface **smart = NULL;
        if ((*plugin)->QueryInterface(plugin, CFUUIDGetUUIDBytes(kIONVMeSMARTInterfaceID),
                                      (LPVOID *)&smart) == S_OK &&
            smart) {
            NVMeSMARTData data = {0};
            if ((*smart)->SMARTReadData(smart, &data) == kIOReturnSuccess) {
                d.ssdHealth = 100 - MIN(100, data.PERCENTAGE_USED);
                if (data.TEMPERATURE)
                    d.ssdTemperature = data.TEMPERATURE - 273.15;
            }
            (*smart)->Release(smart);
        }
        IODestroyPlugInInterface(plugin);
    }
    IOObjectRelease(device);
}

@implementation DetailsReader {
    Hardware *_hardware;
    uint64_t _gpuBudget;
    NSMutableDictionary<NSNumber *, NSData *> *_times;
    uint64_t _lastTime;
    BOOL _hasPages;
    uint64_t _previousPageIns, _previousPageOuts;
    NetworkDetails *_network;
    Details *_last;
    mach_port_t _host;
}

- (instancetype)init {
    if ((self = [super init])) {
        _hardware = [Hardware new];
        _host = mach_host_self();
        _gpuBudget = MTLCreateSystemDefaultDevice().recommendedMaxWorkingSetSize;
        _times = [NSMutableDictionary dictionary];
    }
    return self;
}

- (void)dealloc {
    mach_port_deallocate(mach_task_self(), _host);
}

- (void)readProcesses:(Details *)d section:(Section)section {
    int capacity = proc_listallpids(NULL, 0) + 128;
    NSMutableData *storage = [NSMutableData dataWithLength:(NSUInteger)capacity * sizeof(pid_t)];
    pid_t *pids = storage.mutableBytes;
    int count = MIN(capacity, proc_listallpids(pids, (int)storage.length));
    uint64_t now = mach_absolute_time();
    d.hasRates = _lastTime != 0 && now > _lastTime;
    double elapsedTicks = now - _lastTime;
    NSUInteger cores = MAX(1, NSProcessInfo.processInfo.activeProcessorCount);
    BOOL useCoalitionFootprint = NO;
    if (@available(macOS 26, *))
        useCoalitionFootprint = YES;
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    double elapsedNanos = elapsedTicks * timebase.numer / timebase.denom;
    NSMutableDictionary<NSNumber *, ProcessRow *> *groups = [NSMutableDictionary dictionary];
    for (int i = 0; i < count; i++) {
        pid_t pid = pids[i];
        CoalitionIDs ids = {0};
        if (pid <= 0 ||
            proc_pidinfo(pid, 20 /* PROC_PIDCOALITIONINFO */, 0, &ids, sizeof(ids)) != sizeof(ids))
            continue;
        NSNumber *key = @(ids.resource);
        ProcessRow *row = groups[key];
        if (!row) {
            row = [ProcessRow new];
            row.pid = pid;
            groups[key] = row;
        }
        row.pid = MIN(row.pid, pid);
        if (!useCoalitionFootprint) {
            struct rusage_info_v3 info;
            if (proc_pid_rusage(pid, RUSAGE_INFO_V3, (rusage_info_t *)&info) == 0)
                row.bytes += info.ri_phys_footprint;
        }
    }
    NSMutableDictionary *next = [NSMutableDictionary dictionaryWithCapacity:groups.count];
    double cpuWatts = 0, neuralWatts = 0;
    for (NSNumber *key in groups) {
        CoalitionUsage current = {0}, previous = {0};
        if (coalition_info_resource_usage(key.unsignedLongLongValue, &current, sizeof(current)))
            continue;
        next[key] = [NSData dataWithBytes:&current length:sizeof(current)];
        ProcessRow *row = groups[key];
        row.totalIO = current.bytesRead + current.bytesWritten;
        if (current.footprint)
            row.bytes = current.footprint;
        NSData *baseline = _times[key];
        if (!baseline || elapsedTicks <= 0)
            continue;
        [baseline getBytes:&previous length:sizeof(previous)];
        row.cpu = 100.0 * (current.cpu - MIN(previous.cpu, current.cpu)) / elapsedTicks / cores;
        row.readRate = (current.bytesRead - MIN(previous.bytesRead, current.bytesRead)) * 1e9 / elapsedNanos;
        row.writeRate =
            (current.bytesWritten - MIN(previous.bytesWritten, current.bytesWritten)) * 1e9 / elapsedNanos;
        double cpu = (current.energy - MIN(previous.energy, current.energy)) / elapsedNanos;
        double neural =
            (current.neuralEnergy - MIN(previous.neuralEnergy, current.neuralEnergy)) / elapsedNanos;
        double gpu = (current.gpuEnergy - MIN(previous.gpuEnergy, current.gpuEnergy)) / elapsedNanos;
        row.watts = cpu + neural + gpu;
        cpuWatts += cpu;
        neuralWatts += neural;
        row.gpu = 100.0 * (current.gpu - MIN(previous.gpu, current.gpu)) / elapsedNanos;
    }
    _times = next;
    _lastTime = now;
    // Some macOS builds return zero for CPU and ANE energy between IOReport updates.
    if (section == Sensors || section == Battery || !_last) {
        NSMutableDictionary *watts = [d.watts mutableCopy];
        if (cpuWatts > 0 && ![watts[@"CPU"] doubleValue])
            watts[@"CPU"] = @(cpuWatts);
        if (neuralWatts > 0 && ![watts[@"Neural Engine"] doubleValue])
            watts[@"Neural Engine"] = @(neuralWatts);
        d.watts = watts;
    }
    NSArray *rows = groups.allValues;
    NSMutableArray *metrics = [@[ @"cpu", @"gpu", @"bytes" ] mutableCopy];
    if (section == Battery || !_last.hasRates)
        [metrics addObject:@"watts"];
    if (section == Disk || !_last.hasRates)
        [metrics addObject:@"diskRate"];
    for (NSString *metric in metrics) {
        BOOL disk = [metric isEqual:@"diskRate"];
        NSMutableArray *sort = [NSMutableArray arrayWithObject:
            [NSSortDescriptor sortDescriptorWithKey:metric ascending:NO]];
        // Keep disk users visible when their measured throughput drops to zero.
        if (disk)
            [sort addObject:[NSSortDescriptor sortDescriptorWithKey:@"totalIO" ascending:NO]];
        NSArray *sorted = [rows sortedArrayUsingDescriptors:sort];
        if ([metric isEqual:@"watts"]) {
            NSMutableArray *apps = [NSMutableArray array];
            for (ProcessRow *row in sorted) {
                if (row.watts < .1 || apps.count == 3)
                    break;
                NSRunningApplication *app =
                    [NSRunningApplication runningApplicationWithProcessIdentifier:row.pid];
                if (app && app.activationPolicy == NSApplicationActivationPolicyRegular && app.localizedName) {
                    row.name = app.localizedName;
                    [apps addObject:row];
                }
            }
            d.energyApps = apps;
        }
        NSMutableArray *leaders = [NSMutableArray array];
        for (ProcessRow *row in sorted) {
            double value = [[row valueForKey:metric] doubleValue];
            if ((value <= 0 && !(disk && row.totalIO)) || ([metric isEqual:@"gpu"] && value < .05) || leaders.count == 5)
                break;
            if (row.pid == 1)
                row.name = @"macOS";
            if (!row.name) {
                char name[PROC_PIDPATHINFO_MAXSIZE] = {0};
                proc_name(row.pid, name, sizeof(name));
                if (!name[0]) {
                    struct kinfo_proc proc = {0};
                    size_t size = sizeof(proc);
                    int mib[] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, row.pid};
                    if (sysctl(mib, 4, &proc, &size, NULL, 0) == 0 && size == sizeof(proc))
                        strlcpy(name, proc.kp_proc.p_comm, sizeof(name));
                }
                row.name = name[0] ? [NSString stringWithUTF8String:name]
                                   : [NSString stringWithFormat:@"PID %d", row.pid];
            }
            [leaders addObject:row];
        }
        if ([metric isEqual:@"cpu"])
            d.processes = leaders;
        else if ([metric isEqual:@"gpu"])
            d.gpuProcesses = leaders;
        else if ([metric isEqual:@"watts"])
            d.energyProcesses = leaders;
        else if ([metric isEqual:@"diskRate"])
            d.diskProcesses = leaders;
        else
            d.memoryProcesses = leaders;
    }
}

- (Details *)readForSection:(Section)section {
    Details *d = [Details new];
    d.hardware = [_hardware sample];
    d.cores = _hardware.cores;
    d.efficiencyCoreCount = _hardware.efficiencyCoreCount;
    d.efficiencyGHz = _hardware.efficiencyGHz;
    d.performanceGHz = _hardware.performanceGHz;
    d.ssdHealth = _last ? _last.ssdHealth : NAN;
    d.ssdTemperature = _last ? _last.ssdTemperature : NAN;
    d.temperatures = _last.temperatures;
    d.watts = _last.watts;
    d.busVoltage = _last ? _last.busVoltage : NAN;
    d.network = _last.network;
    d.networkProcesses = _last.networkProcesses;
    if (!_last || section == Sensors || section == Battery) {
        d.temperatures = [_hardware temperatures];
        d.watts = [_hardware powerReadings];
        d.busVoltage = [_hardware busVoltage];
    }
    d.networkDisks = _last.networkDisks;
    d.diskProcesses = _last.diskProcesses;
    d.energyProcesses = _last.energyProcesses;
    d.energyApps = _last.energyApps;
    if (!_last || section == Disk) {
        diskHealth(d);
        d.networkDisks = networkDisks();
    }
    if (section == Network) {
        if (!_network)
            _network = [NetworkDetails new];
        [_network update:d];
    }
    d.gpuBudget = _gpuBudget;
    [self readProcesses:d section:section];
    [d readVolumeCapacity];
    double averages[3];
    d.load = getloadavg(averages, 3) == 3
                 ? [NSString stringWithFormat:@"%.2f %.2f %.2f", averages[0], averages[1], averages[2]]
                 : @"—";
    struct timeval boot = {0};
    size_t bootSize = sizeof(boot);
    if (sysctlbyname("kern.boottime", &boot, &bootSize, NULL, 0) == 0)
        d.boot = boot.tv_sec;
    d.uptime = d.boot > 0 ? elapsedDescription(time(NULL) - d.boot) : @"—";
    d.awake = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9;
    vm_statistics64_data_t vm = {0};
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    if (host_statistics64(_host, HOST_VM_INFO64, (host_info64_t)&vm, &count) == KERN_SUCCESS) {
        d.hasPaging = _hasPages;
        d.pageIns = _hasPages ? (vm.pageins - _previousPageIns) * vm_kernel_page_size : 0;
        d.pageOuts = _hasPages ? (vm.pageouts - _previousPageOuts) * vm_kernel_page_size : 0;
        _previousPageIns = vm.pageins;
        _previousPageOuts = vm.pageouts;
        _hasPages = YES;
    }
    io_service_t battery =
        IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"));
    if (battery) {
        CFMutableDictionaryRef values = NULL;
        IORegistryEntryCreateCFProperties(battery, &values, NULL, 0);
        d.power = CFBridgingRelease(values);
        IOObjectRelease(battery);
    }
    [[PeripheralReadings shared] fill:d includeHealth:!_last || section == Battery];
    _last = d;
    return d;
}
@end
