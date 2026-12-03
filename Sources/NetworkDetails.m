#import "NetworkDetails.h"
#import <SystemConfiguration/SystemConfiguration.h>
#import <mach/mach_time.h>

static NSDictionary *state(SCDynamicStoreRef store, NSString *key) {
    return CFBridgingRelease(SCDynamicStoreCopyValue(store, (__bridge CFStringRef)key));
}

@implementation NetworkDetails {
    NSDictionary *_traffic, *_publicAddress;
    NSTimeInterval _trafficTime, _lastLookup;
}
- (void)updateAddress {
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (_lastLookup && now - _lastLookup < (_publicAddress ? 600 : 60))
        return;
    _lastLookup = now;
    NSMutableURLRequest *request = [NSMutableURLRequest
        requestWithURL:[NSURL URLWithString:@"https://www.cloudflare.com/cdn-cgi/trace"]];
    request.timeoutInterval = 2;
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.timeoutIntervalForResource = 3;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:config];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block NSDictionary *address = nil;
    NSURLSessionDataTask *task = [session
        dataTaskWithRequest:request
          completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
              if (!error && [(NSHTTPURLResponse *)response statusCode] == 200) {
                  NSMutableDictionary *pairs = [NSMutableDictionary dictionary];
                  NSString *body = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                  for (NSString *line in [body componentsSeparatedByString:@"\n"]) {
                      NSArray *parts = [line componentsSeparatedByString:@"="];
                      if (parts.count == 2)
                          pairs[parts[0]] = parts[1];
                  }
                  if (pairs[@"ip"])
                      address = @{@"public" : pairs[@"ip"], @"country" : pairs[@"loc"] ?: @""};
              }
              dispatch_semaphore_signal(done);
          }];
    [task resume];
    // This runs on the serial menu worker. NSURLSession enforces the resource timeout.
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    [session finishTasksAndInvalidate];
    if (address)
        _publicAddress = address;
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
        if (!previous || elapsed <= 0)
            continue;
        ProcessRow *row = [ProcessRow new];
        row.name = [key substringToIndex:dot.location];
        row.pid = [[key substringFromIndex:NSMaxRange(dot)] intValue];
        row.upload = (sent - MIN(sent, [previous[1] unsignedLongLongValue])) / elapsed;
        row.download = (received - MIN(received, [previous[0] unsignedLongLongValue])) / elapsed;
        [rows addObject:row];
    }
    _traffic = next;
    _trafficTime = now;
    [rows sortUsingComparator:^NSComparisonResult(ProcessRow *a, ProcessRow *b) {
        return [@(b.upload + b.download) compare:@(a.upload + a.download)];
    }];
    return [rows subarrayWithRange:NSMakeRange(0, MIN(5, rows.count))];
}
- (void)update:(Details *)details {
    SCDynamicStoreRef store = SCDynamicStoreCreate(NULL, CFSTR("Stats Menu"), NULL, NULL);
    if (!store)
        return;
    NSMutableArray *interfaces = [NSMutableArray array], *addresses = [NSMutableArray array];
    NSArray *services =
        CFBridgingRelease(SCDynamicStoreCopyKeyList(store, CFSTR("State:/Network/Service/.*/IPv4")));
    for (NSString *key in [services sortedArrayUsingSelector:@selector(compare:)]) {
        NSString *prefix = [key stringByDeletingLastPathComponent];
        NSDictionary *v4 = state(store, key), *v6 = state(store, [prefix stringByAppendingString:@"/IPv6"]);
        NSString *bsd = v4[@"InterfaceName"];
        if (!bsd || [bsd hasPrefix:@"lo"])
            continue;
        NSString *setup = [prefix stringByReplacingOccurrencesOfString:@"State:" withString:@"Setup:"];
        NSDictionary *config = state(store, setup);
        NSString *name = config[@"UserDefinedName"] ?: bsd;
        NSDictionary *dns = state(store, [prefix stringByAppendingString:@"/DNS"]);
        NSDictionary *vpn = state(store, [prefix stringByAppendingString:@"/VPN"]);
        [interfaces addObject:@{
            @"name" : name,
            @"bsd" : bsd,
            @"serviceID" : prefix.lastPathComponent,
            @"v4" : v4 ?: @{},
            @"v6" : v6 ?: @{},
            @"dns" : dns ?: @{},
            @"vpn" : vpn ?: @{}
        }];
        if ([bsd hasPrefix:@"en"])
            [addresses addObjectsFromArray:v4[@"Addresses"] ?: @[]];
    }
    CFRelease(store);
    [interfaces sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"bsd"] compare:b[@"bsd"]];
    }];
    [self updateAddress];
    NSMutableDictionary *network = [NSMutableDictionary dictionaryWithDictionary:_publicAddress ?: @{}];
    network[@"interfaces"] = interfaces;
    network[@"addresses"] = addresses;
    details.network = network;
    details.networkProcesses = [self processes];
}
@end
