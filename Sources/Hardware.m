#import "Hardware.h"
#import <IOKit/IOKitLib.h>

// Read-only Apple Silicon SMC and IOReport interfaces used by macOS hardware monitors.
typedef struct {
    uint32_t key;
    struct {
        uint8_t major, minor, build, reserved;
        uint16_t release;
    } version;
    struct {
        uint16_t version, length;
        uint32_t cpu, gpu, memory;
    } limits;
    struct {
        uint32_t size, type;
        uint8_t attributes;
    } info;
    uint8_t result, status, command;
    uint32_t argument;
    uint8_t bytes[32];
} SMCMessage;
_Static_assert(sizeof(SMCMessage) == 80, "SMC ABI");

extern CFDictionaryRef IOReportCopyAllChannels(uint64_t, uint64_t);
extern CFStringRef IOReportChannelGetGroup(CFDictionaryRef);
extern CFStringRef IOReportChannelGetSubGroup(CFDictionaryRef);
extern CFTypeRef IOReportCreateSubscription(void *, CFMutableDictionaryRef, CFMutableDictionaryRef *,
                                            uint64_t, CFTypeRef);
extern CFDictionaryRef IOReportCreateSamples(CFTypeRef, CFDictionaryRef, CFTypeRef);
extern CFDictionaryRef IOReportCreateSamplesDelta(CFDictionaryRef, CFDictionaryRef, CFTypeRef);
extern CFStringRef IOReportChannelGetChannelName(CFDictionaryRef);
extern int64_t IOReportSimpleGetIntegerValue(CFDictionaryRef, int);
extern CFStringRef IOReportChannelGetUnitLabel(CFDictionaryRef);
extern int IOReportStateGetCount(CFDictionaryRef);
extern CFStringRef IOReportStateGetNameForIndex(CFDictionaryRef, int);
extern int64_t IOReportStateGetResidency(CFDictionaryRef, int);

// This 14-core M4 Max exposes two independent performance clusters and four GPU zones.
// Read the calibrated channels, ignoring the offsets returned by powered-down clusters.
static const uint32_t efficiencyKeys[] = {'Te05', 'Te0S', 'Tex0', 'Tex2'};
static const uint32_t performanceKeys[] = {'Tp01', 'Tp05', 'Tp09', 'Tp0D', 'Tp0H',
                                           'Tp1j', 'Tp1n', 'Tp1t', 'Tp1w', 'Tp1z'};
static const uint32_t graphicsKeys[] = {'Tg05', 'Tg1V', 'Tg2g', 'Tg3i'};

@implementation Hardware {
    io_connect_t _smc;
    CFTypeRef _subscription;
    CFMutableDictionaryRef _channels;
    CFDictionaryRef _previous;
    NSData *_states, *_efficiencyStates, *_performanceStates;
    NSTimeInterval _previousTime;
    double _fps, _cpuGHz;
    NSDictionary *_energyWatts;
    double _temperatures[18];
}

- (instancetype)initForTemperature {
    if ((self = [super init])) {
        io_service_t smc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
        if (smc) {
            IOServiceOpen(smc, mach_task_self(), 0, &_smc);
            IOObjectRelease(smc);
        }
    }
    return self;
}

- (instancetype)init {
    if ((self = [self initForTemperature])) {
        io_service_t pmgr = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching("pmgr"));
        if (pmgr) {
            _states =
                CFBridgingRelease(IORegistryEntryCreateCFProperty(pmgr, CFSTR("voltage-states9"), NULL, 0));
            _efficiencyStates = CFBridgingRelease(
                IORegistryEntryCreateCFProperty(pmgr, CFSTR("voltage-states1-sram"), NULL, 0));
            _performanceStates = CFBridgingRelease(
                IORegistryEntryCreateCFProperty(pmgr, CFSTR("voltage-states5-sram"), NULL, 0));
            IOObjectRelease(pmgr);
        }
        // Each group query walks the registry. Select the four groups from a single enumeration.
        NSDictionary *inventory = CFBridgingRelease(IOReportCopyAllChannels(0, 0));
        NSMutableArray *selected = [NSMutableArray array];
        for (id item in inventory[@"IOReportChannels"]) {
            CFDictionaryRef channel = (__bridge CFDictionaryRef)item;
            NSString *group = (__bridge NSString *)IOReportChannelGetGroup(channel);
            NSString *name = (__bridge NSString *)IOReportChannelGetChannelName(channel);
            NSString *subgroup = (__bridge NSString *)IOReportChannelGetSubGroup(channel);
            BOOL cpu = [group isEqual:@"CPU Stats"] && [subgroup isEqual:@"CPU Core Performance States"] &&
                       ([name hasPrefix:@"ECPU"] || [name hasPrefix:@"PCPU"]);
            BOOL gpu = [group isEqual:@"GPU Stats"] && [subgroup isEqual:@"GPU Performance States"] &&
                       [name isEqual:@"GPUPH"];
            BOOL display =
                [group hasPrefix:@"DCP"] && [subgroup isEqual:@"swap"] && [name hasPrefix:@"subframes("];
            BOOL energy =
                [group isEqual:@"Energy Model"] &&
                ([name isEqual:@"CPU Energy"] || [name isEqual:@"GPU Energy"] || [name isEqual:@"ANE"]);
            if (cpu || gpu || display || energy)
                [selected addObject:item];
        }
        if (selected.count) {
            NSMutableDictionary *report = [inventory mutableCopy];
            report[@"IOReportChannels"] = selected;
            _subscription = IOReportCreateSubscription(NULL, (__bridge CFMutableDictionaryRef)report,
                                                       &_channels, 0, NULL);
        }
    }
    return self;
}

