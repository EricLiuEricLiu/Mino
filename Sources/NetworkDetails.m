#import "NetworkDetails.h"
#import <SystemConfiguration/SystemConfiguration.h>
#import <CoreWLAN/CoreWLAN.h>
#import <arpa/inet.h>
#import <ifaddrs.h>
#import <net/if_dl.h>

static NSDictionary *state(SCDynamicStoreRef store, NSString *key) {
    return CFBridgingRelease(SCDynamicStoreCopyValue(store, (__bridge CFStringRef)key));
}

static NSString *activeMAC(NSString *name) {
    struct ifaddrs *interfaces = NULL;
    if (getifaddrs(&interfaces))
        return nil;
    NSString *address = nil;
    for (struct ifaddrs *item = interfaces; item; item = item->ifa_next) {
        if (!item->ifa_addr || item->ifa_addr->sa_family != AF_LINK ||
            strcmp(item->ifa_name, name.UTF8String))
            continue;
        struct sockaddr_dl *link = (struct sockaddr_dl *)item->ifa_addr;
        if (link->sdl_alen == 6) {
            const unsigned char *p = (const unsigned char *)LLADDR(link);
            address = [NSString
                stringWithFormat:@"%02X:%02X:%02X:%02X:%02X:%02X", p[0], p[1], p[2], p[3], p[4], p[5]];
            break;
        }
    }
    freeifaddrs(interfaces);
    return address;
}

static NSDictionary *wirelessInfo(NSString *name) {
    CWInterface *interface = CWWiFiClient.sharedWiFiClient.interface;
    if (![interface.interfaceName isEqual:name])
        return nil;
    CWChannel *channel = interface.wlanChannel;
    NSArray *modes =
        @[ @"—", @"802.11a", @"802.11b", @"802.11g", @"802.11n", @"802.11ac", @"802.11ax", @"802.11be" ];
    NSUInteger phy = interface.activePHYMode;
    NSString *mode = phy < modes.count ? modes[phy] : @"—";
    NSArray *bands = @[ @"", @"2.4", @"5", @"6" ];
    if (channel.channelBand > 0 && (NSUInteger)channel.channelBand < bands.count)
        mode = [mode stringByAppendingFormat:@" (%@GHz)", bands[channel.channelBand]];
    NSString *number = channel ? @(channel.channelNumber).stringValue : @"—";
    if (channel.channelWidth > 0 && channel.channelWidth <= 5)
        number = [number stringByAppendingFormat:@" (%d MHz)", 20 << (channel.channelWidth - 1)];
    return @{
        @"mac" : activeMAC(name) ?: @"—",
        @"mode" : mode,
        @"rate" : @(interface.transmitRate),
        @"rssi" : @(interface.rssiValue),
        @"noise" : @(interface.noiseMeasurement),
        @"channel" : number
    };
}

static NSDictionary *vpnStatus(NSString *serviceID) {
    SCNetworkConnectionRef connection =
        SCNetworkConnectionCreateWithServiceID(NULL, (__bridge CFStringRef)serviceID, NULL, NULL);
    if (!connection)
        return nil;
    NSDictionary *status = CFBridgingRelease(SCNetworkConnectionCopyExtendedStatus(connection));
    CFRelease(connection);
    return status[@"VPN"];
}

@implementation NetworkDetails {
    NSDictionary *_traffic;
    NSMutableDictionary *_publicAddress;
    NSTimeInterval _trafficTime, _lastLookup;
    NSArray *_lastAddresses;
}

- (void)updateAddress:(NSArray *)addresses {
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if ([_lastAddresses isEqual:addresses] && now - _lastLookup < 600)
        return;
    _lastAddresses = [addresses copy];
    _lastLookup = now;
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    _publicAddress = result;
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.timeoutIntervalForResource = 3;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:config];
    // Query each available family explicitly. A dual-stack DNS lookup only returns one egress address.
    for (NSString *family in @[ @"v4", @"v6" ]) {
        BOOL ipv6 = [family isEqual:@"v6"];
        BOOL available = NO;
        for (NSString *ip in addresses)
            if ([ip containsString:@":"] == ipv6)
                available = YES;
        if (!available)
            continue;
        NSString *url =
            ipv6 ? @"https://[2606:4700:4700::1111]/cdn-cgi/trace" : @"https://1.1.1.1/cdn-cgi/trace";
        NSURLSessionDataTask *task =
            [session dataTaskWithURL:[NSURL URLWithString:url]
                   completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
                       if (error || [(NSHTTPURLResponse *)response statusCode] != 200)
                           return;
                       NSString *body = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                       for (NSString *line in [body componentsSeparatedByString:@"\n"]) {
                           @synchronized(result) {
                               if ([line hasPrefix:@"ip="]) {
                                   NSString *ip = [line substringFromIndex:3];
                                   struct in6_addr address;
                                   if (inet_pton(ipv6 ? AF_INET6 : AF_INET, ip.UTF8String, &address) == 1)
                                       result[family] = ip;
                               } else if ([line hasPrefix:@"loc="] && line.length == 6)
                                   result[@"country"] = [line substringFromIndex:4];
                           }
                       }
                   }];
        [task resume];
    }
    [session finishTasksAndInvalidate];
}

