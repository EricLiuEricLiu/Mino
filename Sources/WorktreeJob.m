#import "WorktreeJob.h"

NSDictionary *worktreeInventory(void) {
    NSURL *cache = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory
                                                      inDomains:NSUserDomainMask].firstObject;
    NSURL *url = [cache URLByAppendingPathComponent:@"local.statsmenu.app/worktrees.json"];
    NSData *data = [NSData dataWithContentsOfURL:url];
    NSDictionary *report = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    if (![report isKindOfClass:NSDictionary.class] || ![report[@"version"] isEqual:@1] ||
        ![report[@"home"] isEqual:NSHomeDirectory()] || ![report[@"rows"] isKindOfClass:NSArray.class])
        return nil;
    return report;
}

// Use a private pipe for one operation. No worker remains running between scans.
void runWorktreeJob(NSDictionary *command, void (^progress)(NSString *),
                    void (^completion)(NSDictionary *, NSDictionary *, NSString *)) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSString *script = [NSBundle.mainBundle pathForResource:@"worker" ofType:@"py" inDirectory:@"Worktrees"];
        NSTask *task = [NSTask new];
        task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/python3"];
        task.arguments = @[@"-I", @"-B", @"-u", script ?: @""];
        task.qualityOfService = NSQualityOfServiceUtility;
        NSPipe *input = [NSPipe pipe], *output = [NSPipe pipe];
        task.standardInput = input;
        task.standardOutput = output;
        NSError *error = nil;
        NSData *request = [NSJSONSerialization dataWithJSONObject:command options:0 error:&error];
        if (!script || !request || ![task launchAndReturnError:&error]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, nil, error.localizedDescription ?: @"The worktree helper is missing.");
            });
            return;
        }
        NSFileHandle *writer = input.fileHandleForWriting;
        [writer writeData:request error:&error];
        [writer closeFile];
        NSMutableData *buffer = [NSMutableData data];
        NSDictionary *inventory = nil, *result = nil;
        NSString *failure = error.localizedDescription;
        while (YES) {
            NSData *chunk = output.fileHandleForReading.availableData;
            if (!chunk.length)
                break;
            [buffer appendData:chunk];
            NSUInteger start = 0;
            const char *bytes = buffer.bytes;
            const char *end;
            while ((end = memchr(bytes + start, '\n', buffer.length - start))) {
                NSUInteger index = end - bytes;
                NSData *line = [buffer subdataWithRange:NSMakeRange(start, index - start)];
                start = index + 1;
                NSDictionary *event = [NSJSONSerialization JSONObjectWithData:line options:0 error:NULL];
                if (event[@"progress"])
                    dispatch_async(dispatch_get_main_queue(), ^{ progress(event[@"progress"]); });
                if (event[@"done"])
                    inventory = event[@"done"];
                if (event[@"result"])
                    result = event[@"result"];
                if (event[@"error"])
                    failure = event[@"error"];
            }
            [buffer replaceBytesInRange:NSMakeRange(0, start) withBytes:NULL length:0];
        }
        [task waitUntilExit];
        if (!failure && (task.terminationStatus || !inventory || ([command[@"action"] isEqual:@"remove"] && !result)))
            failure = @"The check stopped unexpectedly. Verify Git and Python 3 in Command Line Tools, then rescan.";
        dispatch_async(dispatch_get_main_queue(), ^{ completion(inventory, result, failure); });
    });
}
