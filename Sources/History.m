#import "History.h"
#import <sqlite3.h>

enum { Count = 160, Ranges = HistoryRecent, RecentCount = 100 };
static const int seconds[] = {3600, 43200, 86400, 604800, 2592000, 300};
static int binCount(NSUInteger index) { return index == HistoryRecent ? RecentCount : Count; }
typedef struct {
    int64_t slot;
    float first, second;
    unsigned int samples;
} Bucket;
@interface Series : NSObject {
  @public
    Bucket bins[Ranges][Count];
    Bucket recent[RecentCount];
    NSTimeInterval lastTime;
    double lastValue;
}
@end
@implementation Series
- (Bucket *)buckets:(NSUInteger)range {
    return range == HistoryRecent ? recent : bins[range];
}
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
    if (time >= series->lastTime) {
        series->lastTime = time;
        series->lastValue = first;
    }
    for (NSUInteger r = 0; r <= HistoryRecent; r++) {
        int n = binCount(r);
        int64_t slot = floor(time * n / seconds[r]);
        Bucket *bin = [series buckets:r] + slot % n;
        if (bin->slot != slot)
            *bin = (Bucket){.slot = slot};
        bin->first += first;
        bin->second += second;
        bin->samples++;
    }
}
// This fallback never enters the graph or the on-disk archive.
- (NSNumber *)recentTemperature:(NSString *)name time:(NSTimeInterval)time {
    Series *s = _series[temperatureSeries(name)];
    if (!s || !s->lastTime || s->lastTime > time || time - s->lastTime > 30)
        return nil;
    return @(s->lastValue);
}
- (NSData *)points:(NSString *)key range:(NSUInteger)index time:(NSTimeInterval)time {
    if (index > HistoryRecent)
        return nil;
    Series *series = _series[key];
    int n = binCount(index);
    Bucket *bins = [series buckets:index];
    NSMutableData *data = [NSMutableData dataWithLength:n * sizeof(GraphPoint)];
    GraphPoint *points = data.mutableBytes;
    int64_t last = floor(time * n / seconds[index]);
    for (int i = 0; i < n; i++) {
        points[i] = (GraphPoint){NAN, NAN};
        int64_t slot = last - n + 1 + i;
        if (!series || slot < 0)
            continue;
        Bucket b = bins[slot % n];
        if (b.samples && b.slot == slot)
            points[i] = (GraphPoint){b.first / b.samples, b.second / b.samples};
    }
    return data;
}
- (void)recordBattery:(BatterySample)b at:(NSTimeInterval)t {
    if (b.percent >= 0 && b.percent <= 100) {
        [self add:@"Battery"
             first:b.externalPower ? b.percent : 0
            second:b.externalPower ? 0 : b.percent
              time:t];
        [self add:@"Charging" first:b.externalPower && b.charging second:0 time:t];
    }
}

// macOS can keep recording charge while the app is suspended. This log is optional
// and its schema is system-specific. Older logs may lack the active charging flag.
+ (History *)batteryLogAtURL:(NSURL *)url since:(NSTimeInterval)start until:(NSTimeInterval)end {
    sqlite3 *db = NULL;
    sqlite3_stmt *query = NULL;
    History *log = nil;
    if (sqlite3_open_v2(url.fileSystemRepresentation, &db, SQLITE_OPEN_READONLY, NULL) == SQLITE_OK) {
        for (NSString *flag in @[ @"IsCharging", @"NULL" ]) {
            NSString *sql = [NSString stringWithFormat:
                @"SELECT timestamp, Level, ExternalConnected, %@ FROM PLBatteryAgent_EventBackward_Battery "
                 "WHERE timestamp BETWEEN ? AND ? AND Level BETWEEN 0 AND 100 "
                 "AND ExternalConnected IN (0,1) ORDER BY timestamp", flag];
            if (sqlite3_prepare_v2(db, sql.UTF8String, -1, &query, NULL) == SQLITE_OK)
                break;
        }
    }
    if (query) {
        sqlite3_bind_double(query, 1, start);
        sqlite3_bind_double(query, 2, end);
        log = [History new];
        while (sqlite3_step(query) == SQLITE_ROW) {
            double level = sqlite3_column_double(query, 1);
            BOOL plugged = sqlite3_column_int(query, 2);
            NSTimeInterval t = sqlite3_column_double(query, 0);
            [log add:@"Battery" first:plugged ? level : 0 second:plugged ? 0 : level time:t];
            if (sqlite3_column_type(query, 3) != SQLITE_NULL)
                [log add:@"Charging" first:plugged && sqlite3_column_int(query, 3) == 1 second:0 time:t];
        }
    }
    sqlite3_finalize(query);
    sqlite3_close(db);
    return log;
}