- (NSArray *)processes {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/nettop"];
    task.arguments = @[ @"-n", @"-P", @"-L", @"1", @"-J", @"bytes_in,bytes_out", @"-x" ];
    NSPipe *pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    if (![task launchAndReturnError:nil])
        return @[];
    NSData *data = [pipe.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    NSString *csv = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime, elapsed = now - _trafficTime;
    NSMutableDictionary *next = [NSMutableDictionary dictionary];
    NSMutableArray *rows = [NSMutableArray array];
    for (NSString *line in [csv componentsSeparatedByString:@"\n"]) {
        NSArray *fields = [line componentsSeparatedByString:@","];
        if (fields.count < 3)
            continue;
        NSString *key = fields[0];
        NSRange dot = [key rangeOfString:@"." options:NSBackwardsSearch];
        if (dot.location == NSNotFound)
            continue;
        uint64_t received = [fields[1] longLongValue], sent = [fields[2] longLongValue];
        NSArray *previous = _traffic[key];
        next[key] = @[ @(received), @(sent) ];
        if (!previous || elapsed <= 0 || elapsed > 10)
            continue;
        ProcessRow *row = [ProcessRow new];
        row.name = [key substringToIndex:dot.location];
        row.pid = [[key substringFromIndex:NSMaxRange(dot)] intValue];
        row.upload = (sent - MIN(sent, [previous[1] unsignedLongLongValue])) / elapsed;
        row.download = (received - MIN(received, [previous[0] unsignedLongLongValue])) / elapsed;
        [rows addObject:row];
    }
    BOOL baseline = !_traffic || elapsed > 10;
    _traffic = next;
    _trafficTime = now;
    [rows sortUsingComparator:^NSComparisonResult(ProcessRow *a, ProcessRow *b) {
        return [@(b.upload + b.download) compare:@(a.upload + a.download)];
    }];
    if (baseline)
        return nil;
    return [rows subarrayWithRange:NSMakeRange(0, MIN(5, rows.count))];
}
- (void)update:(Details *)details {
    SCDynamicStoreRef store =
        SCDynamicStoreCreate(NULL, (__bridge CFStringRef)NSProcessInfo.processInfo.processName, NULL, NULL);
    if (!store)
        return;
    NSMutableArray *interfaces = [NSMutableArray array], *addresses = [NSMutableArray array];
    NSArray *keys =
        CFBridgingRelease(SCDynamicStoreCopyKeyList(store, CFSTR("State:/Network/Service/.*/IPv[46]")));
    NSMutableOrderedSet *services = [NSMutableOrderedSet orderedSet];
    for (NSString *key in [keys sortedArrayUsingSelector:@selector(compare:)])
        [services addObject:key.stringByDeletingLastPathComponent];
    for (NSString *prefix in services) {
        NSDictionary *v4 = state(store, [prefix stringByAppendingString:@"/IPv4"]);
        NSDictionary *v6 = state(store, [prefix stringByAppendingString:@"/IPv6"]);
        NSString *bsd = v4[@"InterfaceName"] ?: v6[@"InterfaceName"];
        if (!bsd || [bsd hasPrefix:@"lo"])
            continue;
        NSString *setup = [prefix stringByReplacingOccurrencesOfString:@"State:" withString:@"Setup:"];
        NSDictionary *config = state(store, setup);
        if ([bsd hasPrefix:@"utun"] && !config[@"UserDefinedName"] &&
            !state(store, [prefix stringByAppendingString:@"/VPN"]))
            continue;
        NSString *name = config[@"UserDefinedName"] ?: bsd;
        NSDictionary *dns = state(store, [prefix stringByAppendingString:@"/DNS"]);
        BOOL physical = [bsd hasPrefix:@"en"];
        NSDictionary *vpn = [bsd hasPrefix:@"utun"] ? vpnStatus(prefix.lastPathComponent) : nil;
        NSMutableArray *local = [NSMutableArray arrayWithArray:v4[@"Addresses"] ?: @[]];
        // macOS also lists temporary privacy addresses. Show one stable address per interface.
        for (NSString *ip in v6[@"Addresses"]) {
            if (![ip hasPrefix:@"fe80:"] && ![ip isEqual:@"::1"]) {
                [local addObject:ip];
                break;
            }
        }
        if (physical)
            [addresses addObjectsFromArray:local];
        [interfaces addObject:@{
            @"name" : name,
            @"bsd" : bsd,
            @"serviceID" : prefix.lastPathComponent,
            @"v4" : v4 ?: @{},
            @"v6" : v6 ?: @{},
            @"local" : local,
            @"wifi" : physical ? (wirelessInfo(bsd) ?: @{}) : @{},
            @"dns" : dns ?: @{},
            @"vpn" : vpn ?: @{}
        }];
    }
    CFRelease(store);
    [interfaces sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"bsd"] compare:b[@"bsd"]];
    }];
    [self updateAddress:addresses];
    NSMutableArray *external = [NSMutableArray array];
    NSString *country;
    @synchronized(_publicAddress) {
        for (NSString *family in @[ @"v4", @"v6" ])
            if (_publicAddress[family])
                [external addObject:_publicAddress[family]];
        country = _publicAddress[@"country"];
    }
    details.network = @{
        @"interfaces" : interfaces,
        @"addresses" : addresses,
        @"country" : country ?: @"",
        @"lookingUp" : @(addresses.count && !external.count &&
                         NSProcessInfo.processInfo.systemUptime - _lastLookup < 3),
        @"publicAddresses" : external
    };
    details.networkProcesses = [self processes];
}
@end
