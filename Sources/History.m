#import "History.h"

enum { Count = 160, Ranges = 5 };
static const int seconds[Ranges] = {3600, 43200, 86400, 604800, 2592000};
typedef struct {
    int64_t slot;
    float first, second;
    unsigned int samples;
} Bucket;
@interface Series : NSObject {
  @public
    Bucket bins[Ranges][Count];
}
@end
@implementation Series
@end
@implementation History {
    NSMutableDictionary<NSString *, Series *> *_series;
    NSURL *_url;
    dispatch_queue_t _io;
    NSTimeInterval _lastCheckpoint;
}
+ (NSArray *)rangeNames {
    return @[ @"1 Hour", @"12 Hours", @"1 Day", @"7 Days", @"30 Days" ];
}
- (instancetype)init {
    if ((self = [super init]))
        _series = [NSMutableDictionary dictionary];
    return self;
}
- (instancetype)initWithArchiveAtURL:(NSURL *)url {
    if ((self = [self init])) {
        _url = url;
        _io = dispatch_queue_create("local.statsmenu.history", DISPATCH_QUEUE_SERIAL);
        _lastCheckpoint = NSProcessInfo.processInfo.systemUptime;
        NSDictionary *file = [NSDictionary dictionaryWithContentsOfURL:url error:nil];
        NSDictionary *entries = file[@"series"];
        if ([file[@"version"] isEqual:@1] && [entries isKindOfClass:NSDictionary.class] &&
            entries.count <= 128) {
            for (NSString *name in entries) {
                NSData *data = entries[name];
                Series *s = [Series new];
                if (![name isKindOfClass:NSString.class] || ![data isKindOfClass:NSData.class] ||
                    data.length != sizeof(s->bins))
                    continue;
                [data getBytes:s->bins length:sizeof(s->bins)];
                _series[name] = s;
            }
        }
    }
    return self;
}
- (void)checkpoint:(BOOL)wait {
    if (!_url)
        return;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (!wait && now - _lastCheckpoint < 900)
        return;
    _lastCheckpoint = now;
    NSMutableDictionary *entries = [NSMutableDictionary dictionaryWithCapacity:_series.count];
    for (NSString *name in _series) {
        Series *s = _series[name];
        entries[name] = [NSData dataWithBytes:s->bins length:sizeof(s->bins)];
    }
    NSDictionary *archive = @{@"version" : @1, @"series" : entries};
    NSURL *url = _url;
    dispatch_block_t save = ^{
        [NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent
                               withIntermediateDirectories:YES
                                                attributes:nil
                                                     error:nil];
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:archive
                                                                  format:NSPropertyListBinaryFormat_v1_0
                                                                 options:0
                                                                   error:nil];
        [data writeToURL:url options:NSDataWritingAtomic error:nil];
    };
    if (wait)
        dispatch_sync(_io, save);
    else
        dispatch_async(_io, save);
}
- (void)add:(NSString *)key first:(double)first second:(double)second time:(NSTimeInterval)time {
    if (!isfinite(first) || !isfinite(second) || time < 0)
        return;
    Series *series = _series[key];
    if (!series) {
        series = [Series new];
        _series[key] = series;
    }
    for (NSUInteger r = 0; r < Ranges; r++) {
        int64_t slot = floor(time * Count / seconds[r]);
        Bucket *bin = &series->bins[r][slot % Count];
        if (bin->slot != slot)
            *bin = (Bucket){.slot = slot};
        bin->first += first;
        bin->second += second;
        bin->samples++;
    }
}
- (NSData *)points:(NSString *)key range:(NSUInteger)index time:(NSTimeInterval)time {
    if (index >= Ranges)
        return nil;
    Series *series = _series[key];
    NSMutableData *data = [NSMutableData dataWithLength:Count * sizeof(GraphPoint)];
    GraphPoint *points = data.mutableBytes;
    int64_t last = floor(time * Count / seconds[index]);
    for (int i = 0; i < Count; i++) {
        points[i] = (GraphPoint){NAN, NAN};
        int64_t slot = last - Count + 1 + i;
        if (!series || slot < 0)
            continue;
        Bucket b = series->bins[index][slot % Count];
        if (b.samples && b.slot == slot)
            points[i] = (GraphPoint){b.first / b.samples, b.second / b.samples};
    }
    return data;
}
- (void)recordSystem:(SystemSample)s battery:(BatterySample)b at:(NSTimeInterval)t {
    if (s.hasDisk)
        [self add:@"Disk Activity" first:s.readRate second:s.writeRate time:t];
    if (s.hasSwap)
        [self add:@"Swap" first:s.swapTotal ? 100.0 * s.swapUsed / s.swapTotal : 0 second:0 time:t];
    if (s.cpu >= 0)
        [self add:@"CPU" first:s.user second:s.kernel time:t];
    if (s.gpu >= 0)
        [self add:@"GPU" first:s.gpu second:0 time:t];
    if (s.memory >= 0)
        [self add:@"Memory Pressure" first:s.memory second:0 time:t];
    if (s.appMemory >= 0)
        [self add:@"Memory" first:100 * (s.appMemory + s.wiredMemory + s.compressedMemory) second:0 time:t];
    if (s.upload >= 0 && s.download >= 0)
        [self add:@"Network" first:s.upload second:s.download time:t];
    if (b.percent >= 0)
        [self add:@"Battery"
             first:b.externalPower ? b.percent : 0
            second:b.externalPower ? 0 : b.percent
              time:t];
}
@end
