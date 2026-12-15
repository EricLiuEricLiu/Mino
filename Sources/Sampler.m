#import "Sampler.h"
#import <IOKit/IOKitLib.h>
#import <IOKit/IOBSD.h>
#import <IOKit/ps/IOPowerSources.h>
#import <IOKit/ps/IOPSKeys.h>
#import <mach/mach.h>
#import <net/if.h>
#import <net/if_mib.h>
#import <sys/socket.h>
#import <sys/sysctl.h>
#import <time.h>

@implementation Sampler {
    mach_port_t _host;
    host_cpu_load_info_data_t _cpu;
    BOOL _hasCPU;
    io_service_t _gpu;
    uint64_t _physicalPages;
    NSMutableData *_interfaces;
    NSDictionary<NSString *, NSData *> *_lastInterfaces;
    uint64_t _lastNetworkTime;
    io_registry_entry_t _diskDriver;
    uint64_t _lastDiskTime, _lastRead, _lastWrite;
}

- (instancetype)init {
    if ((self = [super init])) {
        _host = mach_host_self();
        _physicalPages = NSProcessInfo.processInfo.physicalMemory / vm_kernel_page_size;
        _interfaces = [NSMutableData dataWithLength:sizeof(struct ifmibdata) * 64];
        _diskDriver = IOServiceGetMatchingService(kIOMainPortDefault,
                                                  IOBSDNameMatching(kIOMainPortDefault, 0, "disk0"));
        while (_diskDriver && !IOObjectConformsTo(_diskDriver, "IOBlockStorageDriver")) {
            io_registry_entry_t parent = IO_OBJECT_NULL;
            IORegistryEntryGetParentEntry(_diskDriver, kIOServicePlane, &parent);
            IOObjectRelease(_diskDriver);
            _diskDriver = parent;
        }
    }
    return self;
}

- (void)dealloc {
    if (_diskDriver)
        IOObjectRelease(_diskDriver);
    if (_gpu)
        IOObjectRelease(_gpu);
    mach_port_deallocate(mach_task_self(), _host);
}

- (void)resetIntervals {
    _lastDiskTime = 0;
    _hasCPU = NO;
    _lastInterfaces = nil;
}

- (int)cpu:(SystemSample *)sample {
    host_cpu_load_info_data_t current;
    mach_msg_type_number_t count = HOST_CPU_LOAD_INFO_COUNT;
    if (host_statistics(_host, HOST_CPU_LOAD_INFO, (host_info_t)&current, &count) != KERN_SUCCESS) {
        _hasCPU = NO;
        return -1;
    }
    uint64_t total = 0;
    uint32_t parts[CPU_STATE_MAX];
    for (int i = 0; i < CPU_STATE_MAX; i++) {
        uint32_t delta = current.cpu_ticks[i] - _cpu.cpu_ticks[i];
        total += delta;
        parts[i] = delta;
    }
    int usage = -1;
    if (_hasCPU && total) {
        sample->user = 100.0 * ((uint64_t)parts[CPU_STATE_USER] + parts[CPU_STATE_NICE]) / total;
        sample->kernel = 100.0 * parts[CPU_STATE_SYSTEM] / total;
        usage = (int)lround(sample->user + sample->kernel);
    }
    _cpu = current;
    _hasCPU = YES;
    return usage;
}

- (int)memory:(SystemSample *)sample {
    vm_statistics64_data_t vm;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    if (!_physicalPages ||
        host_statistics64(_host, HOST_VM_INFO64, (host_info64_t)&vm, &count) != KERN_SUCCESS)
        return -1;
    sample->wiredMemory = (double)vm.wire_count / _physicalPages;
    sample->compressedMemory = (double)vm.compressor_page_count / _physicalPages;
    sample->appMemory =
        (double)(vm.internal_page_count - MIN(vm.internal_page_count, vm.purgeable_count)) / _physicalPages;
    int available = 0;
    size_t length = sizeof(available);
    if (sysctlbyname("kern.memorystatus_level", &available, &length, NULL, 0) == 0 && available >= 0 &&
        available <= 100)
        return 100 - available;
    uint64_t pages = (uint64_t)vm.wire_count + vm.compressor_page_count;
    return (int)MIN(100, (pages * 100) / _physicalPages);
}

- (int)gpu:(SystemSample *)sample {
    if (!_gpu)
        _gpu = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"));
    if (!_gpu)
        return -1;

    NSDictionary *stats = CFBridgingRelease(
        IORegistryEntryCreateCFProperty(_gpu, CFSTR("PerformanceStatistics"), kCFAllocatorDefault, 0));
    if (!stats) {
        IOObjectRelease(_gpu);
        _gpu = IO_OBJECT_NULL;
    }
    NSNumber *bytes = stats[@"Alloc system memory"];
    if (bytes)
        sample->gpuBytes = bytes.doubleValue;
    NSNumber *percent = stats[@"Device Utilization %"];
    return percent ? MAX(0, MIN(100, percent.intValue)) : -1;
}

typedef struct {
    uint64_t received, sent;
} ByteCounts;