- (void)dealloc {
    if (_previous)
        CFRelease(_previous);
    if (_channels)
        CFRelease(_channels);
    if (_subscription)
        CFRelease(_subscription);
    if (_smc)
        IOServiceClose(_smc);
}

- (double)smc:(uint32_t)key {
    if (!_smc)
        return NAN;
    SMCMessage input = {.key = key, .command = 9}, output = {0};
    size_t length = sizeof(output);
    if (IOConnectCallStructMethod(_smc, 2, &input, sizeof(input), &output, &length) || output.result)
        return NAN;
    input.info = output.info;
    input.command = 5;
    length = sizeof(output);
    if (IOConnectCallStructMethod(_smc, 2, &input, sizeof(input), &output, &length) || output.result)
        return NAN;
    if (input.info.type == 'flt ' && input.info.size == 4) {
        float value;
        memcpy(&value, output.bytes, sizeof(value));
        return value;
    }
    if (input.info.type == 'fpe2' && input.info.size == 2)
        return (output.bytes[0] * 256 + output.bytes[1]) / 4.0;
    return NAN;
}

- (double)readTemperatures:(const uint32_t *)keys count:(NSUInteger)count into:(double *)readings {
    double sum = 0;
    NSUInteger valid = 0;
    for (NSUInteger i = 0; i < count; i++) {
        double value = [self smc:keys[i]];
        readings[i] = value > 10 && value < 130 ? value : NAN;
        if (isfinite(readings[i])) {
            sum += value;
            valid++;
        }
    }
    return valid ? sum / valid : NAN;
}