+ (NSDictionary<NSNumber *, NSNumber *> *)screenOnAtURL:(NSURL *)url time:(NSTimeInterval)time {
    sqlite3 *db = NULL;
    sqlite3_stmt *query = NULL;
    NSMutableDictionary *hours = [NSMutableDictionary dictionary];
    const char *sql = "SELECT timestamp, ScreenOn FROM PLDisplayAgent_Aggregate_ScreenOn "
                      "WHERE timestamp BETWEEN ? AND ? AND timeInterval = 3600 "
                      "AND ScreenOn BETWEEN 0 AND 3600 ORDER BY timestamp";
    if (sqlite3_open_v2(url.fileSystemRepresentation, &db, SQLITE_OPEN_READONLY, NULL) == SQLITE_OK &&
        sqlite3_prepare_v2(db, sql, -1, &query, NULL) == SQLITE_OK) {
        sqlite3_bind_double(query, 1, time - 86401);
        sqlite3_bind_double(query, 2, time);
        while (sqlite3_step(query) == SQLITE_ROW) {
            // Powerlog timestamps the hourly total just before the start of its hour.
            long long start = llround(sqlite3_column_double(query, 0) / 60) * 60;
            if (start <= time && start > time - 86400)
                hours[@(start)] = @(sqlite3_column_int(query, 1));
        }
    }
    sqlite3_finalize(query);
    sqlite3_close(db);
    return hours;
}

- (void)fillGapsFor:(NSString *)key from:(History *)log {
    Series *source = log->_series[key];
    if (!source)
        return;
    Series *target = _series[key];
    if (!target) {
        target = [Series new];
        _series[key] = target;
    }
    // Each range wraps independently. Never replace a live reading or a newer slot.
    for (NSUInteger r = 0; r <= HistoryRecent; r++)
        for (int i = 0; i < binCount(r); i++) {
            Bucket b = [source buckets:r][i], *dest = [target buckets:r] + i;
            if (b.samples && (!dest->samples || dest->slot < b.slot))
                *dest = b;
        }
}

- (void)fillBatteryGapsFrom:(History *)log {
    if (log) {
        [self fillGapsFor:@"Battery" from:log];
        [self fillGapsFor:@"Charging" from:log];
    }
}

- (NSData *)chargeBars:(NSUInteger)count range:(NSUInteger)index time:(NSTimeInterval)time {
    NSUInteger buckets = binCount(index);
    if (!count || count > buckets || index > HistoryRecent)
        return nil;
    NSData *data = [self points:@"Battery" range:index time:time];
    const GraphPoint *values = data.bytes;
    NSMutableData *result = [NSMutableData dataWithLength:count * sizeof(ChargeBar)];
    ChargeBar *bars = result.mutableBytes;
    NSUInteger previous = NSNotFound;
    for (NSUInteger i = 0; i < count; i++) {
        // Give each input bucket the same weight, regardless of how often it was sampled.
        double ac = 0, battery = 0;
        NSUInteger n = 0;
        for (NSUInteger j = i * buckets / count; j < (i + 1) * buckets / count; j++) {
            if (!isfinite(values[j].first))
                continue;
            ac += values[j].first;
            battery += values[j].second;
            n++;
        }
        if (!n) {
            bars[i].percent = NAN;
            continue;
        }
        bars[i] = (ChargeBar){(ac + battery) / n, ac > battery ? ChargePlugged : ChargeUnplugged, NO};
        // Bridge at most one day between observations, only in the rendered chart.
        // A change of power source doesn't tell us when the cable was connected.
        if (previous != NSNotFound && i > previous + 1 &&
            (i - previous - 1) * seconds[index] <= 86400 * count) {
            ChargeBar a = bars[previous], b = bars[i];
            for (NSUInteger j = previous + 1; j < i; j++) {
                double level = a.percent + (b.percent - a.percent) * (j - previous) / (i - previous);
                bars[j] = (ChargeBar){level, a.source == b.source ? a.source : ChargeUnknown, YES};
            }
        }
        previous = i;
    }
    return result;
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
    [self recordBattery:b at:t];
}
@end