- (void)network:(SystemSample *)sample {
    int mib[] = {CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFALLDATA, 0, IFDATA_GENERAL};
    size_t length = _interfaces.length;
    if (sysctl(mib, 6, _interfaces.mutableBytes, &length, NULL, 0) < 0) {
        if (errno == ENOMEM && sysctl(mib, 6, NULL, &length, NULL, 0) == 0)
            _interfaces.length = length + sizeof(struct ifmibdata) * 8;
        _lastInterfaces = nil;
        return;
    }

    uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    double elapsed = (now - _lastNetworkTime) / 1e9;
    NSMutableDictionary *next = [NSMutableDictionary dictionary];
    const struct ifmibdata *interfaces = _interfaces.bytes;
    ByteCounts traffic = {0};
    for (size_t i = 0; i < length / sizeof(*interfaces); i++) {
        const struct ifmibdata *entry = &interfaces[i];
        const char *name = entry->ifmd_name;
        // Count Wi-Fi and Ethernet at the physical link, once even when using a VPN.
        if (strncmp(name, "en", 2) || !isdigit((unsigned char)name[2]) || !(entry->ifmd_flags & IFF_UP))
            continue;
        NSString *key = [NSString stringWithUTF8String:name];
        ByteCounts current = {entry->ifmd_data.ifi_ibytes, entry->ifmd_data.ifi_obytes};
        NSData *old = _lastInterfaces[key];
        if (old) {
            ByteCounts prior;
            [old getBytes:&prior length:sizeof(prior)];
            if (current.received >= prior.received)
                traffic.received += current.received - prior.received;
            if (current.sent >= prior.sent)
                traffic.sent += current.sent - prior.sent;
        }
        next[key] = [NSData dataWithBytes:&current length:sizeof(current)];
    }
    if (_lastInterfaces && elapsed > 0) {
        sample->upload = traffic.sent / elapsed;
        sample->download = traffic.received / elapsed;
    }
    _lastInterfaces = next;
    _lastNetworkTime = now;
}

- (void)disk:(SystemSample *)sample {
    struct xsw_usage swap = {0};
    size_t length = sizeof(swap);
    if (sysctlbyname("vm.swapusage", &swap, &length, NULL, 0) == 0) {
        sample->hasSwap = YES;
        sample->swapUsed = swap.xsu_used;
        sample->swapTotal = swap.xsu_total;
    }
    if (!_diskDriver)
        return;
    NSDictionary *io =
        CFBridgingRelease(IORegistryEntryCreateCFProperty(_diskDriver, CFSTR("Statistics"), NULL, 0));
    if (!io[@"Bytes (Read)"] || !io[@"Bytes (Write)"]) {
        _lastDiskTime = 0;
        return;
    }
    sample->hasDisk = YES;
    sample->readBytes = [io[@"Bytes (Read)"] unsignedLongLongValue];
    sample->writtenBytes = [io[@"Bytes (Write)"] unsignedLongLongValue];
    uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (_lastDiskTime && now > _lastDiskTime) {
        double elapsed = (now - _lastDiskTime) / 1e9;
        if (sample->readBytes >= _lastRead)
            sample->readRate = (sample->readBytes - _lastRead) / elapsed;
        if (sample->writtenBytes >= _lastWrite)
            sample->writeRate = (sample->writtenBytes - _lastWrite) / elapsed;
    }
    _lastDiskTime = now;
    _lastRead = sample->readBytes;
    _lastWrite = sample->writtenBytes;
}

- (SystemSample)sample {
    SystemSample sample = {.upload = -1,
                           .download = -1,
                           .gpuBytes = -1,
                           .user = -1,
                           .kernel = -1,
                           .readRate = NAN,
                           .writeRate = NAN,
                           .appMemory = NAN,
                           .wiredMemory = NAN,
                           .compressedMemory = NAN};
    sample.cpu = [self cpu:&sample];
    sample.gpu = [self gpu:&sample];
    sample.memory = [self memory:&sample];
    [self network:&sample];
    [self disk:&sample];
    return sample;
}
@end

BatterySample currentBattery(void) {
    BatterySample sample = {.percent = -1, .minutes = -1};
    CFTypeRef snapshot = IOPSCopyPowerSourcesInfo();
    if (!snapshot)
        return sample;
    NSArray *sources = CFBridgingRelease(IOPSCopyPowerSourcesList(snapshot));
    for (id source in sources) {
        NSDictionary *info =
            (__bridge NSDictionary *)IOPSGetPowerSourceDescription(snapshot, (__bridge CFTypeRef)source);
        if (![info[@kIOPSTypeKey] isEqual:@kIOPSInternalBatteryType] || ![info[@kIOPSIsPresentKey] boolValue])
            continue;
        int maximum = [info[@kIOPSMaxCapacityKey] intValue];
        NSNumber *capacity = info[@kIOPSCurrentCapacityKey];
        if (maximum > 0 && capacity)
            sample.percent = MAX(0, MIN(100, (int)lround(capacity.doubleValue * 100.0 / maximum)));
        sample.externalPower = [info[@kIOPSPowerSourceStateKey] isEqual:@kIOPSACPowerValue];
        sample.charging = [info[@kIOPSIsChargingKey] boolValue];
        NSNumber *time = info[sample.externalPower ? @kIOPSTimeToFullChargeKey : @kIOPSTimeToEmptyKey];
        if (time.intValue > 0)
            sample.minutes = time.intValue;
        break;
    }
    CFRelease(snapshot);
    return sample;
}
