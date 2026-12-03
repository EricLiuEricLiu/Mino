#import "Details.h"
#import "NetworkDetails.h"
#import <IOKit/IOCFPlugIn.h>
#import <IOKit/storage/nvme/NVMeSMARTLibExternal.h>
#import <IOKit/ps/IOPowerSources.h>
#import <Metal/Metal.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/IOBSD.h>
#import <libproc.h>
#import <mach/mach.h>
#import <mach/mach_time.h>
#import <sys/sysctl.h>
#import <sys/attr.h>

@implementation ProcessRow
@end
@implementation Details
@end

// Prefix of the XNU coalition_resource_usage ABI. The kernel copies up to the caller's size.
typedef struct {
    uint64_t tasksStarted, tasksExited, timeNonempty, cpu, interruptWakeups, idleWakeups;
    uint64_t bytesRead, bytesWritten, gpu;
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

static NSString *batteryCondition(void) {
    NSData *report =
        runTool(@"/usr/sbin/system_profiler", @[ @"SPPowerDataType", @"-json", @"-timeout", @"3" ]);
    NSDictionary *json = report ? [NSJSONSerialization JSONObjectWithData:report options:0 error:nil] : nil;
    for (NSDictionary *item in json[@"SPPowerDataType"]) {
        NSString *state = item[@"sppower_battery_health_info"][@"sppower_battery_health"];
        if (state)
            return [state isEqual:@"Good"] ? @"Normal" : state;
    }
    return nil;
}

// Slow external queries populate a small shared cache. Reading the cache never waits for a process.
@interface PeripheralReadings : NSObject
+ (instancetype)shared;
- (void)fill:(Details *)details includeHealth:(BOOL)health;
@end
@implementation PeripheralReadings {
    NSDictionary *_levels;
    NSString *_ping, *_condition;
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
            _nextHealth = now + 300;
            dispatch_async(queue, ^{
                NSString *condition = batteryCondition();
                @synchronized(self) {
                    self->_condition = condition;
                }
            });
        }
    }
}
@end