- (double)gpuFrequency {
    _fps = NAN;
    _cpuGHz = NAN;
    if (!_subscription || !_channels || !_states.length)
        return NAN;
    CFDictionaryRef now = IOReportCreateSamples(_subscription, _channels, NULL);
    if (!now)
        return NAN;
    NSDictionary *delta =
        _previous ? CFBridgingRelease(IOReportCreateSamplesDelta(_previous, now, NULL)) : nil;
    if (_previous)
        CFRelease(_previous);
    _previous = now;

    NSTimeInterval time = NSProcessInfo.processInfo.systemUptime;
    double elapsed = time - _previousTime;
    _previousTime = time;
    double frequency = NAN, cpuTime[2] = {0}, cpuWeighted[2] = {0};
    NSMutableDictionary *watts = [NSMutableDictionary dictionary],
                        *coreValues = [NSMutableDictionary dictionary];
    for (id channel in delta[@"IOReportChannels"]) {
        CFDictionaryRef ch = (__bridge CFDictionaryRef)channel;
        NSString *name = (__bridge NSString *)IOReportChannelGetChannelName(ch);
        if ([name hasPrefix:@"subframes("] && elapsed > 0) {
            int64_t swaps = IOReportSimpleGetIntegerValue(ch, 0);
            if (swaps >= 0)
                _fps = (isfinite(_fps) ? _fps : 0) + swaps / elapsed;
        }
        if ([name isEqual:@"CPU Energy"] || [name isEqual:@"GPU Energy"] || [name isEqual:@"ANE"]) {
            NSString *unit = (__bridge NSString *)IOReportChannelGetUnitLabel(ch);
            double scale = [unit isEqual:@"mJ"]   ? 1e3
                           : [unit isEqual:@"uJ"] ? 1e6
                           : [unit isEqual:@"nJ"] ? 1e9
                                                  : 0;
            if (scale && elapsed > 0) {
                NSString *label = [name isEqual:@"CPU Energy"]   ? @"CPU"
                                  : [name isEqual:@"GPU Energy"] ? @"Graphics"
                                                                 : @"Neural Engine";
                watts[label] = @(IOReportSimpleGetIntegerValue(ch, 0) / scale / elapsed);
            }
        }
        if ([name hasPrefix:@"ECPU"] || [name hasPrefix:@"PCPU"]) {
            int cluster = [name hasPrefix:@"PCPU"] ? 1 : 0;
            NSData *table = cluster ? _performanceStates : _efficiencyStates;
            const uint32_t *states = table.bytes;
            double all = 0, active = 0;
            for (int i = 0; i < IOReportStateGetCount(ch); i++) {
                int64_t ticks = IOReportStateGetResidency(ch, i);
                if (ticks <= 0)
                    continue;
                all += ticks;
                if (i < 2)
                    continue;
                active += ticks;
                NSUInteger index = (NSUInteger)i - 2;
                if (index >= table.length / 8)
                    continue;
                cpuTime[cluster] += ticks;
                cpuWeighted[cluster] += ticks * (states[index * 2] / 1e6);
            }
            if (all > 0)
                coreValues[name] = @(active / all);
        }
        if (![name isEqual:@"GPUPH"])
            continue;
        const uint32_t *states = _states.bytes;
        double total = 0, weighted = 0;
        for (int i = 0; i < IOReportStateGetCount(ch); i++) {
            NSString *state = (__bridge NSString *)IOReportStateGetNameForIndex(ch, i);
            if (![state hasPrefix:@"P"] || state.length < 2)
                continue;
            NSUInteger index = [[state substringFromIndex:1] integerValue]; // P1 is entry one, after OFF
            if (index >= _states.length / 8)
                continue;
            int64_t residency = IOReportStateGetResidency(ch, i);
            if (residency <= 0)
                continue;
            total += residency;
            weighted += residency * (states[index * 2] / 1e9);
        }
        if (total > 0)
            frequency = weighted / total;
    }
    _efficiencyGHz = cpuTime[0] ? cpuWeighted[0] / cpuTime[0] : NAN;
    _performanceGHz = cpuTime[1] ? cpuWeighted[1] / cpuTime[1] : NAN;
    _cpuGHz = isfinite(_performanceGHz) ? _performanceGHz : _efficiencyGHz;
    NSArray *names = [coreValues.allKeys sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
    NSMutableArray *cores = [NSMutableArray array];
    _efficiencyCoreCount = 0;
    for (NSString *name in names) {
        if ([name hasPrefix:@"ECPU"])
            _efficiencyCoreCount++;
        [cores addObject:coreValues[name]];
    }
    _cores = cores;
    _energyWatts = watts;
    return frequency;
}

- (double)busVoltage {
    return [self smc:'VP0R'];
}
- (NSDictionary *)temperatures {
    NSDictionary *map = @{
        @"Airflow 1" : @((uint32_t)'TaLP'),
        @"Airflow 2" : @((uint32_t)'TaRF'),
        @"Battery" : @((uint32_t)'TB1T'),
        @"Thunderbolt Left" : @((uint32_t)'TaLT'),
        @"Thunderbolt Right" : @((uint32_t)'TaRT'),
        @"Wi-Fi" : @((uint32_t)'TW0P'),
        @"SSD" : @((uint32_t)'TH0x'),
        @"Palm Rest 1" : @((uint32_t)'Ts0P'),
        @"Palm Rest 2" : @((uint32_t)'Ts1P')
    };
    NSMutableDictionary *readings = [NSMutableDictionary dictionary];
    for (NSString *name in map) {
        double value = [self smc:[map[name] unsignedIntValue]];
        if (value > 10 && value < 130)
            readings[name] = @(value);
    }
    NSArray *labels = @[ @"CPU Efficiency Core", @"CPU Performance Core", @"Graphics" ];
    NSUInteger start[] = {0, 4, 14, 18};
    for (NSUInteger g = 0; g < labels.count; g++)
        for (NSUInteger i = start[g]; i < start[g + 1]; i++) {
            if (!isfinite(_temperatures[i]))
                continue;
            NSString *name = [NSString stringWithFormat:@"%@ %lu", labels[g], i - start[g] + 1];
            readings[name] = @(_temperatures[i]);
        }
    return readings;
}
- (NSDictionary *)powerReadings {
    NSMutableDictionary *values = [NSMutableDictionary dictionaryWithDictionary:_energyWatts ?: @{}];
    for (NSString *name in @[ @"Display", @"Total Power" ]) {
        double value = [self smc:[name isEqual:@"Display"] ? 'PDBR' : 'PSTR'];
        if (isfinite(value))
            values[name] = @(value);
    }
    return values;
}

- (double)cpuTemperature {
    double efficiency = [self readTemperatures:efficiencyKeys count:4 into:_temperatures];
    double performance = [self readTemperatures:performanceKeys count:10 into:_temperatures + 4];
    return isfinite(performance) ? performance : efficiency;
}

- (HardwareSample)sample {
    double fan = NAN;
    for (int i = 0; i < 2; i++) {
        double rpm = [self smc:i ? 'F1Ac' : 'F0Ac'];
        double maximum = [self smc:i ? 'F1Mx' : 'F0Mx'];
        double minimum = [self smc:i ? 'F1Mn' : 'F0Mn'];
        if (rpm >= 0 && minimum >= 0 && maximum > minimum)
            fan = fmax(fan, fmin(100, fmax(0, 100 * (rpm - minimum) / (maximum - minimum))));
    }
    const uint32_t *states = _states.bytes;
    double maximum = 0;
    for (NSUInteger i = 0; i < _states.length / 8; i++)
        maximum = fmax(maximum, states[i * 2] / 1e9);
    double frequency = [self gpuFrequency];
    double cpu = [self cpuTemperature];
    double graphics = [self readTemperatures:graphicsKeys count:4 into:_temperatures + 14];
    return (HardwareSample){cpu, graphics, fan, frequency, maximum, _fps, _cpuGHz};
}
@end