static NSString *uptimeString(NSTimeInterval boot) {
    if (boot <= 0)
        return @"—";
    NSInteger minutes = (time(NULL) - boot) / 60;
    NSMutableArray *parts = [NSMutableArray array];
    NSInteger amounts[] = {minutes / 1440, minutes / 60 % 24, minutes % 60};
    NSArray *units = @[ @"day", @"hour", @"minute" ];
    for (int i = 0; i < 3; ++i) {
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
    uint64_t _lastTime, _lastRead, _lastWrite;
    BOOL _hasDisk, _hasPages;
    NSTimeInterval _diskTime;
    uint64_t _previousPageIns, _previousPageOuts;
    NetworkDetails *_network;
    io_registry_entry_t _diskDriver;
    Details *_last;
    mach_port_t _host;
}

- (instancetype)init {
    if ((self = [super init])) {
        _hardware = [Hardware new];
        _host = mach_host_self();
        _gpuBudget = MTLCreateSystemDefaultDevice().recommendedMaxWorkingSetSize;
        _times = [NSMutableDictionary dictionary];
        io_registry_entry_t child = IOServiceGetMatchingService(
            kIOMainPortDefault, IOBSDNameMatching(kIOMainPortDefault, 0, "disk0"));
        while (child && !IOObjectConformsTo(child, "IOBlockStorageDriver")) {
            io_registry_entry_t parent = IO_OBJECT_NULL;
            IORegistryEntryGetParentEntry(child, kIOServicePlane, &parent);
            IOObjectRelease(child);
            child = parent;
        }
        _diskDriver = child;
    }
    return self;
}

- (void)dealloc {
    mach_port_deallocate(mach_task_self(), _host);
    if (_diskDriver)
        IOObjectRelease(_diskDriver);
}

- (void)readProcesses:(Details *)d {
    int capacity = proc_listallpids(NULL, 0) + 128;
    NSMutableData *storage = [NSMutableData dataWithLength:(NSUInteger)capacity * sizeof(pid_t)];
    pid_t *pids = storage.mutableBytes;
    int count = MIN(capacity, proc_listallpids(pids, (int)storage.length));
    uint64_t now = mach_absolute_time();
    double elapsedTicks = now - _lastTime;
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
        struct rusage_info_v3 info;
        if (proc_pid_rusage(pid, RUSAGE_INFO_V3, (rusage_info_t *)&info) == 0)
            row.bytes += info.ri_phys_footprint;
    }
    NSMutableDictionary *next = [NSMutableDictionary dictionaryWithCapacity:groups.count];
    for (NSNumber *key in groups) {
        CoalitionUsage current = {0}, previous = {0};
        if (coalition_info_resource_usage(key.unsignedLongLongValue, &current, sizeof(current)))
            continue;
        next[key] = [NSData dataWithBytes:&current length:sizeof(current)];
        NSData *baseline = _times[key];
        if (!baseline || elapsedTicks <= 0)
            continue;
        [baseline getBytes:&previous length:sizeof(previous)];
        ProcessRow *row = groups[key];
        row.cpu = 100.0 * (current.cpu - MIN(previous.cpu, current.cpu)) / elapsedTicks;
        row.gpu = 100.0 * (current.gpu - MIN(previous.gpu, current.gpu)) / elapsedNanos;
    }
    _times = next;
    _lastTime = now;
    NSArray *rows = groups.allValues;
    for (NSString *metric in @[ @"cpu", @"gpu", @"bytes" ]) {
        NSArray *sorted = [rows sortedArrayUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:metric
                                                                                             ascending:NO] ]];
        NSMutableArray *leaders = [NSMutableArray array];
        for (ProcessRow *row in sorted) {
            if ([[row valueForKey:metric] doubleValue] <= 0 || leaders.count == 5)
                break;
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
    if (section == Sensors || section == Battery) {
        d.temperatures = [_hardware temperatures];
        d.watts = [_hardware powerReadings];
        d.busVoltage = [_hardware busVoltage];
    }
    if (section == Disk)
        diskHealth(d);
    if (section == Network) {
        if (!_network)
            _network = [NetworkDetails new];
        [_network update:d];
    }
    d.gpuBudget = _gpuBudget;
    [self readProcesses:d];
    NSURL *root = [NSURL fileURLWithPath:@"/"];
    NSDictionary *volume = [root resourceValuesForKeys:@[
        NSURLVolumeNameKey, NSURLVolumeTotalCapacityKey, NSURLVolumeAvailableCapacityKey,
        NSURLVolumeAvailableCapacityForImportantUsageKey
    ]
                                                 error:nil];
    struct attrlist attrs = {.bitmapcount = ATTR_BIT_MAP_COUNT,
                             .volattr = ATTR_VOL_INFO | ATTR_VOL_SPACEUSED};
    struct __attribute__((packed)) {
        uint32_t size;
        off_t bytes;
    } used = {0};
    if (getattrlist("/System/Volumes/Data", &attrs, &used, sizeof(used), 0) == 0 && used.bytes > 0)
        d.dataUsed = used.bytes;
    d.rawFree = [volume[NSURLVolumeAvailableCapacityKey] unsignedLongLongValue];
    d.diskName = volume[NSURLVolumeNameKey] ?: @"Macintosh HD";
    d.capacity = [volume[NSURLVolumeTotalCapacityKey] unsignedLongLongValue];
    d.available = [volume[NSURLVolumeAvailableCapacityForImportantUsageKey] unsignedLongLongValue];
    NSDictionary *io =
        _diskDriver
            ? CFBridgingRelease(IORegistryEntryCreateCFProperty(_diskDriver, CFSTR("Statistics"), NULL, 0))
            : nil;
    d.readBytes = [io[@"Bytes (Read)"] unsignedLongLongValue];
    d.writtenBytes = [io[@"Bytes (Write)"] unsignedLongLongValue];
    d.reading = _hasDisk && d.readBytes > _lastRead;
    d.writing = _hasDisk && d.writtenBytes > _lastWrite;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    double elapsed = now - _diskTime;
    d.diskReadRate = _hasDisk && elapsed > 0 ? (d.readBytes - MIN(_lastRead, d.readBytes)) / elapsed : NAN;
    d.diskWriteRate =
        _hasDisk && elapsed > 0 ? (d.writtenBytes - MIN(_lastWrite, d.writtenBytes)) / elapsed : NAN;
    _diskTime = now;
    _lastRead = d.readBytes;
    _lastWrite = d.writtenBytes;
    _hasDisk = io != nil;
    double averages[3];
    d.load = getloadavg(averages, 3) == 3
                 ? [NSString stringWithFormat:@"%.2f %.2f %.2f", averages[0], averages[1], averages[2]]
                 : @"—";
    struct timeval boot = {0};
    size_t bootSize = sizeof(boot);
    if (sysctlbyname("kern.boottime", &boot, &bootSize, NULL, 0) == 0)
        d.boot = boot.tv_sec;
    d.uptime = uptimeString(d.boot);
    d.awake = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9;
    {
        struct xsw_usage swap = {0};
        size_t length = sizeof(swap);
        if (sysctlbyname("vm.swapusage", &swap, &length, NULL, 0) == 0)
            d.swap = swap.xsu_used;
    }
    vm_statistics64_data_t vm = {0};
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    if (host_statistics64(_host, HOST_VM_INFO64, (host_info64_t)&vm, &count) == KERN_SUCCESS) {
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
    [[PeripheralReadings shared] fill:d includeHealth:section == Battery];
    _last = d;
    return d;
}
@end
